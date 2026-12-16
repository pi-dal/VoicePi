import AVFAudio
import Foundation
import Observation
import OSLog
import VoicePiCore

/// Host App coordinator managing the background warm `AVAudioSession` + `AVAudioEngine`,
/// lock-free Darwin/App Group IPC command queue, streaming ASR + optional LLM refinement,
/// serialized Live Activity sync, and commit side effects (history, usage stats, `SharedLexiconStore`).
@MainActor
@Observable
public final class WarmAudioSessionManager {
    public static let heartbeatIntervalSeconds: TimeInterval = 2.0
    public static let streamingPublishIntervalSeconds: TimeInterval = 1.0 / 12.0 // ~12 Hz
    private static let maxTrackedCommandIDs = 64

    static let logger = Logger(subsystem: "com.pidal.voicepi", category: "WarmSession")

    // MARK: Observable State

    public internal(set) var snapshot: VoicePiSessionSnapshot = .inactive
    public internal(set) var lastFirstPartialMs: Int?
    public internal(set) var lastErrorMessage: String?
    public internal(set) var remainingSleepSeconds: Int?
    public internal(set) var usingSimulatedAudio: Bool = false

    public var isWarmActive: Bool { snapshot.phase.isWarmActive }
    public var isRecording: Bool { snapshot.phase == .recording }

