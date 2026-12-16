import AppKit
import Foundation
import UniformTypeIdentifiers

extension SettingsWindowController {
    func pointInAnyHistoryUsageMetricCard(_ point: NSPoint, container: NSView) -> Bool {
        for card in historyUsageMetricCardViews.values {
            guard !card.isHidden else { continue }
            let frame = card.convert(card.bounds, to: container)
            if frame.contains(point) {
                return true
            }
        }
        return false
    }

    func pointInHistoryUsageDetailCard(_ point: NSPoint, container: NSView) -> Bool {
        guard !historyUsageDetailCard.isHidden else { return false }
        let frame = historyUsageDetailCard.convert(historyUsageDetailCard.bounds, to: container)
        return frame.contains(point)
    }

    func pointInHistoryUsageTimeRangePopup(_ point: NSPoint, container: NSView) -> Bool {
        guard !historyUsageTimeRangePopup.isHidden else { return false }
        let frame = historyUsageTimeRangePopup.convert(historyUsageTimeRangePopup.bounds, to: container)
        return frame.contains(point)
    }

    func refreshHistorySection() {
        guard currentSection == .history || RuntimeEnvironment.isRunningTests else {
            if !historyEntryByIdentifier.isEmpty {
                historyEntryByIdentifier = [:]
            }
            if !historyRowsStack.arrangedSubviews.isEmpty {
                replaceArrangedSubviews(in: historyRowsStack, with: [])
            }
            return
        }

        let usageStats = HistoryUsageStats(entries: model.historyEntries)
        refreshHistoryUsageMetricCards(using: usageStats)
        syncHistoryUsageTimeRangePopupSelection()
        applyHistoryUsageMetricSelectionState()
        refreshHistoryUsageDetail(entries: model.historyEntries)
        if currentSection == .history {
            rebuildHistoryRows()
        } else if !historyRowsStack.arrangedSubviews.isEmpty {
            historyEntryByIdentifier = [:]
            replaceArrangedSubviews(in: historyRowsStack, with: [])
        }
    }

    func filteredDictionaryEntries() -> [DictionaryEntry] {
        SettingsWindowSupport.filteredDictionaryEntries(
            model.dictionaryEntries,
            query: dictionarySearchField.stringValue,
            selection: dictionarySelectedCollection
        )
    }

    @discardableResult
    func rebuildDictionaryTermRows() -> Int {
        let entries = filteredDictionaryEntries()
        guard !entries.isEmpty else {
            updateDictionaryTermsRowsHeight(forVisibleRowCount: 1)
            let message = dictionarySearchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? dictionaryEmptyStateText()
                : "No terms match your search."
            let messageLabel = makeBodyLabel(message)
            replaceArrangedSubviews(
                in: dictionaryTermRowsStack,
                with: [messageLabel]
            )
            return 0
        }

        updateDictionaryTermsRowsHeight(forVisibleRowCount: entries.count)
        replaceArrangedSubviews(
            in: dictionaryTermRowsStack,
            with: entries.map(makeDictionaryTermRow(entry:))
        )
        return entries.count
    }

    func rebuildDictionarySuggestionRows() {
        guard !model.dictionarySuggestions.isEmpty else {
            updateDictionarySuggestionRowsHeight(forVisibleRowCount: 1)
            let messageLabel = makeBodyLabel("No pending suggestions.")
            replaceArrangedSubviews(
                in: dictionarySuggestionRowsStack,
                with: [messageLabel]
            )
            return
        }

        let suggestions = model.dictionarySuggestions

        updateDictionarySuggestionRowsHeight(forVisibleRowCount: suggestions.count)
        replaceArrangedSubviews(
            in: dictionarySuggestionRowsStack,
            with: suggestions.map(makeDictionarySuggestionRow(suggestion:))
        )
    }

