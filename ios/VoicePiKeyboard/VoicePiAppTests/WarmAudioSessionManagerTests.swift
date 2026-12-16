import Foundation
import os
import XCTest
@testable import VoicePiApp
import VoicePiCore

// MARK: - Deterministic Test Doubles

final class MockDarwinNotificationBridge: DarwinNotificationBridging, Sendable {
    private struct State: Sendable {
        var postedNames: [String] = []
        var handlers: [UUID: (name: String, callback: @Sendable () -> Void)] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var postedNames: [String] {
        state.withLock { $0.postedNames }
    }

    func post(_ name: String) {
        let callbacks: [@Sendable () -> Void] = state.withLock { current in
            current.postedNames.append(name)
            return current.handlers.values
                .filter { $0.name == name }
                .map(\.callback)
        }
        for callback in callbacks {
            callback()
        }
    }

    func observe(_ name: String, handler: @escaping @Sendable () -> Void) -> DarwinNotificationToken {
        let id = UUID()
        state.withLock { current in
            current.handlers[id] = (name: name, callback: handler)
        }
        return DarwinNotificationToken(name: name) { [weak self] in
            self?.state.withLock { current in
                _ = current.handlers.removeValue(forKey: id)
            }
        }
    }
}

final class MutableTestClock: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<TimeInterval>(initialState: 1_700_000_000)

    init(start: TimeInterval = 1_700_000_000) {
        lock.withLock { $0 = start }
    }

    var now: TimeInterval {
        lock.withLock { $0 }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { $0 += seconds }
    }
}

// MARK: - WarmAudioSessionManager Unit Tests

@MainActor
final class WarmAudioSessionManagerTests: XCTestCase {

    @MainActor
    private struct Harness {
        let tempRoot: URL
        let suiteName: String
        let clock: MutableTestClock
        let ipcStore: AppGroupIPCStore
        let darwinBridge: MockDarwinNotificationBridge
        let sharedDefaults: SharedProfileDefaults
        let historyStore: HistoryStore
        let lexiconStore: SharedLexiconStore
        let audioController: SimulatedAudioCaptureController
        let manager: WarmAudioSessionManager

