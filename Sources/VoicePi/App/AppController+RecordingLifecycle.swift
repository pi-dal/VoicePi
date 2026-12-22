import AppKit
import AppUpdater
import AVFoundation
import ApplicationServices
import Carbon
import Combine
import Foundation
import Speech
import VoicePiCore

@MainActor
extension AppController {
    func beginRecording(
        workflowOverride: RecordingWorkflowOverride? = nil
    ) {
        if isAwaitingRealtimeFinalization {
            return
        }

        // Only inspect Accessibility selection when starting a fresh normal press —
        // never pay synchronous AX IPC on stop press, while processing, or while already starting.
        let needsSelectionCheck = !speechRecorder.isRecording
            && !isStartingRecording
            && !isProcessingRelease
            && workflowOverride == nil
        let initialSnapshot: EditableTextTargetSnapshot? = needsSelectionCheck
            ? editableTextTargetInspector.currentSnapshot(scope: .selectionCapture)
            : nil
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let frontmostBundleID = frontmostApp?.bundleIdentifier
        let confirmedSelectionForRewrite = initialSnapshot.map {
            rewriteSelectionAnchor(from: $0, sourceApplicationBundleID: frontmostBundleID) != nil
        } ?? false

        switch Self.pressAction(
            isRecording: speechRecorder.isRecording,
            isStartingRecording: isStartingRecording,
            isProcessingRelease: isProcessingRelease,
            hasConfirmedSelectionForRewrite: confirmedSelectionForRewrite,
            workflowOverride: workflowOverride
        ) {
        case .ignore:
            return
        case .stopRecording:
            endRecordingAndInject()
            return
        case .cancelProcessing:
            cancelProcessingAndHideOverlay()
            return
        case .startSelectionRewrite:
            beginSelectionRewriteFromCurrentSelection(preCapturedSnapshot: initialSnapshot)
            return
        case .startRecording:
            break
        }

        isStartingRecording = true
        activeRecordingWorkflowOverride = workflowOverride
        activeRecordingFrontmostPID = frontmostApp?.processIdentifier
        let captureWorkflow = Self.effectiveProcessingWorkflow(
            postProcessingMode: model.postProcessingMode,
            refinementProvider: model.refinementProvider,
            override: workflowOverride
        )
        let needsSourceSnapshot = captureWorkflow.refinementProvider == .externalProcessor
            || workflowOverride == .externalProcessorShortcut
        let sourceTargetSnapshot: EditableTextTargetSnapshot?
        if needsSourceSnapshot {
            sourceTargetSnapshot = initialSnapshot ?? editableTextTargetInspector.currentSnapshot(scope: .withoutBounds)
        } else {
            sourceTargetSnapshot = nil
        }
        activeCapturedSourceSnapshot = sourceTargetSnapshot.flatMap {
            Self.capturedSourceSnapshot(
                workflow: captureWorkflow,
                workflowOverride: workflowOverride,
                targetSnapshot: $0,
                sourceApplicationBundleID: frontmostBundleID
            )
        }
        activeRecordingStartedAt = nil
        activeFloatingRefiningPresentationStartedAt = nil
        activeRecordingLatencyTrace = RecordingLatencyTrace()
        realtimeOverlayUpdateGate.reset()
        latestTranscript = ""
        cancelPostInjectionLearning()
        clearExternalProcessorResultState()
        clearResultReviewState()
        statusBarController?.setTransientStatus(nil)
        inputFallbackPanelController.hide()

        if captureWorkflow.postProcessingMode != .disabled
            && (captureWorkflow.postProcessingMode == .translation || captureWorkflow.refinementProvider == .llm) {
            llmRefiner.prewarmConnection(for: model.llmConfiguration)
        }

        activeASRContextTask?.cancel()
        if model.asrBackend.isRemoteBackend {
            let dictionaryTerms = model.enabledDictionaryEntries.map(\.canonical)
            let includeWindowContext = model.sendWindowContext
            activeASRContextTask = Task {
                await ASRContextCapture.capture(
                    frontmostApp: frontmostApp,
                    dictionaryTerms: dictionaryTerms,
                    includeWindowContext: includeWindowContext
                )
            }
            if model.asrBackend == .remoteOpenAICompatible {
                remoteASRClient.prewarmConnection(
                    for: model.remoteASRConfiguration,
                    backend: model.asrBackend
                )
            }
        } else {
            activeASRContextTask = nil
        }

        recordingStartupTask?.cancel()
        recordingStartupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.recordingStartupTask = nil
            }