    func syncDictionaryContentPresentation(filteredCount: Int? = nil) {
        let resolvedFilteredCount: Int
        if let filteredCount {
            resolvedFilteredCount = filteredCount
        } else if dictionarySelectedCollection == .suggestions {
            resolvedFilteredCount = 0
        } else {
            resolvedFilteredCount = filteredDictionaryEntries().count
        }
        let totalTermCount = model.dictionaryEntries.count
        let suggestionCount = model.dictionarySuggestions.count
        dictionaryCollectionsFooterLabel.textColor = currentThemePalette.accent

        switch dictionarySelectedCollection {
        case .allTerms:
            dictionaryContentTitleLabel.stringValue = "All Terms"
            dictionaryContentSubtitleLabel.stringValue =
                resolvedFilteredCount == totalTermCount
                    ? "\(totalTermCount) term\(totalTermCount == 1 ? "" : "s") in your library."
                    : "\(resolvedFilteredCount) matching term\(resolvedFilteredCount == 1 ? "" : "s") from \(totalTermCount)."
            dictionaryCollectionsFooterLabel.stringValue = "\(totalTermCount) terms"
        case let .tag(tag):
            dictionaryContentTitleLabel.stringValue = tag
            dictionaryContentSubtitleLabel.stringValue =
                resolvedFilteredCount == 0
                    ? "No terms currently use this tag."
                    : "\(resolvedFilteredCount) tagged term\(resolvedFilteredCount == 1 ? "" : "s")."
            dictionaryCollectionsFooterLabel.stringValue = "\(resolvedFilteredCount) tagged"
        case .suggestions:
            dictionaryContentTitleLabel.stringValue = "Suggestions"
            dictionaryContentSubtitleLabel.stringValue =
                suggestionCount == 0
                    ? "No pending suggestions."
                    : "\(suggestionCount) suggestion\(suggestionCount == 1 ? "" : "s") awaiting review."
            dictionaryCollectionsFooterLabel.stringValue = "\(suggestionCount) pending"
        }

        let showsSuggestions = dictionarySelectedCollection == .suggestions
        dictionarySearchField.isEnabled = !showsSuggestions
        dictionaryTermHeaderRow.isHidden = showsSuggestions
        dictionaryTermsRowsScrollView?.isHidden = showsSuggestions
        dictionarySuggestionRowsScrollView?.isHidden = !showsSuggestions
    }

    func dictionaryEmptyStateText() -> String {
        switch dictionarySelectedCollection {
        case .allTerms:
            return "No dictionary terms yet."
        case let .tag(tag):
            return "No terms tagged “\(tag)” yet."
        case .suggestions:
            return "No pending suggestions."
        }
    }

    func makeDictionaryTermRow(entry: DictionaryEntry) -> NSView {
        let presentation = SettingsPresentation.dictionaryRowPresentation(entry: entry)

        let canonicalLabel = NSTextField(labelWithString: presentation.canonical)
        canonicalLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        canonicalLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        canonicalLabel.lineBreakMode = .byTruncatingTail
        canonicalLabel.maximumNumberOfLines = 1
        canonicalLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        let bindingLabel = makeSubtleCaption(presentation.bindingSummary)
        bindingLabel.maximumNumberOfLines = 2
        bindingLabel.lineBreakMode = .byTruncatingTail
        bindingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bindingLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true

        let tagBadge = makeDictionaryTagBadge(text: presentation.tagLabel, isActive: entry.tag != nil)
        tagBadge.setContentHuggingPriority(.required, for: .horizontal)
        tagBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stateLabel = NSTextField(labelWithString: presentation.enabledStateText)
        stateLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        stateLabel.textColor = entry.isEnabled
            ? interfaceColor(light: NSColor.systemGreen.darker(), dark: NSColor.systemGreen.lighter())
            : .tertiaryLabelColor
        stateLabel.alignment = .right
        stateLabel.setContentHuggingPriority(.required, for: .horizontal)
        stateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        stateLabel.maximumNumberOfLines = 1
        stateLabel.lineBreakMode = .byTruncatingTail
        stateLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true

        let actionsButton = makeOverflowActionButton(
            accessibilityLabel: "Term actions",
            action: #selector(showDictionaryTermActions(_:))
        )
        actionsButton.identifier = NSUserInterfaceItemIdentifier(entry.id.uuidString)

        let row = NSStackView(views: [
            canonicalLabel,
            bindingLabel,
            tagBadge,
            NSView(),
            stateLabel,
            actionsButton
        ])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return makeCompactListRow(content: row)
    }