        init(
            initialConfig: VoicePiSharedConfig = VoicePiSharedConfig(),
            startTime: TimeInterval = 1_700_000_000
        ) throws {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("voicepi-warm-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let suite = "com.voicepi.tests.\(UUID().uuidString)"
            let defaults = SharedProfileDefaults(suiteName: suite)
            defaults.sharedConfig = initialConfig

            let ipcDir = root.appendingPathComponent("IPC", isDirectory: true)
            let historyDir = root.appendingPathComponent("History", isDirectory: true)
            let lexiconDir = root.appendingPathComponent("Lexicon", isDirectory: true)
            try FileManager.default.createDirectory(at: ipcDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: lexiconDir, withIntermediateDirectories: true)

            let clock = MutableTestClock(start: startTime)
            let ipcStore = AppGroupIPCStore(directoryURL: ipcDir)
            let darwinBridge = MockDarwinNotificationBridge()
            let historyStore = HistoryStore(historyDirectoryURL: historyDir)
            let lexiconStore = SharedLexiconStore(directoryURL: lexiconDir)
            let audioController = SimulatedAudioCaptureController()

            let manager = WarmAudioSessionManager(
                ipcStore: ipcStore,
                darwinBridge: darwinBridge,
                sharedDefaults: defaults,
                historyStore: historyStore,
                lexiconStore: lexiconStore,
                audioController: audioController,
                nowProvider: { clock.now }
            )

            self.tempRoot = root
            self.suiteName = suite
            self.clock = clock
            self.ipcStore = ipcStore
            self.darwinBridge = darwinBridge
            self.sharedDefaults = defaults
            self.historyStore = historyStore
            self.lexiconStore = lexiconStore
            self.audioController = audioController
            self.manager = manager
        }

        func cleanup() {
            manager.endWarmSession()
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Arm Warm Session, Bounded Deadlines & Live Heartbeat

    func testArmWarmSessionBoundedTimeoutsAndHeartbeatWatchdog() async throws {
        for timeout in WarmSessionIdleTimeout.allCases {
            var config = VoicePiSharedConfig()
            config.warmSession = WarmSessionSettings(
                idleTimeout: timeout,
                allowBluetoothHFP: false,
                showLiveActivity: false
            )

            let harness = try Harness(initialConfig: config, startTime: 1_700_000_000)
            defer { harness.cleanup() }

            let armed = await harness.manager.armWarmSession(config: config)
            XCTAssertTrue(armed)
            XCTAssertEqual(harness.manager.snapshot.phase, .standby)
            XCTAssertTrue(harness.manager.isWarmActive)
            XCTAssertTrue(harness.manager.usingSimulatedAudio)
            XCTAssertEqual(harness.manager.snapshot.heartbeatAt, 1_700_000_000)
            XCTAssertEqual(
                harness.manager.snapshot.sleepDeadlineAt,
                1_700_000_000 + timeout.seconds,
                "Expected bounded \(timeout.displayTitle) sleep deadline"
            )
            XCTAssertEqual(harness.manager.remainingSleepSeconds, Int(timeout.seconds))

            // Persisted IPC snapshot must reflect live heartbeat immediately.
            let persisted = try XCTUnwrap(harness.ipcStore.readSession())
            XCTAssertEqual(persisted.phase, .standby)
            XCTAssertTrue(persisted.isWarmAlive(now: harness.clock.now))

            // Advancing past heartbeat interval refreshes heartbeatAt without extending sleepDeadlineAt.
            harness.clock.advance(by: 2.5)
            harness.manager.performHeartbeatTick()
            let refreshed = try XCTUnwrap(harness.ipcStore.readSession())
            XCTAssertEqual(refreshed.heartbeatAt, 1_700_000_002.5)
            XCTAssertEqual(refreshed.sleepDeadlineAt, 1_700_000_000 + timeout.seconds)
            XCTAssertTrue(refreshed.isWarmAlive(now: harness.clock.now))

            // Advancing to the finite deadline triggers auto-sleep teardown (App Store 2.5.4).
            harness.clock.advance(by: timeout.seconds)
            harness.manager.performHeartbeatTick()
            XCTAssertEqual(harness.manager.snapshot.phase, .inactive)
            XCTAssertFalse(harness.manager.isWarmActive)
            XCTAssertFalse(harness.audioController.snapshot.isWarmActive)
            XCTAssertEqual(harness.ipcStore.readSession()?.phase, .inactive)
        }
    }

    // MARK: - 2. Recording -> Stop -> ASR Final (Refinement Disabled Bypass)

    func testRecordingToStopBypassesRefinementWhenDisabledAndRecordsCommit() async throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = "" // Use simulated audio path with zero network I/O
        config.refinementConfig.enabled = false
        config.refinementConfig.apiKey = ""
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_001_000)
        defer { harness.cleanup() }

        var commitCallbackCount = 0
        harness.manager.onCommitRecorded = {
            commitCallbackCount += 1
        }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)

        let started = await harness.manager.startRecording(config: config)
        XCTAssertTrue(started)
        XCTAssertEqual(harness.manager.snapshot.phase, .recording)
        XCTAssertTrue(harness.audioController.snapshot.isGateOpen)

        harness.clock.advance(by: 1.5)
        harness.manager.stopRecording()

        XCTAssertFalse(harness.audioController.snapshot.isGateOpen)
        XCTAssertEqual(harness.manager.snapshot.phase, .readyToCommit)
        XCTAssertFalse(harness.manager.snapshot.rawText.isEmpty)
        XCTAssertEqual(harness.manager.snapshot.finalText, harness.manager.snapshot.rawText)
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 1)
        XCTAssertEqual(commitCallbackCount, 1)

