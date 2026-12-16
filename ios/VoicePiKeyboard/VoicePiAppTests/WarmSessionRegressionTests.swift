import Foundation
import os
import XCTest
@testable import VoicePiApp
import VoicePiCore

// MARK: - URLProtocol Stub for Deterministic Tail-PCM Upload Verification (Critical #2)

final class StubOpenAIASRURLProtocol: URLProtocol, @unchecked Sendable {
    private struct State: Sendable {
        var requestCount: Int = 0
        var lastBodyByteCount: Int = 0
        var responseText: String = "tail flushed ok"
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func reset(responseText: String = "tail flushed ok") {
        state.withLock {
            $0 = State(requestCount: 0, lastBodyByteCount: 0, responseText: responseText)
        }
    }

    static var requestCount: Int {
        state.withLock { $0.requestCount }
    }

    static var lastBodyByteCount: Int {
        state.withLock { $0.lastBodyByteCount }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bodyBytes = readBodyBytes(from: request)
        let replyText = Self.state.withLock { current -> String in
            current.requestCount += 1
            current.lastBodyByteCount = bodyBytes
            return current.responseText
        }

        let payload = Data("{\"text\":\"\(replyText)\"}".utf8)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://stub.voicepi.test/v1/audio/transcriptions")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func readBodyBytes(from request: URLRequest) -> Int {
        if let body = request.httpBody {
            return body.count
        }
        guard let stream = request.httpBodyStream else { return 0 }
        stream.open()
        defer { stream.close() }
        var total = 0
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            total += read
        }
        return total
    }
}

// MARK: - Wave 3 Critical & Important Regression Tests