            let permissionsReady = await self.prepareForRecording()
            guard !Task.isCancelled else {
                return
            }
            guard permissionsReady else {
                self.finishActiveRecordingLatency(.cancelled)
                self.clearActiveRecordingWorkflowState()
                self.isStartingRecording = false
                return
            }

            await self.hydrateCapturedSourceSnapshotFromClipboardIfNeeded(
                workflow: captureWorkflow,
                workflowOverride: workflowOverride
            )
            guard !Task.isCancelled else {
                return
            }

            do {
                self.speechRecorder.updateLocale(identifier: self.model.selectedLanguage.localeIdentifier)
                self.floatingPanelController.showRecording(
                    transcript: "",
                    sourcePreviewText: self.activeCapturedSourceSnapshot?.previewText
                )
                self.model.updateOverlayRecording(transcript: "", level: 0)
                self.statusBarController?.setRecording(true)

                if self.model.muteAudioWhileRecording {
                    self.systemAudioMuter.muteIfNeeded()
                }

                if self.model.asrBackend.usesRealtimeStreaming {
                    try await self.startRealtimeRecordingSession()
                } else {
                    try await self.speechRecorder.startRecording(
                        mode: self.model.asrBackend.speechRecorderMode,
                        preferredMicrophoneUID: self.model.preferredMicrophoneUID
                    )
                }
                guard !Task.isCancelled else {
                    self.systemAudioMuter.restore()
                    return
                }
            } catch {
                self.systemAudioMuter.restore()
                self.statusBarController?.setRecording(false)
                self.floatingPanelController.hide()
                self.model.hideOverlay()
                if case let asrError as RemoteASRStreamingError = error, asrError == .cancelled {
                    self.finishActiveRecordingLatency(.cancelled)
                    self.clearActiveRecordingWorkflowState()
                    self.isStartingRecording = false
                    return
                }
                self.finishActiveRecordingLatency(.failed(error.localizedDescription))
                self.clearActiveRecordingWorkflowState()
                self.presentTransientError(error.localizedDescription)
            }

