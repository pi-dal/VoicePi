import Foundation

struct VoicePiConfigPaths: Equatable {
    let rootDirectoryURL: URL
    let configuration: VoicePiFileConfiguration
    let configFileURL: URL
    let migrationMarkerURL: URL
    let userPromptURL: URL
    let promptPresetsDirectoryURL: URL
    let dictionaryURL: URL
    let dictionarySuggestionsURL: URL
    let processorsURL: URL
    let promptWorkspaceURL: URL
    let historyDirectoryURL: URL

    init(
        rootDirectoryURL: URL = VoicePiConfigPaths.defaultRootDirectoryURL(),
        configuration: VoicePiFileConfiguration = .init()
    ) {
        let standardizedRoot = rootDirectoryURL.standardizedFileURL
        self.rootDirectoryURL = standardizedRoot
        self.configuration = configuration
        self.configFileURL = standardizedRoot.appendingPathComponent("config.toml", isDirectory: false)
        self.migrationMarkerURL = standardizedRoot.appendingPathComponent(".migration-version", isDirectory: false)
        self.userPromptURL = Self.resolvePath(configuration.paths.userPrompt, relativeTo: standardizedRoot, isDirectory: false)
        self.promptPresetsDirectoryURL = Self.resolvePath(configuration.paths.userPromptsDirectory, relativeTo: standardizedRoot, isDirectory: true)
        self.dictionaryURL = Self.resolvePath(configuration.paths.dictionary, relativeTo: standardizedRoot, isDirectory: false)
        self.dictionarySuggestionsURL = Self.resolvePath(configuration.paths.dictionarySuggestions, relativeTo: standardizedRoot, isDirectory: false)
        self.processorsURL = Self.resolvePath(configuration.paths.processors, relativeTo: standardizedRoot, isDirectory: false)
        self.promptWorkspaceURL = Self.resolvePath(configuration.paths.promptWorkspace, relativeTo: standardizedRoot, isDirectory: false)
        self.historyDirectoryURL = Self.resolvePath(configuration.history.directory, relativeTo: standardizedRoot, isDirectory: true)
    }

    static func defaultRootDirectoryURL(
        fileManager: FileManager = .default
    ) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("voicepi", isDirectory: true)
            .standardizedFileURL
    }

    func promptPresetFileURL(for presetID: String) -> URL {
        promptPresetsDirectoryURL.appendingPathComponent(
            Self.promptPresetFilename(for: presetID),
            isDirectory: false
        )
    }

    func historyFileURL(for date: Date) -> URL {
        historyDirectoryURL.appendingPathComponent("\(Self.historyMonthString(for: date)).jsonl", isDirectory: false)
    }

    private static let utcGregorianCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private static let allowedPresetIDCharacters = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "._-"))

    private static func resolvePath(_ rawPath: String, relativeTo rootDirectoryURL: URL, isDirectory: Bool) -> URL {
        let expanded = rawPath.hasPrefix("~")
            ? (rawPath as NSString).expandingTildeInPath
            : rawPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded, isDirectory: isDirectory).standardizedFileURL
        }

        return rootDirectoryURL
            .appendingPathComponent(expanded, isDirectory: isDirectory)
            .standardizedFileURL
    }

    static func historyMonthString(for date: Date) -> String {
        let components = utcGregorianCalendar.dateComponents([.year, .month], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let yearString = year >= 1000 ? String(year) : String(format: "%04d", year)
        return month < 10 ? "\(yearString)-0\(month)" : "\(yearString)-\(month)"
    }

    static func promptPresetFilename(for presetID: String) -> String {
        let trimmed = presetID.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = ""
        base.reserveCapacity(trimmed.utf8.count)
        for scalar in trimmed.unicodeScalars {
            if allowedPresetIDCharacters.contains(scalar) {
                base.unicodeScalars.append(scalar)
            } else {
                base.append("_")
            }
        }
        return (base.isEmpty ? "prompt" : base) + ".json"
    }
}