    func makeDictionarySuggestionRow(suggestion: DictionarySuggestion) -> NSView {
        let summaryLabel = NSTextField(labelWithString: "\"\(suggestion.originalFragment)\" → \"\(suggestion.correctedFragment)\"")
        summaryLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        summaryLabel.maximumNumberOfLines = 1
        summaryLabel.lineBreakMode = .byTruncatingTail

        let sourceText = suggestion.sourceApplication?.isEmpty == false
            ? "Source: \(suggestion.sourceApplication!)"
            : "Source: Unknown app"
        let detailLabel = makeSubtleCaption(
            "Canonical: \(suggestion.proposedCanonical) • \(sourceText)"
        )
        detailLabel.maximumNumberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [summaryLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.spacing = 2
        textStack.alignment = .leading
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let actionsButton = makeOverflowActionButton(
            accessibilityLabel: "Suggestion actions",
            action: #selector(showDictionarySuggestionActions(_:))
        )
        actionsButton.identifier = NSUserInterfaceItemIdentifier(suggestion.id.uuidString)

        let row = NSStackView(views: [textStack, NSView(), actionsButton])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return makeCompactListRow(content: row)
    }

    func currentConfigurationFromFields() -> LLMConfiguration {
        LLMConfiguration(
            baseURL: baseURLField.stringValue,
            apiKey: apiKeyField.stringValue,
            model: modelField.stringValue,
            refinementPrompt: "",
            enableThinking: currentEnableThinking()
        )
    }

    func currentPostProcessingMode() -> PostProcessingMode {
        let index = max(0, postProcessingModePopup.indexOfSelectedItem)
        return PostProcessingMode.allCases[index]
    }

    func currentTranslationProvider() -> TranslationProvider {
        let providers = availableTranslationProviders()
        let index = max(0, translationProviderPopup.indexOfSelectedItem)
        return providers[min(index, providers.count - 1)]
    }

    func currentRefinementProvider() -> RefinementProvider {
        let index = max(0, refinementProviderPopup.indexOfSelectedItem)
        return RefinementProvider.allCases[index]
    }

    func currentTargetLanguage() -> SupportedLanguage {
        let index = max(0, targetLanguagePopup.indexOfSelectedItem)
        return SupportedLanguage.allCases[index]
    }

    func currentEnableThinking() -> Bool? {
        Self.enableThinkingForSelectionIndex(
            max(0, thinkingPopup.indexOfSelectedItem)
        )
    }

    func currentSelectedASRBackend() -> ASRBackend {
        switch selectedASRBackendMode {
        case .local:
            return .appleSpeech
        case .remote:
            return currentSelectedRemoteASRProvider().backend
        }
    }

    func currentSelectedRemoteASRProvider() -> RemoteASRProvider {
        let index = max(0, asrRemoteProviderPopup.indexOfSelectedItem)
        return RemoteASRProvider.allCases[min(index, RemoteASRProvider.allCases.count - 1)]
    }

    func makeASRBackendChoiceCard(for mode: ASRBackendMode) -> NSView {
        let card = ASRBackendModeChoiceView(
            mode: mode,
            target: self,
            action: #selector(selectASRBackendFromCard(_:))
        )
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true
        asrBackendCardViews[mode] = card
        return card
    }

    func refreshASRBackendChoiceSelection(_ selectedMode: ASRBackendMode) {
        for (mode, card) in asrBackendCardViews {
            card.isSelectedChoice = mode == selectedMode
        }
    }

    func updateASRConnectionDetailsContent(isRemoteBackend: Bool) {
        guard
            let remoteConfigurationSection = asrRemoteConfigurationSection,
            let connectionActionButtons = asrConnectionActionButtons,
            let localModeHintView = asrLocalModeHintView
        else { return }

        let targetViews = isRemoteBackend
            ? [remoteConfigurationSection, connectionActionButtons]
            : [localModeHintView]
        guard !asrConnectionDetailsContentStack.arrangedSubviews.elementsEqual(targetViews, by: ===) else {
            return
        }
        replaceArrangedSubviews(in: asrConnectionDetailsContentStack, with: targetViews)
    }

    func applyASRPlaceholders(for backend: ASRBackend) {
        asrBaseURLField.placeholderString = backend.remoteBaseURLPlaceholder
        asrModelField.placeholderString = backend.remoteModelPlaceholder
        asrVolcengineAppIDField.placeholderString = backend.remoteAppIDPlaceholder
    }

    func currentRemoteASRConfigurationFromFields() -> RemoteASRConfiguration {
        RemoteASRConfiguration(
            baseURL: asrBaseURLField.stringValue,
            apiKey: asrAPIKeyField.stringValue,
            model: asrModelField.stringValue,
            prompt: asrPromptField.stringValue,
            volcengineAppID: asrVolcengineAppIDField.stringValue
        )
    }

    func remoteASRRequiredFieldsText(for backend: ASRBackend) -> String {
        switch backend {
        case .remoteVolcengineASR:
            return "API Base URL, API Key, Model, and Volcengine AppID"
        case .remoteOpenAICompatible, .remoteAliyunASR:
            return "API Base URL, API Key, and Model"
        case .appleSpeech:
            return "configuration fields"
        }
    }

    func applySelectedASRBackendChange() {
        let backend = currentSelectedASRBackend()
        model.setASRBackend(backend)
        delegate?.settingsWindowController(self, didSelectASRBackend: backend)
        refreshHomeSection()
        refreshASRSection()
    }

    @objc
    func selectASRBackendFromCard(_ sender: ASRBackendModeChoiceView) {
        selectedASRBackendMode = sender.mode
        applySelectedASRBackendChange()
    }

    func navigationSection(for section: SettingsSection) -> SettingsSection {
        switch section {
        case .history:
            return .dictionary
        case .asr:
            return .provider
        default:
            return section
        }
    }

    func selectSection(_ section: SettingsSection) {
        if section == .asr {
            selectedProviderSubview = .asr
            syncProviderSubviewControls()
            selectSection(.provider)
            return
        }

        let previousSection = currentSection
        currentSection = section
        let selectedNavigationSection = navigationSection(for: section)

        if section == .history, previousSection != .history {
            historyUsageSelectedMetric = nil
        }

        for (candidate, button) in sectionButtons {
            let isSelected = candidate == selectedNavigationSection
            button.state = isSelected ? .on : .off
            if let styledButton = button as? StyledSettingsButton {
                styledButton.applyAppearance(isSelected: isSelected)
            }
        }

        homeView.isHidden = section != .home
        permissionsView.isHidden = section != .permissions
        dictionaryView.isHidden = section != .dictionary
        historyView.isHidden = section != .history
        asrView.isHidden = !(section == .provider && selectedProviderSubview == .asr)
        llmView.isHidden = section != .llm
        providerLLMView.isHidden = !(section == .provider && selectedProviderSubview == .llm)
        externalProcessorsView.isHidden = section != .externalProcessors
        aboutView.isHidden = section != .about

        if section == .history {
            refreshHistorySection()
        } else if section == .dictionary {
            refreshDictionarySection()
        } else if section == .externalProcessors {
            refreshExternalProcessorsSection()
        }

        if section == .llm {
            scheduleTextLivePreviewUpdate()
        } else if previousSection == .llm {
            cancelPendingTextLivePreview()
        }

        if section == .permissions, previousSection != .permissions {
            refreshPermissions()
        }

        syncLibrarySubviewControls(for: section)
        syncProviderSubviewControls()
    }

    @objc
    func sectionChanged(_ sender: NSButton) {
        guard let section = SettingsSection(rawValue: sender.tag) else { return }
        if section == .dictionary {
            selectSection(.history)
            return
        }
        selectSection(section)
    }

    @objc
    func openPermissionsSection() {
        selectSection(.permissions)
    }

    @objc
    func openLLMSection() {
        selectedProviderSubview = .llm
        syncProviderSubviewControls()
        selectSection(.provider)
    }

    @objc
    func openExternalProcessorManager() {
        presentExternalProcessorManagerSheet()
    }

    @objc
    func openASRSection() {
        selectedProviderSubview = .asr
        syncProviderSubviewControls()
        selectSection(.provider)
    }

    @objc
    func openProviderASRSubview() {
        selectedProviderSubview = .asr
        syncProviderSubviewControls()
        selectSection(.provider)
    }

    @objc
    func openProviderLLMSubview() {
        selectedProviderSubview = .llm
        syncProviderSubviewControls()
        selectSection(.provider)
    }

    @objc
    func openAboutSection() {
        selectSection(.about)
    }

    @objc
    func openHistorySection() {
        selectSection(.history)
    }

    @objc
    func openDictionarySection() {
        selectSection(.dictionary)
    }

    @objc
    func dictionarySearchChanged(_ sender: NSSearchField) {
        let filteredCount = rebuildDictionaryTermRows()
        syncDictionaryContentPresentation(filteredCount: filteredCount)
    }

    @objc
    func historySearchChanged(_ sender: NSSearchField) {
        historyCurrentPage = 0
        rebuildHistoryRows()
    }

}
