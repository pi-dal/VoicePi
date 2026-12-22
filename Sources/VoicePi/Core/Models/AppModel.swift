import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation
import VoicePiCore

@MainActor
final class AppModel: ObservableObject {
    enum Keys {
        static let selectedLanguage = "selectedLanguage"
        static let llmEnabled = "llmEnabled"
        static let llmConfig = "llmConfig"
        static let promptSettings = "promptSettings"
        static let promptWorkspace = "promptWorkspace"
        static let postProcessingMode = "postProcessingMode"
        static let translationProvider = "translationProvider"
        static let refinementProvider = "refinementProvider"
        static let externalProcessorEntries = "externalProcessorEntries"
        static let selectedExternalProcessorEntryID = "selectedExternalProcessorEntryID"
        static let targetLanguage = "targetLanguage"
        static let activationShortcut = "activationShortcut"
        static let cancelShortcut = "cancelShortcut"
        static let modeCycleShortcut = "modeCycleShortcut"
        static let processorShortcut = "processorShortcut"
        static let promptCycleShortcut = "promptCycleShortcut"
        static let asrBackend = "asrBackend"
        static let remoteASRConfig = "remoteASRConfig"
        static let interfaceTheme = "interfaceTheme"
    }

    @Published var selectedLanguage: SupportedLanguage {
        didSet {
            guard !isApplyingPersistedState, oldValue != selectedLanguage else { return }
            persistFileConfiguration { $0.app.language = selectedLanguage }
        }
    }

    @Published var llmConfiguration: LLMConfiguration {
        didSet {
            guard !isApplyingPersistedState, oldValue != llmConfiguration else { return }
            persistConfiguration(refinementPromptChanged: oldValue.refinementPrompt != llmConfiguration.refinementPrompt)
        }
    }

    @Published var promptWorkspace: PromptWorkspaceSettings {
        didSet {
            if oldValue.userPresets != promptWorkspace.userPresets {
                cachedOrderedPromptCyclePresets = nil
            }
            guard !isApplyingPersistedState, oldValue != promptWorkspace else { return }
            persistPromptWorkspace(userPresetsChanged: oldValue.userPresets != promptWorkspace.userPresets)
        }
    }

    @Published var postProcessingMode: PostProcessingMode {
        didSet {
            guard !isApplyingPersistedState, oldValue != postProcessingMode else { return }
            persistFileConfiguration { $0.text.postProcessingMode = postProcessingMode }
        }
    }

    @Published var translationProvider: TranslationProvider {
        didSet {
            guard !isApplyingPersistedState, oldValue != translationProvider else { return }
            persistFileConfiguration { $0.text.translationProvider = translationProvider }
        }
    }

    @Published var refinementProvider: RefinementProvider {
        didSet {
            guard !isApplyingPersistedState, oldValue != refinementProvider else { return }
            persistFileConfiguration { $0.text.refinementProvider = refinementProvider }
        }
    }

    @Published var externalProcessorEntries: [ExternalProcessorEntry] {
        didSet {
            guard !isApplyingPersistedState, oldValue != externalProcessorEntries else { return }
            persistExternalProcessorEntries()
        }
    }

    @Published var selectedExternalProcessorEntryID: UUID? {
        didSet {
            guard !isApplyingPersistedState, oldValue != selectedExternalProcessorEntryID else { return }
            persistSelectedExternalProcessorEntryID()
        }
    }

    @Published var targetLanguage: SupportedLanguage {
        didSet {
            guard !isApplyingPersistedState, oldValue != targetLanguage else { return }
            persistFileConfiguration { $0.text.targetLanguage = targetLanguage }
        }
    }

    @Published var activationShortcut: ActivationShortcut {
        didSet {
            guard !isApplyingPersistedState, oldValue != activationShortcut else { return }
            persistActivationShortcut()
        }
    }

    @Published var modeCycleShortcut: ActivationShortcut {
        didSet {
            guard !isApplyingPersistedState, oldValue != modeCycleShortcut else { return }
            persistModeCycleShortcut()
        }
    }

    @Published var cancelShortcut: ActivationShortcut {
        didSet {
            guard !isApplyingPersistedState, oldValue != cancelShortcut else { return }
            persistCancelShortcut()
        }
    }

