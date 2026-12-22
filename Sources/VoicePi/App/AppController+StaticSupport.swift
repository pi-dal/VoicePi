import AppKit
import AppUpdater
import AVFoundation
import ApplicationServices
import Combine
import Foundation
import Speech
import VoicePiCore

extension AppController {
    static let shortcutMonitoringFailureMessage =
        "Global shortcut monitoring is unavailable. Input Monitoring is required to listen for the shortcut, and Accessibility is required to suppress and inject events."

    static let shortcutSuppressionWarningMessage =
        "Shortcut listening is active, but Accessibility is still required to suppress the shortcut and inject pasted text."

    static let shortcutInjectionWarningMessage =
        "Shortcut listening is active, but Accessibility is still required to inject pasted text."

    static let shortcutRegistrationFailureMessage =
        "Global shortcut registration is unavailable. Choose a different shortcut."

    static let modeCycleShortcutMonitoringFailureMessage =
        "Mode-switch shortcut listening is unavailable. Input Monitoring is required to listen for this shortcut."

    static let modeCycleShortcutSuppressionWarningMessage =
        "Mode-switch shortcut listening is active, but Accessibility is still required to suppress the shortcut before it reaches the frontmost app."

    static let modeCycleShortcutRegistrationFailureMessage =
        "Mode-switch shortcut registration is unavailable. Choose a different shortcut."

    static let promptCycleShortcutMonitoringFailureMessage =
        "Prompt-cycle shortcut listening is unavailable. Input Monitoring is required to listen for this shortcut."

    static let promptCycleShortcutSuppressionWarningMessage =
        "Prompt-cycle shortcut listening is active, but Accessibility is still required to suppress the shortcut before it reaches the frontmost app."

    static let promptCycleShortcutRegistrationFailureMessage =
        "Prompt-cycle shortcut registration is unavailable. Choose a different shortcut."

    static let processorShortcutMonitoringFailureMessage =
        "Processor shortcut listening is unavailable. Input Monitoring is required to listen for this shortcut."

    static let processorShortcutSuppressionWarningMessage =
        "Processor shortcut listening is active, but Accessibility is still required to suppress the shortcut before it reaches the frontmost app."

    static let processorShortcutRegistrationFailureMessage =
        "Processor shortcut registration is unavailable. Choose a different shortcut."

    static let startupHotkeyBootstrapRetryNanoseconds: UInt64 = 500_000_000
    static let startupHotkeyBootstrapMaxAttempts = 6
    static let modeCycleRepeatDelayNanoseconds: UInt64 = 350_000_000
    static let modeCycleRepeatIntervalNanoseconds: UInt64 = 170_000_000
    static let minimumFloatingRefiningVisibilityNanoseconds: UInt64 = 320_000_000
    static let directUpdateDownloadPollMaxAttempts = 20
    static let directUpdateDownloadPollIntervalNanoseconds: UInt64 = 100_000_000

    static let lastPromptedUpdateVersionKey = "VoicePi.lastPromptedUpdateVersion"
    static let escapeCancelShortcut = ActivationShortcut(keyCodes: [53], modifierFlagsRawValue: 0)


    static func pressAction(
        isRecording: Bool,
        isStartingRecording: Bool,
        isProcessingRelease: Bool,
        hasConfirmedSelectionForRewrite: Bool = false,
        workflowOverride: RecordingWorkflowOverride? = nil
    ) -> PressAction {
        if isProcessingRelease {
            return .cancelProcessing
        }

        if isRecording {
            return .stopRecording
        }

        if isStartingRecording {
            return .ignore
        }

        if workflowOverride == .externalProcessorShortcut {
            return .startRecording
        }

        if hasConfirmedSelectionForRewrite {
            return .startSelectionRewrite
        }

        return .startRecording
    }

    static func releaseAction(
        shortcut: ActivationShortcut,
        isRecording: Bool,
        isStartingRecording: Bool,
        isProcessingRelease: Bool
    ) -> ReleaseAction {
        _ = shortcut
        _ = isRecording
        _ = isStartingRecording
        _ = isProcessingRelease
        return .ignore
    }

    static func shouldPresentUpdatePrompt(
        trigger: UpdateCheckTrigger,
        availableVersion: String,
        lastPromptedVersion: String?
    ) -> Bool {
        switch trigger {
        case .manual:
            return true
        case .automatic:
            return lastPromptedVersion != availableVersion
        }
    }

    static func shouldPresentManualUpdateResultDialog(
        trigger: UpdateCheckTrigger,
        result: AppUpdateCheckResult
    ) -> Bool {
        switch trigger {
        case .manual:
            return true
        case .automatic:
            return false
        }
    }

