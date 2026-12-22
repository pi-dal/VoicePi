import Foundation

struct VoicePiFileConfiguration: Codable, Equatable {
    var app: AppSection
    var asr: ASRSection
    var text: TextSection
    var llm: LLMSection
    var hotkeys: HotkeysSection
    var history: HistorySection
    var paths: PathsSection

    init(
        app: AppSection = .init(),
        asr: ASRSection = .init(),
        text: TextSection = .init(),
        llm: LLMSection = .init(),
        hotkeys: HotkeysSection = .init(),
        history: HistorySection = .init(),
        paths: PathsSection = .init()
    ) {
        self.app = app
        self.asr = asr
        self.text = text
        self.llm = llm
        self.hotkeys = hotkeys
        self.history = history
        self.paths = paths
    }

    struct AppSection: Codable, Equatable {
        var language: SupportedLanguage
        var interfaceTheme: InterfaceTheme
        var preferredMicrophoneUID: String
        var preferredMicrophoneName: String
        var muteAudioWhileRecording: Bool
        var pressReturnAfterPaste: Bool

        init(
            language: SupportedLanguage = .simplifiedChinese,
            interfaceTheme: InterfaceTheme = .system,
            preferredMicrophoneUID: String = "",
            preferredMicrophoneName: String = "",
            muteAudioWhileRecording: Bool = false,
            pressReturnAfterPaste: Bool = false
        ) {
            self.language = language
            self.interfaceTheme = interfaceTheme
            self.preferredMicrophoneUID = preferredMicrophoneUID
            self.preferredMicrophoneName = preferredMicrophoneName
            self.muteAudioWhileRecording = muteAudioWhileRecording
            self.pressReturnAfterPaste = pressReturnAfterPaste
        }

        private enum CodingKeys: String, CodingKey {
            case language
            case interfaceTheme = "interface_theme"
            case preferredMicrophoneUID = "preferred_microphone_uid"
            case preferredMicrophoneName = "preferred_microphone_name"
            case muteAudioWhileRecording = "mute_audio_while_recording"
            case pressReturnAfterPaste = "press_return_after_paste"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.language = try container.decodeIfPresent(SupportedLanguage.self, forKey: .language) ?? .simplifiedChinese
            self.interfaceTheme = try container.decodeIfPresent(InterfaceTheme.self, forKey: .interfaceTheme) ?? .system
            self.preferredMicrophoneUID = try container.decodeIfPresent(String.self, forKey: .preferredMicrophoneUID) ?? ""
            self.preferredMicrophoneName = try container.decodeIfPresent(String.self, forKey: .preferredMicrophoneName) ?? ""
            self.muteAudioWhileRecording = try container.decodeIfPresent(Bool.self, forKey: .muteAudioWhileRecording) ?? false
            self.pressReturnAfterPaste = try container.decodeIfPresent(Bool.self, forKey: .pressReturnAfterPaste) ?? false
        }
    }

    struct ASRSection: Codable, Equatable {
        var backend: ASRBackend
        var remote: RemoteASRSection
        var sendWindowContext: Bool

        init(
            backend: ASRBackend = .appleSpeech,
            remote: RemoteASRSection = .init(),
            sendWindowContext: Bool = true
        ) {
            self.backend = backend
            self.remote = remote
            self.sendWindowContext = sendWindowContext
        }

        private enum CodingKeys: String, CodingKey {
            case backend
            case remote
            case sendWindowContext = "send_window_context"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.backend = try container.decodeIfPresent(ASRBackend.self, forKey: .backend) ?? .appleSpeech
            self.remote = try container.decodeIfPresent(RemoteASRSection.self, forKey: .remote) ?? .init()
            self.sendWindowContext = try container.decodeIfPresent(Bool.self, forKey: .sendWindowContext) ?? true
        }
    }

    struct RemoteASRSection: Codable, Equatable {
        var baseURL: String
        var apiKey: String
        var model: String
        var prompt: String
        var volcengineAppID: String

        init(
            baseURL: String = "",
            apiKey: String = "",
            model: String = "",
            prompt: String = "",
            volcengineAppID: String = ""
        ) {
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.model = model
            self.prompt = prompt
            self.volcengineAppID = volcengineAppID
        }

        private enum CodingKeys: String, CodingKey {
            case baseURL = "base_url"
            case apiKey = "api_key"
            case model
            case prompt
            case volcengineAppID = "volcengine_app_id"
        }
    }

    struct TextSection: Codable, Equatable {
        var postProcessingMode: PostProcessingMode
        var translationProvider: TranslationProvider
        var refinementProvider: RefinementProvider
        var targetLanguage: SupportedLanguage
        var spaceBetweenCJKAndLatin: Bool

        init(
            postProcessingMode: PostProcessingMode = .refinement,
            translationProvider: TranslationProvider = .appleTranslate,
            refinementProvider: RefinementProvider = .llm,
            targetLanguage: SupportedLanguage = .english,
            spaceBetweenCJKAndLatin: Bool = true
        ) {
            self.postProcessingMode = postProcessingMode
            self.translationProvider = translationProvider
            self.refinementProvider = refinementProvider
            self.targetLanguage = targetLanguage
            self.spaceBetweenCJKAndLatin = spaceBetweenCJKAndLatin
        }

