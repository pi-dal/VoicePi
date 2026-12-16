import Foundation

// MARK: - History Entry

/// A single history record representing one successful voice-to-text commit.
/// Ported from macOS `Sources/VoicePi/Adapters/Persistence/HistoryStore.swift`.
public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public let createdAt: Date
    public let characterCount: Int
    public let wordCount: Int
    public let recordingDurationMilliseconds: Int

    public init(
        id: UUID = UUID(),
        text: String,
        createdAt: Date = Date(),
        characterCount: Int? = nil,
        wordCount: Int? = nil,
        recordingDurationMilliseconds: Int = 0
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        if let characterCount, let wordCount {
            self.characterCount = max(0, characterCount)
            self.wordCount = max(0, wordCount)
        } else {
            let counts = HistoryTextUsageCounter.count(in: text)
            self.characterCount = max(0, characterCount ?? counts.characterCount)
            self.wordCount = max(0, wordCount ?? counts.wordCount)
        }
        self.recordingDurationMilliseconds = max(0, recordingDurationMilliseconds)
    }
}

// MARK: - History Document

/// Wrapper for a collection of history entries.
public struct HistoryDocument: Codable, Equatable, Sendable {
    public var entries: [HistoryEntry] = []

    public init(entries: [HistoryEntry] = []) {
        self.entries = entries
    }
}

// MARK: - History JSONL Record

/// JSONL wire format for history entries — uses snake_case keys
/// matching the macOS on-disk format.
struct HistoryJSONLRecord: Codable {
    let id: UUID
    let text: String
    let createdAt: Date
    let characterCount: Int
    let wordCount: Int
    let recordingDurationMilliseconds: Int

    private enum CodingKeys: String, CodingKey {
        case id
        case text
        case createdAt = "created_at"
        case characterCount = "character_count"
        case wordCount = "word_count"
        case recordingDurationMilliseconds = "recording_duration_milliseconds"
    }

    init(entry: HistoryEntry) {
        self.id = entry.id
        self.text = entry.text
        self.createdAt = entry.createdAt
        self.characterCount = entry.characterCount
        self.wordCount = entry.wordCount
        self.recordingDurationMilliseconds = entry.recordingDurationMilliseconds
    }

    var entry: HistoryEntry {
        HistoryEntry(
            id: id,
            text: text,
            createdAt: createdAt,
            characterCount: characterCount,
            wordCount: wordCount,
            recordingDurationMilliseconds: recordingDurationMilliseconds
        )
    }
}

// MARK: - Text Usage Counter

/// Character and word counting algorithm matching macOS.
/// CJK characters are counted individually and trigger word boundaries.
/// Latin word characters: letters (A-Z/a-z), digits (0-9), apostrophe (0x27).
enum HistoryTextUsageCounter {
    static func count(in text: String) -> (characterCount: Int, wordCount: Int) {
        var characterCount = 0
        var wordCount = 0
        var inWord = false

        for scalar in text.unicodeScalars {
            let value = scalar.value
            if isCJKCharacter(value) {
                characterCount += 1
                if inWord {
                    wordCount += 1
                    inWord = false
                }
            } else if isLatinWordCharacter(value) {
                if !inWord {
                    inWord = true
                }
            } else if inWord {
                wordCount += 1
                inWord = false
            }
        }

        if inWord {
            wordCount += 1
        }

        return (characterCount, wordCount)
    }

    private static func isCJKCharacter(_ value: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(value)
            || (0x3400...0x4DBF).contains(value)
            || (0xF900...0xFAFF).contains(value)
    }

    private static func isLatinWordCharacter(_ value: UInt32) -> Bool {
        (0x41...0x5A).contains(value)
            || (0x61...0x7A).contains(value)
            || (0x30...0x39).contains(value)
            || value == 0x27
    }
}

// MARK: - History Usage Stats

/// Aggregated statistics computed from history entries.
/// Ported from macOS `Sources/VoicePi/Adapters/Persistence/HistoryStore.swift`.
public struct HistoryUsageStats: Equatable, Sendable {
    public let sessionCount: Int
    public let totalRecordingDurationMilliseconds: Int
    public let totalCharacterCount: Int
    public let totalWordCount: Int

    public static let empty = HistoryUsageStats(
        sessionCount: 0,
        totalRecordingDurationMilliseconds: 0,
        totalCharacterCount: 0,
        totalWordCount: 0
    )

    public init(
        sessionCount: Int,
        totalRecordingDurationMilliseconds: Int,
        totalCharacterCount: Int,
        totalWordCount: Int
    ) {
        self.sessionCount = max(0, sessionCount)
        self.totalRecordingDurationMilliseconds = max(0, totalRecordingDurationMilliseconds)
        self.totalCharacterCount = max(0, totalCharacterCount)
        self.totalWordCount = max(0, totalWordCount)
    }

    public init(entries: [HistoryEntry]) {
        var sessionCount = 0
        var totalRecordingDurationMilliseconds = 0
        var totalCharacterCount = 0
        var totalWordCount = 0

        for entry in entries {
            sessionCount += 1
            totalRecordingDurationMilliseconds += entry.recordingDurationMilliseconds
            totalCharacterCount += entry.characterCount
            totalWordCount += entry.wordCount
        }

        self.init(
            sessionCount: sessionCount,
            totalRecordingDurationMilliseconds: totalRecordingDurationMilliseconds,
            totalCharacterCount: totalCharacterCount,
            totalWordCount: totalWordCount
        )
    }
}