        // Commit side effects: HistoryStore + UsageStats updated.
        let history = try harness.historyStore.loadHistory()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.text, harness.manager.snapshot.finalText)
        XCTAssertEqual(harness.sharedDefaults.sharedConfig.usageStats.commitCount, 1)

        // Acknowledging commit returns cleanly to standby and resets idle timer.
        harness.manager.acknowledgeCommit(sequenceID: 1)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)
        XCTAssertNotNil(harness.manager.snapshot.sleepDeadlineAt)
    }

    // MARK: - 3. Refinement Failure Pauses Without Auto-Commit -> Use Raw Recovers Cleanly

    func testRefinementFailurePreservesRawTextWithoutAutoCommitAndUseRawCommitsCleanly() async throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = ""
        config.refinementConfig = RefinementConfig(
            provider: "openai",
            baseURL: "http://127.0.0.1:1",
            apiKey: "sk-test-refinement-key",
            model: "gpt-4o-mini",
            enabled: true
        )
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_002_000)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        let started = await harness.manager.startRecording(config: config)
        XCTAssertTrue(started)

        let recordingGeneration = harness.manager.snapshot.generation
        let spokenRawText = "实验结论显示步长 η 收敛很快"

        // Deliver ASR final directly -> enters .refining with rawText preserved and empty finalText.
        harness.manager.handleASRFinal(spokenRawText, generation: recordingGeneration)
        XCTAssertEqual(harness.manager.snapshot.phase, .refining)
        XCTAssertEqual(harness.manager.snapshot.rawText, spokenRawText)
        XCTAssertEqual(harness.manager.snapshot.finalText, "")
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 0)

        // Simulate refinement failure -> MUST pause in .refinementFailed and NEVER auto-commit rawText.
        let refiningGeneration = harness.manager.snapshot.generation
        harness.manager.handleRefinementFailure(
            code: "timeout",
            message: "Refinement service timed out",
            generation: refiningGeneration
        )
        XCTAssertEqual(harness.manager.snapshot.phase, .refinementFailed)
        XCTAssertEqual(harness.manager.snapshot.rawText, spokenRawText)
        XCTAssertEqual(harness.manager.snapshot.finalText, "", "Refinement failure must never auto-commit rawText")
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 0)
        XCTAssertEqual(harness.manager.snapshot.errorMessage, "Refinement service timed out")
        XCTAssertEqual(try harness.historyStore.loadHistory().entries.count, 0)

        // User taps Use Raw -> commits rawText cleanly and bumps generation.
        harness.manager.useRaw(generation: refiningGeneration)
        XCTAssertEqual(harness.manager.snapshot.phase, .readyToCommit)
        XCTAssertEqual(harness.manager.snapshot.finalText, spokenRawText)
        XCTAssertEqual(harness.manager.snapshot.rawText, spokenRawText)
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 1)
        XCTAssertGreaterThan(harness.manager.snapshot.generation, refiningGeneration)
        XCTAssertEqual(try harness.historyStore.loadHistory().entries.first?.text, spokenRawText)

        // A late refinement success callback with the stale generation MUST be ignored.
        harness.manager.handleRefinementSuccess("STALE OVERWRITE", generation: refiningGeneration)
        XCTAssertEqual(harness.manager.snapshot.finalText, spokenRawText)
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 1)
    }

    // MARK: - 4. AirPods A2DP Protection (allowBluetoothHFP Default False & Toggle Forwarding)

    func testAllowBluetoothHFPDefaultsToFalseAndForwardsToggleToCaptureController() async throws {
        let defaultConfig = VoicePiSharedConfig()
        XCTAssertFalse(
            defaultConfig.warmSession.allowBluetoothHFP,
            "allowBluetoothHFP must default to false to protect AirPods A2DP stereo"
        )

        var config = defaultConfig
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_003_000)
        defer { harness.cleanup() }

        let armedDefault = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armedDefault)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, false)

        // Opt-in to Bluetooth HFP and re-arm -> must forward true to capture controller.
        config.warmSession.allowBluetoothHFP = true
        harness.sharedDefaults.sharedConfig = config
        let armedHFP = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armedHFP)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, true)
    }

    // MARK: - 5. Audio Interruption Handling & Conditional Resume

    func testAudioInterruptionCancelsActiveCaptureAndResumesOnlyOnShouldResume() async throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = ""
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_004_000)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        let started = await harness.manager.startRecording(config: config)
        XCTAssertTrue(started)

        // (a) Non-empty partial transcript before an incoming phone call interrupts audio.
        let gen = harness.manager.snapshot.generation
        harness.manager.handleASRPartial("正在口述的重要内容", generation: gen)
        XCTAssertEqual(harness.manager.snapshot.partialText, "正在口述的重要内容")

        // Interruption begins: closes capture gate cleanly and enters .failed while preserving partial text.
        harness.manager.handleAudioSessionEvent(.interruptionBegan)
        XCTAssertFalse(harness.audioController.snapshot.isGateOpen)
        XCTAssertEqual(harness.manager.snapshot.phase, .failed)
        XCTAssertEqual(harness.manager.snapshot.errorCode, "audio_interrupted")
        XCTAssertEqual(harness.manager.snapshot.partialText, "正在口述的重要内容")
        XCTAssertTrue(harness.manager.isWarmActive)

        // Interruption ends WITH shouldResume = true -> re-arms engine non-destructively (resumeCount +1,
        // deactivateCount == 0) AND keeps unacknowledged preserved partialText recoverable in .failed!
        harness.clock.advance(by: 5)
        harness.manager.handleAudioSessionEvent(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.audioController.snapshot.resumeCount, 1)
        XCTAssertEqual(harness.audioController.snapshot.deactivateCount, 0)
        XCTAssertTrue(harness.audioController.snapshot.isWarmActive)
        XCTAssertFalse(harness.audioController.snapshot.isGateOpen)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, false)
        XCTAssertEqual(harness.manager.snapshot.phase, .failed)
        XCTAssertEqual(harness.manager.snapshot.partialText, "正在口述的重要内容")

        // (b) Empty-partial interruption resumes directly to .standby (resumeCount +1, deactivateCount still 0).
        harness.manager.cancelRecording(generation: nil)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)

        let startedEmpty = await harness.manager.startRecording(config: config)
        XCTAssertTrue(startedEmpty)
        harness.manager.handleAudioSessionEvent(.interruptionBegan)
        XCTAssertEqual(harness.manager.snapshot.phase, .failed)
        XCTAssertEqual(harness.manager.snapshot.partialText, "")

        harness.clock.advance(by: 3)
        harness.manager.handleAudioSessionEvent(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.audioController.snapshot.resumeCount, 2)
        XCTAssertEqual(harness.audioController.snapshot.deactivateCount, 0)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)
        XCTAssertTrue(harness.audioController.snapshot.isWarmActive)

        // (c) Interruption ending WITH shouldResume = false -> tears down cleanly to .inactive.
        harness.manager.handleAudioSessionEvent(.interruptionBegan)
        harness.manager.handleAudioSessionEvent(.interruptionEnded(shouldResume: false))
        XCTAssertEqual(harness.manager.snapshot.phase, .inactive)
        XCTAssertFalse(harness.manager.isWarmActive)
        XCTAssertFalse(harness.audioController.snapshot.isWarmActive)
        XCTAssertEqual(harness.audioController.snapshot.deactivateCount, 1)
    }

    // MARK: - 6. Clean Teardown on End Warm Session

    func testEndWarmSessionTearsDownCleanlyToInactive() async throws {
        var config = VoicePiSharedConfig()
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_005_000)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)

        harness.manager.endWarmSession()

        XCTAssertEqual(harness.manager.snapshot.phase, .inactive)
        XCTAssertFalse(harness.manager.isWarmActive)
        XCTAssertFalse(harness.manager.isRecording)
        XCTAssertNil(harness.manager.remainingSleepSeconds)
        XCTAssertFalse(harness.manager.usingSimulatedAudio)
        XCTAssertFalse(harness.audioController.snapshot.isWarmActive)
        XCTAssertGreaterThanOrEqual(harness.audioController.snapshot.deactivateCount, 1)
        XCTAssertEqual(harness.ipcStore.readSession()?.phase, .inactive)
        XCTAssertTrue(harness.darwinBridge.postedNames.contains(VoicePiDarwinNotificationName.stateChanged))
    }
}
