import Foundation
import TOMLKit

struct VoicePiProcessorsDocument: Codable, Equatable {
    var entries: [ExternalProcessorEntry]
    var selectedEntryID: String?

    init(
        entries: [ExternalProcessorEntry] = [],
        selectedEntryID: String? = nil
    ) {
        self.entries = entries
        self.selectedEntryID = selectedEntryID
    }
}

private struct PromptWorkspaceManifest: Codable, Equatable {
    var activeSelection: PromptActiveSelection
    var strictModeEnabled: Bool
    var userPresetIDs: [String]

    init(
        activeSelection: PromptActiveSelection = .builtInDefault,
        strictModeEnabled: Bool = true,
        userPresetIDs: [String] = []
    ) {
        self.activeSelection = activeSelection
        self.strictModeEnabled = strictModeEnabled
        self.userPresetIDs = userPresetIDs
    }

    init(workspace: PromptWorkspaceSettings) {
        self.activeSelection = workspace.activeSelection
        self.strictModeEnabled = workspace.strictModeEnabled
        self.userPresetIDs = workspace.userPresets.map(\.id)
    }
}

private struct LoadedPromptWorkspaceDocument {
    let workspace: PromptWorkspaceSettings
    let preferredPresetIDs: [String]
    let wasLegacyEmbedded: Bool
}

final class VoicePiConfigStore {
    private let basePaths: VoicePiConfigPaths
    private let fileManager: FileManager
    private let tomlEncoder: TOMLEncoder
    private let tomlDecoder: TOMLDecoder
    private let jsonEncoder: JSONEncoder
    private let jsonDecoder: JSONDecoder
    private var ensuredDirectoryPaths: Set<String> = []
    private var lastWrittenPresetBytes: [String: Data] = [:]

