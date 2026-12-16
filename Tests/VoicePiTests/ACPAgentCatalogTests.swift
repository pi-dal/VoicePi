import Foundation
import Testing
@testable import VoicePi

struct ACPAgentCatalogTests {
    @Test
    func environmentSanitizerScrubsNestedAgentVarsAndPreservesOthers() {
        let rawEnvironment: [String: String] = [
            "HOME": "/Users/tester",
            "PATH": "/usr/bin:/bin",
            "LANG": "en_US.UTF-8",
            "CLAUDECODE": "1",
            "CLAUDE_CODE_SESSION_ID": "sess-123",
            "CLAUDE_CODE_ENTRYPOINT": "cli",
            "ELECTRON_RUN_AS_NODE": "1",
            "OPENAI_API_KEY": "sk-test"
        ]

        let sanitized = ACPEnvironmentSanitizer.sanitized(
            rawEnvironment,
            searchPaths: ["/opt/homebrew/bin", "/usr/bin"]
        )

        #expect(sanitized["CLAUDECODE"] == nil)
        #expect(sanitized["CLAUDE_CODE_SESSION_ID"] == nil)
        #expect(sanitized["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(sanitized["ELECTRON_RUN_AS_NODE"] == nil)
        #expect(sanitized["HOME"] == "/Users/tester")
        #expect(sanitized["LANG"] == "en_US.UTF-8")
        #expect(sanitized["OPENAI_API_KEY"] == "sk-test")
        #expect(sanitized["PATH"] == "/opt/homebrew/bin:/usr/bin")
    }

    @Test
    func searchPathsIncludeAgentDirsMiseAndDescendingNvmVersions() throws {
        let homeDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("voicepi-acp-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: homeDirectory) }

        let nvmV18 = homeDirectory.appendingPathComponent(".nvm/versions/node/v18.20.4/bin", isDirectory: true)
        let nvmV22 = homeDirectory.appendingPathComponent(".nvm/versions/node/v22.9.0/bin", isDirectory: true)
        let nvmV20 = homeDirectory.appendingPathComponent(".nvm/versions/node/v20.11.1/bin", isDirectory: true)
        let nvmV22Minor = homeDirectory.appendingPathComponent(".nvm/versions/node/v22.14.0/bin", isDirectory: true)

        for dir in [nvmV18, nvmV22, nvmV20, nvmV22Minor] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let paths = ACPAgentCatalog.augmentedSearchPaths(
            environment: [
                "HOME": homeDirectory.path,
                "PATH": "/custom/bin:/usr/bin"
            ]
        )

        #expect(paths.first == "/custom/bin")
        #expect(paths.contains(homeDirectory.appendingPathComponent(".local/bin").path))
        #expect(paths.contains(homeDirectory.appendingPathComponent(".opencode/bin").path))
        #expect(paths.contains(homeDirectory.appendingPathComponent(".kimi-code/bin").path))
        #expect(paths.contains(homeDirectory.appendingPathComponent(".claude/local").path))
        #expect(paths.contains(homeDirectory.appendingPathComponent(".local/share/mise/shims").path))
        #expect(paths.contains("/opt/homebrew/bin"))

        let idxV22Minor = try #require(paths.firstIndex(of: nvmV22Minor.path))
        let idxV22 = try #require(paths.firstIndex(of: nvmV22.path))
        let idxV20 = try #require(paths.firstIndex(of: nvmV20.path))
        let idxV18 = try #require(paths.firstIndex(of: nvmV18.path))
        #expect(idxV22Minor < idxV22)
        #expect(idxV22 < idxV20)
        #expect(idxV20 < idxV18)
    }

    @Test
    func detectInstalledAgentsFindsMatchingExecutablesAcrossNvmAndAgentBins() throws {
        let homeDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("voicepi-acp-detect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: homeDirectory) }

        let opencodeBin = homeDirectory.appendingPathComponent(".opencode/bin", isDirectory: true)
        let nvmBin = homeDirectory.appendingPathComponent(".nvm/versions/node/v22.12.0/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: opencodeBin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nvmBin, withIntermediateDirectories: true)

        let opencodeURL = opencodeBin.appendingPathComponent("opencode")
        let claudeURL = nvmBin.appendingPathComponent("claude-code-acp")
        let nonExecutableCodexURL = nvmBin.appendingPathComponent("codex-acp")

        FileManager.default.createFile(atPath: opencodeURL.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: claudeURL.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: nonExecutableCodexURL.path, contents: Data(), attributes: [.posixPermissions: 0o644])

        let searchPaths = ACPAgentCatalog.userSearchPaths(homeDirectory: homeDirectory.path)
        let detected = ACPAgentCatalog.detectInstalledAgents(searchPaths: searchPaths)

        #expect(detected.map(\.preset.id) == ["claude", "opencode"])
        #expect(detected.first(where: { $0.preset.id == "claude" })?.resolvedExecutablePath == claudeURL.path)
        #expect(detected.first(where: { $0.preset.id == "opencode" })?.resolvedExecutablePath == opencodeURL.path)
    }

    @Test
    func importingDetectedAgentsAppendsOnlyMissingEntriesAndDeduplicatesByCommand() {
        let existingOpenCode = ExternalProcessorEntry(
            name: "My OpenCode",
            kind: .acp,
            executablePath: "opencode",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            isEnabled: true,
            acpPermissionPolicy: .allowReadOnly
        )
        let existingByAbsolutePath = ExternalProcessorEntry(
            name: "Custom Cursor",
            kind: .acp,
            executablePath: "/usr/local/bin/cursor-agent",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            isEnabled: true
        )
        let initialState = ExternalProcessorManagerState(
            entries: [existingOpenCode, existingByAbsolutePath],
            selectedEntryID: existingOpenCode.id
        )

        let detected = [
            DetectedACPAgent(
                preset: ACPAgentPreset(id: "cursor", name: "Cursor", executableName: "cursor-agent", arguments: ["acp"]),
                resolvedExecutablePath: "/usr/local/bin/cursor-agent"
            ),
            DetectedACPAgent(
                preset: ACPAgentPreset(id: "claude", name: "Claude Code", executableName: "claude-code-acp", arguments: []),
                resolvedExecutablePath: "/Users/tester/.nvm/versions/node/v22.0.0/bin/claude-code-acp"
            ),
            DetectedACPAgent(
                preset: ACPAgentPreset(id: "opencode", name: "OpenCode", executableName: "opencode", arguments: ["acp"]),
                resolvedExecutablePath: "/Users/tester/.opencode/bin/opencode"
            )
        ]

        let result = ExternalProcessorManagerActions.importDetectedACPAgents(detected, into: initialState)

        #expect(result.addedEntries.count == 1)
        #expect(result.addedEntries[0].name == "Claude Code")
        #expect(result.addedEntries[0].kind == .acp)
        #expect(result.addedEntries[0].executablePath == "claude-code-acp")
        #expect(result.addedEntries[0].additionalArguments.isEmpty)
        #expect(result.addedEntries[0].acpPermissionPolicy == .denyAll)
        #expect(result.state.entries.count == 3)
        #expect(result.state.selectedEntryID == existingOpenCode.id)
    }
}