    @Published var processorShortcut: ActivationShortcut {
        didSet {
            guard !isApplyingPersistedState, oldValue != processorShortcut else { return }
            persistProcessorShortcut()
        }
    }

    @Published var promptCycleShortcut: ActivationShortcut {
        didSet {
            guard !isApplyingPersistedState, oldValue != promptCycleShortcut else { return }
            persistPromptCycleShortcut()
        }
    }

    @Published var asrBackend: ASRBackend {
        didSet {
            guard !isApplyingPersistedState, oldValue != asrBackend else { return }
            persistFileConfiguration { $0.asr.backend = asrBackend }
        }
    }

    @Published var remoteASRConfiguration: RemoteASRConfiguration {
        didSet {
            guard !isApplyingPersistedState, oldValue != remoteASRConfiguration else { return }
            persistRemoteASRConfiguration()
        }
    }

    @Published var interfaceTheme: InterfaceTheme {
        didSet {
            guard !isApplyingPersistedState, oldValue != interfaceTheme else { return }
            persistFileConfiguration { $0.app.interfaceTheme = interfaceTheme }
        }
    }

    @Published var activationTriggerMode: ActivationTriggerMode {
        didSet {
            guard !isApplyingPersistedState, oldValue != activationTriggerMode else { return }
            persistFileConfiguration { $0.hotkeys.triggerMode = activationTriggerMode }
        }
    }

    @Published var sendWindowContext: Bool {
        didSet {
            guard !isApplyingPersistedState, oldValue != sendWindowContext else { return }
            persistFileConfiguration { $0.asr.sendWindowContext = sendWindowContext }
        }
    }

    @Published var spaceBetweenCJKAndLatin: Bool {
        didSet {
            guard !isApplyingPersistedState, oldValue != spaceBetweenCJKAndLatin else { return }
            persistFileConfiguration { $0.text.spaceBetweenCJKAndLatin = spaceBetweenCJKAndLatin }
        }
    }

    @Published var muteAudioWhileRecording: Bool {
        didSet {
            guard !isApplyingPersistedState, oldValue != muteAudioWhileRecording else { return }
            persistFileConfiguration { $0.app.muteAudioWhileRecording = muteAudioWhileRecording }
        }
    }

    @Published var pressReturnAfterPaste: Bool {
        didSet {
            guard !isApplyingPersistedState, oldValue != pressReturnAfterPaste else { return }
            persistFileConfiguration { $0.app.pressReturnAfterPaste = pressReturnAfterPaste }
        }
    }

    @Published var preferredMicrophoneUID: String
    @Published var preferredMicrophoneName: String

    @Published var overlayState: OverlayState = .init()
    @Published var recordingState: RecordingState = .idle
    @Published var errorState: AppErrorState?
    @Published var isSettingsWindowPresented = false
    @Published var microphoneAuthorization: AuthorizationState = .unknown
    @Published var speechAuthorization: AuthorizationState = .unknown
    @Published var accessibilityAuthorization: AuthorizationState = .unknown
    @Published var inputMonitoringAuthorization: AuthorizationState = .unknown
    @Published var dictionaryEntries: [DictionaryEntry] = [] {
        didSet {
            cachedEnabledDictionaryEntries = nil
        }
    }
    @Published var dictionarySuggestions: [DictionarySuggestion] = []
    @Published var historyEntries: [HistoryEntry] = []

    let defaults: UserDefaults
    var dictionaryStore: DictionaryStoring?
    var historyStore: HistoryStoring?
    let sharedLexiconStore: SharedLexiconStore
    let configStore: VoicePiConfigStore
    var onLocalConfigWrite: (() -> Void)?
    let encoder = JSONEncoder()
    lazy var cachedPromptLibrary: PromptLibrary? = try? PromptLibrary.loadBundled()

    private let shouldManageDictionaryStore: Bool
    private let shouldManageHistoryStore: Bool
    private var fileConfiguration: VoicePiFileConfiguration
    private var managedDictionaryPaths: (URL, URL)?
    private var managedHistoryDirectoryURL: URL?
    private var isApplyingPersistedState = false
    private var cachedEnabledDictionaryEntries: [DictionaryEntry]?
    var cachedOrderedPromptCyclePresets: [PromptPreset]?
    var lastPersistedUserPrompt: String?

