import Foundation
import Testing
import TOMLKit
@testable import VoicePi

@MainActor
struct DictationOptimizationsIntegrationTests {
    @Test
    func legacyTomlWithoutNewPreferenceKeysDecodesWithSafeDefaults() throws {
        let legacyTOML = """
        [app]
        language = "zh-CN"
        interface_theme = "system"

        [asr]
        backend = "appleSpeech"

        [asr.remote]
        base_url = ""
        api_key = ""
        model = ""
        prompt = ""
        volcengine_app_id = ""

        [text]
        post_processing_mode = "refinement"
        translation_provider = "appleTranslate"
        refinement_provider = "llm"
        target_language = "en-US"

        [llm]
        base_url = ""
        api_key = ""
        model = ""
        refinement_prompt = ""
        enable_thinking = false

        [hotkeys.activation]
        key_codes = [35]
        modifier_flags = 262144

        [hotkeys.cancel]
        key_codes = [47]
        modifier_flags = 262144

        [hotkeys.mode_cycle]
        key_codes = []
        modifier_flags = 0

        [hotkeys.processor]
        key_codes = []
        modifier_flags = 0

        [hotkeys.prompt_cycle]
        key_codes = []
        modifier_flags = 0

        [history]
        enabled = true
        store_text = true
        directory = "history"

        [paths]
        user_prompt = "user-prompt.txt"
        user_prompts_directory = "prompts"
        dictionary = "dictionary.json"
        dictionary_suggestions = "dictionary-suggestions.json"
        processors = "processors.json"
        prompt_workspace = "prompt-workspace.json"
        """

        let decoded = try TOMLDecoder().decode(VoicePiFileConfiguration.self, from: legacyTOML)
        #expect(decoded.app.preferredMicrophoneUID == "")
        #expect(decoded.app.preferredMicrophoneName == "")
        #expect(decoded.app.muteAudioWhileRecording == false)
        #expect(decoded.app.pressReturnAfterPaste == false)
        #expect(decoded.asr.sendWindowContext == true)
        #expect(decoded.text.spaceBetweenCJKAndLatin == true)
        #expect(decoded.hotkeys.triggerMode == .tap)
    }

    @Test
    func appModelPersistsAndReloadsNewDictationPreferences() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoicePiTests.DictationPrefs.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let defaults = UserDefaults(suiteName: "VoicePiTests.DictationPrefs.\(UUID().uuidString)")!
        let configStore = VoicePiConfigStore(paths: VoicePiConfigPaths(rootDirectoryURL: rootURL))
        let model = AppModel(defaults: defaults, configStore: configStore)

        model.setActivationTriggerMode(.hold)
        model.setSendWindowContext(false)
        model.setSpaceBetweenCJKAndLatin(false)
        model.setMuteAudioWhileRecording(true)
        model.setPressReturnAfterPaste(true)
        model.setPreferredMicrophone(uid: "mic-uid-1", name: "Studio Mic")

        let reloaded = AppModel(defaults: defaults, configStore: configStore)
        #expect(reloaded.activationTriggerMode == .hold)
        #expect(reloaded.sendWindowContext == false)
        #expect(reloaded.spaceBetweenCJKAndLatin == false)
        #expect(reloaded.muteAudioWhileRecording == true)
        #expect(reloaded.pressReturnAfterPaste == true)
        #expect(reloaded.preferredMicrophoneUID == "mic-uid-1")
        #expect(reloaded.preferredMicrophoneName == "Studio Mic")
    }

    @Test
    func transcriptFormattingHonorsCJKSpacingPreference() {
        #expect(
            AppController.formatTranscriptForOutput(
                "在GitHub上发布Swift6版本",
                spaceBetweenCJKAndLatin: true
            ) == "在 GitHub 上发布 Swift6 版本"
        )
        #expect(
            AppController.formatTranscriptForOutput(
                "在GitHub上发布Swift6版本",
                spaceBetweenCJKAndLatin: false
            ) == "在GitHub上发布Swift6版本"
        )
    }

    @Test
    func appControllerDeliveryRouteHonorsSecureInputAndAppSwitch() {
        #expect(
            AppController.transcriptDeliveryRoute(
                for: "hello",
                targetInspection: .editable,
                isSecureEventInputEnabled: true,
                expectedApplicationPID: 42,
                currentApplicationPID: 42
            ) == .fallbackPanel
        )
        #expect(
            AppController.transcriptDeliveryRoute(
                for: "hello",
                targetInspection: .editable,
                isSecureEventInputEnabled: false,
                expectedApplicationPID: 42,
                currentApplicationPID: 99
            ) == .fallbackPanel
        )
        #expect(
            AppController.transcriptDeliveryRoute(
                for: "hello",
                targetInspection: .editable,
                isSecureEventInputEnabled: false,
                expectedApplicationPID: 42,
                currentApplicationPID: 42
            ) == .injectableTarget
        )
    }

    @Test
    func statusBarReflectsTriggerModeAndExposesMicrophoneAndDictationSubmenus() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoicePiTests.StatusBarDictation.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let defaults = UserDefaults(suiteName: "VoicePiTests.StatusBarDictation.\(UUID().uuidString)")!
        let configStore = VoicePiConfigStore(paths: VoicePiConfigPaths(rootDirectoryURL: rootURL))
        let model = AppModel(defaults: defaults, configStore: configStore)
        let statusBar = StatusBarController(model: model)

        #expect(statusBar.microphoneMenu != nil)
        #expect(statusBar.dictationMenu != nil)
        #expect(statusBar.shortcutMenuTitle().contains("Press "))

        model.setActivationTriggerMode(.hold)
        #expect(statusBar.shortcutMenuTitle().contains("Hold "))

        model.setActivationTriggerMode(.doubleTap)
        #expect(statusBar.shortcutMenuTitle().contains("Double-Tap "))
    }
}
