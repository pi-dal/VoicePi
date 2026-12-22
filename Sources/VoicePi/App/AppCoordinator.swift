import AppKit
import AppUpdater
import AVFoundation
import ApplicationServices
import Combine
import Foundation
import Speech
import VoicePiCore

@MainActor
final class AppController: NSObject {
    let model = AppModel()
    let recordingShortcutAction = ShortcutActionController()
    let modeCycleShortcutAction = ShortcutActionController()
    let promptCycleShortcutAction = ShortcutActionController()
    let processorShortcutAction = ShortcutActionController()
    let cancelShortcutAction = ShortcutActionController(allowBareEscape: true)
    let speechRecorder = SpeechRecorder(localeIdentifier: SupportedLanguage.default.localeIdentifier)
    let floatingPanelController = FloatingPanelController()
    private var _inputFallbackPanelController: InputFallbackPanelController?
    private var _externalProcessorResultPanelController: ExternalProcessorResultPanelController?
    private var _resultReviewPanelController: ResultReviewPanelController?
    private var _selectionRegenerateHintController: SelectionRegenerateHintController?
    private var _dictionarySuggestionToastController: DictionarySuggestionToastController?

    var inputFallbackPanelController: InputFallbackPanelController {
        if let existing = _inputFallbackPanelController { return existing }
        let controller = InputFallbackPanelController()
        controller.applyInterfaceTheme(model.interfaceTheme)
        controller.onCopySuccess = { [weak self] in
            self?.statusBarController?.setTransientStatus("Copied")
        }
        _inputFallbackPanelController = controller
        return controller
    }

