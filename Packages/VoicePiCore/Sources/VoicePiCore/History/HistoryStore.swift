import Foundation

// MARK: - History Store Error

enum HistoryStoreError: LocalizedError, Equatable {
    case containerDirectoryUnavailable

    var errorDescription: String? {
        switch self {
        case .containerDirectoryUnavailable:
            return "VoicePi could not locate the App Group container for history storage."
        }
    }
}

// MARK: - History Storing Protocol

protocol HistoryStoring: AnyObject {
    func loadHistory() throws -> HistoryDocument
    func saveHistory(_ document: HistoryDocument) throws
    func appendEntry(text: String, recordingDurationMilliseconds: Int) throws
}

// MARK: - History Store

/// Persistent history store for voice-to-text commit records.
/// Ported from macOS `Sources/VoicePi/Adapters/Persistence/HistoryStore.swift`.
///
/// Supports two storage modes:
/// - `jsonFile`: legacy single-file JSON array (for backward compatibility)
/// - `monthlyJSONL`: current production path — directory of `yyyy-MM.jsonl` files
///
/// iOS default: `monthlyJSONL` in the App Group shared container.
///
/// maximumEntryCount (200) is enforced in `loadHistory()` only:
/// entries are truncated in memory after loading; on-disk JSONL files
/// are NOT trimmed on append. Matches macOS behavior exactly.
public final class HistoryStore: HistoryStoring, @unchecked Sendable {
    public static let maximumEntryCount = 200

    private enum StorageMode {
        case jsonFile(URL)
        case monthlyJSONL(URL)
    }

    private let storageMode: StorageMode
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let lineEncoder: JSONEncoder
    private let decoder: JSONDecoder

    // MARK: - Lifecycle

    public init(
        historyFileURL: URL,
        fileManager: FileManager = .default,
        encoder: JSONEncoder = JSONEncoder(),
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.storageMode = .jsonFile(historyFileURL)
        self.fileManager = fileManager
        self.encoder = encoder
        self.decoder = decoder
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let lineEncoder = JSONEncoder()
        lineEncoder.outputFormatting = [.sortedKeys]
        self.lineEncoder = lineEncoder
    }

    public init(
        historyDirectoryURL: URL,
        fileManager: FileManager = .default,
        encoder: JSONEncoder = JSONEncoder(),
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.storageMode = .monthlyJSONL(historyDirectoryURL)
        self.fileManager = fileManager
        self.encoder = encoder
        self.decoder = decoder
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let lineEncoder = JSONEncoder()
        lineEncoder.outputFormatting = [.sortedKeys]
        self.lineEncoder = lineEncoder
    }