    init(
        paths: VoicePiConfigPaths = .init(),
        fileManager: FileManager = .default,
        tomlEncoder: TOMLEncoder = TOMLEncoder(),
        tomlDecoder: TOMLDecoder = TOMLDecoder(),
        jsonEncoder: JSONEncoder = JSONEncoder(),
        jsonDecoder: JSONDecoder = JSONDecoder()
    ) {
        self.basePaths = paths
        self.fileManager = fileManager
        self.tomlEncoder = tomlEncoder
        self.tomlDecoder = tomlDecoder
        self.jsonEncoder = jsonEncoder
        self.jsonDecoder = jsonDecoder
        self.jsonEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    var rootDirectoryURL: URL { basePaths.rootDirectoryURL }

    func resolvedPaths(for configuration: VoicePiFileConfiguration) -> VoicePiConfigPaths {
        VoicePiConfigPaths(
            rootDirectoryURL: basePaths.rootDirectoryURL,
            configuration: configuration
        )
    }

    func hasConfigFile() -> Bool {
        fileManager.fileExists(atPath: basePaths.configFileURL.path)
    }

    func ensureConfigRootExists(configuration: VoicePiFileConfiguration = .init()) throws {
        let resolved = resolvedPaths(for: configuration)
        try ensureDirectoryExists(resolved.rootDirectoryURL)
        try ensureDirectoryExists(resolved.historyDirectoryURL)
        try ensureDirectoryExists(resolved.promptPresetsDirectoryURL)
    }

    private func ensureDirectoryExists(_ directoryURL: URL) throws {
        let path = directoryURL.path
        if ensuredDirectoryPaths.contains(path) {
            return
        }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        ensuredDirectoryPaths.insert(path)
    }

    func loadConfiguration() throws -> VoicePiFileConfiguration {
        if !hasConfigFile() {
            let defaultConfiguration = VoicePiFileConfiguration()
            try saveConfiguration(defaultConfiguration)
            return defaultConfiguration
        }

        let tomlString = try String(contentsOf: basePaths.configFileURL, encoding: .utf8)
        return try tomlDecoder.decode(VoicePiFileConfiguration.self, from: tomlString)
    }

    func saveConfiguration(_ configuration: VoicePiFileConfiguration) throws {
        try ensureConfigRootExists(configuration: configuration)
        let tomlString = try tomlEncoder.encode(configuration)
        try tomlString.write(
            to: basePaths.configFileURL,
            atomically: true,
            encoding: .utf8
        )
    }

    func loadUserPrompt(configuration: VoicePiFileConfiguration) throws -> String {
        try loadTextFile(at: resolvedPaths(for: configuration).userPromptURL)
    }

    func saveUserPrompt(
        _ prompt: String,
        configuration: VoicePiFileConfiguration
    ) throws {
        try saveTextFile(prompt, to: resolvedPaths(for: configuration).userPromptURL)
    }

    func loadPromptWorkspace(
        configuration: VoicePiFileConfiguration,
        normalizeLegacyStorage: Bool = false
    ) throws -> PromptWorkspaceSettings {
        let paths = resolvedPaths(for: configuration)
        let loadedDocument = try loadPromptWorkspaceDocument(
            at: paths.promptWorkspaceURL,
            fallback: PromptWorkspaceSettings()
        )
        let filePresets = try loadPromptPresetFiles(from: paths.promptPresetsDirectoryURL)
        let effectiveWorkspace: PromptWorkspaceSettings
        if filePresets.isEmpty {
            effectiveWorkspace = loadedDocument.workspace
        } else {
            effectiveWorkspace = PromptWorkspaceSettings(
                activeSelection: loadedDocument.workspace.activeSelection,
                strictModeEnabled: loadedDocument.workspace.strictModeEnabled,
                userPresets: orderedPromptPresets(
                    from: filePresets,
                    preferredIDs: loadedDocument.preferredPresetIDs
                )
            )
        }

        if normalizeLegacyStorage && loadedDocument.wasLegacyEmbedded {
            try savePromptWorkspace(effectiveWorkspace, configuration: configuration)
        }

        return effectiveWorkspace
    }

    func savePromptWorkspaceManifest(
        _ workspace: PromptWorkspaceSettings,
        configuration: VoicePiFileConfiguration
    ) throws {
        let paths = resolvedPaths(for: configuration)
        try ensureConfigRootExists(configuration: configuration)
        let userPresets = workspace.userPresets.filter { $0.source == .user }
        let manifest = PromptWorkspaceManifest(
            activeSelection: workspace.activeSelection,
            strictModeEnabled: workspace.strictModeEnabled,
            userPresetIDs: userPresets.map(\.id)
        )
        try saveJSONDocument(manifest, to: paths.promptWorkspaceURL)
    }

    func savePromptWorkspace(
        _ workspace: PromptWorkspaceSettings,
        configuration: VoicePiFileConfiguration
    ) throws {
        let paths = resolvedPaths(for: configuration)
        try ensureConfigRootExists(configuration: configuration)

        let userPresets = workspace.userPresets.filter { $0.source == .user }

        var expectedFilenames: Set<String> = []
        expectedFilenames.reserveCapacity(userPresets.count)
        for preset in userPresets {
            let fileURL = paths.promptPresetFileURL(for: preset.id)
            let path = fileURL.path
            expectedFilenames.insert(fileURL.lastPathComponent)

            let encoded = try jsonEncoder.encode(preset)
            // Skip rewriting unchanged preset files to avoid redundant atomic disk writes and mtime churn.
            if lastWrittenPresetBytes[path] == encoded, fileManager.fileExists(atPath: path) {
                continue
            }
            if let existing = try? Data(contentsOf: fileURL), existing == encoded {
                lastWrittenPresetBytes[path] = encoded
                continue
            }
            try writeDataAtomically(encoded, to: fileURL)
            lastWrittenPresetBytes[path] = encoded
        }

        let existingPresetFiles = try fileManager.contentsOfDirectory(
            at: paths.promptPresetsDirectoryURL,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension.lowercased() == "json" }

        for fileURL in existingPresetFiles where !expectedFilenames.contains(fileURL.lastPathComponent) {
            try fileManager.removeItem(at: fileURL)
            lastWrittenPresetBytes.removeValue(forKey: fileURL.path)
        }

        let manifest = PromptWorkspaceManifest(
            activeSelection: workspace.activeSelection,
            strictModeEnabled: workspace.strictModeEnabled,
            userPresetIDs: userPresets.map(\.id)
        )
        try saveJSONDocument(manifest, to: paths.promptWorkspaceURL)
    }

    func normalizePromptWorkspaceStorageIfNeeded(
        configuration: VoicePiFileConfiguration
    ) throws {
        _ = try loadPromptWorkspace(configuration: configuration, normalizeLegacyStorage: true)
    }

    func loadExternalProcessors(configuration: VoicePiFileConfiguration) throws -> VoicePiProcessorsDocument {
        try loadJSONDocument(
            at: resolvedPaths(for: configuration).processorsURL,
            fallback: VoicePiProcessorsDocument()
        )
    }

    func saveExternalProcessors(
        _ document: VoicePiProcessorsDocument,
        configuration: VoicePiFileConfiguration
    ) throws {
        try saveJSONDocument(
            document,
            to: resolvedPaths(for: configuration).processorsURL
        )
    }

    func loadDictionary(configuration: VoicePiFileConfiguration) throws -> DictionaryDocument {
        try loadJSONDocument(
            at: resolvedPaths(for: configuration).dictionaryURL,
            fallback: DictionaryDocument()
        )
    }

    func saveDictionary(
        _ dictionary: DictionaryDocument,
        configuration: VoicePiFileConfiguration
    ) throws {
        try saveJSONDocument(
            dictionary,
            to: resolvedPaths(for: configuration).dictionaryURL
        )
    }

    func loadDictionarySuggestions(configuration: VoicePiFileConfiguration) throws -> DictionarySuggestionDocument {
        try loadJSONDocument(
            at: resolvedPaths(for: configuration).dictionarySuggestionsURL,
            fallback: DictionarySuggestionDocument()
        )
    }

    func saveDictionarySuggestions(
        _ suggestions: DictionarySuggestionDocument,
        configuration: VoicePiFileConfiguration
    ) throws {
        try saveJSONDocument(
            suggestions,
            to: resolvedPaths(for: configuration).dictionarySuggestionsURL
        )
    }

    private func loadTextFile(at url: URL) throws -> String {
        if !fileManager.fileExists(atPath: url.path) {
            try saveTextFile("", to: url)
            return ""
        }

        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }

    private func loadPromptWorkspaceDocument(
        at url: URL,
        fallback: PromptWorkspaceSettings
    ) throws -> LoadedPromptWorkspaceDocument {
        guard fileManager.fileExists(atPath: url.path) else {
            return .init(
                workspace: fallback,
                preferredPresetIDs: fallback.userPresets.map(\.id),
                wasLegacyEmbedded: false
            )
        }

        let data = try Data(contentsOf: url)
        if data.isEmpty {
            return .init(
                workspace: fallback,
                preferredPresetIDs: fallback.userPresets.map(\.id),
                wasLegacyEmbedded: false
            )
        }
        if let manifest = try? jsonDecoder.decode(PromptWorkspaceManifest.self, from: data) {
            return .init(
                workspace: PromptWorkspaceSettings(
                    activeSelection: manifest.activeSelection,
                    strictModeEnabled: manifest.strictModeEnabled,
                    userPresets: []
                ),
                preferredPresetIDs: manifest.userPresetIDs,
                wasLegacyEmbedded: false
            )
        }

        let workspace = try jsonDecoder.decode(PromptWorkspaceSettings.self, from: data)
        return .init(
            workspace: workspace,
            preferredPresetIDs: workspace.userPresets.map(\.id),
            wasLegacyEmbedded: !workspace.userPresets.isEmpty
        )
    }

    private func loadPromptPresetFiles(from directoryURL: URL) throws -> [PromptPreset] {
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            return []
        }

        let files = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension.lowercased() == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        return try files.map { fileURL in
            let data = try Data(contentsOf: fileURL)
            return try jsonDecoder.decode(PromptPreset.self, from: data)
        }
    }