    static func updateDelivery(for installationSource: AppInstallationSource) -> AppUpdateDelivery {
        switch installationSource {
        case .homebrewManaged:
            return .homebrew
        case .directDownload, .unknown:
            return .inAppInstaller
        }
    }

    static func shouldStartModeCycleRepeat(
        shortcut: ActivationShortcut,
        isRecording: Bool,
        isStartingRecording: Bool,
        isProcessingRelease: Bool
    ) -> Bool {
        !shortcut.isEmpty &&
        !isRecording &&
        !isStartingRecording &&
        !isProcessingRelease
    }

    static func modeCycleInteractionStyle(for shortcut: ActivationShortcut) -> ModeCycleInteractionStyle {
        if shortcut.primaryKeyCode != nil, !shortcut.modifierFlags.isEmpty {
            return .modifierHeldSession
        }

        return .holdRepeat
    }

    static func processorShortcutPressAction(
        isRecording: Bool,
        isStartingRecording: Bool,
        isProcessingRelease: Bool
    ) -> ProcessorShortcutPressAction {
        if isProcessingRelease {
            return .ignore
        }

        if isRecording {
            return .stopRecording
        }

        if isStartingRecording {
            return .ignore
        }

        return .startProcessorCapture(.externalProcessorShortcut)
    }

    static func escapeCancelMonitorPlan(
        inputMonitoringState _: AuthorizationState,
        accessibilityState _: AuthorizationState
    ) -> HotkeyMonitorPlan {
        // Temporary Carbon RegisterEventHotKey(kVK_Escape, 0) intercepts bare Escape
        // during active capture/processing without Input Monitoring or Accessibility.
        HotkeyMonitorPlan(
            strategy: .registeredHotkey,
            statusMessage: nil
        )
    }

    static func commandPeriodCancelMonitorPlan() -> HotkeyMonitorPlan {
        HotkeyMonitorPlan(
            strategy: .registeredHotkey,
            statusMessage: nil
        )
    }

    static func cancelShortcutMonitorPlan(
        shortcut: ActivationShortcut,
        inputMonitoringState: AuthorizationState,
        accessibilityState: AuthorizationState
    ) -> HotkeyMonitorPlan {
        if shortcut.keyCodes == Self.escapeCancelShortcut.keyCodes,
           shortcut.modifierFlagsRawValue == Self.escapeCancelShortcut.modifierFlagsRawValue {
            return escapeCancelMonitorPlan(
                inputMonitoringState: inputMonitoringState,
                accessibilityState: accessibilityState
            )
        }

        return monitorPlan(
            shortcut: shortcut,
            inputMonitoringState: inputMonitoringState,
            accessibilityState: accessibilityState,
            registeredHotkeyAccessibilityWarning: nil,
            eventTapAccessibilityWarning: Self.shortcutSuppressionWarningMessage,
            inputMonitoringFailureMessage: Self.shortcutMonitoringFailureMessage
        )
    }

    static func escapeCancelAction(
        isStartingRecording: Bool,
        isRecording: Bool,
        isProcessingRelease: Bool
    ) -> EscapeCancelAction {
        if isStartingRecording {
            return .cancelStartup
        }

        if isRecording {
            return .cancelRecording
        }

        if isProcessingRelease {
            return .cancelProcessing
        }

        return .ignore
    }

    static func effectiveProcessingWorkflow(
        postProcessingMode: PostProcessingMode,
        refinementProvider: RefinementProvider,
        override: RecordingWorkflowOverride?
    ) -> ProcessingWorkflowSelection {
        if let override {
            return ProcessingWorkflowSelection(
                postProcessingMode: override.postProcessingMode,
                refinementProvider: override.refinementProvider
            )
        }

        return ProcessingWorkflowSelection(
            postProcessingMode: postProcessingMode,
            refinementProvider: refinementProvider
        )
    }

    static func postProcessingFailureAction(
        workflowOverride: RecordingWorkflowOverride?,
        didExternalProcessorSucceed: Bool
    ) -> PostProcessingFailureAction {
        guard let workflowOverride else {
            return .continueTranscriptDelivery
        }

        switch workflowOverride {
        case .externalProcessorShortcut:
            return didExternalProcessorSucceed ? .continueTranscriptDelivery : .surfaceProcessorFailure
        }
    }

    static func postProcessingSuccessAction(
        workflowOverride: RecordingWorkflowOverride?,
        didExternalProcessorSucceed: Bool
    ) -> PostProcessingSuccessAction {
        guard workflowOverride == .externalProcessorShortcut, didExternalProcessorSucceed else {
            return .deliverTranscriptNormally
        }

        return .presentExternalProcessorResultPanel
    }

