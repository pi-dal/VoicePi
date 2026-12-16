import AppKit
import Foundation

enum SettingsWindowSupport {
    static func cancelShortcutHintText(for shortcut: ActivationShortcut) -> String {
        let format: String

        if shortcut.keyCodes == [53], shortcut.modifierFlags.isEmpty {
            format = PermissionsCopy.escapeCancelShortcutHint
        } else if shortcut.isRegisteredHotkeyCompatible {
            format = PermissionsCopy.standardCancelShortcutHint
        } else {
            format = PermissionsCopy.advancedCancelShortcutHint
        }

        return formattedShortcutHint(format: format, shortcutDisplay: shortcut.displayString)
    }

    static func dictionaryTermsRowsHeight(
        forVisibleRowCount rowCount: Int,
        rowHeight: CGFloat = 56,
        rowSpacing: CGFloat = 10,
        maxVisibleRows: Int = 4,
        minimumHeight: CGFloat = 56,
        maximumHeight: CGFloat = 260
    ) -> CGFloat {
        let visibleRows = max(1, min(maxVisibleRows, rowCount))
        let targetHeight = (CGFloat(visibleRows) * rowHeight)
            + (CGFloat(max(0, visibleRows - 1)) * rowSpacing)
        return min(maximumHeight, max(minimumHeight, targetHeight))
    }