    var externalProcessorResultPanelController: ExternalProcessorResultPanelController {
        if let existing = _externalProcessorResultPanelController { return existing }
        let controller = ExternalProcessorResultPanelController()
        controller.applyInterfaceTheme(model.interfaceTheme)
        controller.onInsertRequested = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.insertExternalProcessorResultText(text)
            }
        }
        controller.onCopyRequested = { [weak self] _ in
            self?.statusBarController?.setTransientStatus("Copied")
        }
        controller.onRetryRequested = { [weak self] in
            Task { @MainActor [weak self] in
                self?.retryExternalProcessorResultText()
            }
        }
        controller.onDismissRequested = { [weak self] in
            self?.dismissExternalProcessorResultPanel()
        }
        _externalProcessorResultPanelController = controller
        return controller
    }

    var resultReviewPanelController: ResultReviewPanelController {
        if let existing = _resultReviewPanelController { return existing }
        let controller = ResultReviewPanelController()
        controller.applyInterfaceTheme(model.interfaceTheme)
        controller.onInsertRequested = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.insertReviewedText(text)
            }
        }
        controller.onCopyRequested = { [weak self] _ in
            self?.statusBarController?.setTransientStatus("Copied")
        }
        controller.onPromptSelectionChanged = { [weak self] presetID in
            self?.updateResultReviewPromptSelection(presetID)
        }
        controller.onRetryRequested = { [weak self] in
            Task { @MainActor [weak self] in
                self?.retryReviewedText()
            }
        }
        controller.onDismissRequested = { [weak self] in
            self?.dismissResultReviewPanel()
        }
        _resultReviewPanelController = controller
        return controller
    }

    var selectionRegenerateHintController: SelectionRegenerateHintController {
        if let existing = _selectionRegenerateHintController { return existing }
        let controller = SelectionRegenerateHintController()
        controller.applyInterfaceTheme(model.interfaceTheme)
        controller.onPrimaryAction = { [weak self] payload in
            Task { @MainActor [weak self] in
                self?.openRecentInsertionReviewFromHint(payload)
            }
        }
        _selectionRegenerateHintController = controller
        return controller
    }

    var dictionarySuggestionToastController: DictionarySuggestionToastController {
        if let existing = _dictionarySuggestionToastController { return existing }
        let controller = DictionarySuggestionToastController()
        controller.applyInterfaceTheme(model.interfaceTheme)
        controller.onApprove = { [weak self] suggestion in
            guard let self else { return }
            self.model.approveDictionarySuggestion(id: suggestion.id)
            self.statusBarController?.refreshAll()
            self.statusBarController?.setTransientStatus("Approved dictionary suggestion")
        }
        controller.onReview = { [weak self] _ in
            guard let self else { return }
            self.statusBarController?.showSettingsWindow(section: .dictionary)
            self.statusBarController?.setTransientStatus("Open Dictionary suggestions in Settings")
        }
        controller.onDismiss = { [weak self] _ in
            self?.statusBarController?.setTransientStatus("Suggestion kept for later review")
        }
        _dictionarySuggestionToastController = controller
        return controller
    }
    let llmRefiner = LLMRefiner()
    let externalProcessorRefiner = AppControllerExternalProcessorRefiner()
    let appleTranslateService = AppleTranslateService()
    let remoteASRClient = RemoteASRClient()
    let realtimeASRSessionCoordinator = RealtimeASRSessionCoordinator()
    let textInjector = TextInjector.shared
    let systemAudioMuter = SystemAudioMuter()
    let postInjectionLearningCoordinator = PostInjectionLearningCoordinator()
    let updateChecker = GitHubReleaseUpdateChecker()
    let homebrewInstallationDetector = HomebrewInstallationDetector()
    lazy var permissionGuidanceFlow = PermissionGuidanceFlow()
    let appDefaults = UserDefaults.standard
    let promptDestinationInspector = PromptDestinationInspector()
    let editableTextTargetInspector: EditableTextTargetInspecting = EditableTextTargetInspector()
    let recentInsertionRewriteCoordinator = RecentInsertionRewriteCoordinator()
    let recordingLatencyReporter: any RecordingLatencyReporting = RecordingLatencyCompositeReporter(
        reporters: [
            UnifiedLogRecordingLatencyReporter(),
            RecordingLatencyHistoryReporter()
        ]
    )

    var statusBarController: StatusBarController?
    var cancellables: Set<AnyCancellable> = []
    var isStartingRecording = false {
        didSet {
            guard oldValue != isStartingRecording else { return }
            refreshCancelShortcutMonitorState()
        }
    }
    var isProcessingRelease = false {
        didSet {
            guard oldValue != isProcessingRelease else { return }
            refreshCancelShortcutMonitorState()
        }
    }
    var processingTask: Task<Void, Never>?
    var recordingStartupTask: Task<Void, Never>?
    var latestTranscript = ""
    var pendingErrorHideTask: Task<Void, Never>?
    var accessibilityAuthorizationFollowUpTask: Task<Void, Never>?
    var inputMonitoringAuthorizationFollowUpTask: Task<Void, Never>?
    var postInjectionLearningTask: Task<Void, Never>?
    var postInjectionLearningRunRegistry = PostInjectionLearningRunRegistry()
    var resultReviewRetryTask: Task<Void, Never>?
    var modeCycleRepeatTask: Task<Void, Never>?
    var startupHotkeyBootstrapTask: Task<Void, Never>?
    var modeCycleSessionActive = false
    var isAwaitingRealtimeFinalization = false
    var activeDirectUpdateInstaller: AppUpdater?
    var installationSource: AppInstallationSource = .unknown
    var updateExperiencePhase: AppUpdateExperiencePhase = .idle(source: .unknown)
    var refinementReviewSession: RefinementReviewSession?
    var externalProcessorResultSession: ExternalProcessorResultSession?
    var activeRecordingWorkflowOverride: RecordingWorkflowOverride?
    var activeCapturedSourceSnapshot: CapturedSourceSnapshot?
    var activeRecordingFrontmostPID: pid_t?
    var activeASRContextTask: Task<ASRCaptureContext, Never>?
    var activationTriggerStateMachine = ActivationTriggerStateMachine()
    var activeRecordingStartedAt: Date?
    var activeRecordingLatencyTrace: RecordingLatencyTrace?
    var activeFloatingRefiningPresentationStartedAt: Date?
    var lastResolvedRefinementPromptPresetID: String?
    var externalProcessorResultRetryTask: Task<Void, Never>?
    var pendingInsertTask: Task<Void, Never>?
    var realtimeOverlayUpdateGate = RealtimeOverlayUpdateGate()
    var realtimeAudioFramePump: RealtimeAudioFramePump?
    var configWatcher: VoicePiConfigWatcher?
    private var watchedConfigPaths: VoicePiConfigPaths?

    lazy var recordingSessionCoordinator = RecordingSessionCoordinator()
    lazy var reviewPanelCoordinator = ReviewPanelCoordinator()

    func start() {
        recordingSessionCoordinator.configure(with: self)
        reviewPanelCoordinator.configure(with: self)

        let debugSettingsCapture = Self.debugSettingsCaptureConfiguration()
        if let debugInterfaceTheme = debugSettingsCapture?.interfaceTheme {
            model.interfaceTheme = debugInterfaceTheme
        }

        floatingPanelController.applyInterfaceTheme(model.interfaceTheme)
        model.$interfaceTheme
            .removeDuplicates()
            .sink { [weak self] theme in
                self?.floatingPanelController.applyInterfaceTheme(theme)
                self?._inputFallbackPanelController?.applyInterfaceTheme(theme)
                self?._externalProcessorResultPanelController?.applyInterfaceTheme(theme)
                self?._resultReviewPanelController?.applyInterfaceTheme(theme)
                self?._selectionRegenerateHintController?.applyInterfaceTheme(theme)
                self?._dictionarySuggestionToastController?.applyInterfaceTheme(theme)
            }
            .store(in: &cancellables)
        model.onLocalConfigWrite = { [weak self] in
            self?.configWatcher?.suppressEvents(for: 0.45)
        }

        speechRecorder.delegate = self
        activationTriggerStateMachine.mode = model.activationTriggerMode
        model.$activationTriggerMode
            .removeDuplicates()
            .sink { [weak self] mode in
                self?.activationTriggerStateMachine.mode = mode
            }
            .store(in: &cancellables)
        recordingShortcutAction.onPress = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleActivationShortcutPress()
            }
        }
        recordingShortcutAction.onRelease = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleActivationShortcutRelease()
            }
        }
        recordingShortcutAction.shortcut = model.activationShortcut

        modeCycleShortcutAction.onPress = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleModeCycleShortcutPress()
            }
        }
        modeCycleShortcutAction.shortcut = model.modeCycleShortcut

        promptCycleShortcutAction.onPress = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handlePromptCycleShortcutPress()
            }
        }
        promptCycleShortcutAction.shortcut = model.promptCycleShortcut

        processorShortcutAction.onPress = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleProcessorShortcutPress()
            }
        }
        processorShortcutAction.shortcut = model.processorShortcut

        cancelShortcutAction.onPress = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleCancelShortcutPress()
            }
        }
        syncShortcutControllersFromModel()

        let statusBarController = StatusBarController(model: model)
        statusBarController.delegate = self
        statusBarController.start()
        self.statusBarController = statusBarController
        if let debugSettingsCapture {
            statusBarController.showSettingsWindow(
                section: debugSettingsCapture.section,
                scrollToBottom: debugSettingsCapture.scrollPosition == .bottom
            )
        }
        applyUpdateExperience(.idle(source: .unknown))
        bootstrapHotkeyMonitoring()
        startConfigWatcher()
        AudioInputDevices.startObservingChanges()
        ASRContextCapture.startPreparingElectronApps { [weak self] in
            self?.model.sendWindowContext ?? false
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            guard debugSettingsCapture == nil else { return }
            let source = await self.refreshInstallationSource(forceRefresh: true)
            self.applyUpdateExperience(.idle(source: source))
            let launchPermissionPlan = Self.launchPermissionPlan(
                activationShortcut: self.model.activationShortcut,
                modeCycleShortcut: self.model.modeCycleShortcut,
                processorShortcut: self.model.processorShortcut,
                promptCycleShortcut: self.model.promptCycleShortcut,
                inputMonitoringState: self.currentInputMonitoringAuthorizationState()
            )
            await self.refreshPermissionStates(
                promptAccessibility: launchPermissionPlan.promptAccessibility,
                requestMediaPermissions: launchPermissionPlan.requestMediaPermissions,
                requestInputMonitoringPermission: launchPermissionPlan.requestInputMonitoringPermission,
                useSystemAccessibilityPrompt: launchPermissionPlan.useSystemAccessibilityPrompt,
                inputMonitoringPromptSource: .launchFollowUp
            )
            _ = await self.checkForUpdates(trigger: .automatic)
        }

        // Launch background extraction of voice history → shared lexicon
        model.runLexiconExtraction()
    }

    func stop() {
        accessibilityAuthorizationFollowUpTask?.cancel()
        inputMonitoringAuthorizationFollowUpTask?.cancel()
        pendingErrorHideTask?.cancel()
        postInjectionLearningTask?.cancel()
        resultReviewRetryTask?.cancel()
        processingTask?.cancel()
        externalProcessorResultRetryTask?.cancel()
        pendingInsertTask?.cancel()
        postInjectionLearningTask = nil
        postInjectionLearningRunRegistry.clear()
        resultReviewRetryTask = nil
        processingTask = nil
        externalProcessorResultRetryTask = nil
        pendingInsertTask = nil
        refinementReviewSession = nil
        externalProcessorResultSession = nil
        floatingPanelController.hide()
        _inputFallbackPanelController?.hide()
        _externalProcessorResultPanelController?.hide()
        _dictionarySuggestionToastController?.hide()
        _selectionRegenerateHintController?.hide()
        _resultReviewPanelController?.hide()
        modeCycleRepeatTask?.cancel()
        startupHotkeyBootstrapTask?.cancel()
        modeCycleRepeatTask = nil
        startupHotkeyBootstrapTask = nil
        configWatcher?.stop()
        configWatcher = nil
        watchedConfigPaths = nil
        recordingShortcutAction.stop()
        modeCycleShortcutAction.stop()
        promptCycleShortcutAction.stop()
        processorShortcutAction.stop()
        cancelShortcutAction.stop()
        recordingStartupTask?.cancel()
        activeASRContextTask?.cancel()
        activeASRContextTask = nil
        systemAudioMuter.restore()
        ASRContextCapture.stopPreparingElectronApps()
        externalProcessorRefiner.shutdownSynchronously()

        if speechRecorder.isRecording {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.speechRecorder.stopRecording()
            }
        }

        Task { @MainActor [weak self] in
            await self?.realtimeASRSessionCoordinator.close()
        }
    }


}

@MainActor
private extension AppController {
    func syncShortcutControllersFromModel() {
        recordingShortcutAction.shortcut = model.activationShortcut
        modeCycleShortcutAction.shortcut = model.modeCycleShortcut
        promptCycleShortcutAction.shortcut = model.promptCycleShortcut
        processorShortcutAction.shortcut = model.processorShortcut
        cancelShortcutAction.shortcut = model.cancelShortcut
    }

    func startConfigWatcher(forceRestart: Bool = false) {
        let paths = model.configStore.resolvedPaths(for: model.activeFileConfiguration)
        if !forceRestart, configWatcher != nil, watchedConfigPaths == paths {
            return
        }

        configWatcher?.stop()
        do {
            let watcher = VoicePiConfigWatcher(paths: paths) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleExternalConfigReload()
                }
            }
            try watcher.start()
            configWatcher = watcher
            watchedConfigPaths = paths
        } catch {
            watchedConfigPaths = nil
            model.presentError("Config watcher failed: \(error.localizedDescription)")
        }
    }

    func handleExternalConfigReload() {
        model.reloadFromConfigStore()
        syncShortcutControllersFromModel()
        statusBarController?.refreshAll()
        startConfigWatcher(forceRestart: false)
    }
}