    /// Formatted countdown string (`MM:SS`) for the Session Hub hero card.
    public var formattedSleepCountdown: String? {
        guard let seconds = remainingSleepSeconds, seconds > 0 else { return nil }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: Callbacks to AppState

    public var onCommitRecorded: (@MainActor () -> Void)?
    public var onConfigProfileChanged: (@MainActor (String?) -> Void)?

    // MARK: Owned Infrastructure

    var stateMachine: WarmSessionStateMachine
    let ipcStore: AppGroupIPCStore
    let darwinBridge: any DarwinNotificationBridging
    let sharedDefaults: SharedProfileDefaults
    let commitRecorder: WarmSessionCommitRecorder
    let liveActivityCoordinator: LiveActivityCoordinator
    let audioController: any WarmAudioCaptureControlling
    let nowProvider: @Sendable () -> TimeInterval

    let cancellationBag = SessionCancellationBag()
    let activeASRStreamBox = ActiveASRStreamBox()
    var activeASRBridge: ASRStreamBridge?
    var activeRefinementStream: RefinementStream?
    var activeRefinementBridge: RefinementStreamBridge?

    var handledCommandOrder: [UUID] = []
    var handledCommandSet: Set<UUID> = []
    var lastStreamingPublishAt: TimeInterval = 0
    var lastHeartbeatWriteAt: TimeInterval = 0
    var recordingStartedAt: TimeInterval?
    var lastRecordedSequenceID: UInt64 = 0
    var lastConfiguredAllowBluetoothHFP: Bool?

    var activeASRStream: ASRStream? {
        get { activeASRStreamBox.stream }
        set { activeASRStreamBox.stream = newValue }
    }

    public init(
        ipcStore: AppGroupIPCStore = AppGroupIPCStore(),
        darwinBridge: any DarwinNotificationBridging = DarwinNotificationBridge.shared,
        sharedDefaults: SharedProfileDefaults = SharedProfileDefaults(),
        historyStore: HistoryStore? = try? HistoryStore(),
        lexiconStore: SharedLexiconStore = SharedLexiconStore(),
        liveActivityCoordinator: LiveActivityCoordinator = LiveActivityCoordinator(),
        audioController: any WarmAudioCaptureControlling = LiveAudioEngineCaptureController(),
        nowProvider: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.ipcStore = ipcStore
        self.darwinBridge = darwinBridge
        self.sharedDefaults = sharedDefaults
        self.commitRecorder = WarmSessionCommitRecorder(
            sharedDefaults: sharedDefaults,
            historyStore: historyStore,
            lexiconStore: lexiconStore,
            darwinBridge: darwinBridge
        )
        self.liveActivityCoordinator = liveActivityCoordinator
        self.audioController = audioController
        self.nowProvider = nowProvider

        let initialConfig = sharedDefaults.sharedConfig
        let persistedSnapshot = ipcStore.readSession()
        self.stateMachine = WarmSessionStateMachine(
            restoringFrom: persistedSnapshot,
            sessionInstanceID: UUID(),
            idleTimeout: initialConfig.warmSession.idleTimeout
        )
        self.lastRecordedSequenceID = self.stateMachine.snapshot.sequenceID
        self.snapshot = self.stateMachine.snapshot
    }

    // MARK: - Command Queue Observation & Dispatch

    public func startObservingCommands() {
        guard !cancellationBag.hasCommandToken else { return }
        let token = darwinBridge.observe(VoicePiDarwinNotificationName.command) { [weak self] in
            Task { @MainActor [weak self] in
                self?.consumePendingIPCCommand()
            }
        }
        cancellationBag.setCommandToken(token)
        consumePendingIPCCommand()
    }

    /// Drains all pending commands in chronological order from the lock-free IPC queue,
    /// discarding stale commands older than `AppGroupIPCStore.defaultCommandMaxAge` (10s).
    public func consumePendingIPCCommand() {
        let commands = ipcStore.drainPendingCommands(
            maxAge: AppGroupIPCStore.defaultCommandMaxAge,
            now: nowProvider()
        )
        guard !commands.isEmpty else { return }

        for command in commands {
            guard !handledCommandSet.contains(command.id) else { continue }
            recordHandledCommandID(command.id)
            handleCommand(command)
        }
    }

    public func handleCommand(_ command: VoicePiIPCCommand) {
        let config = sharedDefaults.sharedConfig
        switch command.action {
        case .startRecording:
            Task { await startRecording(profileID: command.profileID, config: config) }
        case .stopRecording:
            if let profileID = command.profileID {
                selectProfile(id: profileID)
            }
            stopRecording()
        case .cancelRecording:
            cancelRecording(generation: command.generation)
        case .useRaw:
            useRaw(generation: command.generation)
        case .retryRefinement:
            retryRefinement(generation: command.generation, config: config)
        case .selectProfile:
            selectProfile(id: command.profileID)
        case .endWarmSession:
            Task { await endWarmSessionAndWait() }
        case .ackCommit:
            if let sequenceID = command.sequenceID {
                acknowledgeCommit(sequenceID: sequenceID)
            }
        }
    }

    // MARK: - Warm Session Lifecycle

    @discardableResult
    public func armWarmSession(config overrideConfig: VoicePiSharedConfig? = nil) async -> Bool {
        let config = overrideConfig ?? sharedDefaults.sharedConfig
        lastErrorMessage = nil

        guard await ensureMicrophonePermission() else {
            lastErrorMessage = "需要麦克风权限才能开启后台语音保活，请在系统设置中授权。"
            return false
        }

        do {
            try audioController.startWarmStandby(
                allowBluetoothHFP: config.warmSession.allowBluetoothHFP,
                callbacks: makeAudioCallbacks()
            )
            usingSimulatedAudio = audioController.isSimulated
            lastConfiguredAllowBluetoothHFP = config.warmSession.allowBluetoothHFP
        } catch {
            Self.logger.error("Failed to arm warm audio session: \(error.localizedDescription, privacy: .public)")
            lastErrorMessage = error.localizedDescription
            return false
        }

        let now = nowProvider()
        stateMachine.armStandby(
            now: now,
            idleTimeout: config.warmSession.idleTimeout,
            activeProfileID: config.activeProfile?.id,
            provider: config.asrConfig.provider
        )
        lastHeartbeatWriteAt = now
        startHeartbeatLoop()
        await publishSnapshotAndWaitForLiveActivity(config: config, postNotification: true)
        return true
    }

    @discardableResult
    public func toggleWarmSession(isOn: Bool, config overrideConfig: VoicePiSharedConfig? = nil) async -> Bool {
        if isOn {
            if isWarmActive {
                syncSettings(overrideConfig ?? sharedDefaults.sharedConfig)
                return true
            }
            return await armWarmSession(config: overrideConfig)
        } else {
            await endWarmSessionAndWait()
            return true
        }
    }

    public func syncSettings(_ config: VoicePiSharedConfig) {
        let now = nowProvider()
        stateMachine.updateIdleTimeout(config.warmSession.idleTimeout, now: now)

        if isWarmActive {
            let desiredHFP = config.warmSession.allowBluetoothHFP
            if lastConfiguredAllowBluetoothHFP != desiredHFP {
                lastConfiguredAllowBluetoothHFP = desiredHFP
                do {
                    try audioController.reconfigureSession(allowBluetoothHFP: desiredHFP)
                } catch {
                    Self.logger.error("Failed to reconfigure AVAudioSession for allowBluetoothHFP=\(desiredHFP): \(error.localizedDescription, privacy: .public)")
                }
            }
            publishSnapshot(config: config, postNotification: true)
        } else {
            liveActivityCoordinator.sync(
                snapshot: stateMachine.snapshot,
                activeProfileTitle: activeProfileTitle(in: config),
                showLiveActivity: config.warmSession.showLiveActivity,
                now: now
            )
        }
    }

    // MARK: - Recording & Session Actions

    @discardableResult
    public func startRecording(
        profileID: String? = nil,
        config overrideConfig: VoicePiSharedConfig? = nil
    ) async -> Bool {
        let config = overrideConfig ?? sharedDefaults.sharedConfig
        lastErrorMessage = nil

        if !isWarmActive {
            guard await armWarmSession(config: config) else { return false }
        }

        let resolvedProfileID = profileID ?? stateMachine.snapshot.activeProfileID ?? config.activeProfile?.id
        let now = nowProvider()
        guard stateMachine.startRecording(
            now: now,
            activeProfileID: resolvedProfileID,
            provider: config.asrConfig.provider
        ) else {
            return false
        }

        recordingStartedAt = now
        cancelActiveStreams()
        let generation = stateMachine.snapshot.generation

        guard launchASRStreamIfConfigured(config: config, generation: generation) else {
            return false
        }

        audioController.setRecordingGate(open: true)
        publishSnapshot(config: config, postNotification: true)
        return true
    }

    public func stopRecording() {
        let config = sharedDefaults.sharedConfig
        let generation = stateMachine.snapshot.generation
        guard stateMachine.finishRecording(now: nowProvider(), generation: generation) else { return }

        // Synchronously flushes trailing <100ms PCM chunk via ActiveASRStreamBox BEFORE finishRealtimeSession().
        audioController.setRecordingGate(open: false)
        publishSnapshot(config: config, postNotification: true)

        if let stream = activeASRStream {
            stream.finishRealtimeSession()
        } else if usingSimulatedAudio {
            handleASRFinal("语音会话测试成功，参数 α = 0.05 已就绪。", generation: generation)
        } else {
            handleASRFinal("", generation: generation)
        }
    }

    /// Cancels the active utterance/result. Guards on `stateMachine.cancelRecording` FIRST
    /// so stale-generation commands never tear down a newer live generation's mic gate or streams.
    public func cancelRecording(generation: UInt64? = nil) {
        let config = sharedDefaults.sharedConfig
        guard stateMachine.cancelRecording(generation: generation, now: nowProvider()) else {
            return
        }

        audioController.setRecordingGate(open: false)
        cancelActiveStreams()
        recordingStartedAt = nil
        publishSnapshot(config: config, postNotification: true)
    }

    /// Commits preserved raw text immediately. Guards on `stateMachine.useRaw` FIRST
    /// so stale-generation commands never cancel a newer live refinement stream.
    public func useRaw(generation: UInt64? = nil) {
        let config = sharedDefaults.sharedConfig
        guard stateMachine.useRaw(generation: generation, now: nowProvider()) else {
            return
        }

        activeRefinementStream?.cancel()
        activeRefinementStream = nil
        activeRefinementBridge = nil
        recordCommitSideEffectsIfNeeded()
        publishSnapshot(config: config, postNotification: true)
    }

    public func retryRefinement(
        generation: UInt64? = nil,
        config overrideConfig: VoicePiSharedConfig? = nil
    ) {
        let config = overrideConfig ?? sharedDefaults.sharedConfig
        guard stateMachine.retryRefinement(generation: generation, now: nowProvider()) else { return }
        publishSnapshot(config: config, postNotification: true)
        runRefinement(rawText: stateMachine.snapshot.rawText, generation: stateMachine.snapshot.generation, config: config)
    }

    public func selectProfile(id: String?) {
        var config = sharedDefaults.sharedConfig
        if let id, let slotIndex = config.keyboardActiveProfileIDs.firstIndex(of: id) {
            config.markKeyboardActiveIndex(slotIndex)
            sharedDefaults.sharedConfig = config
            darwinBridge.post(VoicePiDarwinNotificationName.configChanged)
            onConfigProfileChanged?(id)
        }

        stateMachine.selectProfile(id, now: nowProvider())
        publishSnapshot(config: config, postNotification: true)
    }

    public func acknowledgeCommit(sequenceID: UInt64) {
        let config = sharedDefaults.sharedConfig
        if stateMachine.acknowledgeCommit(sequenceID: sequenceID, now: nowProvider()) {
            publishSnapshot(config: config, postNotification: true)
        }
    }

    public func consumeReadyCommitForInAppTest() -> (finalText: String, rawText: String, sequenceID: UInt64)? {
        let current = stateMachine.snapshot
        guard current.phase == .readyToCommit, !current.finalText.isEmpty else { return nil }
        let result = (current.finalText, current.rawText, current.sequenceID)
        acknowledgeCommit(sequenceID: current.sequenceID)
        return result
    }

    /// Ends the warm session asynchronously, awaiting Live Activity dismissal BEFORE
    /// deactivating `AVAudioSession` so iOS cannot suspend the app with a zombie Dynamic Island.
    public func endWarmSessionAndWait() async {
        transitionToInactiveBeforeTeardown()
        await liveActivityCoordinator.endImmediatelyAndWait()
        audioController.deactivate()
    }

    /// Synchronous warm session teardown for non-async lifecycle/test cleanup.
    public func endWarmSession() {
        transitionToInactiveBeforeTeardown()
        liveActivityCoordinator.endImmediately()
        audioController.deactivate()
    }

    private func transitionToInactiveBeforeTeardown() {
        cancellationBag.setHeartbeatTask(nil)
        cancelActiveStreams()
        recordingStartedAt = nil
        remainingSleepSeconds = nil
        usingSimulatedAudio = false
        lastConfiguredAllowBluetoothHFP = nil

        let didDeactivate = stateMachine.deactivate(now: nowProvider())
        snapshot = stateMachine.snapshot

        if didDeactivate || ipcStore.readSession()?.phase != .inactive {
            try? ipcStore.writeSession(stateMachine.snapshot)
            darwinBridge.post(VoicePiDarwinNotificationName.stateChanged)
        }
    }

    // MARK: - Heartbeat & Auto-Sleep Watchdog

    private func startHeartbeatLoop() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                await self.performAsyncHeartbeatTick()
            }
        }
        cancellationBag.setHeartbeatTask(task)
    }

    private func performAsyncHeartbeatTick() async {
        guard stateMachine.snapshot.phase != .inactive else {
            remainingSleepSeconds = nil
            return
        }
        let now = nowProvider()
        if stateMachine.shouldAutoSleep(now: now) {
            Self.logger.notice("Warm session reached finite idle timeout; ending Live Activity then releasing audio session.")
            await endWarmSessionAndWait()
            return
        }
        advanceHeartbeatTick(now: now)
    }

    /// Synchronous 1-second watchdog tick exposed for deterministic unit tests.
    public func performHeartbeatTick() {
        guard stateMachine.snapshot.phase != .inactive else {
            remainingSleepSeconds = nil
            return
        }
        let now = nowProvider()
        if stateMachine.shouldAutoSleep(now: now) {
            Self.logger.notice("Warm session reached finite idle timeout; releasing audio session.")
            endWarmSession()
            return
        }
        advanceHeartbeatTick(now: now)
    }

    private func advanceHeartbeatTick(now: TimeInterval) {
        updateRemainingSleepCountdown(now: now)
        if stateMachine.snapshot.phase == .recording, let startedAt = recordingStartedAt {
            stateMachine.updateStreaming(elapsedSeconds: max(0, now - startedAt), now: now)
            snapshot = stateMachine.snapshot
        }

        if now - lastHeartbeatWriteAt >= Self.heartbeatIntervalSeconds {
            lastHeartbeatWriteAt = now
            stateMachine.heartbeat(now: now)
            snapshot = stateMachine.snapshot
            try? ipcStore.writeSession(stateMachine.snapshot)
        }
    }

    // MARK: - Snapshot Publishing

    func publishStreamingThrottled(now: TimeInterval) {
        snapshot = stateMachine.snapshot
        let config = sharedDefaults.sharedConfig

        if now - lastStreamingPublishAt >= Self.streamingPublishIntervalSeconds {
            lastStreamingPublishAt = now
            lastHeartbeatWriteAt = now
            try? ipcStore.writeSession(stateMachine.snapshot)
            darwinBridge.post(VoicePiDarwinNotificationName.stateChanged)
        }

        liveActivityCoordinator.sync(
            snapshot: stateMachine.snapshot,
            activeProfileTitle: activeProfileTitle(in: config),
            showLiveActivity: config.warmSession.showLiveActivity,
            now: now
        )
    }

    func publishSnapshot(config: VoicePiSharedConfig, postNotification: Bool) {
        let now = nowProvider()
        snapshot = stateMachine.snapshot
        updateRemainingSleepCountdown(now: now)
        try? ipcStore.writeSession(stateMachine.snapshot)
        if postNotification {
            darwinBridge.post(VoicePiDarwinNotificationName.stateChanged)
        }
        liveActivityCoordinator.sync(
            snapshot: stateMachine.snapshot,
            activeProfileTitle: activeProfileTitle(in: config),
            showLiveActivity: config.warmSession.showLiveActivity,
            now: now
        )
    }

    private func publishSnapshotAndWaitForLiveActivity(config: VoicePiSharedConfig, postNotification: Bool) async {
        let now = nowProvider()
        snapshot = stateMachine.snapshot
        updateRemainingSleepCountdown(now: now)
        try? ipcStore.writeSession(stateMachine.snapshot)
        if postNotification {
            darwinBridge.post(VoicePiDarwinNotificationName.stateChanged)
        }
        await liveActivityCoordinator.syncAndWait(
            snapshot: stateMachine.snapshot,
            activeProfileTitle: activeProfileTitle(in: config),
            showLiveActivity: config.warmSession.showLiveActivity,
            now: now
        )
    }

    func updateRemainingSleepCountdown(now: TimeInterval) {
        guard let deadline = stateMachine.snapshot.sleepDeadlineAt else {
            remainingSleepSeconds = nil
            return
        }
        remainingSleepSeconds = max(0, Int((deadline - now).rounded(.up)))
    }

    private func recordHandledCommandID(_ id: UUID) {
        handledCommandSet.insert(id)
        handledCommandOrder.append(id)
        if handledCommandOrder.count > Self.maxTrackedCommandIDs {
            let evicted = handledCommandOrder.removeFirst()
            handledCommandSet.remove(evicted)
        }
    }
}
