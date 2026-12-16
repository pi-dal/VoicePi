import Foundation
import XCTest
@testable import VoicePiCore

final class VoicePiIPCQueueAndRestartTests: XCTestCase {

    // MARK: - Critical #3: Cold-Restart SequenceID & SessionInstanceID Safety

    func testSnapshotSessionInstanceIDCodableAndLegacyFallback() throws {
        let customInstanceID = UUID()
        let snapshot = VoicePiSessionSnapshot(
            phase: .standby,
            generation: 4,
            sequenceID: 7,
            heartbeatAt: 1_000,
            sessionInstanceID: customInstanceID
        )

        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(VoicePiSessionSnapshot.self, from: data)
        XCTAssertEqual(decoded.sessionInstanceID, customInstanceID)
        XCTAssertEqual(decoded, snapshot)

        // Legacy JSON lacking `sessionInstanceID` must still decode cleanly.
        let legacyJSON = Data("""
        {
            "phase": "standby",
            "generation": 2,
            "sequenceID": 5,
            "heartbeatAt": 500
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(VoicePiSessionSnapshot.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.phase, .standby)
        XCTAssertEqual(decodedLegacy.sequenceID, 5)
        XCTAssertEqual(decodedLegacy.sessionInstanceID, VoicePiSessionSnapshot.legacySessionInstanceID)
    }

    func testStateMachineRestoringFromPersistedSnapshotPreservesMonotonicCountersAndInstanceID() {
        let oldInstanceID = UUID()
        let persisted = VoicePiSessionSnapshot(
            phase: .readyToCommit,
            generation: 12,
            sequenceID: 9,
            heartbeatAt: 5_000,
            activeProfileID: "meeting",
            provider: .aliyun,
            finalText: "old text",
            sessionInstanceID: oldInstanceID
        )

        let newInstanceID = UUID()
        var restored = WarmSessionStateMachine(
            restoringFrom: persisted,
            sessionInstanceID: newInstanceID
        )

        // Cold restart starts cleanly in .inactive with new instance ID and preserved monotonic counters.
        XCTAssertEqual(restored.snapshot.phase, .inactive)
        XCTAssertEqual(restored.snapshot.generation, 12)
        XCTAssertEqual(restored.snapshot.sequenceID, 9)
        XCTAssertEqual(restored.snapshot.sessionInstanceID, newInstanceID)
        XCTAssertNotEqual(restored.snapshot.sessionInstanceID, oldInstanceID)
        XCTAssertEqual(restored.snapshot.activeProfileID, "meeting")
        XCTAssertEqual(restored.snapshot.provider, .aliyun)
        XCTAssertEqual(restored.snapshot.finalText, "")

        // Subsequent transitions preserve sessionInstanceID and strictly advance generation & sequenceID.
        restored.armStandby(now: 6_000)
        XCTAssertEqual(restored.snapshot.generation, 13)
        XCTAssertEqual(restored.snapshot.sessionInstanceID, newInstanceID)

        restored.startRecording(now: 6_001)
        let gen = restored.snapshot.generation
        XCTAssertEqual(gen, 14)
        XCTAssertEqual(restored.snapshot.sessionInstanceID, newInstanceID)

        restored.receiveASRFinal(rawText: "fresh commit", shouldRefine: false, generation: gen, now: 6_002)
        XCTAssertEqual(restored.snapshot.phase, .readyToCommit)
        XCTAssertEqual(restored.snapshot.sequenceID, 10)
        XCTAssertEqual(restored.snapshot.sessionInstanceID, newInstanceID)

        // Stale ack for pre-restart sequenceID is rejected; new sequenceID succeeds.
        XCTAssertFalse(restored.acknowledgeCommit(sequenceID: 9, now: 6_003))
        XCTAssertTrue(restored.acknowledgeCommit(sequenceID: 10, now: 6_003))
        XCTAssertEqual(restored.snapshot.sessionInstanceID, newInstanceID)

        // Restoring from nil starts cleanly at 0.
        let fresh = WarmSessionStateMachine(restoringFrom: nil, sessionInstanceID: newInstanceID)
        XCTAssertEqual(fresh.snapshot.phase, .inactive)
        XCTAssertEqual(fresh.snapshot.generation, 0)
        XCTAssertEqual(fresh.snapshot.sequenceID, 0)
        XCTAssertEqual(fresh.snapshot.sessionInstanceID, newInstanceID)
    }

    // MARK: - Critical #5 & Important #9: Lock-Free Multi-Command Queue, Freshness & Stop ProfileID

    func testCommandQueuePreservesRapidBackToBackCommandsInChronologicalOrder() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AppGroupIPCStore(directoryURL: tempDir)
        let selectCmd = VoicePiIPCCommand(
            action: .selectProfile,
            profileID: "english-polish",
            createdAt: 1_000.1
        )
        let stopCmd = VoicePiIPCCommand.stopRecording(
            profileID: "english-polish",
            generation: 5,
            createdAt: 1_000.2
        )
        let ackCmd = VoicePiIPCCommand(
            action: .ackCommit,
            sequenceID: 3,
            createdAt: 1_000.3
        )

        try store.writeCommand(selectCmd)
        try store.enqueueCommand(stopCmd)
        try store.writeCommand(ackCmd)

        // Non-destructive readCommand returns newest pending command for backward compatibility.
        XCTAssertEqual(store.readCommand(), ackCmd)

        // Draining returns all three in chronological order and deletes queued files.
        let drained = store.drainPendingCommands(maxAge: 10.0, now: 1_001.0)
        XCTAssertEqual(drained, [selectCmd, stopCmd, ackCmd])
        XCTAssertEqual(drained[1].action, .stopRecording)
        XCTAssertEqual(drained[1].profileID, "english-polish")

        // Second drain is empty and readCommand returns nil.
        XCTAssertEqual(store.drainPendingCommands(maxAge: 10.0, now: 1_001.5), [])
        XCTAssertNil(store.readCommand())
    }

    func testDrainPendingCommandsFiltersStaleAndFarFutureAndMigratesLegacyFile() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AppGroupIPCStore(directoryURL: tempDir)
        let now: TimeInterval = 2_000.0

        // Stale command from 30 seconds ago (exceeds maxAge = 10s).
        let staleCmd = VoicePiIPCCommand(action: .startRecording, createdAt: now - 30.0)
        // Fresh command within maxAge.
        let freshCmd = VoicePiIPCCommand(action: .useRaw, generation: 2, createdAt: now - 2.0)
        // Slight forward clock skew (+3s <= 5s tolerance) is kept.
        let slightFutureCmd = VoicePiIPCCommand(action: .stopRecording, profileID: "p1", createdAt: now + 3.0)
        // Wildly future command (+20s > 5s tolerance) is filtered out.
        let farFutureCmd = VoicePiIPCCommand(action: .endWarmSession, createdAt: now + 20.0)

        try store.enqueueCommand(staleCmd)
        try store.enqueueCommand(freshCmd)
        try store.enqueueCommand(slightFutureCmd)
        try store.enqueueCommand(farFutureCmd)

        // Also drop a legacy single-slot `voicepi_ipc_command.json` file.
        let legacyCmd = VoicePiIPCCommand(action: .selectProfile, profileID: "legacy-p", createdAt: now - 5.0)
        let legacyURL = tempDir.appendingPathComponent(AppGroupIPCStore.commandFileName)
        try JSONEncoder().encode(legacyCmd).write(to: legacyURL, options: .atomic)

        let drained = store.drainPendingCommands(maxAge: 10.0, now: now)
        XCTAssertEqual(drained, [legacyCmd, freshCmd, slightFutureCmd])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
    }

    func testCommandQueueCapsRetentionAt32NewestFilesAndClearCommandRemovesAll() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AppGroupIPCStore(directoryURL: tempDir)
        let baseTime: TimeInterval = 10_000.0

        var written: [VoicePiIPCCommand] = []
        for idx in 0..<40 {
            let cmd = VoicePiIPCCommand(
                action: .selectProfile,
                profileID: "p-\(idx)",
                createdAt: baseTime + Double(idx) * 0.05
            )
            written.append(cmd)
            try store.enqueueCommand(cmd)
        }

        let dirURL = try XCTUnwrap(store.commandsDirectoryURL())
        let remainingFiles = try FileManager.default
            .contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(remainingFiles.count, AppGroupIPCStore.maxQueuedCommands)

        // Draining with maxAge: nil returns the newest 32 commands in order (indices 8..<40).
        let drained = store.drainPendingCommands(maxAge: nil, now: baseTime + 100.0)
        XCTAssertEqual(drained.count, 32)
        XCTAssertEqual(drained.first?.profileID, "p-8")
        XCTAssertEqual(drained.last?.profileID, "p-39")

        // Enqueue again + drop legacy file, then clearCommand() clears everything.
        try store.enqueueCommand(written[0])
        try JSONEncoder().encode(written[1]).write(
            to: tempDir.appendingPathComponent(AppGroupIPCStore.commandFileName),
            options: .atomic
        )
        store.clearCommand()
        XCTAssertNil(store.readCommand())
        XCTAssertEqual(store.drainPendingCommands(maxAge: nil, now: baseTime + 100.0), [])
    }

    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("voicepi-ipc-queue-tests-\(UUID().uuidString)", isDirectory: true)
    }
}