    /// Convenience init using the App Group shared container.
    /// Creates / persists history in `<App Group container>/History/`.
    public convenience init(
        appGroupIdentifier: String = "group.com.pidal.voicepi.shared",
        fileManager: FileManager = .default
    ) throws {
        guard let containerURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            throw HistoryStoreError.containerDirectoryUnavailable
        }
        let historyDirectoryURL = containerURL
            .appendingPathComponent("History", isDirectory: true)
        self.init(historyDirectoryURL: historyDirectoryURL, fileManager: fileManager)
    }

    // MARK: - HistoryStoring

    public func loadHistory() throws -> HistoryDocument {
        switch storageMode {
        case .jsonFile(let historyFileURL):
            return try loadHistoryDocumentFile(from: historyFileURL)
        case .monthlyJSONL(let historyDirectoryURL):
            return try loadMonthlyHistory(from: historyDirectoryURL)
        }
    }

    public func saveHistory(_ document: HistoryDocument) throws {
        switch storageMode {
        case .jsonFile(let historyFileURL):
            try saveHistoryDocumentFile(document, to: historyFileURL)
        case .monthlyJSONL(let historyDirectoryURL):
            try saveMonthlyHistory(document, to: historyDirectoryURL)
        }
    }

    public func appendEntry(text: String, recordingDurationMilliseconds: Int = 0) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch storageMode {
        case .jsonFile:
            var document = try loadHistory()
            document.entries.insert(
                HistoryEntry(
                    text: trimmed,
                    recordingDurationMilliseconds: recordingDurationMilliseconds
                ),
                at: 0
            )
            if document.entries.count > Self.maximumEntryCount {
                document.entries = Array(document.entries.prefix(Self.maximumEntryCount))
            }
            try saveHistory(document)
        case .monthlyJSONL(let historyDirectoryURL):
            try appendMonthlyJSONLEntry(
                HistoryEntry(
                    text: trimmed,
                    recordingDurationMilliseconds: recordingDurationMilliseconds
                ),
                to: historyDirectoryURL
            )
        }
    }

    // MARK: - JSON File Storage (legacy)

    private func loadHistoryDocumentFile(from historyFileURL: URL) throws -> HistoryDocument {
        if !fileManager.fileExists(atPath: historyFileURL.path) {
            let document = HistoryDocument()
            try saveHistoryDocumentFile(document, to: historyFileURL)
            return document
        }

        do {
            let data = try Data(contentsOf: historyFileURL)
            return try decoder.decode(HistoryDocument.self, from: data)
        } catch {
            try? fileManager.removeItem(at: historyFileURL)
            let document = HistoryDocument()
            try saveHistoryDocumentFile(document, to: historyFileURL)
            return document
        }
    }

    private func saveHistoryDocumentFile(_ document: HistoryDocument, to historyFileURL: URL) throws {
        let directory = historyFileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(document)
        try data.write(to: historyFileURL, options: .atomic)
    }

    // MARK: - Monthly JSONL Storage (current production)

    private func loadMonthlyHistory(from historyDirectoryURL: URL) throws -> HistoryDocument {
        if !fileManager.fileExists(atPath: historyDirectoryURL.path) {
            try fileManager.createDirectory(at: historyDirectoryURL, withIntermediateDirectories: true)
            return HistoryDocument()
        }

        let files = try fileManager.contentsOfDirectory(
            at: historyDirectoryURL,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension.lowercased() == "jsonl" }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }

        var entries: [HistoryEntry] = []
        entries.reserveCapacity(Self.maximumEntryCount)
        for file in files {
            let content = try String(contentsOf: file, encoding: .utf8)
            for line in content.split(whereSeparator: \.isNewline) {
                let data = Data(line.utf8)
                guard let record = try? decoder.decode(HistoryJSONLRecord.self, from: data) else {
                    continue
                }
                entries.append(record.entry)
            }
            if entries.count >= Self.maximumEntryCount {
                break
            }
        }

        entries.sort { $0.createdAt > $1.createdAt }
        if entries.count > Self.maximumEntryCount {
            entries = Array(entries.prefix(Self.maximumEntryCount))
        }

        return HistoryDocument(entries: entries)
    }

    private func saveMonthlyHistory(_ document: HistoryDocument, to historyDirectoryURL: URL) throws {
        try fileManager.createDirectory(at: historyDirectoryURL, withIntermediateDirectories: true)

        let existingFiles = try fileManager.contentsOfDirectory(
            at: historyDirectoryURL,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension.lowercased() == "jsonl" }

        let grouped = Dictionary(grouping: document.entries) { entry in
            Self.historyMonthString(for: entry.createdAt)
        }

        var writtenFilenames: Set<String> = []
        writtenFilenames.reserveCapacity(grouped.count)

        for month in grouped.keys.sorted() {
            let entries = (grouped[month] ?? []).sorted(by: { $0.createdAt > $1.createdAt })
            let lines = try entries.map { entry -> String in
                try Self.encodeMonthlyJSONLLine(for: entry, encoder: lineEncoder)
            }
            let payload = lines.isEmpty ? "" : "\(lines.joined(separator: "\n"))\n"
            let filename = "\(month).jsonl"
            let fileURL = historyDirectoryURL.appendingPathComponent(filename, isDirectory: false)
            try payload.write(to: fileURL, atomically: true, encoding: .utf8)
            writtenFilenames.insert(filename)
        }

        for file in existingFiles where !writtenFilenames.contains(file.lastPathComponent) {
            try fileManager.removeItem(at: file)
        }
    }

    private func appendMonthlyJSONLEntry(
        _ entry: HistoryEntry,
        to historyDirectoryURL: URL
    ) throws {
        try fileManager.createDirectory(at: historyDirectoryURL, withIntermediateDirectories: true)

        let fileURL = historyDirectoryURL.appendingPathComponent(
            "\(Self.historyMonthString(for: entry.createdAt)).jsonl",
            isDirectory: false
        )
        let payload = "\(try Self.encodeMonthlyJSONLLine(for: entry, encoder: lineEncoder))\n"

        if !fileManager.fileExists(atPath: fileURL.path) {
            try payload.write(to: fileURL, atomically: true, encoding: .utf8)
            return
        }

        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        guard let data = payload.data(using: .utf8) else { return }
        try handle.write(contentsOf: data)
    }

    // MARK: - Helpers

    private static let utcGregorianCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// Format a date as `yyyy-MM` for monthly JSONL file naming.
    /// Ported from `VoicePiConfigPaths.historyMonthString(for:)`.
    static func historyMonthString(for date: Date) -> String {
        let components = utcGregorianCalendar.dateComponents([.year, .month], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let yearString = year >= 1000 ? String(year) : String(format: "%04d", year)
        return month < 10 ? "\(yearString)-0\(month)" : "\(yearString)-\(month)"
    }

    /// Encode a single `HistoryEntry` as a JSONL line via `HistoryJSONLRecord`.
    private static func encodeMonthlyJSONLLine(for entry: HistoryEntry, encoder: JSONEncoder) throws -> String {
        let record = HistoryJSONLRecord(entry: entry)
        let data = try encoder.encode(record)
        guard let json = String(data: data, encoding: .utf8) else {
            throw HistoryStoreError.containerDirectoryUnavailable
        }
        return json
    }
}
