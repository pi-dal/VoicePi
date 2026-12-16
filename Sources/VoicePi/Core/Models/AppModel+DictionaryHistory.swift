import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation

@MainActor
extension AppModel {
    func refreshDictionaryState() {
        guard let dictionaryStore else { return }

        do {
            let dictionaryDocument = try dictionaryStore.loadDictionary()
            let suggestionsDocument = try dictionaryStore.loadSuggestions()
            applyDictionaryDocuments(
                dictionary: dictionaryDocument,
                suggestions: suggestionsDocument
            )
        } catch {
            handleDictionaryError(error, action: "load")
        }
    }

    func addDictionaryTerm(canonical: String, aliases: [String], tag: String? = nil) {
        let candidate = DictionaryEntry(canonical: canonical, aliases: aliases, tag: tag)
        guard !candidate.canonical.isEmpty else { return }

        withDictionaryDocument { dictionaryDocument in
            let normalizedCandidate = DictionaryNormalization.normalized(candidate.canonical)
            if let index = dictionaryDocument.entries.firstIndex(where: {
                DictionaryNormalization.normalized($0.canonical) == normalizedCandidate
            }) {
                var existing = dictionaryDocument.entries[index]
                existing.aliases = DictionaryNormalization.uniqueAliases(
                    existing.aliases + candidate.aliases,
                    excluding: existing.canonical
                )
                existing.tag = candidate.tag ?? existing.tag
                existing.updatedAt = Date()
                dictionaryDocument.entries[index] = existing
            } else {
                dictionaryDocument.entries.append(candidate)
            }
            return true
        }
    }

    func editDictionaryTerm(id: UUID, canonical: String, aliases: [String], tag: String?) {
        withDictionaryDocument { dictionaryDocument in
            guard let index = dictionaryDocument.entries.firstIndex(where: { $0.id == id }) else {
                return false
            }

            let existing = dictionaryDocument.entries[index]
            let normalizedCanonical = DictionaryNormalization.trimmed(canonical)
            guard !normalizedCanonical.isEmpty else { return false }

            dictionaryDocument.entries[index] = DictionaryEntry(
                id: existing.id,
                canonical: normalizedCanonical,
                aliases: aliases,
                tag: tag,
                isEnabled: existing.isEnabled,
                createdAt: existing.createdAt,
                updatedAt: Date()
            )
            return true
        }
    }

    func deleteDictionaryTerm(id: UUID) {
        withDictionaryDocument { dictionaryDocument in
            let originalCount = dictionaryDocument.entries.count
            dictionaryDocument.entries.removeAll { $0.id == id }
            return dictionaryDocument.entries.count != originalCount
        }
    }

    func setDictionaryTermEnabled(id: UUID, isEnabled: Bool) {
        withDictionaryDocument { dictionaryDocument in
            guard let index = dictionaryDocument.entries.firstIndex(where: { $0.id == id }) else {
                return false
            }

            var entry = dictionaryDocument.entries[index]
            guard entry.isEnabled != isEnabled else { return false }
            entry.isEnabled = isEnabled
            entry.updatedAt = Date()
            dictionaryDocument.entries[index] = entry
            return true
        }
    }

    @discardableResult
    func enqueueDictionarySuggestion(_ suggestion: DictionarySuggestion) -> Bool {
        !enqueueDictionarySuggestions([suggestion]).isEmpty
    }

    @discardableResult
    func enqueueDictionarySuggestions(_ suggestions: [DictionarySuggestion]) -> [DictionarySuggestion] {
        guard !suggestions.isEmpty else { return [] }
        var queued: [DictionarySuggestion] = []
        queued.reserveCapacity(suggestions.count)
        withSuggestionDocument { suggestionsDocument in
            for suggestion in suggestions {
                let duplicateExists = suggestionsDocument.suggestions.contains { existing in
                    existing.originalFragment == suggestion.originalFragment &&
                    existing.correctedFragment == suggestion.correctedFragment &&
                    existing.proposedCanonical == suggestion.proposedCanonical &&
                    existing.proposedAliases == suggestion.proposedAliases &&
                    existing.sourceApplication == suggestion.sourceApplication
                }
                guard !duplicateExists else { continue }
                suggestionsDocument.suggestions.append(suggestion)
                queued.append(suggestion)
            }
            return !queued.isEmpty
        }
        return queued
    }

