import AppKit
import Foundation

@MainActor
extension StatusBarController {
    func rebuildMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let headerItem = NSMenuItem(title: "VoicePi", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        let statusSummaryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusSummaryItem.isEnabled = false
        menu.addItem(statusSummaryItem)
        self.statusMenuItem = statusSummaryItem

        let languageSummaryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        languageSummaryItem.isEnabled = false
        menu.addItem(languageSummaryItem)
        self.languageStatusMenuItem = languageSummaryItem

        let permissionsSummaryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        permissionsSummaryItem.isEnabled = false
        menu.addItem(permissionsSummaryItem)
        self.permissionsStatusMenuItem = permissionsSummaryItem

        menu.addItem(.separator())

        let holdToTalkItem = NSMenuItem(
            title: shortcutMenuTitle(),
            action: nil,
            keyEquivalent: ""
        )
        holdToTalkItem.isEnabled = false
        menu.addItem(holdToTalkItem)
        self.shortcutMenuItem = holdToTalkItem

        menu.addItem(.separator())

        let languageRoot = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        let languageMenu = NSMenu(title: "Language")
        languageMenu.delegate = self
        languageRoot.submenu = languageMenu
        menu.addItem(languageRoot)
        self.languageMenu = languageMenu

        let microphoneRoot = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        let microphoneMenu = NSMenu(title: "Microphone")
        microphoneMenu.delegate = self
        microphoneRoot.submenu = microphoneMenu
        menu.addItem(microphoneRoot)
        self.microphoneMenu = microphoneMenu

        let dictationRoot = NSMenuItem(title: "Dictation", action: nil, keyEquivalent: "")
        let dictationMenu = NSMenu(title: "Dictation")
        dictationMenu.delegate = self
        dictationRoot.submenu = dictationMenu
        menu.addItem(dictationRoot)
        self.dictationMenu = dictationMenu

        let llmRoot = NSMenuItem(title: "Text Processing", action: nil, keyEquivalent: "")
        let llmMenu = NSMenu(title: "Text Processing")
        llmMenu.delegate = self
        llmRoot.submenu = llmMenu
        menu.addItem(llmRoot)
        self.llmMenu = llmMenu

        let processorsItem = NSMenuItem(
            title: "Processors…",
            action: #selector(openExternalProcessorManagerFromMenu),
            keyEquivalent: ""
        )
        processorsItem.target = self
        menu.addItem(processorsItem)

        menu.addItem(.separator())

        let checkForUpdatesItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(checkForUpdatesFromMenu),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = self
        menu.addItem(checkForUpdatesItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit VoicePi",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        self.menu = menu
        self.statusItem.button?.menu = menu
        self.statusItem.menu = menu

        needsLanguageMenuRebuild = true
        needsDictationMenuRebuild = true
        needsLLMMenuRebuild = true
        needsStatusSummaryRefresh = true
        refreshAll()
    }

    func rebuildMicrophoneMenu() {
        guard let microphoneMenu else { return }
        microphoneMenu.removeAllItems()

        let devices = AudioInputDevices.availableInputDevices()
        let defaultName = AudioInputDevices.defaultInputDeviceName()
        let resolved = AudioInputDevices.resolveSelection(
            preferredUID: model.preferredMicrophoneUID,
            preferredName: model.preferredMicrophoneName,
            availableDevices: devices,
            defaultInputName: defaultName
        )

        let systemDefaultTitle = defaultName.map { "System Default (\($0))" } ?? "System Default"
        let defaultItem = NSMenuItem(
            title: systemDefaultTitle,
            action: #selector(selectMicrophoneFromMenu(_:)),
            keyEquivalent: ""
        )
        defaultItem.target = self
        defaultItem.representedObject = ["uid": "", "name": ""]
        defaultItem.state = model.preferredMicrophoneUID.isEmpty ? .on : .off
        microphoneMenu.addItem(defaultItem)

        if !devices.isEmpty || resolved.isSelectedDeviceDisconnected {
            microphoneMenu.addItem(.separator())
        }

        for device in devices {
            let item = NSMenuItem(
                title: device.name,
                action: #selector(selectMicrophoneFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = ["uid": device.uid, "name": device.name]
            item.state = (resolved.activeDevice?.uid == device.uid) ? .on : .off
            microphoneMenu.addItem(item)
        }

        if resolved.isSelectedDeviceDisconnected {
            let disconnectedItem = NSMenuItem(title: resolved.displayLabel, action: nil, keyEquivalent: "")
            disconnectedItem.isEnabled = false
            disconnectedItem.state = .on
            microphoneMenu.addItem(disconnectedItem)
        }
    }

    func rebuildDictationMenu() {
        guard let dictationMenu else { return }
        needsDictationMenuRebuild = false
        dictationMenu.removeAllItems()

        let triggerHeader = NSMenuItem(title: "Trigger Mode", action: nil, keyEquivalent: "")
        triggerHeader.isEnabled = false
        dictationMenu.addItem(triggerHeader)

        for mode in ActivationTriggerMode.allCases {
            let item = NSMenuItem(
                title: "\(mode.title) — \(mode.shortDescription)",
                action: #selector(selectTriggerModeFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (model.activationTriggerMode == mode) ? .on : .off
            dictationMenu.addItem(item)
        }

        dictationMenu.addItem(.separator())

        let contextItem = NSMenuItem(
            title: "Send Window Context to ASR",
            action: #selector(toggleSendWindowContextFromMenu(_:)),
            keyEquivalent: ""
        )
        contextItem.target = self
        contextItem.state = model.sendWindowContext ? .on : .off
        dictationMenu.addItem(contextItem)

        let spacingItem = NSMenuItem(
            title: "Space Between CJK & English",
            action: #selector(toggleCJKSpacingFromMenu(_:)),
            keyEquivalent: ""
        )
        spacingItem.target = self
        spacingItem.state = model.spaceBetweenCJKAndLatin ? .on : .off
        dictationMenu.addItem(spacingItem)

        let muteItem = NSMenuItem(
            title: "Mute System Audio While Recording",
            action: #selector(toggleMuteAudioWhileRecordingFromMenu(_:)),
            keyEquivalent: ""
        )
        muteItem.target = self
        muteItem.state = model.muteAudioWhileRecording ? .on : .off
        dictationMenu.addItem(muteItem)

        let returnItem = NSMenuItem(
            title: "Press Return After Paste",
            action: #selector(togglePressReturnAfterPasteFromMenu(_:)),
            keyEquivalent: ""
        )
        returnItem.target = self
        returnItem.state = model.pressReturnAfterPaste ? .on : .off
        dictationMenu.addItem(returnItem)
    }

    func rebuildLanguageMenu() {
        guard let languageMenu else { return }
        needsLanguageMenuRebuild = false
        let presentation = LanguageMenuPresentation.make(model: model)

        languageMenu.removeAllItems()

        let inputRoot = NSMenuItem(title: "Input", action: nil, keyEquivalent: "")
        let inputSubmenu = NSMenu(title: "Input")
        inputRoot.submenu = inputSubmenu
        languageMenu.addItem(inputRoot)

        for itemPresentation in presentation.inputItems {
            let item = NSMenuItem(
                title: itemPresentation.language.menuTitle,
                action: #selector(selectInputLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = itemPresentation.language.rawValue
            item.state = itemPresentation.isSelected ? .on : .off
            item.isEnabled = itemPresentation.isEnabled
            inputSubmenu.addItem(item)
        }

        languageMenu.addItem(.separator())

        let outputRoot = NSMenuItem(title: "Output", action: nil, keyEquivalent: "")
        let outputSubmenu = NSMenu(title: "Output")
        outputRoot.submenu = outputSubmenu
        languageMenu.addItem(outputRoot)

        let outputSummaryItem = NSMenuItem(title: presentation.outputSummary, action: nil, keyEquivalent: "")
        outputSummaryItem.isEnabled = false
        outputSubmenu.addItem(outputSummaryItem)

        if !presentation.outputItems.isEmpty {
            outputSubmenu.addItem(.separator())

            for itemPresentation in presentation.outputItems {
                let item = NSMenuItem(
                    title: itemPresentation.language.menuTitle,
                    action: #selector(selectOutputLanguage(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = itemPresentation.language.rawValue
                item.state = itemPresentation.isSelected ? .on : .off
                item.isEnabled = itemPresentation.isEnabled
                outputSubmenu.addItem(item)
            }
        }
    }

    func rebuildLLMMenu() {
        guard let llmMenu else { return }
        needsLLMMenuRebuild = false

        llmMenu.removeAllItems()

        for mode in PostProcessingMode.allCases {
            let title: String
            if mode == .refinement {
                let promptTitle = model.resolvedPromptPreset().title
                title = "\(mode.title) (\(promptTitle))"
            } else {
                title = mode.title
            }

            let item = NSMenuItem(
                title: title,
                action: #selector(selectPostProcessingModeFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == model.postProcessingMode ? .on : .off
            llmMenu.addItem(item)
        }

        llmMenu.addItem(.separator())

        let strictModeItem = NSMenuItem(
            title: Self.strictModeMenuItemTitle,
            action: #selector(togglePromptStrictModeFromMenu(_:)),
            keyEquivalent: ""
        )
        strictModeItem.target = self
        strictModeItem.state = model.promptWorkspace.strictModeEnabled ? .on : .off
        llmMenu.addItem(strictModeItem)

        llmMenu.addItem(.separator())

        let settings = NSMenuItem(
            title: "Settings…",
            action: #selector(openLLMSettings),
            keyEquivalent: ""
        )
        settings.target = self
        llmMenu.addItem(settings)

        let providerSummary = NSMenuItem(
            title: llmProviderSummaryText(),
            action: nil,
            keyEquivalent: ""
        )
        providerSummary.isEnabled = false
        llmMenu.addItem(providerSummary)

        let targetSummary = NSMenuItem(
            title: llmTargetSummaryText(),
            action: nil,
            keyEquivalent: ""
        )
        targetSummary.isEnabled = false
        llmMenu.addItem(targetSummary)

        let endpointSummary = NSMenuItem(
            title: llmEndpointSummaryText(),
            action: nil,
            keyEquivalent: ""
        )
        endpointSummary.isEnabled = false
        llmMenu.addItem(endpointSummary)

        let modelSummary = NSMenuItem(
            title: llmModelSummaryText(),
            action: nil,
            keyEquivalent: ""
        )
        modelSummary.isEnabled = false
        llmMenu.addItem(modelSummary)

        llmMenu.addItem(.separator())

        let promptRoot = NSMenuItem(title: "Refinement Prompt", action: nil, keyEquivalent: "")
        let promptMenu = NSMenu(title: "Refinement Prompt")
        promptRoot.submenu = promptMenu
        llmMenu.addItem(promptRoot)
        rebuildRefinementPromptMenu(promptMenu)
    }

    func rebuildRefinementPromptMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let canSelectPrompt = model.postProcessingMode == .refinement
        let captureActionsEnabled = Self.refinementPromptCaptureActionsEnabled(
            mode: model.postProcessingMode,
            isPromptEditorPresented: settingsWindowController?.isPromptEditorSheetPresented == true
        )
        let currentSelection = model.promptWorkspace.activeSelection
        let allPresets = model.orderedPromptCyclePresets()

        for preset in allPresets {
            let item = NSMenuItem(
                title: preset.resolvedTitle,
                action: #selector(selectRefinementPromptFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.id
            switch currentSelection.mode {
            case .builtInDefault:
                item.state = preset.id == PromptPreset.builtInDefaultID ? .on : .off
            case .preset:
                item.state = preset.id == currentSelection.presetID ? .on : .off
            }
            item.isEnabled = canSelectPrompt
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let captureFrontmostAppItem = NSMenuItem(
            title: Self.refinementPromptCaptureActionTitles[0],
            action: #selector(captureFrontmostAppForPromptBinding),
            keyEquivalent: ""
        )
        captureFrontmostAppItem.target = self
        captureFrontmostAppItem.isEnabled = captureActionsEnabled
        menu.addItem(captureFrontmostAppItem)

        let captureCurrentWebsiteItem = NSMenuItem(
            title: Self.refinementPromptCaptureActionTitles[1],
            action: #selector(captureCurrentWebsiteForPromptBinding),
            keyEquivalent: ""
        )
        captureCurrentWebsiteItem.target = self
        captureCurrentWebsiteItem.isEnabled = captureActionsEnabled
        menu.addItem(captureCurrentWebsiteItem)

        if !canSelectPrompt {
            for item in menu.items where !item.isSeparatorItem {
                item.state = .off
                item.indentationLevel = 1
                item.attributedTitle = Self.disabledRefinementPromptTitle(item.title)
            }
        }
    }

    func capturePromptBinding(
        kind: PromptBindingKind,
        capturedRawValue: String?,
        unavailableMessage: String
    ) {
        guard let captured = PromptBindingActions.normalizedCapturedValue(capturedRawValue, kind: kind) else {
            setTransientStatus(unavailableMessage)
            return
        }

        presentPromptBindingPicker(
            for: PromptBindingCapture(kind: kind, value: captured)
        )
    }

    func applyPromptBindingCapture(
        _ capture: PromptBindingCapture,
        to target: PromptBindingTarget
    ) {
        guard let preparedSave = PromptBindingActions.prepareSave(
            capturedRawValue: capture.value,
            kind: capture.kind,
            target: target,
            model: model
        ) else {
            setTransientStatus("Couldn't save the captured binding.")
            return
        }

        let result: PromptBindingSaveResult
        if !preparedSave.conflicts.isEmpty {
            guard confirmPromptBindingCaptureReassignment(
                conflicts: preparedSave.conflicts,
                destinationPromptTitle: preparedSave.preset.resolvedTitle
            ) else {
                setTransientStatus("Binding unchanged.")
                return
            }
            result = PromptBindingActions.commitPreparedSave(
                preparedSave,
                model: model,
                reassigningConflictingAppBindings: true
            )
        } else {
            result = PromptBindingActions.commitPreparedSave(
                preparedSave,
                model: model
            )
        }

        let statusText: String
        switch result.status {
        case .added:
            statusText = "Bound \(capture.bindingSubject) to \(result.preset.resolvedTitle)"
        case .alreadyPresent:
            statusText = "\(result.preset.resolvedTitle) already includes \(capture.bindingSubject)"
        }

        refreshAll()
        setTransientStatus(statusText)
    }

    func confirmPromptBindingCaptureReassignment(
        conflicts: [PromptAppBindingConflict],
        destinationPromptTitle: String
    ) -> Bool {
        let copy = SettingsWindowController.promptAppBindingConflictAlertContent(
            for: conflicts,
            destinationPromptTitle: destinationPromptTitle
        )
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copy.messageText
        alert.informativeText = copy.informativeText
        alert.addButton(withTitle: "Reassign and Bind")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func presentPromptBindingPicker(for capture: PromptBindingCapture) {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28), pullsDown: false)
        let targets = PromptBindingActions.pickerTargets(model: model)
        for (index, target) in targets.enumerated() {
            popup.addItem(withTitle: target.title)
            popup.lastItem?.tag = index
        }

        let alert = NSAlert()
        alert.messageText = capture.summaryTitle
        alert.informativeText = "Choose a prompt to bind. Starter prompts and VoicePi Default will be copied into a new editable prompt before saving the binding."
        alert.accessoryView = popup
        alert.addButton(withTitle: Self.promptBindingPickerActionTitles[0])
        alert.addButton(withTitle: Self.promptBindingPickerActionTitles[1])
        alert.addButton(withTitle: Self.promptBindingPickerActionTitles[2])

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let selectedIndex = max(0, popup.indexOfSelectedItem)
            let target = targets[min(selectedIndex, targets.count - 1)].target
            applyPromptBindingCapture(capture, to: target)
        case .alertSecondButtonReturn:
            showSettingsWindow(section: .llm)
            settingsWindowController?.presentNewPromptEditor(
                prefillingCapturedValue: capture.value,
                kind: capture.kind
            )
            setTransientStatus("Editing new prompt for \(capture.bindingSubject)")
        default:
            setTransientStatus("Cancelled binding \(capture.bindingSubject)")
        }
    }

    private func llmEndpointSummaryText() -> String {
        let text = model.llmConfiguration.trimmedBaseURL
        return text.isEmpty ? "API Base URL: Not configured" : "API Base URL: \(text)"
    }

    private func llmModelSummaryText() -> String {
        let text = model.llmConfiguration.trimmedModel
        return text.isEmpty ? "Model: Not configured" : "Model: \(text)"
    }

    private func llmProviderSummaryText() -> String {
        switch model.postProcessingMode {
        case .disabled:
            return "Provider: Not in use"
        case .refinement:
            return "Provider: LLM"
        case .translation:
            return "Provider: \(model.effectiveTranslationProvider(appleTranslateSupported: AppleTranslateService.isSupported).title)"
        }
    }

    private func llmTargetSummaryText() -> String {
        "Target Language: \(model.targetLanguage.menuTitle)"
    }
}
