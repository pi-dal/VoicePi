import Foundation
import os
import OSLog

// MARK: - Lexicon Source

public enum LexiconSource: String, Codable, Sendable {
    case voiceHistory
    case userHistory
}

// MARK: - Shared Lexicon Entry

/// A single phrase extracted from voice recognition history, stored in
/// the App Group shared container so the keyboard extension can use it
/// as a `voiceHistory` / `userHistory` candidate source.
public struct SharedLexiconEntry: Codable, Equatable, Sendable {
    public let phrase: String
    public let pinyin: String
    public let source: LexiconSource
    public var frequency: Int
    public var lastUsed: Date

    public init(
        phrase: String,
        pinyin: String,
        source: LexiconSource,
        frequency: Int = 0,
        lastUsed: Date = Date()
    ) {
        self.phrase = phrase
        self.pinyin = pinyin
        self.source = source
        self.frequency = frequency
        self.lastUsed = lastUsed
    }
}

// MARK: - Lexicon Document

/// Wraps the entries array with a schema version for forward compatibility.
///
/// The `schemaVersion` field ensures that when macOS (or any future target)
/// reads a file written by iOS, it can detect schema changes and handle
/// migration. The custom decoder defaults to version 0 (legacy) when the
/// field is absent, so old files remain readable.
struct LexiconDocument: Codable {
    /// Schema version for migration support.
    /// - 0: legacy (no version field, entries only)
    /// - 1: initial schema with version field
    var schemaVersion: Int = 1
    var entries: [SharedLexiconEntry] = []

    init(entries: [SharedLexiconEntry] = []) {
        self.schemaVersion = 1
        self.entries = entries
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        entries = try container.decodeIfPresent([SharedLexiconEntry].self, forKey: .entries) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(entries, forKey: .entries)
    }
}

// MARK: - Phrase → Pinyin Key Converter

/// Converts Chinese text to a spaced pinyin key suitable for querying
/// the phrase dictionary.
///
/// Uses `CFStringTransform` (system level, no third-party dependency).
/// Known limitation: uncommon polyphone characters may produce the
/// wrong reading. Accepted as Phase 2 trade-off.
public enum PhrasePinyinConverter {
    /// Convert Chinese text to a space-separated toneless pinyin key.
    ///
    /// ```
    /// phraseToPinyinKey("我想你")  // → "wo xiang ni"
    /// ```
    public static func phraseToPinyinKey(_ chinese: String) -> String? {
        let mutable = NSMutableString(string: chinese) as CFMutableString
        guard CFStringTransform(mutable, nil, kCFStringTransformToLatin, false) else { return nil }
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = mutable as String
        var result = String()
        result.reserveCapacity(latin.utf8.count)
        var pendingSpace = false
        var hasContent = false
        for token in latin.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = token.trimmingCharacters(in: .punctuationCharacters)
            guard !cleaned.isEmpty else { continue }
            if hasContent && pendingSpace {
                result.append(" ")
            }
            result.append(cleaned)
            hasContent = true
            pendingSpace = true
        }
        return result.isEmpty ? nil : result
    }
}

// MARK: - Shared Lexicon Store

/// Reads and writes the shared lexicon JSON file.
///
/// **iOS**: Uses an App Group container (`group.com.pidal.voicepi.shared`) so both
/// the Host App and Keyboard Extension can access the same file.
///
/// **macOS**: Pass a `directoryURL` pointing to the Application Support
/// directory (App Groups are not required). Both platforms use the same
/// `LexiconDocument` schema for cross-compatibility.
///
/// The file is named `shared_lexicon.json` inside the chosen directory.
///
/// ## Concurrency
///
/// `replaceSource(_:with:)` uses `NSFileCoordinator` with the `.forMerging`
/// option to safely coordinate read-merge-write across processes (keyboard
/// extension and host app). `loadLexicon()` is a direct read (stale reads
/// are acceptable — the next reload picks up changes).
public final class SharedLexiconStore: @unchecked Sendable {
    public static let suiteName = "group.com.pidal.voicepi.shared"
    private static let fileName = "shared_lexicon.json"

    private let suiteName: String
    private let customDirectoryURL: URL?
    private let coderLock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Create a store reading from/writing to a custom directory.
    ///
    /// - Parameter directoryURL: If provided, the file is stored at
    ///   `<directoryURL>/shared_lexicon.json` without using App Groups.
    ///   Use this on macOS (pass `Application Support/VoicePi`).
    public init(
        directoryURL: URL? = nil,
        suiteName: String = SharedLexiconStore.suiteName,
        encoder: JSONEncoder = JSONEncoder(),
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.customDirectoryURL = directoryURL
        self.suiteName = suiteName
        self.encoder = encoder
        self.decoder = decoder
    }

    /// The URL for the shared lexicon file.
    /// - macOS path: `<directoryURL>/shared_lexicon.json`
    /// - iOS path: `<AppGroup>/shared_lexicon.json`
    private func fileURL() -> URL? {
        if let customDir = customDirectoryURL {
            return customDir.appendingPathComponent(SharedLexiconStore.fileName)
        }
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: suiteName
        ) else {
            return nil
        }
        return containerURL.appendingPathComponent(SharedLexiconStore.fileName)
    }

    /// Load all entries from the shared lexicon file.
    /// Returns an empty array if the file doesn't exist yet.
    public func loadLexicon() -> [SharedLexiconEntry] {
        guard let url = fileURL(),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let doc = coderLock.withLock({ try? decoder.decode(LexiconDocument.self, from: data) })
        else {
            return []
        }
        return doc.entries
    }

    /// Overwrite the entire shared lexicon file.
    /// This is an atomic write — the caller is responsible for merging.
    public func saveLexicon(_ entries: [SharedLexiconEntry]) {
        guard let url = fileURL() else {
            os_log(.error, "[SharedLexicon] App Group container unavailable")
            return
        }
        do {
            let doc = LexiconDocument(entries: entries)
            let data = try coderLock.withLock { try encoder.encode(doc) }
            try data.write(to: url, options: .atomic)
        } catch {
            os_log(.error, "[SharedLexicon] save failed: %{public}@", error.localizedDescription)
        }
    }

    /// Replace all entries matching a specific source with new entries.
    /// Other sources' entries are preserved.
    ///
    /// Uses `NSFileCoordinator` with `.forMerging` to prevent data loss
    /// when the keyboard extension (writing `.userHistory`) and host app
    /// (writing `.voiceHistory`) access the file concurrently across processes.
    public func replaceSource(_ source: LexiconSource, with entries: [SharedLexiconEntry]) {
        guard let url = fileURL() else { return }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?

        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordinatorError) {
            writingURL in
            do {
                // Read current state from the coordinated URL
                var existing: [SharedLexiconEntry] = []
                if FileManager.default.fileExists(atPath: writingURL.path) {
                    let data = try Data(contentsOf: writingURL)
                    let doc = try self.coderLock.withLock { try self.decoder.decode(LexiconDocument.self, from: data) }
                    existing = doc.entries
                }

                // Merge: remove old entries for this source, add new ones
                existing.removeAll { $0.source == source }
                existing.append(contentsOf: entries)

                // Write back atomically
                let doc = LexiconDocument(entries: existing)
                let data = try self.coderLock.withLock { try self.encoder.encode(doc) }
                try data.write(to: writingURL, options: .atomic)
            } catch {
                os_log(.error, "[SharedLexicon] replaceSource failed: %{public}@",
                       error.localizedDescription)
            }
        }

        if let coordinatorError {
            os_log(.error, "[SharedLexicon] file coordination failed: %{public}@",
                   coordinatorError.localizedDescription)
        }
    }
}
