import AVFAudio
import Foundation
import OSLog
import VoicePiCore

// MARK: - ASR, Refinement & Audio Event Pipeline

extension WarmAudioSessionManager {
    func launchASRStreamIfConfigured(config: VoicePiSharedConfig, generation: UInt64) -> Bool {
        if config.asrConfig.isConfigured(for: config.asrConfig.provider) {
            let stream = ASRStream(config: config.asrConfig)
            let bridge = ASRStreamBridge(
                generation: generation,
                onPartial: { [weak self] text, gen in
                    Task { @MainActor [weak self] in self?.handleASRPartial(text, generation: gen) }
                },
                onFinal: { [weak self] text, gen in
                    Task { @MainActor [weak self] in self?.handleASRFinal(text, generation: gen) }
                },
                onError: { [weak self] code, message, gen in
                    Task { @MainActor [weak self] in self?.handleASRError(code: code, message: message, generation: gen) }
                }
            )
            stream.delegate = bridge
            activeASRStream = stream
            activeASRBridge = bridge
            stream.startRealtimeSession()
            return true
        }

        if usingSimulatedAudio {
            return true
        }

        let message = "尚未配置 \(config.asrConfig.provider.displayName) API Key，请先在设置中填写。"
        lastErrorMessage = message
        stateMachine.fail(
            errorCode: "asr_not_configured",
            errorMessage: message,
            generation: generation,
            now: nowProvider()
        )
        publishSnapshot(config: config, postNotification: true)
        return false
    }

    func handleASRPartial(_ text: String, generation: UInt64) {
        let now = nowProvider()
        var firstPartialMs: Int?
        if stateMachine.snapshot.firstPartialMs == nil,
           let startedAt = recordingStartedAt,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ms = max(1, Int(((now - startedAt) * 1000).rounded()))
            firstPartialMs = ms
            lastFirstPartialMs = ms
        }

        let elapsed = recordingStartedAt.map { max(0, now - $0) }
        guard stateMachine.updateStreaming(
            partialText: text,
            elapsedSeconds: elapsed,
            firstPartialMs: firstPartialMs,
            generation: generation,
            now: now
        ) else { return }