    init(
        defaults: UserDefaults = .standard,
        dictionaryStore: DictionaryStoring? = nil,
        historyStore: HistoryStoring? = nil,
        configStore: VoicePiConfigStore? = nil,
        configRootURL: URL? = nil
    ) {
        self.defaults = defaults
        self.shouldManageDictionaryStore = dictionaryStore == nil
        self.shouldManageHistoryStore = historyStore == nil

        if let configStore {
            self.configStore = configStore
        } else {
            let root = configRootURL ?? Self.defaultConfigRootURL(for: defaults)
            self.configStore = VoicePiConfigStore(
                paths: VoicePiConfigPaths(rootDirectoryURL: root)
            )
        }

        let migration = VoicePiLegacyMigration(
            defaults: defaults,
            configStore: self.configStore,
            legacyDictionaryStore: dictionaryStore,
            legacyHistoryStore: historyStore
        )
        do {
            try migration.runIfNeeded()
        } catch {
            print("VoicePi migration failed: \(error)")
        }

        let initialConfiguration: VoicePiFileConfiguration
        let loadedConfigurationSuccessfully: Bool
        do {
            initialConfiguration = try self.configStore.loadConfiguration()
            loadedConfigurationSuccessfully = true
        } catch {
            print("VoicePi config load failed, using defaults: \(error)")
            initialConfiguration = .init()
            loadedConfigurationSuccessfully = false
        }
        self.fileConfiguration = initialConfiguration

        let resolvedPaths = self.configStore.resolvedPaths(for: initialConfiguration)
        if let dictionaryStore {
            self.dictionaryStore = dictionaryStore
        } else {
            self.dictionaryStore = DictionaryStore(configPaths: resolvedPaths)
            self.managedDictionaryPaths = (resolvedPaths.dictionaryURL, resolvedPaths.dictionarySuggestionsURL)
        }
        if let historyStore {
            self.historyStore = historyStore
        } else {
            self.historyStore = HistoryStore(configPaths: resolvedPaths)
            self.managedHistoryDirectoryURL = resolvedPaths.historyDirectoryURL
        }
        // Shared lexicon: same directory as the macOS HistoryStore
        // (Application Support/VoicePi), so both platforms share the same schema.
        let lexiconDir = MacVoiceHistoryExtractor.sharedLexiconDirectory()
        self.sharedLexiconStore = SharedLexiconStore(directoryURL: lexiconDir)

        let initialPromptWorkspace = (try? self.configStore.loadPromptWorkspace(
            configuration: initialConfiguration,
            normalizeLegacyStorage: loadedConfigurationSuccessfully
        )) ?? .init()
        let processorDocument = (try? self.configStore.loadExternalProcessors(configuration: initialConfiguration)) ?? .init()
        let persistedUserPrompt = (try? self.configStore.loadUserPrompt(configuration: initialConfiguration))

        let loadedActivationShortcut = ActivationShortcut(
            keyCodes: initialConfiguration.hotkeys.activation.keyCodes,
            modifierFlagsRawValue: initialConfiguration.hotkeys.activation.modifierFlags
        )
        let loadedCancelShortcut = ActivationShortcut(
            keyCodes: initialConfiguration.hotkeys.cancel.keyCodes,
            modifierFlagsRawValue: initialConfiguration.hotkeys.cancel.modifierFlags
        )

        self.selectedLanguage = initialConfiguration.app.language
        self.llmConfiguration = .init(
            baseURL: initialConfiguration.llm.baseURL,
            apiKey: initialConfiguration.llm.apiKey,
            model: initialConfiguration.llm.model,
            refinementPrompt: {
                let fromFile = persistedUserPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return fromFile.isEmpty ? initialConfiguration.llm.refinementPrompt : fromFile
            }(),
            enableThinking: initialConfiguration.llm.enableThinking
        )
        self.promptWorkspace = initialPromptWorkspace
        self.postProcessingMode = initialConfiguration.text.postProcessingMode
        self.translationProvider = initialConfiguration.text.translationProvider
        self.refinementProvider = initialConfiguration.text.refinementProvider
        self.externalProcessorEntries = processorDocument.entries
        self.selectedExternalProcessorEntryID = processorDocument.selectedEntryID.flatMap(UUID.init(uuidString:))
        self.targetLanguage = initialConfiguration.text.targetLanguage
        self.activationShortcut = loadedActivationShortcut.isEmpty
            ? AppModel.defaultActivationShortcut(defaults: defaults)
            : loadedActivationShortcut
        self.modeCycleShortcut = ActivationShortcut(
            keyCodes: initialConfiguration.hotkeys.modeCycle.keyCodes,
            modifierFlagsRawValue: initialConfiguration.hotkeys.modeCycle.modifierFlags
        )
        self.cancelShortcut = loadedCancelShortcut.isEmpty
            ? AppModel.defaultCancelShortcut
            : loadedCancelShortcut
        self.processorShortcut = ActivationShortcut(
            keyCodes: initialConfiguration.hotkeys.processor.keyCodes,
            modifierFlagsRawValue: initialConfiguration.hotkeys.processor.modifierFlags
        )
        self.promptCycleShortcut = ActivationShortcut(
            keyCodes: initialConfiguration.hotkeys.promptCycle.keyCodes,
            modifierFlagsRawValue: initialConfiguration.hotkeys.promptCycle.modifierFlags
        )
        self.asrBackend = initialConfiguration.asr.backend
        self.remoteASRConfiguration = .init(
            baseURL: initialConfiguration.asr.remote.baseURL,
            apiKey: initialConfiguration.asr.remote.apiKey,
            model: initialConfiguration.asr.remote.model,
            prompt: initialConfiguration.asr.remote.prompt,
            volcengineAppID: initialConfiguration.asr.remote.volcengineAppID
        )
        self.interfaceTheme = initialConfiguration.app.interfaceTheme
        self.activationTriggerMode = initialConfiguration.hotkeys.triggerMode
        self.sendWindowContext = initialConfiguration.asr.sendWindowContext
        self.spaceBetweenCJKAndLatin = initialConfiguration.text.spaceBetweenCJKAndLatin
        self.muteAudioWhileRecording = initialConfiguration.app.muteAudioWhileRecording
        self.pressReturnAfterPaste = initialConfiguration.app.pressReturnAfterPaste
        self.preferredMicrophoneUID = initialConfiguration.app.preferredMicrophoneUID
        self.preferredMicrophoneName = initialConfiguration.app.preferredMicrophoneName

        self.lastPersistedUserPrompt = persistedUserPrompt

        if loadedConfigurationSuccessfully && (loadedActivationShortcut.isEmpty || loadedCancelShortcut.isEmpty) {
            persistFileConfiguration { configuration in
                if loadedActivationShortcut.isEmpty {
                    configuration.hotkeys.activation = .init(
                        keyCodes: activationShortcut.keyCodes,
                        modifierFlags: activationShortcut.modifierFlagsRawValue
                    )
                }
                if loadedCancelShortcut.isEmpty {
                    configuration.hotkeys.cancel = .init(
                        keyCodes: cancelShortcut.keyCodes,
                        modifierFlags: cancelShortcut.modifierFlagsRawValue
                    )
                }
            }
        }

        refreshDictionaryState()
        refreshHistoryState()
    }

