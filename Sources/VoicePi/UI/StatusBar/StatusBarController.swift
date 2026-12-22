import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
protocol StatusBarControllerDelegate: AnyObject {
    func statusBarControllerDidRequestStartRecording(_ controller: StatusBarController)
    func statusBarControllerDidRequestStopRecording(_ controller: StatusBarController)
    func statusBarController(_ controller: StatusBarController, didSelect language: SupportedLanguage)
    func statusBarController(_ controller: StatusBarController, didSelectASRBackend backend: ASRBackend)
    func statusBarController(_ controller: StatusBarController, didSave configuration: LLMConfiguration)
    func statusBarController(_ controller: StatusBarController, didSaveRemoteASRConfiguration configuration: RemoteASRConfiguration)
    func statusBarController(_ controller: StatusBarController, didUpdateActivationShortcut shortcut: ActivationShortcut)
    func statusBarController(_ controller: StatusBarController, didUpdateCancelShortcut shortcut: ActivationShortcut)
    func statusBarController(_ controller: StatusBarController, didUpdateModeCycleShortcut shortcut: ActivationShortcut)
    func statusBarController(_ controller: StatusBarController, didUpdatePromptCycleShortcut shortcut: ActivationShortcut)
    func statusBarController(_ controller: StatusBarController, didUpdateProcessorShortcut shortcut: ActivationShortcut)
    func statusBarController(_ controller: StatusBarController, didRequestTest configuration: LLMConfiguration) async -> Result<String, Error>
    func statusBarController(_ controller: StatusBarController, didRequestRemoteASRTest configuration: RemoteASRConfiguration) async -> Result<String, Error>
    func statusBarControllerDidRequestOpenAccessibilitySettings(_ controller: StatusBarController)
    func statusBarControllerDidRequestQuit(_ controller: StatusBarController)

    func statusBarControllerDidRequestOpenMicrophoneSettings(_ controller: StatusBarController)
    func statusBarControllerDidRequestOpenSpeechSettings(_ controller: StatusBarController)
    func statusBarControllerDidRequestOpenInputMonitoringSettings(_ controller: StatusBarController)
    func statusBarControllerDidRequestPromptAccessibilityPermission(_ controller: StatusBarController)
    func statusBarControllerDidRequestRefreshPermissions(_ controller: StatusBarController) async
    func statusBarControllerDidRequestCheckForUpdates(_ controller: StatusBarController) async -> String
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    weak var delegate: StatusBarControllerDelegate?

    let model: AppModel
    let statusItem: NSStatusItem

    var menu: NSMenu?
    weak var languageMenu: NSMenu?
    weak var microphoneMenu: NSMenu?
    weak var dictationMenu: NSMenu?
    weak var llmMenu: NSMenu?
    weak var statusMenuItem: NSMenuItem?
    weak var languageStatusMenuItem: NSMenuItem?
    weak var permissionsStatusMenuItem: NSMenuItem?
    weak var shortcutMenuItem: NSMenuItem?

    var settingsWindowController: SettingsWindowController?
    private var updatePanelController: AppUpdatePanelController?
    private var aboutUpdatePresentation = AppUpdateExperience.cardPresentation(for: .idle(source: .unknown))
    private var aboutUpdatePrimaryAction: (() -> Void)?
    private var aboutUpdateSecondaryAction: (() -> Void)?
    private var updatePanelActionHandler: ((AppUpdateActionRole) -> Void)?

    private var isRecording = false
    private var transientStatus: String?
    private var promptDestinationInspector = PromptDestinationInspector()
    var needsLanguageMenuRebuild = true
    var needsDictationMenuRebuild = true
    var needsLLMMenuRebuild = true
    var needsStatusSummaryRefresh = true

    init(model: AppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureStatusItem()
        rebuildMenu()
    }

    func start() {
        refreshAll()
    }

    func setAboutUpdateExperience(
        _ presentation: AppUpdateCardPresentation,
        primaryAction: (() -> Void)? = nil,
        secondaryAction: (() -> Void)? = nil
    ) {
        aboutUpdatePresentation = presentation
        aboutUpdatePrimaryAction = primaryAction
        aboutUpdateSecondaryAction = secondaryAction
        settingsWindowController?.setAboutUpdatePresentation(
            presentation,
            primaryAction: primaryAction,
            secondaryAction: secondaryAction
        )
    }

    func presentUpdatePanel(
        _ presentation: AppUpdatePanelPresentation,
        actionHandler: @escaping (AppUpdateActionRole) -> Void
    ) {
        updatePanelActionHandler = actionHandler
        if updatePanelController == nil {
            updatePanelController = AppUpdatePanelController()
        }
        updatePanelController?.interfaceAppearance = model.interfaceTheme.appearance
        updatePanelController?.present(
            presentation,
            actionHandler: { [weak self] role in
                self?.updatePanelActionHandler?(role)
            }
        )
    }

