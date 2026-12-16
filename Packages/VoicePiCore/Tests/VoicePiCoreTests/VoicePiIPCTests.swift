import Foundation
import XCTest
@testable import VoicePiCore

final class VoicePiIPCTests: XCTestCase {

    // MARK: - WarmSessionConfig & ProfileModels

    func testWarmSessionIdleTimeoutBoundedCases() {
        XCTAssertEqual(
            WarmSessionIdleTimeout.allCases,
            [.fiveMinutes, .fifteenMinutes, .thirtyMinutes]
        )
        XCTAssertEqual(WarmSessionIdleTimeout.fiveMinutes.seconds, 300)
        XCTAssertEqual(WarmSessionIdleTimeout.fifteenMinutes.seconds, 900)
        XCTAssertEqual(WarmSessionIdleTimeout.thirtyMinutes.seconds, 1_800)
        XCTAssertEqual(WarmSessionIdleTimeout.fiveMinutes.displayTitle, "5 min")
        XCTAssertEqual(WarmSessionIdleTimeout.fifteenMinutes.displayTitle, "15 min")
        XCTAssertEqual(WarmSessionIdleTimeout.thirtyMinutes.displayTitle, "30 min")
    }

    func testWarmSessionSettingsDefaultsAndCodableFallback() throws {
        let defaults = WarmSessionSettings()
        XCTAssertEqual(defaults.idleTimeout, .fifteenMinutes)
        XCTAssertFalse(defaults.allowBluetoothHFP)
        XCTAssertTrue(defaults.showLiveActivity)

        let custom = WarmSessionSettings(
            idleTimeout: .thirtyMinutes,
            allowBluetoothHFP: true,
            showLiveActivity: false
        )
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(WarmSessionSettings.self, from: encoded)
        XCTAssertEqual(decoded, custom)

        // Unsupported/removed legacy timeout value (e.g. 0 for indefinite) falls back safely.
        let legacyJSON = Data(#"{"idleTimeout": 0}"#.utf8)
        let fallback = try JSONDecoder().decode(WarmSessionSettings.self, from: legacyJSON)
        XCTAssertEqual(fallback.idleTimeout, .fifteenMinutes)
        XCTAssertFalse(fallback.allowBluetoothHFP)
        XCTAssertTrue(fallback.showLiveActivity)
    }

    func testKeyboardTypingPreferencesDefaultsAndCodable() throws {
        let defaults = KeyboardTypingPreferences()
        XCTAssertEqual(defaults.greekLayoutStyle, .phoneticQWERTY)
        XCTAssertTrue(defaults.lexiconBoostingEnabled)
        XCTAssertTrue(defaults.hapticsEnabled)
        XCTAssertFalse(defaults.autoRevertGreekAfterSingleChar)
        XCTAssertEqual(defaults.postCommitUndoWindowSeconds, 5.0)

        let custom = KeyboardTypingPreferences(
            greekLayoutStyle: .alphabetical,
            lexiconBoostingEnabled: false,
            hapticsEnabled: false,
            autoRevertGreekAfterSingleChar: true,
            postCommitUndoWindowSeconds: 8.0
        )
        let data = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(KeyboardTypingPreferences.self, from: data)
        XCTAssertEqual(decoded, custom)

        let partial = Data(#"{"greekLayoutStyle":"alphabetical"}"#.utf8)
        let decodedPartial = try JSONDecoder().decode(KeyboardTypingPreferences.self, from: partial)
        XCTAssertEqual(decodedPartial.greekLayoutStyle, .alphabetical)
        XCTAssertTrue(decodedPartial.lexiconBoostingEnabled)
        XCTAssertEqual(decodedPartial.postCommitUndoWindowSeconds, 5.0)
    }

    func testVoicePiSharedConfigBackwardCompatibleDecodingAndRoundTrip() throws {
        let legacyPayload = Data("""
        {
            "profiles": [
                {"id": "default", "title": "Default", "promptBody": "Clean up.", "isDefault": true}
            ],
            "keyboardActiveProfileIDs": ["default", null, null, null, null],
            "selectedKeyboardActiveIndex": 0
        }
        """.utf8)

        let decodedLegacy = try JSONDecoder().decode(VoicePiSharedConfig.self, from: legacyPayload)
        XCTAssertEqual(decodedLegacy.warmSession, WarmSessionSettings())
        XCTAssertEqual(decodedLegacy.keyboardPreferences, KeyboardTypingPreferences())

        var config = VoicePiSharedConfig()
        config.warmSession = WarmSessionSettings(
            idleTimeout: .fiveMinutes,
            allowBluetoothHFP: true,
            showLiveActivity: false
        )
        config.keyboardPreferences = KeyboardTypingPreferences(
            greekLayoutStyle: .alphabetical,
            lexiconBoostingEnabled: false,
            hapticsEnabled: true,
            autoRevertGreekAfterSingleChar: true,
            postCommitUndoWindowSeconds: 3.5
        )
        let encoded = try JSONEncoder().encode(config)
        let roundTripped = try JSONDecoder().decode(VoicePiSharedConfig.self, from: encoded)
        XCTAssertEqual(roundTripped.warmSession, config.warmSession)
        XCTAssertEqual(roundTripped.keyboardPreferences, config.keyboardPreferences)
    }

    func testRefinementConfigIsEffectivelyActive() {
        let defaultConfig = RefinementConfig()
        XCTAssertTrue(defaultConfig.enabled)
        XCTAssertFalse(defaultConfig.isEffectivelyActive)

        let whitespaceKey = RefinementConfig(apiKey: "   \n\t ", enabled: true)
        XCTAssertFalse(whitespaceKey.isEffectivelyActive)

        let disabledWithKey = RefinementConfig(apiKey: "sk-live", enabled: false)
        XCTAssertFalse(disabledWithKey.isEffectivelyActive)

        let active = RefinementConfig(apiKey: "sk-live", enabled: true)
        XCTAssertTrue(active.isEffectivelyActive)
    }

    // MARK: - VoicePiIPCModels

    func testDarwinNotificationNamesContract() {
        XCTAssertEqual(VoicePiDarwinNotificationName.command, "group.com.pidal.voicepi.shared.ipc.command")
        XCTAssertEqual(VoicePiDarwinNotificationName.stateChanged, "group.com.pidal.voicepi.shared.ipc.state")
        XCTAssertEqual(VoicePiDarwinNotificationName.configChanged, "group.com.pidal.voicepi.shared.ipc.config")
    }

    func testIPCCommandCodableAllActions() throws {
        XCTAssertEqual(VoicePiIPCAction.allCases.count, 8)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for (index, action) in VoicePiIPCAction.allCases.enumerated() {
            let command = VoicePiIPCCommand(
                id: UUID(),
                action: action,
                profileID: action == .selectProfile ? "p-1" : nil,
                sequenceID: action == .ackCommit ? UInt64(index + 1) : nil,
                generation: UInt64(index + 10),
                createdAt: 1_700_000_000 + Double(index)
            )
            let data = try encoder.encode(command)
            let decoded = try decoder.decode(VoicePiIPCCommand.self, from: data)
            XCTAssertEqual(decoded, command)
        }
    }

    func testSessionSnapshotHeartbeatAndNormalization() throws {
        XCTAssertEqual(VoicePiSessionSnapshot.inactive.phase, .inactive)
        XCTAssertFalse(VoicePiSessionSnapshot.inactive.isWarmAlive(now: 100))

        let standby = VoicePiSessionSnapshot(
            phase: .standby,
            generation: 3,
            sequenceID: 2,
            heartbeatAt: 100.0,
            sleepDeadlineAt: 1_000.0,
            activeProfileID: "default",
            provider: .aliyun,
            levels: [-0.5, 0.25, 1.8, Float.nan, Float.infinity, 0.9],
            elapsedSeconds: -4.0,
            partialText: "hello",
            rawText: "hello raw",
            finalText: "Hello.",
            firstPartialMs: 180,
            errorCode: nil,
            errorMessage: nil
        )

        XCTAssertEqual(standby.levels, [0, 0.25, 1.0, 0, 0])
        XCTAssertEqual(standby.elapsedSeconds, 0)
        XCTAssertTrue(standby.isWarmAlive(now: 100.0))
        XCTAssertTrue(standby.isWarmAlive(now: 105.99))
        XCTAssertFalse(standby.isWarmAlive(now: 106.0))
        XCTAssertFalse(standby.isWarmAlive(now: 120.0))
        XCTAssertTrue(standby.isWarmAlive(now: 101.9, maxAge: 2.0))
        XCTAssertFalse(standby.isWarmAlive(now: 102.0, maxAge: 2.0))
        XCTAssertFalse(standby.isWarmAlive(now: 100.0, maxAge: 0))

        let data = try JSONEncoder().encode(standby)
        let decoded = try JSONDecoder().decode(VoicePiSessionSnapshot.self, from: data)
        XCTAssertEqual(decoded, standby)
    }

    func testSessionSnapshotHasUncommittedResult() {
        let ready = VoicePiSessionSnapshot(
            phase: .readyToCommit,
            sequenceID: 5,
            finalText: "Commit me"
        )
        XCTAssertTrue(ready.hasUncommittedResult(lastCommittedSequenceID: 4))
        XCTAssertFalse(ready.hasUncommittedResult(lastCommittedSequenceID: 5))
        XCTAssertFalse(ready.hasUncommittedResult(lastCommittedSequenceID: 6))

        let emptyReady = VoicePiSessionSnapshot(phase: .readyToCommit, sequenceID: 6, finalText: "")
        XCTAssertFalse(emptyReady.hasUncommittedResult(lastCommittedSequenceID: 0))
    }

    // MARK: - AppGroupIPCStore & DarwinNotificationBridge

    func testAppGroupIPCStoreAtomicReadWriteAndClear() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("voicepi-ipc-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AppGroupIPCStore(directoryURL: tempDir)
        XCTAssertNil(store.readCommand())
        XCTAssertNil(store.readSession())
        XCTAssertEqual(store.readSessionOrInactive(), .inactive)

        let command = VoicePiIPCCommand(action: .startRecording, profileID: "default", generation: 2, createdAt: 42)
        try store.writeCommand(command)
        XCTAssertEqual(store.readCommand(), command)
        let queueDir = tempDir.appendingPathComponent(AppGroupIPCStore.commandDirectoryName, isDirectory: true)
        let queuedFiles = try FileManager.default.contentsOfDirectory(at: queueDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(queuedFiles.filter { $0.pathExtension == "json" }.count, 1)

        let snapshot = VoicePiSessionSnapshot(
            phase: .recording,
            generation: 2,
            sequenceID: 1,
            heartbeatAt: 50,
            provider: .volcengine,
            levels: [0.1, 0.3, 0.6, 0.4, 0.2],
            elapsedSeconds: 1.5,
            partialText: "正在测试"
        )
        try store.writeSession(snapshot)
        XCTAssertEqual(store.readSession(), snapshot)
        XCTAssertEqual(store.readSessionOrInactive(), snapshot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("voicepi_ipc_session.json").path))

        // Corrupt JSON safely returns nil instead of crashing.
        store.clearCommand()
        try Data("not-json".utf8).write(to: store.commandFileURL()!, options: .atomic)
        XCTAssertNil(store.readCommand())

        store.clearCommand()
        store.clearSession()
        XCTAssertNil(store.readCommand())
        XCTAssertNil(store.readSession())
    }

    func testDarwinNotificationBridgePostObserveAndCleanup() {
        let notificationName = "group.com.voicepi.test.darwin.\(UUID().uuidString)"
        let received = expectation(description: "Darwin notification received")
        let counter = LockedCounter()

        var token: DarwinNotificationToken? = DarwinNotificationBridge.observe(notificationName) {
            if counter.increment() == 1 {
                received.fulfill()
            }
        }
        XCTAssertNotNil(token)

        DarwinNotificationBridge.post(notificationName)
        wait(for: [received], timeout: 2.0)
        XCTAssertEqual(counter.value, 1)

        // Invalidating and releasing the token prevents any further delivery.
        token?.invalidate()
        XCTAssertEqual(token?.isInvalidated, true)
        token = nil

        DarwinNotificationBridge.post(notificationName)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(counter.value, 1)

        // Dropping a token without explicit invalidate() must unregister in deinit.
        let deinitName = "group.com.voicepi.test.darwin.deinit.\(UUID().uuidString)"
        let deinitCounter = LockedCounter()
        do {
            let scopedToken = DarwinNotificationBridge.observe(deinitName) {
                deinitCounter.increment()
            }
            withExtendedLifetime(scopedToken) {}
        }
        DarwinNotificationBridge.post(deinitName)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(deinitCounter.value, 0)
    }

    func testAppGroupIPCStoreUnavailableContainerThrowsOnWrite() {
        let store = AppGroupIPCStore(
            suiteName: "group.com.voicepi.unavailable",
            containerURLProvider: { _ in nil }
        )
        XCTAssertNil(store.readCommand())
        XCTAssertNil(store.readSession())
        XCTAssertEqual(store.readSessionOrInactive(), .inactive)

        XCTAssertThrowsError(try store.writeCommand(VoicePiIPCCommand(action: .startRecording))) { error in
            XCTAssertEqual(error as? AppGroupIPCStoreError, .containerUnavailable(suiteName: store.suiteName))
        }
        XCTAssertThrowsError(try store.writeSession(.inactive)) { error in
            XCTAssertEqual(error as? AppGroupIPCStoreError, .containerUnavailable(suiteName: store.suiteName))
        }
    }

    // MARK: - WarmSessionStateMachine

    func testStateMachineArmStandbyHeartbeatAndAutoSleep() {
        var machine = WarmSessionStateMachine(idleTimeout: .fiveMinutes)
        XCTAssertEqual(machine.snapshot.phase, .inactive)
        XCTAssertFalse(machine.heartbeat(now: 10))
        XCTAssertFalse(machine.shouldAutoSleep(now: 1_000))

        XCTAssertTrue(
            machine.armStandby(
                now: 100,
                idleTimeout: .fiveMinutes,
                activeProfileID: "default",
                provider: .aliyun
            )
        )
        XCTAssertEqual(machine.snapshot.phase, .standby)
        XCTAssertEqual(machine.snapshot.generation, 1)
        XCTAssertEqual(machine.snapshot.heartbeatAt, 100)
        XCTAssertEqual(machine.snapshot.sleepDeadlineAt, 400)
        XCTAssertEqual(machine.snapshot.activeProfileID, "default")
        XCTAssertEqual(machine.snapshot.provider, .aliyun)

        // Heartbeat advances heartbeatAt without pushing sleepDeadlineAt forward.
        XCTAssertTrue(machine.heartbeat(now: 104))
        XCTAssertEqual(machine.snapshot.heartbeatAt, 104)
        XCTAssertEqual(machine.snapshot.sleepDeadlineAt, 400)

        XCTAssertFalse(machine.shouldAutoSleep(now: 399.9))
        XCTAssertTrue(machine.shouldAutoSleep(now: 400.0))
    }

    func testStateMachineRecordingSkipRefinementAndAcknowledgeCommit() {
        var machine = WarmSessionStateMachine(idleTimeout: .fifteenMinutes)
        machine.armStandby(now: 10, activeProfileID: "default", provider: .volcengine)

        XCTAssertTrue(machine.startRecording(now: 20))
        let recordGen = machine.snapshot.generation
        XCTAssertEqual(machine.snapshot.phase, .recording)
        XCTAssertFalse(machine.shouldAutoSleep(now: 50_000))

        // Duplicate startRecording while recording is rejected.
        XCTAssertFalse(machine.startRecording(now: 21))

        XCTAssertTrue(
            machine.updateStreaming(
                partialText: "你好",
                levels: [0.2, 0.5, 0.8, 0.4, 0.1],
                elapsedSeconds: 1.2,
                firstPartialMs: 220,
                generation: recordGen,
                now: 21.2
            )
        )
        // First partial latency is preserved once recorded.
        XCTAssertTrue(
            machine.updateStreaming(
                partialText: "你好世界",
                firstPartialMs: 999,
                generation: recordGen,
                now: 22.0
            )
        )
        XCTAssertEqual(machine.snapshot.partialText, "你好世界")
        XCTAssertEqual(machine.snapshot.firstPartialMs, 220)
        XCTAssertFalse(machine.updateStreaming(partialText: "stale", generation: recordGen - 1, now: 22.1))

        XCTAssertTrue(machine.finishRecording(now: 23.0, generation: recordGen))
        XCTAssertEqual(machine.snapshot.phase, .finalizing)
        XCTAssertEqual(machine.snapshot.levels, VoicePiSessionSnapshot.defaultLevels)

        XCTAssertTrue(
            machine.receiveASRFinal(
                rawText: "你好世界",
                shouldRefine: false,
                generation: recordGen,
                now: 23.4
            )
        )
        XCTAssertEqual(machine.snapshot.phase, .readyToCommit)
        XCTAssertEqual(machine.snapshot.rawText, "你好世界")
        XCTAssertEqual(machine.snapshot.finalText, "你好世界")
        XCTAssertEqual(machine.snapshot.sequenceID, 1)

        // Monotonic sequenceID guard rejects stale/future acks.
        XCTAssertFalse(machine.acknowledgeCommit(sequenceID: 0, now: 24.0))
        XCTAssertFalse(machine.acknowledgeCommit(sequenceID: 2, now: 24.0))
        XCTAssertTrue(machine.acknowledgeCommit(sequenceID: 1, now: 24.0))
        XCTAssertEqual(machine.snapshot.phase, .standby)
        XCTAssertEqual(machine.snapshot.finalText, "")
        XCTAssertEqual(machine.snapshot.sleepDeadlineAt, 24.0 + 900.0)

        // Duplicate ack is ignored.
        XCTAssertFalse(machine.acknowledgeCommit(sequenceID: 1, now: 25.0))
    }

    func testStateMachineGenerationGuardAfterUseRawAndCancel() {
        var machine = WarmSessionStateMachine()
        machine.armStandby(now: 0)
        machine.startRecording(now: 1)
        let gen = machine.snapshot.generation
        machine.finishRecording(now: 2)
        XCTAssertTrue(machine.receiveASRFinal(rawText: "raw transcript", shouldRefine: true, generation: gen, now: 3))
        XCTAssertEqual(machine.snapshot.phase, .refining)
        XCTAssertEqual(machine.snapshot.sequenceID, 0)

        // User taps Use Raw while refinement is still in flight.
        XCTAssertTrue(machine.useRaw(generation: gen, now: 4))
        XCTAssertEqual(machine.snapshot.phase, .readyToCommit)
        XCTAssertEqual(machine.snapshot.finalText, "raw transcript")
        XCTAssertEqual(machine.snapshot.sequenceID, 1)
        XCTAssertGreaterThan(machine.snapshot.generation, gen)

        // Late refinement callbacks from the superseded generation must be ignored!
        XCTAssertFalse(machine.receiveRefinementSuccess(finalText: "Stale polished", generation: gen, now: 5))
        XCTAssertFalse(machine.receiveRefinementFailure(errorCode: "timeout", errorMessage: "Late error", generation: gen, now: 5))
        XCTAssertEqual(machine.snapshot.phase, .readyToCommit)
        XCTAssertEqual(machine.snapshot.finalText, "raw transcript")
        XCTAssertEqual(machine.snapshot.sequenceID, 1)

        // Second cycle: cancel during refining also blocks stale callbacks.
        XCTAssertTrue(machine.acknowledgeCommit(sequenceID: 1, now: 6))
        XCTAssertTrue(machine.startRecording(now: 7))
        let cancelGen = machine.snapshot.generation
        XCTAssertTrue(machine.receiveASRFinal(rawText: "second draft", shouldRefine: true, generation: cancelGen, now: 8))
        XCTAssertTrue(machine.cancelRecording(generation: cancelGen, now: 9))
        XCTAssertEqual(machine.snapshot.phase, .standby)

        XCTAssertFalse(machine.receiveRefinementSuccess(finalText: "Should ignore", generation: cancelGen, now: 10))
        XCTAssertFalse(machine.receiveRefinementFailure(errorMessage: "Should ignore", generation: cancelGen, now: 10))
        XCTAssertEqual(machine.snapshot.phase, .standby)
        XCTAssertEqual(machine.snapshot.sequenceID, 1)
    }

    func testStateMachineRefinementFailurePreservesRawAndSupportsRetryOrUseRaw() {
        var machine = WarmSessionStateMachine()
        machine.armStandby(now: 0)
        machine.startRecording(now: 1)
        let initialGen = machine.snapshot.generation
        machine.receiveASRFinal(rawText: "translate this sentence", shouldRefine: true, generation: initialGen, now: 2)

        // Refinement fails -> enters .refinementFailed without silently committing rawText.
        XCTAssertTrue(
            machine.receiveRefinementFailure(
                errorCode: "http_502",
                errorMessage: "Upstream timeout",
                generation: initialGen,
                now: 5
            )
        )
        XCTAssertEqual(machine.snapshot.phase, .refinementFailed)
        XCTAssertEqual(machine.snapshot.rawText, "translate this sentence")
        XCTAssertEqual(machine.snapshot.finalText, "")
        XCTAssertEqual(machine.snapshot.sequenceID, 0)
        XCTAssertEqual(machine.snapshot.errorCode, "http_502")
        XCTAssertEqual(machine.snapshot.errorMessage, "Upstream timeout")

        // Branch 1: retry refinement succeeds on bumped generation.
        var retryBranch = machine
        XCTAssertTrue(retryBranch.retryRefinement(generation: initialGen, now: 6))
        let retryGen = retryBranch.snapshot.generation
        XCTAssertGreaterThan(retryGen, initialGen)
        XCTAssertEqual(retryBranch.snapshot.phase, .refining)
        XCTAssertEqual(retryBranch.snapshot.rawText, "translate this sentence")
        XCTAssertFalse(retryBranch.receiveRefinementSuccess(finalText: "Stale", generation: initialGen, now: 7))
        XCTAssertTrue(retryBranch.receiveRefinementSuccess(finalText: "Translated sentence.", generation: retryGen, now: 7))
        XCTAssertEqual(retryBranch.snapshot.phase, .readyToCommit)
        XCTAssertEqual(retryBranch.snapshot.finalText, "Translated sentence.")
        XCTAssertEqual(retryBranch.snapshot.sequenceID, 1)

        // Branch 2: user chooses Use Raw directly from .refinementFailed.
        var useRawBranch = machine
        XCTAssertTrue(useRawBranch.useRaw(generation: initialGen, now: 6))
        XCTAssertEqual(useRawBranch.snapshot.phase, .readyToCommit)
        XCTAssertEqual(useRawBranch.snapshot.finalText, "translate this sentence")
        XCTAssertEqual(useRawBranch.snapshot.sequenceID, 1)
    }

    func testStateMachineEmptyRefinementOutputEntersRefinementFailed() {
        var machine = WarmSessionStateMachine()
        machine.armStandby(now: 0)
        machine.startRecording(now: 1)
        let gen = machine.snapshot.generation
        machine.receiveASRFinal(rawText: "keep this raw", shouldRefine: true, generation: gen, now: 2)

        XCTAssertTrue(machine.receiveRefinementSuccess(finalText: "   \n ", generation: gen, now: 3))
        XCTAssertEqual(machine.snapshot.phase, .refinementFailed)
        XCTAssertEqual(machine.snapshot.rawText, "keep this raw")
        XCTAssertEqual(machine.snapshot.finalText, "")
        XCTAssertEqual(machine.snapshot.sequenceID, 0)
        XCTAssertEqual(machine.snapshot.errorCode, "empty_refinement")
    }

    func testStateMachineAutoSleepMatrixAndProfileUpdate() {
        var machine = WarmSessionStateMachine(idleTimeout: .fiveMinutes)
        machine.armStandby(now: 100, activeProfileID: "p1", provider: .openAICompatible)
        machine.selectProfile("p2", now: 110)
        XCTAssertEqual(machine.snapshot.activeProfileID, "p2")
        XCTAssertEqual(machine.snapshot.heartbeatAt, 110)

        machine.updateIdleTimeout(.thirtyMinutes, now: 120)
        XCTAssertEqual(machine.idleTimeout, .thirtyMinutes)
        XCTAssertEqual(machine.snapshot.sleepDeadlineAt, 120 + 1_800)
        XCTAssertFalse(machine.shouldAutoSleep(now: 1_919))
        XCTAssertTrue(machine.shouldAutoSleep(now: 1_920))

        // Active recording / finalizing / refining never auto-sleep.
        machine.startRecording(now: 200)
        let gen = machine.snapshot.generation
        XCTAssertFalse(machine.shouldAutoSleep(now: 100_000))
        machine.finishRecording(now: 201, generation: gen)
        XCTAssertFalse(machine.shouldAutoSleep(now: 100_000))
        machine.receiveASRFinal(rawText: "hello", shouldRefine: true, generation: gen, now: 202)
        XCTAssertFalse(machine.shouldAutoSleep(now: 100_000))

        // Settled refinementFailed respects finite sleep deadline (App Store 2.5.4).
        machine.receiveRefinementFailure(errorMessage: "err", generation: gen, now: 205)
        XCTAssertFalse(machine.shouldAutoSleep(now: 205 + 1_799))
        XCTAssertTrue(machine.shouldAutoSleep(now: 205 + 1_800))
    }

    func testStateMachineEmptyTranscriptFailAndDeactivate() {
        var machine = WarmSessionStateMachine()
        machine.armStandby(now: 0)
        machine.startRecording(now: 1)
        let gen1 = machine.snapshot.generation

        // Silence / empty transcript returns to standby with no sequence bump.
        XCTAssertTrue(machine.receiveASRFinal(rawText: "   \n ", shouldRefine: true, generation: gen1, now: 2))
        XCTAssertEqual(machine.snapshot.phase, .standby)
        XCTAssertEqual(machine.snapshot.sequenceID, 0)

        // Failure transitions cleanly and allows restarting.
        XCTAssertTrue(machine.startRecording(now: 3))
        let gen2 = machine.snapshot.generation
        XCTAssertTrue(machine.fail(errorCode: "asr_net", errorMessage: "Network offline", generation: gen2, now: 4))
        XCTAssertEqual(machine.snapshot.phase, .failed)
        XCTAssertEqual(machine.snapshot.errorMessage, "Network offline")

        // Deactivate clears active session and preserves monotonic counters.
        let preDeactivateGen = machine.snapshot.generation
        XCTAssertTrue(machine.deactivate(now: 10))
        XCTAssertEqual(machine.snapshot.phase, .inactive)
        XCTAssertGreaterThan(machine.snapshot.generation, preDeactivateGen)
        XCTAssertNil(machine.snapshot.sleepDeadlineAt)
        XCTAssertFalse(machine.deactivate(now: 11))
    }
}

// MARK: - Concurrency Test Helper

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.withLock { storage }
    }

    @discardableResult
    func increment() -> Int {
        lock.withLock {
            storage += 1
            return storage
        }
    }
}