    private static func defaultConfigRootURL(
        for defaults: UserDefaults,
        fileManager: FileManager = .default
    ) -> URL {
        if defaults === UserDefaults.standard {
            return VoicePiConfigPaths.defaultRootDirectoryURL(fileManager: fileManager)
        }

        let markerKey = "voicepi.fileConfigRootPath"
        if let existingPath = defaults.string(forKey: markerKey), !existingPath.isEmpty {
            return URL(fileURLWithPath: existingPath, isDirectory: true)
        }

        let generatedRoot = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiUserDefaultsConfig", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defaults.set(generatedRoot.path, forKey: markerKey)
        return generatedRoot
    }

    func persistFileConfiguration(
        _ mutate: (inout VoicePiFileConfiguration) -> Void
    ) {
        var updated = fileConfiguration
        mutate(&updated)
        guard updated != fileConfiguration else { return }
        fileConfiguration = updated

        onLocalConfigWrite?()
        do {
            try configStore.saveConfiguration(updated)
        } catch {
            presentError("Configuration save failed: \(error.localizedDescription)")
        }
    }

    var activeFileConfiguration: VoicePiFileConfiguration {
        fileConfiguration
    }

    func reloadFromConfigStore() {
        do {
            let updatedConfiguration = try configStore.loadConfiguration()
            let workspace = try configStore.loadPromptWorkspace(
                configuration: updatedConfiguration,
                normalizeLegacyStorage: true
            )
            let processors = try configStore.loadExternalProcessors(configuration: updatedConfiguration)
            let persistedUserPrompt = try configStore.loadUserPrompt(configuration: updatedConfiguration)
            let resolvedPaths = configStore.resolvedPaths(for: updatedConfiguration)

            if shouldManageDictionaryStore {
                let targetPaths = (resolvedPaths.dictionaryURL, resolvedPaths.dictionarySuggestionsURL)
                if managedDictionaryPaths?.0 != targetPaths.0 || managedDictionaryPaths?.1 != targetPaths.1 {
                    dictionaryStore = DictionaryStore(configPaths: resolvedPaths)
                    managedDictionaryPaths = targetPaths
                }
            }
            if shouldManageHistoryStore {
                if managedHistoryDirectoryURL != resolvedPaths.historyDirectoryURL {
                    historyStore = HistoryStore(configPaths: resolvedPaths)
                    managedHistoryDirectoryURL = resolvedPaths.historyDirectoryURL
                }
            }

            isApplyingPersistedState = true
            fileConfiguration = updatedConfiguration
            lastPersistedUserPrompt = persistedUserPrompt

            if selectedLanguage != updatedConfiguration.app.language {
                selectedLanguage = updatedConfiguration.app.language
            }
            let updatedLLMConfig = LLMConfiguration(
                baseURL: updatedConfiguration.llm.baseURL,
                apiKey: updatedConfiguration.llm.apiKey,
                model: updatedConfiguration.llm.model,
                refinementPrompt: {
                    let fromFile = persistedUserPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    return fromFile.isEmpty ? updatedConfiguration.llm.refinementPrompt : fromFile
                }(),
                enableThinking: updatedConfiguration.llm.enableThinking
            )
            if llmConfiguration != updatedLLMConfig {
                llmConfiguration = updatedLLMConfig
            }
            if promptWorkspace != workspace {
                promptWorkspace = workspace
            }
            if postProcessingMode != updatedConfiguration.text.postProcessingMode {
                postProcessingMode = updatedConfiguration.text.postProcessingMode
            }
            if translationProvider != updatedConfiguration.text.translationProvider {
                translationProvider = updatedConfiguration.text.translationProvider
            }
            if refinementProvider != updatedConfiguration.text.refinementProvider {
                refinementProvider = updatedConfiguration.text.refinementProvider
            }
            if externalProcessorEntries != processors.entries {
                externalProcessorEntries = processors.entries
            }
            let updatedSelectedProcessorID = processors.selectedEntryID.flatMap(UUID.init(uuidString:))
            if selectedExternalProcessorEntryID != updatedSelectedProcessorID {
                selectedExternalProcessorEntryID = updatedSelectedProcessorID
            }
            if targetLanguage != updatedConfiguration.text.targetLanguage {
                targetLanguage = updatedConfiguration.text.targetLanguage
            }
            let updatedActivation = ActivationShortcut(
                keyCodes: updatedConfiguration.hotkeys.activation.keyCodes,
                modifierFlagsRawValue: updatedConfiguration.hotkeys.activation.modifierFlags
            )
            if activationShortcut != updatedActivation {
                activationShortcut = updatedActivation
            }
            let updatedModeCycle = ActivationShortcut(
                keyCodes: updatedConfiguration.hotkeys.modeCycle.keyCodes,
                modifierFlagsRawValue: updatedConfiguration.hotkeys.modeCycle.modifierFlags
            )
            if modeCycleShortcut != updatedModeCycle {
                modeCycleShortcut = updatedModeCycle
            }
            let updatedCancel = ActivationShortcut(
                keyCodes: updatedConfiguration.hotkeys.cancel.keyCodes,
                modifierFlagsRawValue: updatedConfiguration.hotkeys.cancel.modifierFlags
            )
            if cancelShortcut != updatedCancel {
                cancelShortcut = updatedCancel
            }
            let updatedProcessor = ActivationShortcut(
                keyCodes: updatedConfiguration.hotkeys.processor.keyCodes,
                modifierFlagsRawValue: updatedConfiguration.hotkeys.processor.modifierFlags
            )
            if processorShortcut != updatedProcessor {
                processorShortcut = updatedProcessor
            }
            let updatedPromptCycle = ActivationShortcut(
                keyCodes: updatedConfiguration.hotkeys.promptCycle.keyCodes,
                modifierFlagsRawValue: updatedConfiguration.hotkeys.promptCycle.modifierFlags
            )
            if promptCycleShortcut != updatedPromptCycle {
                promptCycleShortcut = updatedPromptCycle
            }
            if asrBackend != updatedConfiguration.asr.backend {
                asrBackend = updatedConfiguration.asr.backend
            }
            let updatedRemoteASR = RemoteASRConfiguration(
                baseURL: updatedConfiguration.asr.remote.baseURL,
                apiKey: updatedConfiguration.asr.remote.apiKey,
                model: updatedConfiguration.asr.remote.model,
                prompt: updatedConfiguration.asr.remote.prompt,
                volcengineAppID: updatedConfiguration.asr.remote.volcengineAppID
            )
            if remoteASRConfiguration != updatedRemoteASR {
                remoteASRConfiguration = updatedRemoteASR
            }
            if interfaceTheme != updatedConfiguration.app.interfaceTheme {
                interfaceTheme = updatedConfiguration.app.interfaceTheme
            }
            applyDictationPreferences(from: updatedConfiguration)
            isApplyingPersistedState = false

            refreshDictionaryState()
            refreshHistoryState()
        } catch {
            isApplyingPersistedState = false
            presentError("Configuration reload failed: \(error.localizedDescription)")
        }
    }

