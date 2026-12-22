import AppKit
import AppUpdater
import AVFoundation
import ApplicationServices
import Combine
import Foundation
import os
import Speech
import VoicePiCore

@MainActor
extension AppController {
    func resolveTranscriptAfterRecording(localFallback: String) async -> String {
        if model.asrBackend.usesRealtimeStreaming {
            let realtimeStatus = await realtimeASRSessionCoordinator.statusSnapshot()
            let resolution = Self.realtimeStopResolution(
                backend: model.asrBackend,
                isRealtimeStreamingReady: realtimeStatus.isRealtimeStreamingReady,
                degradedToBatchFallback: realtimeStatus.degradedToBatchFallback,
                hasRecordedAudio: realtimeStatus.hasCapturedAudio,
                localFallback: localFallback
            )

            switch resolution {
            case .silentCancel:
                await realtimeASRSessionCoordinator.close()
                return ""
            case .batchFallback:
                await realtimeASRSessionCoordinator.close()
                return await resolveBatchTranscriptAfterRecording(localFallback: localFallback)
            case .realtimeFinalization:
                isAwaitingRealtimeFinalization = true
                defer { isAwaitingRealtimeFinalization = false }

                do {
                    let transcript = try await realtimeASRSessionCoordinator.stopAndResolveFinal()
                    let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return trimmed
                    }
                    let partialFallback = await realtimeASRSessionCoordinator.latestRecognizedText()
                    return partialFallback.isEmpty ? localFallback : partialFallback
                } catch let error as RemoteASRStreamingError where error == .cancelled {
                    return ""
                } catch {
                    let partialFallback = await realtimeASRSessionCoordinator.latestRecognizedText()
                    await realtimeASRSessionCoordinator.close()
                    let batchTranscript = await resolveBatchTranscriptAfterRecording(
                        localFallback: partialFallback.isEmpty ? localFallback : partialFallback
                    )
                    let trimmedBatch = batchTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmedBatch.isEmpty ? partialFallback : trimmedBatch
                }
            }
        }

