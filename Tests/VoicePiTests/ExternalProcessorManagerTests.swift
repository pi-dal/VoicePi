import Foundation
import Testing
@testable import VoicePi

struct ExternalProcessorManagerTests {
    @Test
    func addingEntryAppendsEnabledAlmaCLIProfileAndSelectsIt() {
        let state = ExternalProcessorManagerState()

        let updated = ExternalProcessorManagerActions.addEntry(to: state)

        #expect(updated.entries.count == 1)
        #expect(updated.entries[0].kind == .almaCLI)
        #expect(updated.entries[0].name == "Alma CLI")
        #expect(updated.entries[0].executablePath == "alma")
        #expect(updated.entries[0].isEnabled)
        #expect(updated.selectedEntryID == updated.entries[0].id)
    }

    @Test
    func addingArgumentAppendsEmptyRowToMatchingEntry() {
        let entry = ExternalProcessorEntry(
            id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
            name: "Alma CLI",
            kind: .almaCLI,
            executablePath: "alma"
        )
        let state = ExternalProcessorManagerState(entries: [entry], selectedEntryID: entry.id)

        let updated = ExternalProcessorManagerActions.addArgument(to: entry.id, state: state)

        #expect(updated.entries.count == 1)
        #expect(updated.entries[0].additionalArguments.count == 1)
        #expect(updated.entries[0].additionalArguments[0].value.isEmpty)
    }

    @Test
    func removingSelectedEntryFallsBackToNextRemainingEntry() {
        let first = ExternalProcessorEntry(
            id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
            name: "First",
            kind: .almaCLI,
            executablePath: "alma"
        )
        let second = ExternalProcessorEntry(
            id: UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!,
            name: "Second",
            kind: .almaCLI,
            executablePath: "alma"
        )
        let state = ExternalProcessorManagerState(entries: [first, second], selectedEntryID: first.id)

        let updated = ExternalProcessorManagerActions.removeEntry(first.id, from: state)

        #expect(updated.entries == [second])
        #expect(updated.selectedEntryID == second.id)
    }

    @Test
    func removingOnlyEntryClearsSelection() {
        let entry = ExternalProcessorEntry(
            id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
            name: "Only",
            kind: .almaCLI,
            executablePath: "alma"
        )
        let state = ExternalProcessorManagerState(entries: [entry], selectedEntryID: entry.id)

        let updated = ExternalProcessorManagerActions.removeEntry(entry.id, from: state)

        #expect(updated.entries.isEmpty)
        #expect(updated.selectedEntryID == nil)
    }

    @Test
    func emptyStdoutMarksExternalProcessorTestAsFailed() {
        let message = ExternalProcessorTestFeedback.message(
            forOutput: "   \n",
            processorDisplayName: "Alma CLI"
        )

        #expect(message == "Alma CLI test failed: empty response.")
    }

    @Test
    func addingACPEntryAppendsDefaultACPProfileAndSelectsIt() {
        let state = ExternalProcessorManagerState()

        let updated = ExternalProcessorManagerActions.addEntry(kind: .acp, to: state)

        #expect(updated.entries.count == 1)
        #expect(updated.entries[0].kind == .acp)
        #expect(updated.entries[0].name == "ACP Agent")
        #expect(updated.entries[0].executablePath == "opencode")
        #expect(updated.entries[0].additionalArguments.map(\.value) == ["acp"])
        #expect(updated.entries[0].isEnabled)
        #expect(updated.entries[0].acpPermissionPolicy == .denyAll)
        #expect(updated.entries[0].acpWorkingDirectory == nil)
        #expect(updated.selectedEntryID == updated.entries[0].id)
    }

    @Test
    func commandPreviewFormatsACPAgentWithPermissionPolicyAndHandlesEmptyExecutable() {
        let almaEntry = ExternalProcessorEntry(
            name: "Alma CLI",
            kind: .almaCLI,
            executablePath: "/usr/local/bin/alma",
            additionalArguments: [ExternalProcessorArgument(value: "--raw")]
        )
        let acpDefaultEntry = ExternalProcessorEntry(
            name: "OpenCode",
            kind: .acp,
            executablePath: "opencode",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            acpPermissionPolicy: .denyAll
        )
        let acpReadOnlyEntry = ExternalProcessorEntry(
            name: "Claude Code",
            kind: .acp,
            executablePath: "claude-code-acp",
            acpPermissionPolicy: .allowReadOnly
        )
        let acpAllowAllEntry = ExternalProcessorEntry(
            name: "Codex",
            kind: .acp,
            executablePath: "codex-acp",
            acpPermissionPolicy: .allowAll
        )
        let acpEmptyExecutableEntry = ExternalProcessorEntry(
            name: "Incomplete ACP",
            kind: .acp,
            executablePath: "   ",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            acpPermissionPolicy: .denyAll
        )

        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: almaEntry)
                == "/usr/local/bin/alma --raw"
        )
        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: acpDefaultEntry)
                == "opencode acp  ·  ACP (Deny All)"
        )
        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: acpReadOnlyEntry)
                == "claude-code-acp  ·  ACP (Read-Only)"
        )
        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: acpAllowAllEntry)
                == "codex-acp  ·  ACP (Allow All)"
        )
        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: acpEmptyExecutableEntry)
                == "No command configured yet."
        )
    }

    @Test
    func nonEmptyStdoutMarksExternalProcessorTestAsPassedWithProcessorName() {
        let message = ExternalProcessorTestFeedback.message(
            forOutput: " refined transcript ",
            processorDisplayName: "Alma CLI"
        )

        #expect(message == "Alma CLI test passed: refined transcript")
    }

    @Test
    func commandPreviewIncludesOptionalACPModelWhenConfigured() {
        let entryWithModel = ExternalProcessorEntry(
            name: "Claude Code",
            kind: .acp,
            executablePath: "claude-code-acp",
            acpPermissionPolicy: .allowReadOnly,
            acpModel: "claude-sonnet-4"
        )
        let entryWithBlankModel = ExternalProcessorEntry(
            name: "OpenCode",
            kind: .acp,
            executablePath: "opencode",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            acpPermissionPolicy: .denyAll,
            acpModel: "   "
        )

        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: entryWithModel)
                == "claude-code-acp  ·  ACP (Read-Only · claude-sonnet-4)"
        )
        #expect(
            SettingsWindowSupport.externalProcessorCommandPreview(for: entryWithBlankModel)
                == "opencode acp  ·  ACP (Deny All)"
        )
    }

    @Test
    func acpImportFeedbackFormatsAddedAlreadyConfiguredAndEmptyStates() {
        let claude = ExternalProcessorEntry(name: "Claude Code", kind: .acp, executablePath: "claude-code-acp")
        let cursor = ExternalProcessorEntry(name: "Cursor", kind: .acp, executablePath: "cursor-agent")

        #expect(
            ExternalProcessorManagerPresentation.acpImportFeedback(addedEntries: [], detectedCount: 0)
                == "No installed ACP agents found in PATH."
        )
        #expect(
            ExternalProcessorManagerPresentation.acpImportFeedback(addedEntries: [], detectedCount: 2)
                == "All detected ACP agents are already configured."
        )
        #expect(
            ExternalProcessorManagerPresentation.acpImportFeedback(addedEntries: [claude], detectedCount: 1)
                == "Added ACP agent: Claude Code."
        )
        #expect(
            ExternalProcessorManagerPresentation.acpImportFeedback(addedEntries: [claude, cursor], detectedCount: 2)
                == "Added 2 ACP agents: Claude Code, Cursor."
        )
    }
}