    func setPreferredMicrophoneState(uid: String, name: String) {
        isApplyingPersistedState = true
        preferredMicrophoneUID = uid
        preferredMicrophoneName = name
        isApplyingPersistedState = false
    }

    func saveExternalProcessorState(
        entries: [ExternalProcessorEntry],
        selectedEntryID: UUID?
    ) {
        let entriesChanged = externalProcessorEntries != entries
        let selectedChanged = selectedExternalProcessorEntryID != selectedEntryID
        guard entriesChanged || selectedChanged else { return }

        isApplyingPersistedState = true
        if entriesChanged {
            externalProcessorEntries = entries
        }
        if selectedChanged {
            selectedExternalProcessorEntryID = selectedEntryID
        }
        isApplyingPersistedState = false

        persistExternalProcessorEntries()
    }

    func saveASRSettings(
        backend: ASRBackend,
        configuration: RemoteASRConfiguration
    ) {
        let backendChanged = asrBackend != backend
        let configChanged = remoteASRConfiguration != configuration
        guard backendChanged || configChanged else { return }

        isApplyingPersistedState = true
        if backendChanged {
            asrBackend = backend
        }
        if configChanged {
            remoteASRConfiguration = configuration
        }
        isApplyingPersistedState = false

        persistFileConfiguration { fileConfig in
            fileConfig.asr.backend = backend
            fileConfig.asr.remote = .init(
                baseURL: configuration.baseURL,
                apiKey: configuration.apiKey,
                model: configuration.model,
                prompt: configuration.prompt,
                volcengineAppID: configuration.volcengineAppID
            )
        }
    }

