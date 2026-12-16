import Foundation

enum ACPEnvironmentSanitizer {
    static func shouldScrub(key: String) -> Bool {
        key == "CLAUDECODE"
            || key == "ELECTRON_RUN_AS_NODE"
            || key.hasPrefix("CLAUDE_CODE_")
    }

    static func sanitized(
        _ environment: [String: String],
        searchPaths: [String] = []
    ) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(environment.count + 1)

        for (key, value) in environment {
            guard !shouldScrub(key: key) else { continue }
            result[key] = value
        }

        if !searchPaths.isEmpty {
            result["PATH"] = searchPaths.joined(separator: ":")
        }

        return result
    }
}

struct ACPAgentPreset: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let executableName: String
    let arguments: [String]

    init(
        id: String,
        name: String,
        executableName: String,
        arguments: [String] = []
    ) {
        self.id = id
        self.name = name
        self.executableName = executableName
        self.arguments = arguments
    }

    func makeEntry() -> ExternalProcessorEntry {
        ExternalProcessorEntry(
            name: name,
            kind: .acp,
            executablePath: executableName,
            additionalArguments: arguments.map { ExternalProcessorArgument(value: $0) },
            isEnabled: true,
            acpPermissionPolicy: .denyAll
        )
    }
}

struct DetectedACPAgent: Equatable, Sendable {
    let preset: ACPAgentPreset
    let resolvedExecutablePath: String
}

enum ACPAgentCatalog {
    static let presets: [ACPAgentPreset] = [
        ACPAgentPreset(id: "cursor", name: "Cursor", executableName: "cursor-agent", arguments: ["acp"]),
        ACPAgentPreset(id: "agy", name: "Antigravity", executableName: "agy", arguments: ["acp"]),
        ACPAgentPreset(id: "claude", name: "Claude Code", executableName: "claude-code-acp", arguments: []),
        ACPAgentPreset(id: "codex", name: "Codex", executableName: "codex-acp", arguments: []),
        ACPAgentPreset(id: "opencode", name: "OpenCode", executableName: "opencode", arguments: ["acp"]),
        ACPAgentPreset(id: "kimi", name: "Kimi", executableName: "kimi", arguments: ["acp"]),
        ACPAgentPreset(id: "qwen", name: "Qwen", executableName: "qwen", arguments: ["--experimental-acp"]),
        ACPAgentPreset(id: "gemini", name: "Gemini", executableName: "gemini", arguments: ["--acp"])
    ]

    static func userSearchPaths(
        homeDirectory: String,
        fileManager: FileManager = .default
    ) -> [String] {
        let trimmedHome = homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHome.isEmpty else { return [] }

        let nsHome = trimmedHome as NSString
        var paths: [String] = [
            nsHome.appendingPathComponent(".local/bin"),
            nsHome.appendingPathComponent("bin"),
            nsHome.appendingPathComponent(".opencode/bin"),
            nsHome.appendingPathComponent(".kimi-code/bin"),
            nsHome.appendingPathComponent(".claude/local"),
            nsHome.appendingPathComponent(".local/share/mise/shims"),
            nsHome.appendingPathComponent(".volta/bin"),
            nsHome.appendingPathComponent(".bun/bin")
        ]
        paths.append(contentsOf: nvmNodeBinDirectories(homeDirectory: trimmedHome, fileManager: fileManager))
        return deduplicated(paths)
    }

    static func augmentedSearchPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> [String] {
        var paths = environment["PATH"]?
            .split(separator: ":")
            .map(String.init) ?? []

        let envHome = environment["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let homeDirectory = envHome.isEmpty ? fileManager.homeDirectoryForCurrentUser.path : envHome

        paths.append(contentsOf: userSearchPaths(homeDirectory: homeDirectory, fileManager: fileManager))
        paths.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/opt/local/bin",
            "/usr/bin",
            "/bin"
        ])

        return deduplicated(paths)
    }

    static func detectInstalledAgents(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> [DetectedACPAgent] {
        let searchPaths = augmentedSearchPaths(environment: environment, fileManager: fileManager)
        return detectInstalledAgents(searchPaths: searchPaths, fileManager: fileManager)
    }

    static func detectInstalledAgents(
        searchPaths: [String],
        fileManager: FileManager = .default
    ) -> [DetectedACPAgent] {
        presets.compactMap { preset in
            guard let resolvedURL = resolveExecutableURL(
                named: preset.executableName,
                searchPaths: searchPaths,
                fileManager: fileManager
            ) else {
                return nil
            }
            return DetectedACPAgent(preset: preset, resolvedExecutablePath: resolvedURL.path)
        }
    }

    private static func resolveExecutableURL(
        named executableName: String,
        searchPaths: [String],
        fileManager: FileManager
    ) -> URL? {
        guard !executableName.isEmpty, !executableName.contains("/") else { return nil }
        for directory in searchPaths where !directory.isEmpty {
            let candidate = (directory as NSString).appendingPathComponent(executableName)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue,
               fileManager.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    private static func nvmNodeBinDirectories(
        homeDirectory: String,
        fileManager: FileManager
    ) -> [String] {
        let versionsRoot = (homeDirectory as NSString).appendingPathComponent(".nvm/versions/node")
        guard let versionNames = try? fileManager.contentsOfDirectory(atPath: versionsRoot) else {
            return []
        }

        let sortedVersions = versionNames.sorted { lhs, rhs in
            compareSemverDescending(lhs, rhs)
        }

        return sortedVersions.compactMap { version in
            let binPath = ((versionsRoot as NSString).appendingPathComponent(version) as NSString)
                .appendingPathComponent("bin")
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: binPath, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                return nil
            }
            return binPath
        }
    }

    private static func compareSemverDescending(_ lhs: String, _ rhs: String) -> Bool {
        let leftParts = semverParts(lhs)
        let rightParts = semverParts(rhs)
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let left = index < leftParts.count ? leftParts[index] : 0
            let right = index < rightParts.count ? rightParts[index] : 0
            if left != right {
                return left > right
            }
        }
        return lhs > rhs
    }

    private static func semverParts(_ raw: String) -> [Int] {
        let stripped = raw.hasPrefix("v") || raw.hasPrefix("V") ? String(raw.dropFirst()) : raw
        var parts: [Int] = []
        for segment in stripped.split(separator: ".") {
            let numericPrefix = segment.prefix(while: \.isNumber)
            guard let value = Int(numericPrefix) else { break }
            parts.append(value)
        }
        return parts
    }

    private static func deduplicated(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(paths.count)
        for path in paths where !path.isEmpty {
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }
}