        publishStreamingThrottled(now: now)
    }

    /// Guards on `stateMachine.receiveASRFinal` BEFORE clearing active ASR streams so stale
    /// callbacks from an earlier generation never disrupt a newer recording.
    func handleASRFinal(_ rawText: String, generation: UInt64) {
        let config = sharedDefaults.sharedConfig
        let shouldRefine = config.refinementConfig.isEffectivelyActive
        guard stateMachine.receiveASRFinal(
            rawText: rawText,
            shouldRefine: shouldRefine,
            generation: generation,
            now: nowProvider()
        ) else { return }

        activeASRStream = nil
        activeASRBridge = nil

        switch stateMachine.snapshot.phase {
        case .refining:
            publishSnapshot(config: config, postNotification: true)
            runRefinement(rawText: rawText, generation: stateMachine.snapshot.generation, config: config)
        case .readyToCommit:
            recordCommitSideEffectsIfNeeded()
            publishSnapshot(config: config, postNotification: true)
        case .standby:
            recordingStartedAt = nil
            publishSnapshot(config: config, postNotification: true)
        default:
            publishSnapshot(config: config, postNotification: true)
        }
    }

    /// Guards on `stateMachine.fail` BEFORE closing the mic gate, clearing streams, or
    /// mutating `lastErrorMessage`, preventing stale-generation errors from killing live capture.
    func handleASRError(code: String, message: String, generation: UInt64) {
        let config = sharedDefaults.sharedConfig
        guard stateMachine.fail(
            errorCode: code,
            errorMessage: message,
            generation: generation,
            now: nowProvider()
        ) else { return }

        audioController.setRecordingGate(open: false)
        activeASRStream = nil
        activeASRBridge = nil
        recordingStartedAt = nil
        lastErrorMessage = message
        publishSnapshot(config: config, postNotification: true)
    }

    func runRefinement(rawText: String, generation: UInt64, config: VoicePiSharedConfig) {
        activeRefinementStream?.cancel()
        let stream = RefinementStream(config: config.refinementConfig)
        let bridge = RefinementStreamBridge(
            generation: generation,
            onFinish: { [weak self] refinedText, gen in
                Task { @MainActor [weak self] in self?.handleRefinementSuccess(refinedText, generation: gen) }
            },
            onError: { [weak self] code, message, gen in
                Task { @MainActor [weak self] in self?.handleRefinementFailure(code: code, message: message, generation: gen) }
            }
        )
        stream.delegate = bridge
        activeRefinementStream = stream
        activeRefinementBridge = bridge
        stream.refine(text: rawText, prompt: resolveActiveProfilePrompt(in: config))
    }

    /// Guards on `stateMachine.receiveRefinementSuccess` BEFORE clearing refinement stream references.
    func handleRefinementSuccess(_ finalText: String, generation: UInt64) {
        let config = sharedDefaults.sharedConfig
        guard stateMachine.receiveRefinementSuccess(
            finalText: finalText,
            generation: generation,
            now: nowProvider()
        ) else { return }

        activeRefinementStream = nil
        activeRefinementBridge = nil
        recordCommitSideEffectsIfNeeded()
        publishSnapshot(config: config, postNotification: true)
    }

    /// Guards on `stateMachine.receiveRefinementFailure` BEFORE clearing streams or setting `lastErrorMessage`.
    func handleRefinementFailure(code: String, message: String, generation: UInt64) {
        // Spec 4.1: NEVER auto-commit raw text on refinement failure; pause in .refinementFailed.
        let config = sharedDefaults.sharedConfig
        guard stateMachine.receiveRefinementFailure(
            errorCode: code,
            errorMessage: message,
            generation: generation,
            now: nowProvider()
        ) else { return }

        activeRefinementStream = nil
        activeRefinementBridge = nil
        lastErrorMessage = message
        publishSnapshot(config: config, postNotification: true)
    }

    // MARK: - Audio Callbacks & Interruptions

    func makeAudioCallbacks() -> WarmAudioCaptureCallbacks {
        let streamBox = activeASRStreamBox
        return WarmAudioCaptureCallbacks(
            onPCMChunk: { chunk in
                // Synchronous thread-safe delivery (zero MainActor hop!) so flushed tail PCM
                // lands in ASRStream BEFORE stopRecording() calls finishRealtimeSession().
                streamBox.sendAudioChunk(chunk)
            },
            onAudioLevels: { [weak self] levels in
                Task { @MainActor [weak self] in self?.handleAudioLevels(levels) }
            },
            onSessionEvent: { [weak self] event in
                Task { @MainActor [weak self] in self?.handleAudioSessionEvent(event) }
            }
        )
    }

    func handleAudioLevels(_ levels: [Float]) {
        guard stateMachine.snapshot.phase == .recording else { return }
        let now = nowProvider()
        let elapsed = recordingStartedAt.map { max(0, now - $0) }
        guard stateMachine.updateStreaming(levels: levels, elapsedSeconds: elapsed, now: now) else { return }
        publishStreamingThrottled(now: now)
    }

    public func handleAudioSessionEvent(_ event: WarmAudioSessionEvent) {
        let config = sharedDefaults.sharedConfig
        let now = nowProvider()

        switch event {
        case .interruptionBegan:
            audioController.setRecordingGate(open: false)
            cancelActiveStreams()
            recordingStartedAt = nil
            if stateMachine.snapshot.phase == .recording || stateMachine.snapshot.phase == .finalizing {
                let preserved = !stateMachine.snapshot.partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                stateMachine.fail(
                    errorCode: "audio_interrupted",
                    errorMessage: preserved ? "录音被打断，已保留部分转写内容" : "音频会话被来电或系统打断",
                    now: now
                )
                publishSnapshot(config: config, postNotification: true)
            }

        case .interruptionEnded(let shouldResume):
            guard isWarmActive else { return }
            if shouldResume {
                do {
                    try audioController.resumeWarmStandby(allowBluetoothHFP: config.warmSession.allowBluetoothHFP)
                    if hasUnacknowledgedRecoverablePayload {
                        // Re-armed audio engine without wiping unacknowledged preserved text.
                        stateMachine.heartbeat(now: now)
                    } else {
                        stateMachine.armStandby(
                            now: now,
                            idleTimeout: config.warmSession.idleTimeout,
                            activeProfileID: stateMachine.snapshot.activeProfileID ?? config.activeProfile?.id,
                            provider: config.asrConfig.provider
                        )
                    }
                    publishSnapshot(config: config, postNotification: true)
                } catch {
                    Self.logger.error("Failed to resume standby after interruption: \(error.localizedDescription, privacy: .public)")
                    endWarmSession()
                }
            } else {
                endWarmSession()
            }

        case .routeChanged:
            // Engine & converter rebuild is handled directly on the serialized rebuild queue in
            // LiveAudioEngineCaptureController; keep warm session heartbeat fresh here.
            if isWarmActive {
                stateMachine.heartbeat(now: now)
                snapshot = stateMachine.snapshot
            }
        }
    }

    private var hasUnacknowledgedRecoverablePayload: Bool {
        switch stateMachine.snapshot.phase {
        case .refinementFailed, .readyToCommit:
            return true
        case .failed:
            return !stateMachine.snapshot.partialText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
        default:
            return false
        }
    }

    // MARK: - Side Effects, Permissions & Helpers

    func recordCommitSideEffectsIfNeeded() {
        let current = stateMachine.snapshot
        guard current.phase == .readyToCommit, current.sequenceID > lastRecordedSequenceID else { return }
        lastRecordedSequenceID = current.sequenceID
        let durationSeconds = recordingStartedAt.map { max(0, nowProvider() - $0) } ?? current.elapsedSeconds
        recordingStartedAt = nil
        commitRecorder.recordCommit(text: current.finalText, durationSeconds: durationSeconds)
        onCommitRecorded?()
    }

    func cancelActiveStreams() {
        activeASRStreamBox.takeAndCancel()
        activeASRBridge = nil
        activeRefinementStream?.cancel()
        activeRefinementStream = nil
        activeRefinementBridge = nil
    }

    func ensureMicrophonePermission() async -> Bool {
        if audioController.isSimulated { return true }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            #if targetEnvironment(simulator)
            return true
            #else
            return false
            #endif
        case .undetermined:
            #if targetEnvironment(simulator)
            return true
            #else
            return await AVAudioApplication.requestRecordPermission()
            #endif
        @unknown default:
            return false
        }
    }

    func activeProfileTitle(in config: VoicePiSharedConfig) -> String {
        if let activeID = stateMachine.snapshot.activeProfileID,
           let matched = config.profiles.first(where: { $0.id == activeID }) {
            return matched.title
        }
        return config.activeProfile?.title ?? "日常润色"
    }

    func resolveActiveProfilePrompt(in config: VoicePiSharedConfig) -> String? {
        if let activeID = stateMachine.snapshot.activeProfileID,
           let matched = config.profiles.first(where: { $0.id == activeID }) {
            return matched.promptBody
        }
        return config.activeProfile?.promptBody
    }

    #if DEBUG
    public func applyDemoWarmActive(config: VoicePiSharedConfig) {
        let now = nowProvider()
        stateMachine.armStandby(
            now: now,
            idleTimeout: config.warmSession.idleTimeout,
            activeProfileID: config.activeProfile?.id,
            provider: config.asrConfig.provider
        )
        var demoSnapshot = stateMachine.snapshot
        demoSnapshot.sleepDeadlineAt = now + (14 * 60 + 28)
        stateMachine = WarmSessionStateMachine(
            snapshot: demoSnapshot,
            idleTimeout: config.warmSession.idleTimeout
        )
        snapshot = demoSnapshot
        lastFirstPartialMs = 148
        remainingSleepSeconds = 14 * 60 + 28
        usingSimulatedAudio = true
        try? ipcStore.writeSession(demoSnapshot)
    }
    #endif
}
