import AppKit
import Foundation

extension AppController {
    static func recentInsertionAutoReviewPresentationDecision(
        selectedRange: NSRange,
        textValue: String?
    ) -> RecentInsertionAutoReviewPresentationDecision {
        guard let textValue, !textValue.isEmpty else {
            return .presentReviewPanel
        }

        let fullRange = NSRange(location: 0, length: textValue.utf16.count)
        return NSEqualRanges(selectedRange, fullRange) ? .deferToCallToAction : .presentReviewPanel
    }

    static func selectionRewritePresentationDecision(
        hasRecentInsertionMatch: Bool
    ) -> SelectionRewritePresentationDecision {
        hasRecentInsertionMatch
            ? .presentRecentInsertionReviewPanel
            : .presentFreshReviewPanel
    }

    static func resultReviewSourceText(for session: RefinementReviewSession) -> String {
        let normalizedSessionSource = ExternalProcessorOutputSanitizer.sanitize(session.regenerateSourceText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedSessionSource.isEmpty {
            return normalizedSessionSource
        }

        let normalizedSelectionText = ExternalProcessorOutputSanitizer.sanitize(
            session.selectionAnchor.selectedText
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedSelectionText.isEmpty {
            return normalizedSelectionText
        }

        return ExternalProcessorOutputSanitizer.sanitize(session.rawTranscript)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func didRefinementReviewRegenerateSucceed(
        refinementProvider: RefinementProvider,
        sourceText: String,
        previousResultText: String? = nil,
        regeneratedText: String,
        didExternalProcessorSucceed: Bool
    ) -> Bool {
        resultReviewRegenerateOutcome(
            refinementProvider: refinementProvider,
            sourceText: sourceText,
            previousResultText: previousResultText,
            regeneratedText: regeneratedText,
            didExternalProcessorSucceed: didExternalProcessorSucceed
        ) != .failed
    }

    static func resultReviewRegenerateOutcome(
        refinementProvider: RefinementProvider,
        sourceText: String,
        previousResultText: String? = nil,
        regeneratedText: String,
        didExternalProcessorSucceed: Bool
    ) -> ResultReviewRegenerateOutcome {
        let sanitizedRegeneratedText = ExternalProcessorOutputSanitizer.sanitize(regeneratedText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedRegeneratedText.isEmpty else {
            return .failed
        }

        switch refinementProvider {
        case .externalProcessor:
            return didExternalProcessorSucceed ? .applyRegeneratedText : .failed
        case .llm:
            let normalizedSourceText = ExternalProcessorOutputSanitizer.sanitize(sourceText)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard sanitizedRegeneratedText == normalizedSourceText else {
                return .applyRegeneratedText
            }
            let normalizedPreviousResultText = ExternalProcessorOutputSanitizer.sanitize(
                previousResultText ?? ""
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedPreviousResultText.isEmpty,
                  normalizedPreviousResultText != normalizedSourceText else {
                return .applyRegeneratedText
            }
            return .keepPreviousResult
        }
    }

    static func updatedResultReviewPromptSelection(
        selectedPromptPresetID: String,
        selectedPromptTitle: String,
        pendingPromptPresetID: String?,
        pendingPromptTitle: String?,
        requestedPromptPresetID: String,
        requestedPromptTitle: String
    ) -> ResultReviewPromptSelectionState {
        let normalizedSelectedPromptPresetID = normalizedResultReviewPromptPresetID(selectedPromptPresetID)
        let normalizedSelectedPromptTitle = normalizedResultReviewPromptTitle(
            selectedPromptTitle,
            fallback: PromptPreset.builtInDefault.title
        )
        let normalizedPendingPromptPresetID = normalizedResultReviewPromptPresetID(
            pendingPromptPresetID
        )
        let normalizedPendingPromptTitle = normalizedResultReviewPromptTitle(
            pendingPromptTitle,
            fallback: normalizedSelectedPromptTitle
        )
        let normalizedRequestedPromptPresetID = normalizedResultReviewPromptPresetID(requestedPromptPresetID)
        let normalizedRequestedPromptTitle = normalizedResultReviewPromptTitle(
            requestedPromptTitle,
            fallback: normalizedSelectedPromptTitle
        )

        if normalizedRequestedPromptPresetID == normalizedSelectedPromptPresetID {
            return ResultReviewPromptSelectionState(
                selectedPromptPresetID: normalizedSelectedPromptPresetID,
                selectedPromptTitle: normalizedSelectedPromptTitle,
                pendingPromptPresetID: nil,
                pendingPromptTitle: nil
            )
        }

        if normalizedRequestedPromptPresetID == normalizedPendingPromptPresetID {
            return ResultReviewPromptSelectionState(
                selectedPromptPresetID: normalizedSelectedPromptPresetID,
                selectedPromptTitle: normalizedSelectedPromptTitle,
                pendingPromptPresetID: normalizedPendingPromptPresetID,
                pendingPromptTitle: normalizedPendingPromptTitle
            )
        }

        return ResultReviewPromptSelectionState(
            selectedPromptPresetID: normalizedSelectedPromptPresetID,
            selectedPromptTitle: normalizedSelectedPromptTitle,
            pendingPromptPresetID: normalizedRequestedPromptPresetID,
            pendingPromptTitle: normalizedRequestedPromptTitle
        )
    }

    static func committedResultReviewPromptSelectionAfterRegenerateSuccess(
        selectedPromptPresetID: String,
        selectedPromptTitle: String,
        pendingPromptPresetID: String?,
        pendingPromptTitle: String?
    ) -> ResultReviewPromptSelectionState {
        let normalizedSelectedPromptPresetID = normalizedResultReviewPromptPresetID(selectedPromptPresetID)
        let normalizedSelectedPromptTitle = normalizedResultReviewPromptTitle(
            selectedPromptTitle,
            fallback: PromptPreset.builtInDefault.title
        )
        let normalizedPendingPromptPresetID = normalizedResultReviewPromptPresetID(
            pendingPromptPresetID
        )

        guard let normalizedPendingPromptPresetID else {
            return ResultReviewPromptSelectionState(
                selectedPromptPresetID: normalizedSelectedPromptPresetID,
                selectedPromptTitle: normalizedSelectedPromptTitle,
                pendingPromptPresetID: nil,
                pendingPromptTitle: nil
            )
        }

        return ResultReviewPromptSelectionState(
            selectedPromptPresetID: normalizedPendingPromptPresetID,
            selectedPromptTitle: normalizedResultReviewPromptTitle(
                pendingPromptTitle,
                fallback: normalizedSelectedPromptTitle
            ),
            pendingPromptPresetID: nil,
            pendingPromptTitle: nil
        )
    }

    static func canPresentResultReviewPanel(
        refinementProvider: RefinementProvider,
        postProcessingMode: PostProcessingMode,
        llmConfigurationIsConfigured: Bool,
        didExternalProcessorSucceed: Bool,
        processedText: String
    ) -> Bool {
        guard shouldPresentResultReviewPanel(
            refinementProvider: refinementProvider,
            postProcessingMode: postProcessingMode
        ) else {
            return false
        }

        let sanitizedOutput = ExternalProcessorOutputSanitizer.sanitize(processedText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedOutput.isEmpty else { return false }

        guard canEnterRefinementReviewFlow(
            refinementProvider: refinementProvider,
            llmConfigurationIsConfigured: llmConfigurationIsConfigured
        ) else {
            return false
        }

        switch refinementProvider {
        case .externalProcessor:
            return didExternalProcessorSucceed
        case .llm:
            return true
        }
    }

    static func canEnterRefinementReviewFlow(
        refinementProvider: RefinementProvider,
        llmConfigurationIsConfigured: Bool
    ) -> Bool {
        switch refinementProvider {
        case .externalProcessor:
            return true
        case .llm:
            return llmConfigurationIsConfigured
        }
    }

    static func resultReviewInsertionTargetSnapshot(
        capturedTargetSnapshot: EditableTextTargetSnapshot?,
        currentTargetSnapshot: EditableTextTargetSnapshot
    ) -> EditableTextTargetSnapshot {
        capturedTargetSnapshot ?? currentTargetSnapshot
    }

    static func resultReviewInsertionSourceApplicationBundleID(
        capturedSourceApplicationBundleID: String?,
        currentFrontmostApplicationBundleID: String?,
        targetIdentifier: String? = nil,
        voicePiBundleID: String? = Bundle.main.bundleIdentifier
    ) -> String? {
        let capturedBundleID = capturedSourceApplicationBundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let capturedBundleID, !capturedBundleID.isEmpty {
            return capturedBundleID
        }

        let currentBundleID = currentFrontmostApplicationBundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedVoicePiBundleID = voicePiBundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let currentBundleID, !currentBundleID.isEmpty, currentBundleID != normalizedVoicePiBundleID {
            return currentBundleID
        }

        if let targetProcessIdentifier = resultReviewTargetProcessIdentifier(targetIdentifier),
           let targetApplication = NSRunningApplication(processIdentifier: targetProcessIdentifier),
           !targetApplication.isTerminated {
            let targetBundleID = targetApplication.bundleIdentifier?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let targetBundleID, !targetBundleID.isEmpty {
                return targetBundleID
            }
        }

        return nil
    }

    static func resultReviewSelectionMatchesAnchor(
        _ snapshot: EditableTextTargetSnapshot,
        selectionAnchor: ResultReviewSelectionAnchor
    ) -> Bool {
        guard snapshot.inspection == .editable else {
            return false
        }

        if let anchorTargetIdentifier = selectionAnchor.targetIdentifier {
            guard snapshot.targetIdentifier == anchorTargetIdentifier else {
                return false
            }
        }

        let normalizedAnchorText = ExternalProcessorOutputSanitizer.sanitize(selectionAnchor.selectedText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedAnchorText.isEmpty else {
            return false
        }

        let normalizedSelectedText = ExternalProcessorOutputSanitizer.sanitize(snapshot.selectedText ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSelectedText.isEmpty else {
            // Some editors expose selection range but not selected text after focus switches.
            guard let currentSelectedRange = snapshot.selectedTextRange else {
                return false
            }
            return currentSelectedRange == selectionAnchor.selectedRange
        }

        return normalizedSelectedText == normalizedAnchorText
    }

    static func resultReviewTargetProcessIdentifier(
        _ targetIdentifier: String?
    ) -> pid_t? {
        guard let targetIdentifier else { return nil }
        let trimmedTargetIdentifier = targetIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTargetIdentifier.isEmpty else { return nil }
        guard let processComponent = trimmedTargetIdentifier
            .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            .first else {
            return nil
        }
        guard let processID = Int32(processComponent), processID > 0 else {
            return nil
        }
        return pid_t(processID)
    }

    static func normalizedResultReviewPromptPresetID(_ presetID: String?) -> String? {
        guard let presetID else { return nil }
        let trimmed = presetID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func normalizedResultReviewPromptPresetID(_ presetID: String) -> String {
        normalizedResultReviewPromptPresetID(Optional(presetID)) ?? PromptPreset.builtInDefaultID
    }

    static func normalizedResultReviewPromptTitle(_ title: String?, fallback: String) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return fallback
        }
        return trimmed
    }

    static func realtimeStopResolution(
        backend: ASRBackend,
        isRealtimeStreamingReady: Bool,
        degradedToBatchFallback: Bool,
        hasRecordedAudio: Bool,
        localFallback: String
    ) -> RealtimeStopResolution {
        guard backend.usesRealtimeStreaming else {
            return .batchFallback
        }

        if degradedToBatchFallback {
            return hasRecordedAudio || !localFallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .batchFallback
                : .silentCancel
        }

        if isRealtimeStreamingReady {
            return .realtimeFinalization
        }

        return hasRecordedAudio || !localFallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .batchFallback
            : .silentCancel
    }
}
