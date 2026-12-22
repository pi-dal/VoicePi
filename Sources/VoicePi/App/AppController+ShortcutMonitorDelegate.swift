import AppKit
import AppUpdater
import AVFoundation
import ApplicationServices
import Combine
import Foundation
import Speech

extension AppController: ShortcutMonitorDelegate {
    nonisolated func shortcutMonitorDidPress() {
        Task { @MainActor [weak self] in
            self?.handleActivationShortcutPress()
        }
    }

    nonisolated func shortcutMonitorDidRelease() {
        Task { @MainActor [weak self] in
            self?.handleActivationShortcutRelease()
        }
    }
}

@MainActor
extension AppController {
    func handleActivationShortcutPress(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if model.activationTriggerMode == .tap {
            beginRecording()
            return
        }

        let isSessionActive = isStartingRecording || speechRecorder.isRecording || isProcessingRelease
        let action = activationTriggerStateMachine.handlePress(
            isSessionActive: isSessionActive,
            now: now
        )
        applyActivationTriggerAction(action)
    }

    func handleActivationShortcutRelease(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if model.activationTriggerMode == .tap {
            _ = Self.releaseAction(
                shortcut: model.activationShortcut,
                isRecording: speechRecorder.isRecording,
                isStartingRecording: isStartingRecording,
                isProcessingRelease: isProcessingRelease
            )
            return
        }

        let isListening = isStartingRecording || speechRecorder.isRecording
        let action = activationTriggerStateMachine.handleRelease(
            isSessionActive: isListening,
            now: now
        )
        applyActivationTriggerAction(action)
    }

    private func applyActivationTriggerAction(_ action: ActivationTriggerAction) {
        switch action {
        case .none:
            return
        case .start:
            beginRecording()
        case .stop:
            if isProcessingRelease {
                cancelProcessingAndHideOverlay()
            } else {
                endRecordingAndInject()
            }
        case .discardListening:
            // Only discard an active listening/startup session; never throw away a finishing dictation.
            guard isStartingRecording || speechRecorder.isRecording, !isProcessingRelease else {
                return
            }
            cancelCurrentRecordingAndHideOverlay()
        }
    }
}