    func saveTextProcessingAndLLMSettings(
        mode: PostProcessingMode,
        translationProvider newTranslationProvider: TranslationProvider?,
        targetLanguage newTargetLanguage: SupportedLanguage,
        promptWorkspace newPromptWorkspace: PromptWorkspaceSettings,
        llmConfiguration newLLMConfiguration: LLMConfiguration
    ) {
        let oldUserPresets = promptWorkspace.userPresets
        let workspaceChanged = promptWorkspace != newPromptWorkspace

        isApplyingPersistedState = true
        if postProcessingMode != mode {
            postProcessingMode = mode
        }
        if let newTranslationProvider, translationProvider != newTranslationProvider {
            translationProvider = newTranslationProvider
        }
        if targetLanguage != newTargetLanguage {
            targetLanguage = newTargetLanguage
        }
        if workspaceChanged {
            promptWorkspace = newPromptWorkspace
        }
        if llmConfiguration != newLLMConfiguration {
            llmConfiguration = newLLMConfiguration
        }
        isApplyingPersistedState = false

        persistFileConfiguration { fileConfig in
            fileConfig.text.postProcessingMode = mode
            if let newTranslationProvider {
                fileConfig.text.translationProvider = newTranslationProvider
            }
            fileConfig.text.targetLanguage = newTargetLanguage
            fileConfig.llm.baseURL = newLLMConfiguration.baseURL
            fileConfig.llm.apiKey = newLLMConfiguration.apiKey
            fileConfig.llm.model = newLLMConfiguration.model
            fileConfig.llm.refinementPrompt = newLLMConfiguration.refinementPrompt
            fileConfig.llm.enableThinking = newLLMConfiguration.enableThinking ?? false
        }

        if workspaceChanged {
            persistPromptWorkspace(userPresetsChanged: oldUserPresets != newPromptWorkspace.userPresets)
        }
    }