@MainActor
final class WarmSessionRegressionTests: XCTestCase {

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
            startTime: TimeInterval = 1_700_010_000
        ) throws {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("voicepi-reg-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let suite = "com.voicepi.regtests.\(UUID().uuidString)"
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
            VoicePiIntentRuntime.shared.unregisterHandler()
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Critical #1: Live allowBluetoothHFP Reconfigure During Warm Standby

    func testLiveAllowBluetoothHFPToggleReconfiguresActiveWarmSession() async throws {
        var config = VoicePiSharedConfig()
        config.warmSession.allowBluetoothHFP = false
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, false)
        XCTAssertEqual(harness.audioController.snapshot.reconfigureCount, 0)

        // Toggle allowBluetoothHFP ON while warm session stays active -> triggers live reconfigure.
        config.warmSession.allowBluetoothHFP = true
        harness.sharedDefaults.sharedConfig = config
        harness.manager.syncSettings(config)

        XCTAssertEqual(harness.manager.snapshot.phase, .standby)
        XCTAssertTrue(harness.manager.isWarmActive)
        XCTAssertEqual(harness.audioController.snapshot.reconfigureCount, 1)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, true)

        // Syncing again with unchanged allowBluetoothHFP does not redundantly reconfigure.
        harness.manager.syncSettings(config)
        XCTAssertEqual(harness.audioController.snapshot.reconfigureCount, 1)

        // Toggle back OFF -> reconfigures back to A2DP-safe built-in mic.
        config.warmSession.allowBluetoothHFP = false
        harness.sharedDefaults.sharedConfig = config
        harness.manager.syncSettings(config)

        XCTAssertEqual(harness.audioController.snapshot.reconfigureCount, 2)
        XCTAssertEqual(harness.audioController.snapshot.lastAllowBluetoothHFP, false)
    }

    // MARK: - Critical #2: Synchronous Tail PCM Flush Before finishRealtimeSession()

    func testStopRecordingFlushesPendingTailPCMSynchronouslyBeforeFinishRealtimeSession() async throws {
        StubOpenAIASRURLProtocol.reset(responseText: "tail flushed ok")

        var config = VoicePiSharedConfig()
        config.asrConfig = ASRConfig(
            provider: .openAICompatible,
            baseURL: "https://stub.voicepi.test",
            apiKey: "", // Start with simulated path, then attach stub-session ASRStream
            model: "gpt-4o-mini-transcribe"
        )
        config.refinementConfig.enabled = false
        config.refinementConfig.apiKey = ""
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        let started = await harness.manager.startRecording(config: config)
        XCTAssertTrue(started)

        // Attach a stub-backed OpenAI ASRStream + bridge matching the live recording generation.
        let stubConfig = URLSessionConfiguration.ephemeral
        stubConfig.protocolClasses = [StubOpenAIASRURLProtocol.self]
        let stubSession = URLSession(configuration: stubConfig)

        var configuredASR = config.asrConfig
        configuredASR.apiKey = "sk-stub-tail-flush"
        let stream = ASRStream(config: configuredASR, session: stubSession)
        let generation = harness.manager.snapshot.generation
        let manager = harness.manager
        let bridge = ASRStreamBridge(
            generation: generation,
            onPartial: { text, gen in
                Task { @MainActor in manager.handleASRPartial(text, generation: gen) }
            },
            onFinal: { text, gen in
                Task { @MainActor in manager.handleASRFinal(text, generation: gen) }
            },
            onError: { code, message, gen in
                Task { @MainActor in manager.handleASRError(code: code, message: message, generation: gen) }
            }
        )
        stream.delegate = bridge
        harness.manager.activeASRStream = stream
        harness.manager.activeASRBridge = bridge
        stream.startRealtimeSession()

        // Stage ONLY a trailing <100ms Float32 PCM chunk (400 samples = 1,600 bytes) with zero prior chunks.
        let tailSamples = [Float](repeating: 0.25, count: 400)
        let tailPCM = tailSamples.withUnsafeBufferPointer { Data(buffer: $0) }
        harness.audioController.stagePendingTailPCM(tailPCM)

        // stopRecording() must synchronously flush tailPCM into ASRStream BEFORE calling finishRealtimeSession().
        harness.manager.stopRecording()

        for _ in 0..<50 where harness.manager.snapshot.phase != .readyToCommit {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(StubOpenAIASRURLProtocol.requestCount, 1, "Trailing tail PCM must reach OpenAI batch upload")
        XCTAssertGreaterThan(StubOpenAIASRURLProtocol.lastBodyByteCount, 100)
        XCTAssertEqual(harness.manager.snapshot.phase, .readyToCommit)
        XCTAssertEqual(harness.manager.snapshot.finalText, "tail flushed ok")
    }

    // MARK: - Critical #3: Cold-Restarted Manager Preserves Monotonic Counters & Fresh sessionInstanceID

    func testColdRestartedManagerPreservesMonotonicSequenceAndGenerationWithFreshInstanceID() async throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = ""
        config.refinementConfig.enabled = false
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config)
        defer { harness.cleanup() }

        let firstInstanceID = harness.manager.snapshot.sessionInstanceID
        XCTAssertNotEqual(firstInstanceID, VoicePiSessionSnapshot.legacySessionInstanceID)

        _ = await harness.manager.armWarmSession(config: config)
        _ = await harness.manager.startRecording(config: config)
        harness.manager.stopRecording()
        XCTAssertEqual(harness.manager.snapshot.phase, .readyToCommit)
        XCTAssertEqual(harness.manager.snapshot.sequenceID, 1)

        harness.manager.acknowledgeCommit(sequenceID: 1)
        let priorGeneration = harness.manager.snapshot.generation
        await harness.manager.endWarmSessionAndWait()
        let deactivatedGeneration = harness.manager.snapshot.generation
        XCTAssertGreaterThan(deactivatedGeneration, priorGeneration)

        // Simulate Host App cold restart against the SAME AppGroupIPCStore.
        let restartedAudio = SimulatedAudioCaptureController()
        let restartedManager = WarmAudioSessionManager(
            ipcStore: harness.ipcStore,
            darwinBridge: harness.darwinBridge,
            sharedDefaults: harness.sharedDefaults,
            historyStore: harness.historyStore,
            lexiconStore: harness.lexiconStore,
            audioController: restartedAudio,
            nowProvider: { harness.clock.now }
        )
        defer { restartedManager.endWarmSession() }

        XCTAssertEqual(restartedManager.snapshot.phase, .inactive)
        XCTAssertNotEqual(restartedManager.snapshot.sessionInstanceID, firstInstanceID)
        XCTAssertEqual(restartedManager.snapshot.sequenceID, 1)
        XCTAssertEqual(restartedManager.snapshot.generation, deactivatedGeneration)

        // Subsequent commit on restarted manager advances strictly past sequenceID 1.
        _ = await restartedManager.armWarmSession(config: config)
        _ = await restartedManager.startRecording(config: config)
        restartedManager.stopRecording()
        XCTAssertEqual(restartedManager.snapshot.phase, .readyToCommit)
        XCTAssertEqual(restartedManager.snapshot.sequenceID, 2)
        XCTAssertGreaterThan(restartedManager.snapshot.generation, deactivatedGeneration)
    }

    // MARK: - Critical #4: Stale Generation Guards Are Strictly Non-Destructive

    func testStaleGenerationCancelDoesNotDisruptLiveRecordingWhileNilGenerationCancels() async throws {
        var config = VoicePiSharedConfig()
        config.asrConfig.apiKey = ""
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config)
        defer { harness.cleanup() }

        _ = await harness.manager.armWarmSession(config: config)
        _ = await harness.manager.startRecording(config: config)

        let liveGeneration = harness.manager.snapshot.generation
        let staleGeneration = liveGeneration - 1

        // Attach a sentinel ASRStream so we can prove stale generation calls do NOT clear it.
        let sentinelStream = ASRStream(config: config.asrConfig)
        harness.manager.activeASRStream = sentinelStream
        XCTAssertTrue(harness.audioController.snapshot.isGateOpen)

        // Stale cancel & stale error MUST be completely non-destructive.
        harness.manager.cancelRecording(generation: staleGeneration)
        XCTAssertEqual(harness.manager.snapshot.phase, .recording)
        XCTAssertTrue(harness.audioController.snapshot.isGateOpen)
        XCTAssertTrue(harness.manager.activeASRStream === sentinelStream)

        harness.manager.handleASRError(
            code: "stale_error",
            message: "Should be ignored",
            generation: staleGeneration
        )
        XCTAssertEqual(harness.manager.snapshot.phase, .recording)
        XCTAssertNil(harness.manager.lastErrorMessage)
        XCTAssertTrue(harness.audioController.snapshot.isGateOpen)
        XCTAssertTrue(harness.manager.activeASRStream === sentinelStream)

        // Explicit user cancel with generation: nil cancels the current live recording cleanly.
        harness.manager.cancelRecording(generation: nil)
        XCTAssertEqual(harness.manager.snapshot.phase, .standby)
        XCTAssertFalse(harness.audioController.snapshot.isGateOpen)
        XCTAssertNil(harness.manager.activeASRStream)
    }

    // MARK: - Critical #5 & Important #9: IPC Queue Freshness & Queued Profile Switch on Stop

    func testIPCQueueIgnoresStaleCommandsOnColdStartAndAppliesQueuedProfileOnStop() async throws {
        let academicProfile = PromptProfile(
            id: "prof-academic",
            title: "学术润色",
            promptBody: "Keep math symbols accurate."
        )
        var config = VoicePiSharedConfig()
        config.createProfile(academicProfile)
        config.assignProfileToKeyboard(id: academicProfile.id, at: 1)
        config.asrConfig.apiKey = ""
        config.refinementConfig.enabled = false
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config, startTime: 1_700_020_000)
        defer { harness.cleanup() }

        // Enqueue a stale startRecording command (> 10s old) before cold-start observation begins.
        let staleCommand = VoicePiIPCCommand(
            action: .startRecording,
            profileID: academicProfile.id,
            createdAt: harness.clock.now - 15.0
        )
        try harness.ipcStore.enqueueCommand(staleCommand)

        harness.manager.startObservingCommands()
        XCTAssertEqual(harness.manager.snapshot.phase, .inactive, "Stale command (>10s) must never start recording on cold launch")
        XCTAssertNil(harness.ipcStore.readCommand(), "Stale command file must be drained and cleared")

        // Arm and start recording on default slot 0.
        _ = await harness.manager.armWarmSession(config: config)
        _ = await harness.manager.startRecording(config: config)
        XCTAssertEqual(harness.manager.snapshot.activeProfileID, PromptProfile.builtInDefault.id)

        // Enqueue rapid back-to-back selectProfile + stopRecording(profileID:) in the lock-free queue.
        let now = harness.clock.now
        try harness.ipcStore.enqueueCommand(
            VoicePiIPCCommand(
                action: .selectProfile,
                profileID: academicProfile.id,
                generation: harness.manager.snapshot.generation,
                createdAt: now
            )
        )
        try harness.ipcStore.enqueueCommand(
            VoicePiIPCCommand.stopRecording(
                profileID: academicProfile.id,
                generation: harness.manager.snapshot.generation,
                createdAt: now + 0.01
            )
        )

        harness.manager.consumePendingIPCCommand()

        XCTAssertEqual(harness.manager.snapshot.activeProfileID, academicProfile.id)
        XCTAssertEqual(harness.sharedDefaults.sharedConfig.activeProfile?.id, academicProfile.id)
        XCTAssertEqual(harness.manager.snapshot.phase, .readyToCommit)
        XCTAssertNil(harness.ipcStore.readCommand())
    }

    // MARK: - Critical #6 & Minor #21: endWarmSessionAndWait & ToggleWarmVoiceSessionIntent Error

    func testEndWarmSessionAndWaitAndToggleIntentThrowsWhenArmFails() async throws {
        var config = VoicePiSharedConfig()
        config.warmSession.showLiveActivity = false

        let harness = try Harness(initialConfig: config)
        defer { harness.cleanup() }

        let armed = await harness.manager.armWarmSession(config: config)
        XCTAssertTrue(armed)
        XCTAssertTrue(harness.audioController.snapshot.isWarmActive)

        await harness.manager.endWarmSessionAndWait()

        XCTAssertEqual(harness.manager.snapshot.phase, .inactive)
        XCTAssertFalse(harness.manager.isWarmActive)
        XCTAssertFalse(harness.audioController.snapshot.isWarmActive)
        XCTAssertEqual(harness.audioController.snapshot.deactivateCount, 1)
        XCTAssertEqual(harness.ipcStore.readSession()?.phase, .inactive)

        // ToggleWarmVoiceSessionIntent(value: true) must throw VoicePiIntentError.unableToArmWarmSession when arming fails.
        VoicePiIntentRuntime.shared.register { action in
            switch action {
            case .toggleWarmSession(let isOn):
                return !isOn // Simulate arm failure (e.g. mic permission denied in background)
            case .stopRecording, .endWarmSession:
                return true
            }
        }
        defer { VoicePiIntentRuntime.shared.unregisterHandler() }

        let turnOnIntent = ToggleWarmVoiceSessionIntent(value: true)
        do {
            _ = try await turnOnIntent.perform()
            XCTFail("Expected ToggleWarmVoiceSessionIntent(value: true) to throw when runtime returns false")
        } catch let intentError as VoicePiIntentError {
            XCTAssertEqual(intentError, .unableToArmWarmSession)
        } catch {
            XCTFail("Unexpected error type thrown: \(error)")
        }

        // Turning OFF completes cleanly without throwing.
        let turnOffIntent = ToggleWarmVoiceSessionIntent(value: false)
        _ = try await turnOffIntent.perform()
    }
}
