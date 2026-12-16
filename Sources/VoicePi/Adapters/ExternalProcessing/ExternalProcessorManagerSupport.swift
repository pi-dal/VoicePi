import Foundation

struct ExternalProcessorManagerState: Equatable {
    var entries: [ExternalProcessorEntry]
    var selectedEntryID: UUID?

    init(
        entries: [ExternalProcessorEntry] = [],
        selectedEntryID: UUID? = nil
    ) {
        self.entries = entries
        self.selectedEntryID = selectedEntryID
    }
}

struct ExternalProcessorACPImportResult: Equatable {
    let state: ExternalProcessorManagerState
    let addedEntries: [ExternalProcessorEntry]
}

enum ExternalProcessorManagerActions {
    static func addEntry(to state: ExternalProcessorManagerState) -> ExternalProcessorManagerState {
        addEntry(kind: .almaCLI, to: state)
    }

    static func addACPPreset(
        _ preset: ACPAgentPreset,
        to state: ExternalProcessorManagerState
    ) -> ExternalProcessorManagerState {
        let newEntry = preset.makeEntry()
        var next = state
        next.entries.append(newEntry)
        next.selectedEntryID = newEntry.id
        return next
    }

    static func importDetectedACPAgents(
        _ detectedAgents: [DetectedACPAgent],
        into state: ExternalProcessorManagerState
    ) -> ExternalProcessorACPImportResult {
        var existingSignatures = Set(state.entries.compactMap(acpCommandSignature(for:)))
        var next = state
        var addedEntries: [ExternalProcessorEntry] = []

        for detected in detectedAgents {
            let candidate = detected.preset.makeEntry()
            guard let signature = acpCommandSignature(for: candidate),
                  existingSignatures.insert(signature).inserted else {
                continue
            }
            next.entries.append(candidate)
            addedEntries.append(candidate)
        }

        if next.selectedEntryID == nil, let firstAdded = addedEntries.first {
            next.selectedEntryID = firstAdded.id
        }

        return ExternalProcessorACPImportResult(
            state: next,
            addedEntries: addedEntries
        )
    }

    private static func acpCommandSignature(for entry: ExternalProcessorEntry) -> String? {
        guard entry.kind == .acp else { return nil }
        let trimmedExecutable = entry.executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedExecutable.isEmpty else { return nil }
        let executableName = (trimmedExecutable as NSString).lastPathComponent.lowercased()
        let arguments = entry.additionalArguments
            .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return ([executableName] + arguments).joined(separator: "\u{0}")
    }

    static func addEntry(
        kind: ExternalProcessorKind,
        to state: ExternalProcessorManagerState
    ) -> ExternalProcessorManagerState {
        let newEntry: ExternalProcessorEntry
        switch kind {
        case .almaCLI:
            newEntry = ExternalProcessorEntry(
                name: "Alma CLI",
                kind: .almaCLI,
                executablePath: "alma",
                additionalArguments: [],
                isEnabled: true
            )
        case .acp:
            newEntry = ExternalProcessorEntry(
                name: "ACP Agent",
                kind: .acp,
                executablePath: "opencode",
                additionalArguments: [ExternalProcessorArgument(value: "acp")],
                isEnabled: true,
                acpPermissionPolicy: .denyAll
            )
        }

        var next = state
        next.entries.append(newEntry)
        next.selectedEntryID = newEntry.id
        return next
    }

    static func addArgument(
        to entryID: UUID,
        state: ExternalProcessorManagerState
    ) -> ExternalProcessorManagerState {
        var next = state
        guard let index = next.entries.firstIndex(where: { $0.id == entryID }) else {
            return next
        }

        next.entries[index].additionalArguments.append(
            ExternalProcessorArgument(value: "")
        )
        return next
    }

    static func removeEntry(
        _ entryID: UUID,
        from state: ExternalProcessorManagerState
    ) -> ExternalProcessorManagerState {
        var nextEntries = state.entries
        guard let index = nextEntries.firstIndex(where: { $0.id == entryID }) else {
            return state
        }

        nextEntries.remove(at: index)

        let nextSelectedID: UUID?
        if state.selectedEntryID == entryID {
            if let successor = nextEntries[safe: index] {
                nextSelectedID = successor.id
            } else {
                nextSelectedID = nextEntries.last?.id
            }
        } else {
            nextSelectedID = state.selectedEntryID
        }

        return ExternalProcessorManagerState(
            entries: nextEntries,
            selectedEntryID: nextSelectedID
        )
    }
}

enum ExternalProcessorTestFeedback {
    static func message(
        forOutput output: String,
        processorDisplayName: String
    ) -> String {
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutput.isEmpty else {
            return "\(processorDisplayName) test failed: empty response."
        }

        return "\(processorDisplayName) test passed: \(trimmedOutput)"
    }
}

enum ExternalProcessorManagerPresentation {
    static let emptyStateText = "No processors configured yet. Click + to add one."

    static func displayTitle(for entry: ExternalProcessorEntry) -> String {
        let trimmedName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }

        return entry.kind.title
    }

    static func feedbackText(for state: ExternalProcessorManagerState) -> String {
        if let selected = state.entries.first(where: { $0.id == state.selectedEntryID }) {
            return "Selected: \(displayTitle(for: selected))"
        }

        if state.entries.isEmpty {
            return emptyStateText
        }

        return "Choose a processor to make it the active refinement backend."
    }

    static func showsActiveProcessorPicker(for state: ExternalProcessorManagerState) -> Bool {
        state.entries.isEmpty == false
    }

    static func acpImportFeedback(
        addedEntries: [ExternalProcessorEntry],
        detectedCount: Int
    ) -> String {
        if detectedCount == 0 {
            return "No installed ACP agents found in PATH."
        }
        if addedEntries.isEmpty {
            return "All detected ACP agents are already configured."
        }
        if addedEntries.count == 1 {
            return "Added ACP agent: \(displayTitle(for: addedEntries[0]))."
        }
        let names = addedEntries.map(displayTitle(for:)).joined(separator: ", ")
        return "Added \(addedEntries.count) ACP agents: \(names)."
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}
