import Foundation
import Testing
@testable import VoicePi

private struct MonthlyHistoryJSONLFixtureRecord: Codable {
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
}

struct HistoryStoreTests {
    @Test
    @MainActor
    func appModelHistoryPersistsAcrossReloadsAndKeepsNewestFirst() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let historyURL = root.appendingPathComponent("History.json", isDirectory: false)
        let defaults = UserDefaults(suiteName: "VoicePiTests.historyPersists.\(UUID().uuidString)")!
        let store = HistoryStore(historyFileURL: historyURL, fileManager: fileManager)
        let model = AppModel(defaults: defaults, historyStore: store)

        model.recordHistoryEntry(text: "First transcript")
        model.recordHistoryEntry(text: "Second transcript")

        let reloaded = AppModel(defaults: defaults, historyStore: store)

        #expect(reloaded.historyEntries.count == 2)
        #expect(reloaded.historyEntries[0].text == "Second transcript")
        #expect(reloaded.historyEntries[1].text == "First transcript")
    }

    @Test
    @MainActor
    func appModelHistoryTracksDurationAndTextUsageStats() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.Stats.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let historyURL = root.appendingPathComponent("History.json", isDirectory: false)
        let defaults = UserDefaults(suiteName: "VoicePiTests.historyStats.\(UUID().uuidString)")!
        let store = HistoryStore(historyFileURL: historyURL, fileManager: fileManager)
        let model = AppModel(defaults: defaults, historyStore: store)

        model.recordHistoryEntry(
            text: "你好 hello world",
            recordingDurationMilliseconds: 12_345
        )

        let entry = try #require(model.historyEntries.first)
        #expect(entry.characterCount == 2)
        #expect(entry.wordCount == 2)
        #expect(entry.recordingDurationMilliseconds == 12_345)
    }

    @Test
    @MainActor
    func appModelCanDeleteHistoryEntryAndPersistRemoval() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.Delete.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let historyURL = root.appendingPathComponent("History.json", isDirectory: false)
        let defaults = UserDefaults(suiteName: "VoicePiTests.historyDelete.\(UUID().uuidString)")!
        let store = HistoryStore(historyFileURL: historyURL, fileManager: fileManager)
        let model = AppModel(defaults: defaults, historyStore: store)

        model.recordHistoryEntry(text: "First transcript")
        model.recordHistoryEntry(text: "Second transcript")
        let deletedID = try #require(model.historyEntries.first?.id)

        model.deleteHistoryEntry(id: deletedID)

        #expect(model.historyEntries.count == 1)
        #expect(model.historyEntries.contains(where: { $0.id == deletedID }) == false)

        let reloaded = AppModel(defaults: defaults, historyStore: store)
        #expect(reloaded.historyEntries.count == 1)
        #expect(reloaded.historyEntries.contains(where: { $0.id == deletedID }) == false)
    }

    @Test
    func historyStoreDeletesLegacyHistoryAndResetsToCurrentSchema() throws {
        struct LegacyHistoryEntry: Codable {
            let id: UUID
            let text: String
            let createdAt: Date
        }

        struct LegacyHistoryDocument: Codable {
            let entries: [LegacyHistoryEntry]
        }

        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.Legacy.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let historyURL = root.appendingPathComponent("History.json", isDirectory: false)
        let store = HistoryStore(historyFileURL: historyURL, fileManager: fileManager)
        let legacyDocument = LegacyHistoryDocument(entries: [
            LegacyHistoryEntry(
                id: UUID(),
                text: "测试 hello world",
                createdAt: Date()
            )
        ])

        let legacyData = try JSONEncoder().encode(legacyDocument)
        try legacyData.write(to: historyURL, options: .atomic)

        let document = try store.loadHistory()
        #expect(document.entries.isEmpty)

        let persistedData = try Data(contentsOf: historyURL)
        let persistedDocument = try JSONDecoder().decode(HistoryDocument.self, from: persistedData)
        #expect(persistedDocument.entries.isEmpty)
    }

    @Test
    func historyStoreTrimsWhitespaceSkipsEmptyEntriesAndCapsSavedHistory() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.Cap.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let historyURL = root.appendingPathComponent("History.json", isDirectory: false)
        let store = HistoryStore(historyFileURL: historyURL, fileManager: fileManager)

        try store.appendEntry(text: "  kept  ")
        try store.appendEntry(text: "   ")

        for index in 0..<HistoryStore.maximumEntryCount + 4 {
            try store.appendEntry(text: "Item \(index)")
        }

        let document = try store.loadHistory()

        #expect(document.entries.count == HistoryStore.maximumEntryCount)
        #expect(document.entries.first?.text == "Item \(HistoryStore.maximumEntryCount + 3)")
        #expect(document.entries.contains(where: { $0.text == "kept" }) == false)
        #expect(document.entries.contains(where: { $0.text.isEmpty }) == false)
    }

    @Test
    func monthlyJSONLAppendOnlyDoesNotRewriteOlderMonthFiles() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.MonthlyAppend.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let store = HistoryStore(historyDirectoryURL: root, fileManager: fileManager)

        let calendar = Calendar(identifier: .gregorian)
        let currentDate = Date()
        let previousMonthDate = try #require(calendar.date(byAdding: .month, value: -1, to: currentDate))
        let previousMonthFileURL = root.appendingPathComponent(
            "\(VoicePiConfigPaths.historyMonthString(for: previousMonthDate)).jsonl",
            isDirectory: false
        )

        let preservedEntry = HistoryEntry(
            text: "Older month entry",
            createdAt: previousMonthDate,
            recordingDurationMilliseconds: 321
        )
        let preservedData = try JSONEncoder().encode(MonthlyHistoryJSONLFixtureRecord(entry: preservedEntry))
        let preservedLine = String(decoding: preservedData, as: UTF8.self)
        let originalPreviousMonthContents = "\(preservedLine)\n\n"
        try originalPreviousMonthContents.write(
            to: previousMonthFileURL,
            atomically: true,
            encoding: String.Encoding.utf8
        )

        try store.appendEntry(
            text: "Current month entry",
            recordingDurationMilliseconds: 654
        )

        let updatedPreviousMonthContents = try String(
            contentsOf: previousMonthFileURL,
            encoding: .utf8
        )
        #expect(updatedPreviousMonthContents == originalPreviousMonthContents)

        let currentMonthFileURL = root.appendingPathComponent(
            "\(VoicePiConfigPaths.historyMonthString(for: currentDate)).jsonl",
            isDirectory: false
        )
        let currentMonthContents = try String(contentsOf: currentMonthFileURL, encoding: .utf8)
        let currentMonthLines = currentMonthContents.split(whereSeparator: \.isNewline)
        #expect(currentMonthLines.count == 1)
        let appendedRecord = try JSONDecoder().decode(
            MonthlyHistoryJSONLFixtureRecord.self,
            from: Data(currentMonthLines[0].utf8)
        )
        #expect(appendedRecord.text == "Current month entry")
        #expect(appendedRecord.recordingDurationMilliseconds == 654)
    }

    @Test
    @MainActor
    func monthlyJSONLDeletePreservesOtherMonthsAndEntriesBeyondCap() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.DeleteSafe.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let store = HistoryStore(historyDirectoryURL: root, fileManager: fileManager)
        let defaults = UserDefaults(suiteName: "VoicePiTests.historyDeleteSafe.\(UUID().uuidString)")!

        // Write an archived older month file that sits beyond the 200-entry load cap.
        let archivedDate = Date(timeIntervalSince1970: 1_577_836_800) // 2020-01-01T00:00:00Z
        let archivedFileURL = root.appendingPathComponent("2020-01.jsonl", isDirectory: false)
        let archivedEntry = HistoryEntry(text: "Archived entry", createdAt: archivedDate)
        let archivedLine = String(decoding: try JSONEncoder().encode(MonthlyHistoryJSONLFixtureRecord(entry: archivedEntry)), as: UTF8.self)
        try "\(archivedLine)\n".write(to: archivedFileURL, atomically: true, encoding: .utf8)

        // Write 201 entries in current month so archived month is beyond maximumEntryCount.
        let currentMonth = VoicePiConfigPaths.historyMonthString(for: Date())
        let currentMonthURL = root.appendingPathComponent("\(currentMonth).jsonl", isDirectory: false)
        var lines: [String] = []
        let now = Date()
        for index in 0..<(HistoryStore.maximumEntryCount + 1) {
            let entry = HistoryEntry(
                text: "Current \(index)",
                createdAt: now.addingTimeInterval(Double(-index))
            )
            let encoded = try JSONEncoder().encode(MonthlyHistoryJSONLFixtureRecord(entry: entry))
            lines.append(String(decoding: encoded, as: UTF8.self))
        }
        try (lines.joined(separator: "\n") + "\n").write(to: currentMonthURL, atomically: true, encoding: .utf8)

        let model = AppModel(defaults: defaults, historyStore: store)
        let newestID = try #require(model.historyEntries.first?.id)
        model.deleteHistoryEntry(id: newestID)

        // Archived month file MUST still exist untouched!
        #expect(fileManager.fileExists(atPath: archivedFileURL.path))
        let archivedAfter = try String(contentsOf: archivedFileURL, encoding: .utf8)
        #expect(archivedAfter.contains("Archived entry"))
        #expect(model.historyEntries.contains(where: { $0.id == newestID }) == false)
    }

    @Test
    func historyMonthStringMatchesUTCGregorianYearMonth() {
        // 2020-01-01T00:00:00Z
        #expect(VoicePiConfigPaths.historyMonthString(for: Date(timeIntervalSince1970: 1_577_836_800)) == "2020-01")
        // 2026-12-31T23:59:59Z
        #expect(VoicePiConfigPaths.historyMonthString(for: Date(timeIntervalSince1970: 1_798_761_599)) == "2026-12")
    }

    @Test
    func monthlyJSONLLoadSkipsCorruptLineInsteadOfFailingAllHistory() throws {
        let fileManager = FileManager()
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("VoicePiTests.History.CorruptLine.\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let store = HistoryStore(historyDirectoryURL: root, fileManager: fileManager)
        let valid = HistoryEntry(text: "Valid transcript")
        let validLine = String(decoding: try JSONEncoder().encode(MonthlyHistoryJSONLFixtureRecord(entry: valid)), as: UTF8.self)
        let fileURL = root.appendingPathComponent("2026-04.jsonl", isDirectory: false)
        try "{corrupt json\n\(validLine)\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let loaded = try store.loadHistory()
        #expect(loaded.entries.count == 1)
        #expect(loaded.entries.first?.text == "Valid transcript")
    }
}