    static func dictionaryCollections(
        entries: [DictionaryEntry],
        suggestions: [DictionarySuggestion]
    ) -> [DictionaryCollectionPresentation] {
        var collections: [DictionaryCollectionPresentation] = [
            .init(
                title: "All Terms",
                count: entries.count,
                selection: .allTerms
            )
        ]

        let groupedTags = Dictionary(grouping: entries) { entry in
            DictionaryNormalization.optionalTrimmed(entry.tag)
        }

        let tagCollections = groupedTags
            .compactMap { tag, taggedEntries -> DictionaryCollectionPresentation? in
                guard let tag else { return nil }
                return .init(
                    title: tag,
                    count: taggedEntries.count,
                    selection: .tag(tag)
                )
            }
            .sorted { lhs, rhs in
                if lhs.title != rhs.title {
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
                return lhs.count > rhs.count
            }

        collections.append(contentsOf: tagCollections)
        collections.append(
            .init(
                title: "Suggestions",
                count: suggestions.count,
                selection: .suggestions
            )
        )
        return collections
    }

    static func filteredDictionaryEntries(
        _ entries: [DictionaryEntry],
        query: String,
        selection: DictionaryCollectionSelection
    ) -> [DictionaryEntry] {
        let normalizedQuery = DictionaryNormalization.normalized(query)
        let trimmedSelectionTag: String? = {
            if case let .tag(tag) = selection {
                return DictionaryNormalization.optionalTrimmed(tag)
            }
            return nil
        }()

        return entries.filter { entry in
            switch selection {
            case .allTerms:
                break
            case .tag:
                guard DictionaryNormalization.optionalTrimmed(entry.tag) == trimmedSelectionTag else {
                    return false
                }
            case .suggestions:
                return false
            }

            guard !normalizedQuery.isEmpty else {
                return true
            }

            if DictionaryNormalization.normalized(entry.canonical).contains(normalizedQuery) {
                return true
            }

            if let tag = entry.tag,
               DictionaryNormalization.normalized(tag).contains(normalizedQuery) {
                return true
            }

            return entry.aliases.contains { alias in
                DictionaryNormalization.normalized(alias).contains(normalizedQuery)
            }
        }
    }

    static func processorShortcutHintText(for shortcut: ActivationShortcut) -> String {
        if shortcut.isEmpty {
            return "Set a processor shortcut to start a dedicated processor capture."
        }

        if shortcut.isRegisteredHotkeyCompatible {
            return "Current shortcut: \(sentenceTerminatedShortcutDisplay(shortcut.displayString)) Starts a dedicated processor capture. Standard shortcuts work without Input Monitoring."
        }

        return "Current shortcut: \(sentenceTerminatedShortcutDisplay(shortcut.displayString)) Starts a dedicated processor capture. Advanced shortcuts require Input Monitoring. Accessibility lets VoicePi suppress it first."
    }

    static func promptCycleShortcutHintText(for shortcut: ActivationShortcut) -> String {
        if shortcut.isEmpty {
            return "Set a prompt-cycle shortcut to rotate the Active Prompt before recording."
        }

        if shortcut.isRegisteredHotkeyCompatible {
            return "Current shortcut: \(sentenceTerminatedShortcutDisplay(shortcut.displayString)) Cycles the Active Prompt. Standard shortcuts work without Input Monitoring."
        }

        return "Current shortcut: \(sentenceTerminatedShortcutDisplay(shortcut.displayString)) Cycles the Active Prompt. Advanced shortcuts require Input Monitoring. Accessibility lets VoicePi suppress it first."
    }

    static func formattedShortcutHint(format: String, shortcutDisplay: String) -> String {
        let hint = String(format: format, shortcutDisplay)
        let duplicatedSentenceBoundary = "\(shortcutDisplay)."

        guard shortcutDisplayHasTerminalPunctuation(shortcutDisplay),
              let duplicatedRange = hint.range(of: duplicatedSentenceBoundary) else {
            return hint
        }

        var normalizedHint = hint
        normalizedHint.replaceSubrange(duplicatedRange, with: shortcutDisplay)
        return normalizedHint
    }

    static func sentenceTerminatedShortcutDisplay(_ shortcutDisplay: String) -> String {
        guard !shortcutDisplayHasTerminalPunctuation(shortcutDisplay) else {
            return shortcutDisplay
        }

        return shortcutDisplay + "."
    }

    static func shortcutDisplayHasTerminalPunctuation(_ shortcutDisplay: String) -> Bool {
        guard let lastCharacter = shortcutDisplay.last else {
            return false
        }

        return ".!?".contains(lastCharacter)
    }

    static func externalProcessorsSectionPresentation(
        entries: [ExternalProcessorEntry],
        selectedEntry: ExternalProcessorEntry?
    ) -> ExternalProcessorsSectionPresentation {
        if entries.isEmpty {
            return ExternalProcessorsSectionPresentation(
                summaryText: "No processor selected yet.",
                detailText: "Add a processor to configure an external command and arguments."
            )
        }

        if let selectedEntry {
            return ExternalProcessorsSectionPresentation(
                summaryText: ExternalProcessorManagerPresentation.displayTitle(for: selectedEntry),
                detailText: externalProcessorCommandPreview(for: selectedEntry)
            )
        }

        return ExternalProcessorsSectionPresentation(
            summaryText: "No processor selected yet.",
            detailText: "Enable a processor to make it available for refinement."
        )
    }

    static func externalProcessorCommandPreview(for entry: ExternalProcessorEntry) -> String {
        let trimmedExecutable = entry.executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArguments = entry.additionalArguments
            .map(\.value)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        switch entry.kind {
        case .almaCLI:
            let trimmedParts = ([trimmedExecutable] + trimmedArguments).filter { !$0.isEmpty }
            if trimmedParts.isEmpty {
                return "No command configured yet."
            }
            return trimmedParts.joined(separator: " ")
        case .acp:
            guard !trimmedExecutable.isEmpty else {
                return "No command configured yet."
            }
            let command = ([trimmedExecutable] + trimmedArguments).joined(separator: " ")
            let trimmedModel = entry.acpModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmedModel.isEmpty {
                return "\(command)  ·  ACP (\(entry.acpPermissionPolicy.shortTitle))"
            }
            return "\(command)  ·  ACP (\(entry.acpPermissionPolicy.shortTitle) · \(trimmedModel))"
        }
    }

    static func externalProcessorArgumentsPreview(for entry: ExternalProcessorEntry) -> String {
        let arguments = entry.additionalArguments
            .map(\.value)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if arguments.isEmpty {
            return "None"
        }

        return arguments.joined(separator: " ")
    }

    static let externalProcessorHelpItems: [ExternalProcessorHelpItemPresentation] = [
        ExternalProcessorHelpItemPresentation(
            title: "Reorder",
            detailText: "Arrange processors in the order you want them to appear."
        ),
        ExternalProcessorHelpItemPresentation(
            title: "Toggle",
            detailText: "Disable a processor without removing it."
        ),
        ExternalProcessorHelpItemPresentation(
            title: "Arguments",
            detailText: "Use {input} to pass the recognized text to your command."
        ),
        ExternalProcessorHelpItemPresentation(
            title: "Output",
            detailText: "The last line of command output is used as the result."
        )
    ]

    static let externalProcessorHelpExamples: [String] = [
        "/usr/local/bin/summarize {input} --short",
        "/usr/bin/python3 script.py --text \"{input}\""
    ]

    static func textPromptRulesPresentation(
        workspace: PromptWorkspaceSettings,
        selectedPreset: PromptPreset?,
        resolvedPromptBody _: String
    ) -> TextPromptRulesPresentation {
        let strictModeEnabled = workspace.strictModeEnabled
        let strictModeDetailText = strictModeEnabled
            ? "Matching app bindings override the active prompt."
            : "VoicePi always uses the active prompt."

        let bindingCoverage: TextPromptRulePresentation
        if let selectedPreset,
           let coverageSummary = bindingCoverageSummary(
               appCount: selectedPreset.appBundleIDs.count,
               siteCount: selectedPreset.websiteHosts.count
           ) {
            let detailText = strictModeEnabled
                ? "This prompt matches \(coverageSummary)."
                : "Saved coverage: \(coverageSummary). Turn on Strict Mode to apply it automatically."
            bindingCoverage = TextPromptRulePresentation(
                detailText: detailText,
                symbolName: strictModeEnabled ? "checkmark.square.fill" : "square",
                isActive: strictModeEnabled
            )
        } else if
            strictModeEnabled,
            workspace.activeSelection == .builtInDefault,
            let coverageSummary = bindingCoverageSummary(
                appCount: Set(workspace.userPresets.flatMap(\.appBundleIDs)).count,
                siteCount: Set(workspace.userPresets.flatMap(\.websiteHosts)).count
            ) {
            bindingCoverage = TextPromptRulePresentation(
                detailText: "Automatic matching can override the default for \(coverageSummary).",
                symbolName: "checkmark.square.fill",
                isActive: true
            )
        } else {
            bindingCoverage = TextPromptRulePresentation(
                detailText: selectedPreset == nil || selectedPreset == .builtInDefault
                    ? "No app or website bindings configured."
                    : "This prompt has no app or website bindings.",
                symbolName: "square",
                isActive: false
            )
        }

        return TextPromptRulesPresentation(
            strictModeDetailText: strictModeDetailText,
            bindingCoverage: bindingCoverage
        )
    }

    private static func bindingCoverageSummary(appCount: Int, siteCount: Int) -> String? {
        var parts: [String] = []

        if appCount > 0 {
            let noun = appCount == 1 ? "app" : "apps"
            parts.append("\(appCount) \(noun)")
        }

        if siteCount > 0 {
            let noun = siteCount == 1 ? "site" : "sites"
            parts.append("\(siteCount) \(noun)")
        }

        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }
}