    var isLLMReady: Bool {
        llmConfiguration.isConfigured
    }

    var isRemoteASRReady: Bool {
        asrBackend.isRemoteBackend && remoteASRConfiguration.isConfigured(for: asrBackend)
    }

    var dictionaryTermCount: Int {
        dictionaryEntries.count
    }

    var pendingDictionarySuggestionCount: Int {
        dictionarySuggestions.count
    }

    var enabledDictionaryEntries: [DictionaryEntry] {
        if let cachedEnabledDictionaryEntries {
            return cachedEnabledDictionaryEntries
        }
        let filtered = dictionaryEntries.filter(\.isEnabled)
        cachedEnabledDictionaryEntries = filtered
        return filtered
    }

    func updateOverlayRecording(transcript: String, level: CGFloat) {
        let nextOverlay = OverlayState(
            phase: .recording,
            transcript: transcript,
            level: max(0, min(level, 1))
        )
        if overlayState != nextOverlay {
            overlayState = nextOverlay
        }
        if recordingState != .recording {
            recordingState = .recording
        }
    }

    func updateOverlayRecordingLevel(_ level: CGFloat) {
        let clamped = max(0, min(level, 1))
        if overlayState.phase != .recording || overlayState.level != clamped {
            overlayState = OverlayState(
                phase: .recording,
                transcript: overlayState.transcript,
                level: clamped
            )
        }
        if recordingState != .recording {
            recordingState = .recording
        }
    }

    func updateOverlayRefining(transcript: String = "Refining...") {
        let nextOverlay = OverlayState(
            phase: .refining,
            transcript: transcript,
            level: overlayState.level
        )
        if overlayState != nextOverlay {
            overlayState = nextOverlay
        }
        if recordingState != .refining {
            recordingState = .refining
        }
    }

    func hideOverlay() {
        let emptyOverlay = OverlayState()
        if overlayState != emptyOverlay {
            overlayState = emptyOverlay
        }
        if recordingState != .idle {
            recordingState = .idle
        }
    }

    func presentError(_ message: String) {
        errorState = .message(message)
    }

    func clearError() {
        errorState = nil
    }

    func closeSettings() {
        isSettingsWindowPresented = false
    }

    func saveLLMConfiguration(
        baseURL: String,
        apiKey: String,
        model: String,
        refinementPrompt: String? = nil,
        enableThinking: Bool?? = nil
    ) {
        llmConfiguration = LLMConfiguration(
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            refinementPrompt: refinementPrompt ?? llmConfiguration.refinementPrompt,
            enableThinking: enableThinking ?? llmConfiguration.enableThinking
        )
    }

    /// Run voice history → shared lexicon extraction on a background queue.
    /// Call once during app launch or periodically in background.
    func runLexiconExtraction() {
        guard historyStore != nil else { return }
        let tuples = historyEntries.map { (text: $0.text, date: $0.createdAt) }
        let lexiconStore = sharedLexiconStore
        DispatchQueue.global(qos: .background).async {
            MacVoiceHistoryExtractor.runExtraction(
                entries: tuples,
                sharedLexiconStore: lexiconStore
            )
        }
    }
}