            self.isStartingRecording = false
        }
    }

    func hydrateCapturedSourceSnapshotFromClipboardIfNeeded(
        workflow: ProcessingWorkflowSelection,
        workflowOverride: RecordingWorkflowOverride?
    ) async {
        guard activeCapturedSourceSnapshot == nil else {
            return
        }

        let sourceApplicationBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let fallbackSelectedText = await Self.captureSelectedTextFromClipboardFallback(
            workflow: workflow,
            workflowOverride: workflowOverride,
            sourceApplicationBundleID: sourceApplicationBundleID
        )
        guard let fallbackSelectedText else {
            return
        }

        activeCapturedSourceSnapshot = Self.resolvedCapturedSourceSnapshot(
            existingSnapshot: activeCapturedSourceSnapshot,
            workflow: workflow,
            workflowOverride: workflowOverride,
            targetSnapshot: editableTextTargetInspector.currentSnapshot(scope: .withoutBounds),
            sourceApplicationBundleID: sourceApplicationBundleID,
            fallbackSelectedText: fallbackSelectedText
        )
    }

    static func captureSelectedTextFromClipboardFallback(
        workflow: ProcessingWorkflowSelection,
        workflowOverride: RecordingWorkflowOverride?,
        sourceApplicationBundleID: String?
    ) async -> String? {
        guard workflowOverride == .externalProcessorShortcut
            || (
                workflow.postProcessingMode == .refinement
                && workflow.refinementProvider == .externalProcessor
            ) else {
            return nil
        }

        if let bundleIdentifier = Bundle.main.bundleIdentifier,
           sourceApplicationBundleID == bundleIdentifier {
            return nil
        }

        let pasteboard = NSPasteboard.general
        let originalSnapshot = PasteboardSnapshot.capture(from: pasteboard)
        let originalChangeCount = pasteboard.changeCount

        do {
            try await Task.sleep(for: .milliseconds(35))
            try await simulateCommandCopy(keyPressInterval: .milliseconds(8))

            let deadline = Date().addingTimeInterval(0.22)
            while pasteboard.changeCount == originalChangeCount, Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }

            let didCopyNewContent = pasteboard.changeCount != originalChangeCount
            let copiedText = didCopyNewContent
                ? pasteboard.string(forType: .string)
                : nil
            if didCopyNewContent {
                originalSnapshot.restore(to: pasteboard)
            }
            return ExternalProcessorSourceSnapshotSupport.normalizedSourceText(copiedText ?? "")
        } catch {
            if pasteboard.changeCount != originalChangeCount {
                originalSnapshot.restore(to: pasteboard)
            }
            return nil
        }
    }

    static func simulateCommandCopy(keyPressInterval: Duration) async throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw TextInjectorError.eventSourceUnavailable
        }

        let keyCode: CGKeyCode = 8 // ANSI C
        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            throw TextInjectorError.eventSourceUnavailable
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        try await Task.sleep(for: keyPressInterval)
        keyUp.post(tap: .cghidEventTap)
    }

    func endRecordingAndInject() {
        guard !isProcessingRelease else { return }

        if isStartingRecording {
            if model.asrBackend.usesRealtimeStreaming {
                recordingStartupTask?.cancel()
                recordingStartupTask = nil
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.realtimeAudioFramePump?.finishAndDrain()
                    self.realtimeAudioFramePump = nil
                    await self.realtimeASRSessionCoordinator.cancelConnecting()
                    self.speechRecorder.cancelImmediately()
                    self.systemAudioMuter.restore()
                    self.finishActiveRecordingLatency(.cancelled)
                    self.isStartingRecording = false
                    self.clearActiveRecordingWorkflowState()
                    self.statusBarController?.setRecording(false)
                    self.floatingPanelController.hide()
                    self.model.hideOverlay()
                }
                return
            }

            let startupTask = recordingStartupTask
            Task { @MainActor [weak self] in
                await startupTask?.value
                self?.endRecordingAndInject()
            }
            return
        }

        guard speechRecorder.isRecording else { return }
        isProcessingRelease = true
        systemAudioMuter.restore()
        statusBarController?.setRecording(false)

        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.processingTask = nil
            }

            self.markActiveRecordingLatency(.stopRequested)
            let localTranscript = await self.speechRecorder.stopRecording()
            if let framePump = self.realtimeAudioFramePump {
                await framePump.finishAndDrain()
                self.realtimeAudioFramePump = nil
            }
            let recordingDurationMilliseconds = self.consumeCurrentRecordingDurationMilliseconds()
            guard !Task.isCancelled, self.isProcessingRelease else { return }

            let asrTranscript = await self.resolveTranscriptAfterRecording(localFallback: localTranscript)
            let trimmedASRTranscript = asrTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedASRTranscript.isEmpty {
                self.markActiveRecordingLatency(.transcriptResolved)
            }
            guard !Task.isCancelled, self.isProcessingRelease else { return }

            let captured = trimmedASRTranscript

            guard !captured.isEmpty else {
                self.finishActiveRecordingLatency(.cancelled)
                self.floatingPanelController.hide()
                self.model.hideOverlay()
                self.statusBarController?.setTransientStatus(nil)
                self.isProcessingRelease = false
                self.clearActiveRecordingWorkflowState()
                return
            }

            let workflow = Self.effectiveProcessingWorkflow(
                postProcessingMode: self.model.postProcessingMode,
                refinementProvider: self.model.refinementProvider,
                override: self.activeRecordingWorkflowOverride
            )
            let finalText = await self.refineIfNeeded(
                captured,
                workflow: workflow,
                workflowOverride: self.activeRecordingWorkflowOverride,
                sourceSnapshot: self.activeCapturedSourceSnapshot
            )
            self.markActiveRecordingLatency(.refinementCompleted)
            guard !Task.isCancelled, self.isProcessingRelease else { return }

            let usesExternalProcessor = workflow.refinementProvider == .externalProcessor
                || self.activeRecordingWorkflowOverride == .externalProcessorShortcut
            let didSucceed = usesExternalProcessor
                ? await self.externalProcessorRefiner.didSucceedOnLastInvocation
                : false
            let failureAction = Self.postProcessingFailureAction(
                workflowOverride: self.activeRecordingWorkflowOverride,
                didExternalProcessorSucceed: didSucceed
            )
            let successAction = Self.postProcessingSuccessAction(
                workflowOverride: self.activeRecordingWorkflowOverride,
                didExternalProcessorSucceed: didSucceed
            )

            if successAction == .presentExternalProcessorResultPanel {
                await self.ensureFloatingRefiningOverlayRemainsVisibleIfNeeded()
                self.presentExternalProcessorResultPanel(
                    text: finalText,
                    sourceText: captured,
                    workflowOverride: self.activeRecordingWorkflowOverride,
                    sourceApplicationBundleID: self.activeCapturedSourceSnapshot?.sourceApplicationBundleID,
                    recordingDurationMilliseconds: recordingDurationMilliseconds
                )
                self.finishActiveRecordingLatency(.success)
            } else if failureAction == .surfaceProcessorFailure {
                await self.ensureFloatingRefiningOverlayRemainsVisibleIfNeeded()
                let processorFailureMessage = await self.externalProcessorRefiner.lastFailureMessageOnLastInvocation
                let trimmedFailureMessage = processorFailureMessage?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let failureMessage = trimmedFailureMessage.isEmpty
                    ? "Processor shortcut requires a working external processor. Check Processors settings."
                    : trimmedFailureMessage
                self.presentTransientError(failureMessage)
                self.finishActiveRecordingLatency(.failed(failureMessage))
                self.floatingPanelController.hide()
            } else {
                let deliveredText = Self.formatTranscriptForOutput(
                    finalText,
                    spaceBetweenCJKAndLatin: self.model.spaceBetweenCJKAndLatin
                )
                let expectedPID = self.activeRecordingFrontmostPID
                let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                // Only editability and target identity are needed on stop-to-delivery (zero document/selection AX IPC).
                let targetSnapshot = self.editableTextTargetInspector.currentSnapshot(scope: .targetIdentityOnly)
                switch Self.transcriptDeliveryRoute(
                    for: deliveredText,
                    targetInspection: targetSnapshot.inspection,
                    isSecureEventInputEnabled: IsSecureEventInputEnabled(),
                    expectedApplicationPID: expectedPID,
                    currentApplicationPID: currentPID
                ) {
                case .emptyResult:
                    await self.ensureFloatingRefiningOverlayRemainsVisibleIfNeeded()
                    self.recentInsertionRewriteCoordinator.cancelTracking()
                    self.statusBarController?.setTransientStatus(nil)
                    self.finishActiveRecordingLatency(.cancelled)
                    self.floatingPanelController.hide()
                case .injectableTarget:
                    await self.ensureFloatingRefiningOverlayRemainsVisibleIfNeeded()
                    do {
                        let injectionRecord = try await self.textInjector.injectAndRecord(
                            text: deliveredText,
                            pressReturnAfterPaste: self.model.pressReturnAfterPaste,
                            expectedApplicationPID: expectedPID
                        )
                        self.markActiveRecordingLatency(.injectionCompleted)
                        self.statusBarController?.setTransientStatus("Injected")
                        self.model.recordHistoryEntry(
                            text: deliveredText,
                            recordingDurationMilliseconds: recordingDurationMilliseconds
                        )
                        self.beginPostInjectionLearning(
                            targetSnapshot: targetSnapshot,
                            injectionRecord: injectionRecord
                        )
                        let resolvedPromptPresetID: String?
                        if let cachedPresetID = self.lastResolvedRefinementPromptPresetID {
                            resolvedPromptPresetID = cachedPresetID
                        } else if workflow.postProcessingMode == .refinement && workflow.refinementProvider == .llm {
                            resolvedPromptPresetID = self.resolvedRefinementPrompt(for: workflow)?.presetID
                        } else {
                            resolvedPromptPresetID = nil
                        }
                        self.startRecentInsertionRewriteTracking(
                            rawTranscript: captured,
                            insertedText: injectionRecord.text,
                            appliedPromptPresetID: resolvedPromptPresetID,
                            targetSnapshot: targetSnapshot,
                            sourceApplicationBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                        )
                        self.finishActiveRecordingLatency(.success)
                    } catch {
                        self.finishActiveRecordingLatency(.failed(error.localizedDescription))
                        self.presentTransientError(error.localizedDescription)
                    }
                    self.floatingPanelController.hide()
                case .fallbackPanel:
                    await self.ensureFloatingRefiningOverlayRemainsVisibleIfNeeded()
                    self.recentInsertionRewriteCoordinator.cancelTracking()
                    if let payload = InputFallbackPanelPayload(text: deliveredText) {
                        self.model.recordHistoryEntry(
                            text: deliveredText,
                            recordingDurationMilliseconds: recordingDurationMilliseconds
                        )
                        self.presentInputFallbackPanel(payload)
                        self.finishActiveRecordingLatency(.success)
                    } else {
                        self.finishActiveRecordingLatency(.cancelled)
                    }
                }
            }

            self.model.hideOverlay()
            self.isProcessingRelease = false
            self.clearActiveRecordingWorkflowState()
        }
    }


}