        private enum CodingKeys: String, CodingKey {
            case postProcessingMode = "post_processing_mode"
            case translationProvider = "translation_provider"
            case refinementProvider = "refinement_provider"
            case targetLanguage = "target_language"
            case spaceBetweenCJKAndLatin = "space_between_cjk_and_latin"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.postProcessingMode = try container.decodeIfPresent(PostProcessingMode.self, forKey: .postProcessingMode) ?? .refinement
            self.translationProvider = try container.decodeIfPresent(TranslationProvider.self, forKey: .translationProvider) ?? .appleTranslate
            self.refinementProvider = try container.decodeIfPresent(RefinementProvider.self, forKey: .refinementProvider) ?? .llm
            self.targetLanguage = try container.decodeIfPresent(SupportedLanguage.self, forKey: .targetLanguage) ?? .english
            self.spaceBetweenCJKAndLatin = try container.decodeIfPresent(Bool.self, forKey: .spaceBetweenCJKAndLatin) ?? true
        }
    }

    struct LLMSection: Codable, Equatable {
        var baseURL: String
        var apiKey: String
        var model: String
        var refinementPrompt: String
        var enableThinking: Bool

        init(
            baseURL: String = "",
            apiKey: String = "",
            model: String = "",
            refinementPrompt: String = "",
            enableThinking: Bool = false
        ) {
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.model = model
            self.refinementPrompt = refinementPrompt
            self.enableThinking = enableThinking
        }

        private enum CodingKeys: String, CodingKey {
            case baseURL = "base_url"
            case apiKey = "api_key"
            case model
            case refinementPrompt = "refinement_prompt"
            case enableThinking = "enable_thinking"
        }
    }

    struct HotkeysSection: Codable, Equatable {
        var activation: ShortcutSection
        var cancel: ShortcutSection
        var modeCycle: ShortcutSection
        var processor: ShortcutSection
        var promptCycle: ShortcutSection
        var triggerMode: ActivationTriggerMode

        init(
            activation: ShortcutSection = .init(keyCodes: [35], modifierFlags: 262_144),
            cancel: ShortcutSection = .init(keyCodes: [47], modifierFlags: 262_144),
            modeCycle: ShortcutSection = .init(),
            processor: ShortcutSection = .init(),
            promptCycle: ShortcutSection = .init(),
            triggerMode: ActivationTriggerMode = .tap
        ) {
            self.activation = activation
            self.cancel = cancel
            self.modeCycle = modeCycle
            self.processor = processor
            self.promptCycle = promptCycle
            self.triggerMode = triggerMode
        }

        private enum CodingKeys: String, CodingKey {
            case activation
            case cancel
            case modeCycle = "mode_cycle"
            case processor
            case promptCycle = "prompt_cycle"
            case triggerMode = "trigger_mode"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.activation = try container.decodeIfPresent(ShortcutSection.self, forKey: .activation) ?? .init(keyCodes: [35], modifierFlags: 262_144)
            self.cancel = try container.decodeIfPresent(ShortcutSection.self, forKey: .cancel) ?? .init(keyCodes: [47], modifierFlags: 262_144)
            self.modeCycle = try container.decodeIfPresent(ShortcutSection.self, forKey: .modeCycle) ?? .init()
            self.processor = try container.decodeIfPresent(ShortcutSection.self, forKey: .processor) ?? .init()
            self.promptCycle = try container.decodeIfPresent(ShortcutSection.self, forKey: .promptCycle) ?? .init()
            self.triggerMode = try container.decodeIfPresent(ActivationTriggerMode.self, forKey: .triggerMode) ?? .tap
        }
    }

    struct ShortcutSection: Codable, Equatable {
        var keyCodes: [UInt16]
        var modifierFlags: UInt

        init(
            keyCodes: [UInt16] = [],
            modifierFlags: UInt = 0
        ) {
            self.keyCodes = keyCodes
            self.modifierFlags = modifierFlags
        }

        private enum CodingKeys: String, CodingKey {
            case keyCodes = "key_codes"
            case modifierFlags = "modifier_flags"
        }
    }

    struct HistorySection: Codable, Equatable {
        var enabled: Bool
        var storeText: Bool
        var directory: String

        init(
            enabled: Bool = true,
            storeText: Bool = true,
            directory: String = "history"
        ) {
            self.enabled = enabled
            self.storeText = storeText
            self.directory = directory
        }

        private enum CodingKeys: String, CodingKey {
            case enabled
            case storeText = "store_text"
            case directory
        }
    }

    struct PathsSection: Codable, Equatable {
        var userPrompt: String
        var userPromptsDirectory: String
        var dictionary: String
        var dictionarySuggestions: String
        var processors: String
        var promptWorkspace: String

        init(
            userPrompt: String = "user-prompt.txt",
            userPromptsDirectory: String = "prompts",
            dictionary: String = "dictionary.json",
            dictionarySuggestions: String = "dictionary-suggestions.json",
            processors: String = "processors.json",
            promptWorkspace: String = "prompt-workspace.json"
        ) {
            self.userPrompt = userPrompt
            self.userPromptsDirectory = userPromptsDirectory
            self.dictionary = dictionary
            self.dictionarySuggestions = dictionarySuggestions
            self.processors = processors
            self.promptWorkspace = promptWorkspace
        }

        private enum CodingKeys: String, CodingKey {
            case userPrompt = "user_prompt"
            case userPromptsDirectory = "user_prompts_directory"
            case dictionary
            case dictionarySuggestions = "dictionary_suggestions"
            case processors
            case promptWorkspace = "prompt_workspace"
        }
    }
}
