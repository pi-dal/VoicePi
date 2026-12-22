import Foundation

@MainActor
extension AppModel {
    func setActivationTriggerMode(_ mode: ActivationTriggerMode) {
        activationTriggerMode = mode
    }

    func setSendWindowContext(_ enabled: Bool) {
        sendWindowContext = enabled
    }

    func setSpaceBetweenCJKAndLatin(_ enabled: Bool) {
        spaceBetweenCJKAndLatin = enabled
    }

    func setMuteAudioWhileRecording(_ enabled: Bool) {
        muteAudioWhileRecording = enabled
    }

    func setPressReturnAfterPaste(_ enabled: Bool) {
        pressReturnAfterPaste = enabled
    }

    func setPreferredMicrophone(uid: String, name: String) {
        let trimmedUID = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let uidChanged = preferredMicrophoneUID != trimmedUID
        let nameChanged = preferredMicrophoneName != trimmedName
        guard uidChanged || nameChanged else { return }

        setPreferredMicrophoneState(uid: trimmedUID, name: trimmedName)
        persistFileConfiguration {
            $0.app.preferredMicrophoneUID = trimmedUID
            $0.app.preferredMicrophoneName = trimmedName
        }
    }

    func applyDictationPreferences(from configuration: VoicePiFileConfiguration) {
        if activationTriggerMode != configuration.hotkeys.triggerMode {
            activationTriggerMode = configuration.hotkeys.triggerMode
        }
        if sendWindowContext != configuration.asr.sendWindowContext {
            sendWindowContext = configuration.asr.sendWindowContext
        }
        if spaceBetweenCJKAndLatin != configuration.text.spaceBetweenCJKAndLatin {
            spaceBetweenCJKAndLatin = configuration.text.spaceBetweenCJKAndLatin
        }
        if muteAudioWhileRecording != configuration.app.muteAudioWhileRecording {
            muteAudioWhileRecording = configuration.app.muteAudioWhileRecording
        }
        if pressReturnAfterPaste != configuration.app.pressReturnAfterPaste {
            pressReturnAfterPaste = configuration.app.pressReturnAfterPaste
        }
        if preferredMicrophoneUID != configuration.app.preferredMicrophoneUID {
            preferredMicrophoneUID = configuration.app.preferredMicrophoneUID
        }
        if preferredMicrophoneName != configuration.app.preferredMicrophoneName {
            preferredMicrophoneName = configuration.app.preferredMicrophoneName
        }
    }
}