    func approveDictionarySuggestion(id: UUID) {
        guard let dictionaryStore else { return }

        onLocalConfigWrite?()
        do {
            let result = try dictionaryStore.approveSuggestion(id: id)
            applyDictionaryDocuments(
                dictionary: result.dictionary,
                suggestions: result.suggestions
            )
        } catch {
            handleDictionaryError(error, action: "approve suggestion")
        }
    }

    func dismissDictionarySuggestion(id: UUID) {
        guard let dictionaryStore else { return }

        onLocalConfigWrite?()
        do {
            let suggestionsDocument = try dictionaryStore.removeSuggestion(id: id)
            applyDictionarySuggestions(suggestionsDocument)
        } catch {
            handleDictionaryError(error, action: "dismiss suggestion")
        }
    }

    func importDictionaryTerms(fromPlainText text: String) {
        let lines = text
            .components(separatedBy: .newlines)
            .map(DictionaryNormalization.trimmed)
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }

        withDictionaryDocument { dictionaryDocument in
            var canonicalIndexByNormalized: [String: Int] = [:]
            canonicalIndexByNormalized.reserveCapacity(dictionaryDocument.entries.count + lines.count)
            var aliasSet: Set<String> = []
            aliasSet.reserveCapacity(dictionaryDocument.entries.count * 2)

            for (index, entry) in dictionaryDocument.entries.enumerated() {
                let normalizedCanonical = DictionaryNormalization.normalized(entry.canonical)
                if !normalizedCanonical.isEmpty, canonicalIndexByNormalized[normalizedCanonical] == nil {
                    canonicalIndexByNormalized[normalizedCanonical] = index
                }
                for alias in entry.aliases {
                    let normalizedAlias = DictionaryNormalization.normalized(alias)
                    if !normalizedAlias.isEmpty {
                        aliasSet.insert(normalizedAlias)
                    }
                }
            }

            let now = Date()
            var didMutate = false

            for line in lines {
                guard let parsed = Self.parseImportedDictionaryLine(line) else { continue }
                let candidate = DictionaryEntry(
                    canonical: parsed.canonical,
                    aliases: parsed.aliases
                )
                guard !candidate.canonical.isEmpty else { continue }

                let normalizedCanonical = DictionaryNormalization.normalized(candidate.canonical)

                if let index = canonicalIndexByNormalized[normalizedCanonical] {
                    var existing = dictionaryDocument.entries[index]
                    let mergedAliases = DictionaryNormalization.uniqueAliases(
                        existing.aliases + candidate.aliases,
                        excluding: existing.canonical
                    )
                    if mergedAliases != existing.aliases {
                        existing.aliases = mergedAliases
                        existing.updatedAt = now
                        dictionaryDocument.entries[index] = existing
                        for alias in mergedAliases {
                            let normalizedAlias = DictionaryNormalization.normalized(alias)
                            if !normalizedAlias.isEmpty {
                                aliasSet.insert(normalizedAlias)
                            }
                        }
                        didMutate = true
                    }
                    continue
                }

                guard !aliasSet.contains(normalizedCanonical) else { continue }

                let newIndex = dictionaryDocument.entries.count
                dictionaryDocument.entries.append(candidate)
                canonicalIndexByNormalized[normalizedCanonical] = newIndex
                for alias in candidate.aliases {
                    let normalizedAlias = DictionaryNormalization.normalized(alias)
                    if !normalizedAlias.isEmpty {
                        aliasSet.insert(normalizedAlias)
                    }
                }
                didMutate = true
            }

            return didMutate
        }
    }

    private static func parseImportedDictionaryLine(_ line: String) -> (canonical: String, aliases: [String])? {
        let trimmedLine = DictionaryNormalization.trimmed(line)
        guard !trimmedLine.isEmpty else { return nil }

        let segments = trimmedLine.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let canonical = DictionaryNormalization.trimmed(String(segments[0]))
        guard !canonical.isEmpty else { return nil }

        let aliases: [String]
        if segments.count == 2 {
            aliases = segments[1]
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { DictionaryNormalization.trimmed(String($0)) }
                .filter { !$0.isEmpty }
        } else {
            aliases = []
        }

        return (canonical, aliases)
    }

    func exportDictionaryAsPlainText() -> String {
        dictionaryEntries
            .map(\.canonical)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    func exportDictionaryAsJSON() -> String {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let document = DictionaryDocument(entries: dictionaryEntries)
            let data = try encoder.encode(document)
            return String(decoding: data, as: UTF8.self)
        } catch {
            handleDictionaryError(error, action: "export")
            return "{}"
        }
    }

    func recordHistoryEntry(text: String, recordingDurationMilliseconds: Int = 0) {
        guard let historyStore else { return }

        do {
            if let created = try historyStore.appendEntryReturningCreated(
                text: text,
                recordingDurationMilliseconds: recordingDurationMilliseconds
            ) {
                var updated = historyEntries
                updated.insert(created, at: 0)
                if updated.count > HistoryStore.maximumEntryCount {
                    updated.removeLast(updated.count - HistoryStore.maximumEntryCount)
                }
                historyEntries = updated
            } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                refreshHistoryState()
            }
        } catch {
            presentError("History update failed: \(error.localizedDescription)")
        }
    }

    func deleteHistoryEntry(id: UUID) {
        guard let historyStore else { return }

        let existingEntry = historyEntries.first(where: { $0.id == id })
        let wasAtCapacity = historyEntries.count >= HistoryStore.maximumEntryCount

        do {
            try historyStore.deleteEntry(id: id, createdAt: existingEntry?.createdAt)
            if wasAtCapacity {
                refreshHistoryState()
            } else {
                historyEntries.removeAll { $0.id == id }
            }
        } catch {
            presentError("History delete failed: \(error.localizedDescription)")
        }
    }

    func persistConfiguration(refinementPromptChanged: Bool = true) {
        persistFileConfiguration { configuration in
            configuration.llm.baseURL = llmConfiguration.baseURL
            configuration.llm.apiKey = llmConfiguration.apiKey
            configuration.llm.model = llmConfiguration.model
            configuration.llm.refinementPrompt = llmConfiguration.refinementPrompt
            configuration.llm.enableThinking = llmConfiguration.enableThinking ?? false
        }

        if refinementPromptChanged || lastPersistedUserPrompt != llmConfiguration.refinementPrompt {
            persistUserPromptIfChanged(llmConfiguration.refinementPrompt)
        }
    }

    func persistPromptWorkspace(userPresetsChanged: Bool = true) {
        onLocalConfigWrite?()
        do {
            if userPresetsChanged {
                try configStore.savePromptWorkspace(
                    promptWorkspace,
                    configuration: activeFileConfiguration
                )
            } else {
                try configStore.savePromptWorkspaceManifest(
                    promptWorkspace,
                    configuration: activeFileConfiguration
                )
            }
            let resolvedPrompt = resolvedRefinementPrompt(for: .voicePi) ?? ""
            if lastPersistedUserPrompt != resolvedPrompt {
                try configStore.saveUserPrompt(
                    resolvedPrompt,
                    configuration: activeFileConfiguration
                )
                lastPersistedUserPrompt = resolvedPrompt
            }
        } catch {
            presentError("Prompt workspace save failed: \(error.localizedDescription)")
        }
    }

    private func persistUserPromptIfChanged(_ prompt: String) {
        guard lastPersistedUserPrompt != prompt else { return }
        onLocalConfigWrite?()
        do {
            try configStore.saveUserPrompt(
                prompt,
                configuration: activeFileConfiguration
            )
            lastPersistedUserPrompt = prompt
        } catch {
            presentError("Prompt save failed: \(error.localizedDescription)")
        }
    }

    func persistExternalProcessorEntries() {
        persistExternalProcessorState()
    }

    func persistSelectedExternalProcessorEntryID() {
        persistExternalProcessorState()
    }

    func persistActivationShortcut() {
        persistFileConfiguration { configuration in
            configuration.hotkeys.activation = .init(
                keyCodes: activationShortcut.keyCodes,
                modifierFlags: activationShortcut.modifierFlagsRawValue
            )
        }
    }

    func persistModeCycleShortcut() {
        persistFileConfiguration { configuration in
            configuration.hotkeys.modeCycle = .init(
                keyCodes: modeCycleShortcut.keyCodes,
                modifierFlags: modeCycleShortcut.modifierFlagsRawValue
            )
        }
    }

    func persistCancelShortcut() {
        persistFileConfiguration { configuration in
            configuration.hotkeys.cancel = .init(
                keyCodes: cancelShortcut.keyCodes,
                modifierFlags: cancelShortcut.modifierFlagsRawValue
            )
        }
    }

    func persistProcessorShortcut() {
        persistFileConfiguration { configuration in
            configuration.hotkeys.processor = .init(
                keyCodes: processorShortcut.keyCodes,
                modifierFlags: processorShortcut.modifierFlagsRawValue
            )
        }
    }

    func persistPromptCycleShortcut() {
        persistFileConfiguration { configuration in
            configuration.hotkeys.promptCycle = .init(
                keyCodes: promptCycleShortcut.keyCodes,
                modifierFlags: promptCycleShortcut.modifierFlagsRawValue
            )
        }
    }

    func persistRemoteASRConfiguration() {
        persistFileConfiguration { configuration in
            configuration.asr.remote = .init(
                baseURL: remoteASRConfiguration.baseURL,
                apiKey: remoteASRConfiguration.apiKey,
                model: remoteASRConfiguration.model,
                prompt: remoteASRConfiguration.prompt,
                volcengineAppID: remoteASRConfiguration.volcengineAppID
            )
        }
    }

    private func persistExternalProcessorState() {
        onLocalConfigWrite?()
        do {
            try configStore.saveExternalProcessors(
                .init(
                    entries: externalProcessorEntries,
                    selectedEntryID: selectedExternalProcessorEntryID?.uuidString
                ),
                configuration: activeFileConfiguration
            )
        } catch {
            presentError("Processor configuration save failed: \(error.localizedDescription)")
        }
    }

    private func withDictionaryDocument(
        _ update: (inout DictionaryDocument) -> Bool
    ) {
        guard let dictionaryStore else { return }

        do {
            var dictionaryDocument = try dictionaryStore.loadDictionary()
            guard update(&dictionaryDocument) else { return }
            onLocalConfigWrite?()
            try dictionaryStore.saveDictionary(dictionaryDocument)
            applyDictionaryEntries(dictionaryDocument)
        } catch {
            handleDictionaryError(error, action: "update")
        }
    }

    private func withSuggestionDocument(
        _ update: (inout DictionarySuggestionDocument) -> Bool
    ) {
        guard let dictionaryStore else { return }

        do {
            var suggestionsDocument = try dictionaryStore.loadSuggestions()
            guard update(&suggestionsDocument) else { return }
            onLocalConfigWrite?()
            try dictionaryStore.saveSuggestions(suggestionsDocument)
            applyDictionarySuggestions(suggestionsDocument)
        } catch {
            handleDictionaryError(error, action: "update suggestions")
        }
    }

    private func applyDictionaryEntries(_ dictionary: DictionaryDocument) {
        dictionaryEntries = dictionary.entries.sorted {
            $0.canonical.localizedCaseInsensitiveCompare($1.canonical) == .orderedAscending
        }
    }

    private func applyDictionarySuggestions(_ suggestions: DictionarySuggestionDocument) {
        dictionarySuggestions = suggestions.suggestions.sorted { lhs, rhs in
            lhs.capturedAt > rhs.capturedAt
        }
    }

    private func applyDictionaryDocuments(
        dictionary: DictionaryDocument,
        suggestions: DictionarySuggestionDocument
    ) {
        applyDictionaryEntries(dictionary)
        applyDictionarySuggestions(suggestions)
    }

    func refreshHistoryState() {
        guard let historyStore else { return }

        do {
            let document = try historyStore.loadHistory()
            let entries = document.entries
            var alreadySorted = true
            if entries.count > 1 {
                for idx in 1..<entries.count {
                    if entries[idx - 1].createdAt < entries[idx].createdAt {
                        alreadySorted = false
                        break
                    }
                }
            }
            let sorted = alreadySorted
                ? entries
                : entries.sorted { $0.createdAt > $1.createdAt }
            if historyEntries != sorted {
                historyEntries = sorted
            }
        } catch {
            presentError("History load failed: \(error.localizedDescription)")
        }
    }

    private func handleDictionaryError(_ error: Error, action: String) {
        presentError("Dictionary \(action) failed: \(error.localizedDescription)")
    }
}