    private func orderedPromptPresets(
        from presets: [PromptPreset],
        preferredIDs: [String]
    ) -> [PromptPreset] {
        let presetsByID = Dictionary(
            presets.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        var orderedPresets: [PromptPreset] = []
        var remainingPresets = presetsByID

        let effectiveIDs = preferredIDs.isEmpty ? presets.map(\.id) : preferredIDs
        for presetID in effectiveIDs {
            guard let preset = remainingPresets.removeValue(forKey: presetID) else { continue }
            orderedPresets.append(preset)
        }

        if !remainingPresets.isEmpty {
            orderedPresets.append(
                contentsOf: remainingPresets.values.sorted {
                    $0.resolvedTitle.localizedCaseInsensitiveCompare($1.resolvedTitle) == .orderedAscending
                }
            )
        }

        return orderedPresets
    }

    private func saveTextFile(_ value: String, to url: URL) throws {
        try writeDataAtomically(Data(value.utf8), to: url)
    }

    private func loadJSONDocument<T: Codable>(
        at url: URL,
        fallback: T
    ) throws -> T {
        if !fileManager.fileExists(atPath: url.path) {
            try saveJSONDocument(fallback, to: url)
            return fallback
        }

        let data = try Data(contentsOf: url)
        if data.isEmpty {
            try saveJSONDocument(fallback, to: url)
            return fallback
        }
        return try jsonDecoder.decode(T.self, from: data)
    }

    private func saveJSONDocument<T: Codable>(
        _ value: T,
        to url: URL
    ) throws {
        let data = try jsonEncoder.encode(value)
        try writeDataAtomically(data, to: url)
    }

    private func writeDataAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try ensureDirectoryExists(directory)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            ensuredDirectoryPaths.remove(directory.path)
            try ensureDirectoryExists(directory)
            try data.write(to: url, options: .atomic)
        }
    }
}