    static func capturedSourceSnapshot(
        workflow: ProcessingWorkflowSelection,
        workflowOverride: RecordingWorkflowOverride?,
        targetSnapshot: EditableTextTargetSnapshot,
        sourceApplicationBundleID: String?
    ) -> CapturedSourceSnapshot? {
        guard workflowOverride == .externalProcessorShortcut
            || (
                workflow.postProcessingMode == .refinement
                && workflow.refinementProvider == .externalProcessor
            ) else {
            return nil
        }
        return ExternalProcessorSourceSnapshotSupport.capture(
            from: targetSnapshot,
            sourceApplicationBundleID: sourceApplicationBundleID
        )
    }

    static func resolvedCapturedSourceSnapshot(
        existingSnapshot: CapturedSourceSnapshot?,
        workflow: ProcessingWorkflowSelection,
        workflowOverride: RecordingWorkflowOverride?,
        targetSnapshot: EditableTextTargetSnapshot,
        sourceApplicationBundleID: String?,
        fallbackSelectedText: String?
    ) -> CapturedSourceSnapshot? {
        if let existingSnapshot {
            return existingSnapshot
        }

        guard workflowOverride == .externalProcessorShortcut
            || (
                workflow.postProcessingMode == .refinement
                && workflow.refinementProvider == .externalProcessor
            ) else {
            return nil
        }

        guard let normalizedText = ExternalProcessorSourceSnapshotSupport.normalizedSourceText(
            fallbackSelectedText ?? ""
        ) else {
            return nil
        }

        return CapturedSourceSnapshot(
            text: normalizedText,
            previewText: ExternalProcessorSourceSnapshotSupport.previewText(from: normalizedText),
            sourceApplicationBundleID: sourceApplicationBundleID?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            targetIdentifier: targetSnapshot.targetIdentifier?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    static func shouldResolveAutomaticRefinementPrompt(
        workflowOverride: RecordingWorkflowOverride?,
        promptPresetOverrideID: String?
    ) -> Bool {
        let normalizedPromptID = promptPresetOverrideID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalizedPromptID, !normalizedPromptID.isEmpty {
            return true
        }

        return workflowOverride != .externalProcessorShortcut
    }

    static func formatTranscriptForOutput(
        _ text: String,
        spaceBetweenCJKAndLatin: Bool
    ) -> String {
        spaceBetweenCJKAndLatin ? CJKSpacing.apply(text) : text
    }

    static func transcriptDeliveryRoute(
        for text: String,
        targetInspection: EditableTextTargetInspection
    ) -> TranscriptDelivery.Route {
        TranscriptDelivery.route(for: text, targetInspection: targetInspection)
    }

    static func transcriptDeliveryRoute(
        for text: String,
        targetInspection: EditableTextTargetInspection,
        isSecureEventInputEnabled: Bool,
        expectedApplicationPID: pid_t?,
        currentApplicationPID: pid_t?
    ) -> TranscriptDelivery.Route {
        TranscriptDelivery.route(
            for: text,
            targetInspection: targetInspection,
            isSecureEventInputEnabled: isSecureEventInputEnabled,
            expectedApplicationPID: expectedApplicationPID,
            currentApplicationPID: currentApplicationPID
        )
    }

    static func shouldPresentResultReviewPanel(
        refinementProvider: RefinementProvider,
        postProcessingMode: PostProcessingMode
    ) -> Bool {
        _ = refinementProvider
        return postProcessingMode == .refinement
    }

    static func refiningPresentationModeForRegenerate() -> RefiningPresentationMode {
        .statusBarOnly
    }

    static func refiningPresentationModeForNormalWorkflow() -> RefiningPresentationMode {
        .floatingOverlayAndStatusBar
    }

    @MainActor
    static func pendingFloatingRefiningHideDelayNanoseconds(
        presentationStartedAt: Date?,
        now: Date = Date(),
        minimumVisibilityNanoseconds: UInt64 = 320_000_000
    ) -> UInt64 {
        guard let presentationStartedAt else {
            return 0
        }

        let elapsedNanoseconds = max(
            0,
            Int64((now.timeIntervalSince(presentationStartedAt) * 1_000_000_000).rounded())
        )
        let minimumVisibilityNanoseconds = Int64(minimumVisibilityNanoseconds)
        guard elapsedNanoseconds < minimumVisibilityNanoseconds else {
            return 0
        }

        return UInt64(minimumVisibilityNanoseconds - elapsedNanoseconds)
    }
}