        return await resolveBatchTranscriptAfterRecording(localFallback: localFallback)
    }

    func resolveBatchTranscriptAfterRecording(localFallback: String) async -> String {
        let resolvedAudioURL = speechRecorder.materializeFallbackWAVFileIfNeeded()
            ?? speechRecorder.latestAudioFileURL
        let captureContext = await (activeASRContextTask?.value ?? .init())
        return await AppWorkflowSupport.resolveTranscriptAfterRecording(
            backend: model.asrBackend,
            localFallback: localFallback,
            audioURL: resolvedAudioURL,
            language: model.selectedLanguage,
            configuration: model.remoteASRConfiguration,
            captureContext: captureContext,
            remoteASR: remoteASRClient,
            onPresentation: { [weak self] presentation in
                guard let self else { return }
                switch presentation {
                case .transcribing(let overlayTranscript, let statusText):
                    self.floatingPanelController.showRefining(
                        transcript: "Transcribing…",
                        sourcePreviewText: self.activeCapturedSourceSnapshot?.previewText
                    )
                    self.model.updateOverlayRefining(transcript: overlayTranscript)
                    self.statusBarController?.setTransientStatus(statusText)
                case .refining(let overlayTranscript, let statusText):
                    self.floatingPanelController.showRefining(
                        transcript: localFallback,
                        sourcePreviewText: self.activeCapturedSourceSnapshot?.previewText
                    )
                    self.model.updateOverlayRefining(transcript: overlayTranscript)
                    self.statusBarController?.setTransientStatus(statusText)
                }
            },
            onError: { [weak self] message in
                self?.presentTransientError(message)
            }
        )
    }

    func startRealtimeRecordingSession() async throws {
        let realtimeCoordinator = realtimeASRSessionCoordinator
        let framePump = RealtimeAudioFramePump(
            maximumPendingBytes: RealtimeASRSessionCoordinator.preconnectBufferByteLimit,
            coalesceChunkBytes: 3_200,
            handler: { frame in
                await realtimeCoordinator.handleCapturedFrame(frame)
            },
            overflowHandler: {
                await realtimeCoordinator.handleCaptureBackpressureLimitExceeded()
            }
        )
        realtimeAudioFramePump = framePump
        let callbacks = RealtimeASRSessionCoordinator.Callbacks(
            onPartial: { [weak self] text in
                self?.updateRealtimeOverlayTranscript(text)
            },
            onFinal: { [weak self] text in
                self?.updateRealtimeOverlayTranscript(text)
            },
            onTerminalError: { [weak self] message in
                self?.handleRealtimeTerminalError(message)
            }
        )

        let contextTask = activeASRContextTask
        let contextProvider: (@Sendable () async -> ASRCaptureContext)? = contextTask.map { task in
            { @Sendable in await task.value }
        }

        do {
            try await realtimeASRSessionCoordinator.start(
                configuration: model.remoteASRConfiguration,
                backend: model.asrBackend,
                language: model.selectedLanguage,
                contextProvider: contextProvider,
                callbacks: callbacks
            )
            try await speechRecorder.startRecording(
                mode: .captureOnly,
                preferredMicrophoneUID: model.preferredMicrophoneUID,
                onCapturedAudioFrame: { frame in
                    framePump.submit(frame)
                }
            )
        } catch {
            realtimeAudioFramePump = nil
            speechRecorder.cancelImmediately()
            await realtimeASRSessionCoordinator.close()
            throw error
        }
    }

    func updateRealtimeOverlayTranscript(_ text: String) {
        if activeRecordingLatencyTrace?.hasMarkedFirstPartial != true,
           !DictionaryNormalization.trimmed(text).isEmpty {
            markActiveRecordingLatency(.firstPartialReceived)
        }
        publishRecordingOverlayUpdate(
            transcript: text,
            level: model.overlayState.level
        )
    }

    func publishRecordingOverlayUpdate(
        transcript: String,
        level: CGFloat,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        let displayTranscript = Self.formatTranscriptForOutput(
            transcript,
            spaceBetweenCJKAndLatin: model.spaceBetweenCJKAndLatin
        )
        switch realtimeOverlayUpdateGate.consume(
            transcript: displayTranscript,
            level: level,
            now: now
        ) {
        case .none:
            break
        case .levelOnly(let publishedLevel):
            model.updateOverlayRecordingLevel(publishedLevel)
            floatingPanelController.updateAudioLevel(publishedLevel)
        case .transcriptAndLevel(let publishedTranscript, let publishedLevel):
            latestTranscript = publishedTranscript
            model.updateOverlayRecording(
                transcript: publishedTranscript,
                level: publishedLevel
            )
            floatingPanelController.updateLive(
                transcript: publishedTranscript,
                level: publishedLevel
            )
        }
    }

    func handleRealtimeTerminalError(_ message: String) {
        guard !isAwaitingRealtimeFinalization else { return }
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        if speechRecorder.isRecording {
            speechRecorder.cancelImmediately()
        }
        systemAudioMuter.restore()
        activeRecordingStartedAt = nil

        isStartingRecording = false
        finishActiveRecordingLatency(.failed(message))
        clearActiveRecordingWorkflowState()
        statusBarController?.setRecording(false)
        floatingPanelController.hide()
        model.hideOverlay()
        presentTransientError(message)
    }

    func consumeCurrentRecordingDurationMilliseconds() -> Int {
        defer {
            activeRecordingStartedAt = nil
        }
        guard let activeRecordingStartedAt else { return 0 }

        let elapsed = max(0, Date().timeIntervalSince(activeRecordingStartedAt))
        return Int((elapsed * 1000).rounded())
    }

    func markActiveRecordingLatency(_ milestone: RecordingLatencyTrace.Milestone) {
        activeRecordingLatencyTrace?.markNow(milestone)
    }

    func finishActiveRecordingLatency(_ outcome: RecordingLatencyTrace.Outcome) {
        guard let activeRecordingLatencyTrace else { return }

        let report = activeRecordingLatencyTrace.report(
            outcome: outcome,
            finishedAt: RecordingLatencyTrace.currentTimestamp()
        )
        recordingLatencyReporter.report(report)
        self.activeRecordingLatencyTrace = nil
    }

    func resolvedRefinementPrompt(
        for workflow: ProcessingWorkflowSelection,
        promptPresetOverrideID: String? = nil,
        workflowOverride: RecordingWorkflowOverride? = nil
    ) -> ResolvedPromptPreset? {
        guard workflow.postProcessingMode == .refinement else {
            return nil
        }

        if let promptPresetOverrideID {
            let normalizedPromptID = promptPresetOverrideID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalizedPromptID.isEmpty {
                return model.resolvedPromptPresetForExplicitPresetID(normalizedPromptID)
            }
        }

        guard Self.shouldResolveAutomaticRefinementPrompt(
            workflowOverride: workflowOverride,
            promptPresetOverrideID: promptPresetOverrideID
        ) else {
            return nil
        }

        let destination: PromptDestinationContext?
        if model.promptWorkspace.strictModeEnabled && model.promptWorkspace.hasUserDestinationBindings {
            destination = promptDestinationInspector.currentDestinationContext { bundleID in
                model.shouldQueryWebsiteHostForDestination(bundleID: bundleID)
            }
        } else {
            destination = nil
        }
        return model.resolvedPromptPreset(for: .voicePi, destination: destination)
    }

    func refineIfNeeded(
        _ text: String,
        workflow: ProcessingWorkflowSelection? = nil,
        workflowOverride: RecordingWorkflowOverride? = nil,
        promptPresetOverrideID: String? = nil,
        sourceSnapshot: CapturedSourceSnapshot? = nil,
        refiningPresentationMode: RefiningPresentationMode = .floatingOverlayAndStatusBar
    ) async -> String {
        let effectiveWorkflow = workflow ?? Self.effectiveProcessingWorkflow(
            postProcessingMode: model.postProcessingMode,
            refinementProvider: model.refinementProvider,
            override: workflowOverride ?? activeRecordingWorkflowOverride
        )
        let resolvedPrompt = resolvedRefinementPrompt(
            for: effectiveWorkflow,
            promptPresetOverrideID: promptPresetOverrideID,
            workflowOverride: workflowOverride ?? activeRecordingWorkflowOverride
        )
        lastResolvedRefinementPromptPresetID = resolvedPrompt?.presetID
        if effectiveWorkflow.refinementProvider == .externalProcessor {
            await externalProcessorRefiner.resetLastInvocation()
        }

        let sourcePreviewText = sourceSnapshot?.previewText
        let updatesFloatingOverlay = refiningPresentationMode == .floatingOverlayAndStatusBar
        let streamingActive = OSAllocatedUnfairLock(initialState: true)
        defer {
            streamingActive.withLock { $0 = false }
        }

        return await AppWorkflowSupport.postProcessIfNeeded(
            text,
            mode: effectiveWorkflow.postProcessingMode,
            refinementProvider: effectiveWorkflow.refinementProvider,
            externalProcessor: model.selectedExternalProcessorEntry(),
            externalProcessorRefiner: externalProcessorRefiner,
            translationProvider: model.effectiveTranslationProvider(
                appleTranslateSupported: AppleTranslateService.isSupported
            ),
            sourceLanguage: model.selectedLanguage,
            targetLanguage: model.targetLanguage,
            configuration: model.llmConfiguration,
            refinementPromptTitle: resolvedPrompt?.title,
            resolvedRefinementPrompt: resolvedPrompt?.middleSection,
            sourceSnapshot: sourceSnapshot,
            dictionaryEntries: model.enabledDictionaryEntries,
            refiner: llmRefiner,
            translator: appleTranslateService,
            onPresentation: { [weak self] presentation in
                guard let self else { return }
                switch presentation {
                case .transcribing:
                    break
                case .refining(let overlayTranscript, let statusText):
                    if updatesFloatingOverlay {
                        self.activeFloatingRefiningPresentationStartedAt = Date()
                        self.floatingPanelController.showRefining(
                            transcript: overlayTranscript,
                            sourcePreviewText: sourcePreviewText
                        )
                        self.model.updateOverlayRefining(transcript: overlayTranscript)
                    }
                    self.statusBarController?.setTransientStatus(statusText)
                }
            },
            onStreamingPresentation: { [weak self] presentation in
                guard streamingActive.withLock({ $0 }) else { return }
                Task { @MainActor [weak self] in
                    guard let self, streamingActive.withLock({ $0 }) else { return }
                    switch presentation {
                    case .transcribing:
                        break
                    case .refining(let overlayTranscript, let statusText):
                        if updatesFloatingOverlay {
                            self.floatingPanelController.showRefining(
                                transcript: overlayTranscript,
                                sourcePreviewText: sourcePreviewText
                            )
                            self.model.updateOverlayRefining(transcript: overlayTranscript)
                        }
                        self.statusBarController?.setTransientStatus(statusText)
                    }
                }
            },
            onError: { [weak self] message in
                self?.presentTransientError(message)
            }
        )
    }

    func ensureFloatingRefiningOverlayRemainsVisibleIfNeeded() async {
        guard activeRecordingWorkflowOverride == .externalProcessorShortcut else {
            return
        }

        let delay = Self.pendingFloatingRefiningHideDelayNanoseconds(
            presentationStartedAt: activeFloatingRefiningPresentationStartedAt
        )
        guard delay > 0 else {
            return
        }

        try? await Task.sleep(nanoseconds: delay)
    }

}