    func dismissUpdatePanel() {
        updatePanelController?.dismissPanel()
    }

    func setRecording(_ recording: Bool) {
        guard isRecording != recording else { return }
        isRecording = recording
        refreshStatusItemAppearance()
        needsStatusSummaryRefresh = true
    }

    func setTransientStatus(_ text: String?) {
        guard transientStatus != text else { return }
        transientStatus = text
        needsStatusSummaryRefresh = true
    }

    func refreshAll() {
        refreshStatusItemAppearance()
        needsLanguageMenuRebuild = true
        needsDictationMenuRebuild = true
        needsLLMMenuRebuild = true
        needsStatusSummaryRefresh = true
        shortcutMenuItem?.title = shortcutMenuTitle()
        settingsWindowController?.reloadFromModel()
    }

    func showSettingsWindow(section: SettingsSection = .home, scrollToBottom: Bool = false) {
        let isCreatingWindow = settingsWindowController == nil
        if isCreatingWindow {
            settingsWindowController = SettingsWindowController(
                model: model,
                delegate: self
            )
            settingsWindowController?.setAboutUpdatePresentation(
                aboutUpdatePresentation,
                primaryAction: aboutUpdatePrimaryAction,
                secondaryAction: aboutUpdateSecondaryAction
            )
        }

        settingsWindowController?.show(section: section, scrollToBottom: scrollToBottom)
        if isCreatingWindow {
            settingsWindowController?.window?.center()
        }
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openExternalProcessorManagerFromShortcut() {
        showSettingsWindow(section: .externalProcessors)
        settingsWindowController?.openExternalProcessorManagerSheetFromShortcut()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu {
            if needsStatusSummaryRefresh {
                refreshStatusSummary()
            }
            shortcutMenuItem?.title = shortcutMenuTitle()
        } else if menu === languageMenu {
            if needsLanguageMenuRebuild {
                rebuildLanguageMenu()
            }
        } else if menu === microphoneMenu {
            rebuildMicrophoneMenu()
        } else if menu === dictationMenu {
            if needsDictationMenuRebuild {
                rebuildDictationMenu()
            }
        } else if menu === llmMenu {
            if needsLLMMenuRebuild {
                rebuildLLMMenu()
            }
        }
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.toolTip = "VoicePi"
        refreshStatusItemAppearance()
    }

    private func refreshStatusItemAppearance() {
        guard let button = statusItem.button else { return }
        let icon = VoicePiBrandIcon.statusBarImage(isRecording: isRecording)
        if button.image !== icon {
            button.image = icon
        }
    }

    static func statusBarIconResourceName(isRecording: Bool) -> String {
        "AppIcon"
    }

    func refreshLanguageMenuState() {
        needsLanguageMenuRebuild = true
    }

    func refreshLLMMenuState() {
        needsLLMMenuRebuild = true
    }

    func shortcutMenuTitle() -> String {
        let keyTitle = model.activationShortcut.menuTitle
        switch model.activationTriggerMode {
        case .tap:
            return "Press \(keyTitle) to Start / Press Again to Paste"
        case .hold:
            return "Hold \(keyTitle) to Speak / Release to Paste"
        case .doubleTap:
            return "Double-Tap \(keyTitle) to Start / Tap to Paste"
        }
    }

    func refreshStatusSummary() {
        needsStatusSummaryRefresh = false
        let presentation = StatusMenuPresentation.make(
            model: model,
            transientStatus: transientStatus,
            isRecording: isRecording
        )

        statusMenuItem?.title = presentation.statusLine
        languageStatusMenuItem?.title = presentation.languageLine
        permissionsStatusMenuItem?.title = presentation.permissionsLine
    }

    @objc
    func selectInputLanguage(_ sender: NSMenuItem) {
        guard
            let rawValue = sender.representedObject as? String,
            let language = SupportedLanguage(rawValue: rawValue)
        else {
            return
        }

        model.selectedLanguage = language
        refreshLanguageMenuState()
        needsStatusSummaryRefresh = true
        settingsWindowController?.reloadFromModel()
        delegate?.statusBarController(self, didSelect: language)
    }

    @objc
    func selectOutputLanguage(_ sender: NSMenuItem) {
        guard model.postProcessingMode != .disabled else { return }
        guard
            let rawValue = sender.representedObject as? String,
            let language = SupportedLanguage(rawValue: rawValue)
        else {
            return
        }

        model.setTargetLanguage(language)
        refreshLanguageMenuState()
        refreshLLMMenuState()
        needsStatusSummaryRefresh = true
        settingsWindowController?.reloadFromModel()
    }

    @objc
    func selectPostProcessingModeFromMenu(_ sender: NSMenuItem) {
        guard
            let rawValue = sender.representedObject as? String,
            let mode = PostProcessingMode(rawValue: rawValue)
        else {
            return
        }

        model.setPostProcessingMode(mode)
        refreshLanguageMenuState()
        refreshLLMMenuState()
        needsStatusSummaryRefresh = true
        settingsWindowController?.reloadFromModel()
    }

    @objc
    func togglePromptStrictModeFromMenu(_ sender: NSMenuItem) {
        model.setPromptStrictModeEnabled(!model.promptWorkspace.strictModeEnabled)
        refreshLLMMenuState()
        needsStatusSummaryRefresh = true
        settingsWindowController?.reloadFromModel()
        setTransientStatus(
            SettingsWindowController.strictModeSummaryText(
                enabled: model.promptWorkspace.strictModeEnabled
            )
        )
    }

    @objc
    func selectRefinementPromptFromMenu(_ sender: NSMenuItem) {
        guard model.postProcessingMode == .refinement else { return }
        guard let presetID = sender.representedObject as? String else { return }

        if presetID == PromptPreset.builtInDefaultID {
            model.setActivePromptSelection(.builtInDefault)
        } else {
            model.setActivePromptSelection(.preset(presetID))
        }

        refreshLLMMenuState()
        needsStatusSummaryRefresh = true
        settingsWindowController?.reloadFromModel()
        let title = model.resolvedPromptPreset().title
        setTransientStatus("Prompt: \(title)")
    }

    @objc
    func captureFrontmostAppForPromptBinding() {
        let destination = promptDestinationInspector.currentDestinationContext(includeWebsiteHost: false)
        capturePromptBinding(
            kind: .appBundleID,
            capturedRawValue: destination.appBundleID,
            unavailableMessage: "Couldn't capture a frontmost app bundle ID."
        )
    }

    @objc
    func captureCurrentWebsiteForPromptBinding() {
        let destination = promptDestinationInspector.currentDestinationContext(includeWebsiteHost: true)
        capturePromptBinding(
            kind: .websiteHost,
            capturedRawValue: destination.websiteHost,
            unavailableMessage: "Couldn't capture a website host from the frontmost browser tab."
        )
    }

    @objc
    func openSettings() {
        showSettingsWindow(section: .home)
    }

    @objc
    func openLLMSettings() {
        showSettingsWindow(section: .llm)
    }

    @objc
    func openExternalProcessorManagerFromMenu() {
        openExternalProcessorManagerFromShortcut()
    }

    @objc
    func checkForUpdatesFromMenu() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let status = await delegate?.statusBarControllerDidRequestCheckForUpdates(self)
                ?? "No update handler is available."
            self.setTransientStatus(status)
        }
    }

    @objc
    func selectMicrophoneFromMenu(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? [String: String] else { return }
        let uid = selection["uid"] ?? ""
        let name = selection["name"] ?? ""
        model.setPreferredMicrophone(uid: uid, name: name)
        setTransientStatus(uid.isEmpty ? "Microphone: System Default" : "Microphone: \(name)")
    }

    @objc
    func selectTriggerModeFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = ActivationTriggerMode(rawValue: rawValue)
        else { return }
        model.setActivationTriggerMode(mode)
        needsDictationMenuRebuild = true
        shortcutMenuItem?.title = shortcutMenuTitle()
        setTransientStatus("Trigger Mode: \(mode.title)")
    }

    @objc
    func toggleSendWindowContextFromMenu(_ sender: NSMenuItem) {
        model.setSendWindowContext(!model.sendWindowContext)
        needsDictationMenuRebuild = true
        setTransientStatus(model.sendWindowContext ? "ASR Window Context: On" : "ASR Window Context: Off")
    }

    @objc
    func toggleCJKSpacingFromMenu(_ sender: NSMenuItem) {
        model.setSpaceBetweenCJKAndLatin(!model.spaceBetweenCJKAndLatin)
        needsDictationMenuRebuild = true
        setTransientStatus(model.spaceBetweenCJKAndLatin ? "CJK/English Spacing: On" : "CJK/English Spacing: Off")
    }

    @objc
    func toggleMuteAudioWhileRecordingFromMenu(_ sender: NSMenuItem) {
        model.setMuteAudioWhileRecording(!model.muteAudioWhileRecording)
        needsDictationMenuRebuild = true
        setTransientStatus(model.muteAudioWhileRecording ? "Mute While Recording: On" : "Mute While Recording: Off")
    }

    @objc
    func togglePressReturnAfterPasteFromMenu(_ sender: NSMenuItem) {
        model.setPressReturnAfterPaste(!model.pressReturnAfterPaste)
        needsDictationMenuRebuild = true
        setTransientStatus(model.pressReturnAfterPaste ? "Press Return After Paste: On" : "Press Return After Paste: Off")
    }

    @objc
    func quitApp() {
        delegate?.statusBarControllerDidRequestQuit(self)
    }
}
