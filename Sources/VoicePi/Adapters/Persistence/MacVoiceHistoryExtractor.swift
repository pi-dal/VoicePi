import Foundation
import os
import OSLog
import VoicePiCore

// MARK: - macOS Voice History Extractor

/// Extracts Chinese phrases from the macOS HistoryStore and writes them
/// into the SharedLexiconStore (stored in Application Support).
///
/// This is the macOS counterpart of the iOS `VoiceHistoryExtractor`.
/// Both platforms now share the same extraction logic via `VoicePhraseExtractor`
/// and the same `SharedLexiconStore` / `LexiconDocument` schema.
enum MacVoiceHistoryExtractor {
    private static let lastFingerprintByStore = OSAllocatedUnfairLock<[ObjectIdentifier: UInt64]>(initialState: [:])

    /// Run extraction: read macOS history, extract phrases, write to shared lexicon.
    /// Call from a background queue — this is a synchronous operation.
    static func runExtraction(
        historyStore: HistoryStoring,
        sharedLexiconStore: SharedLexiconStore
    ) {
        let document: HistoryDocument
        do {
            document = try historyStore.loadHistory()
        } catch {
            os_log(.error, "[MacVoiceHistoryExtractor] loadHistory failed: %{public}@",
                   error.localizedDescription)
            return
        }

        let tuples = document.entries.map { (text: $0.text, date: $0.createdAt) }
        runExtraction(entries: tuples, sharedLexiconStore: sharedLexiconStore)
    }

    /// Run extraction from an in-memory snapshot of history entries without re-reading disk.
    static func runExtraction(
        entries: [(text: String, date: Date)],
        sharedLexiconStore: SharedLexiconStore
    ) {
        let storeKey = ObjectIdentifier(sharedLexiconStore)
        let fingerprint = entriesFingerprint(entries)
        let alreadyProcessed = lastFingerprintByStore.withLock { $0[storeKey] == fingerprint }
        if alreadyProcessed {
            return
        }

        guard !entries.isEmpty else {
            sharedLexiconStore.replaceSource(.voiceHistory, with: [])
            lastFingerprintByStore.withLock { $0[storeKey] = fingerprint }
            os_log(.debug, "[MacVoiceHistoryExtractor] No history entries to process")
            return
        }

        // Use shared extraction logic from VoicePiCore
        let lexiconEntries = VoicePhraseExtractor.buildLexiconEntries(
            fromHistoryEntries: entries,
            minFrequency: VoicePhraseExtractor.minFrequency,
            source: .voiceHistory
        )

        // Write to shared lexicon (also clears stale voiceHistory entries when empty)
        sharedLexiconStore.replaceSource(.voiceHistory, with: lexiconEntries)
        lastFingerprintByStore.withLock { $0[storeKey] = fingerprint }

        os_log(.debug, "[MacVoiceHistoryExtractor] extracted %d phrases from %d history records",
               lexiconEntries.count, entries.count)
    }

    static func entriesFingerprint(_ entries: [(text: String, date: Date)]) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        func mix(_ value: UInt64) {
            h ^= value
            h &*= 0x100000001b3
        }
        mix(UInt64(bitPattern: Int64(entries.count)))
        for (text, date) in entries {
            mix(UInt64(bitPattern: Int64(text.utf8.count)))
            mix(date.timeIntervalSinceReferenceDate.bitPattern)
            for byte in text.utf8 {
                mix(UInt64(byte))
            }
        }
        return h
    }

    /// Get or create the Application Support directory for the shared lexicon.
    static func sharedLexiconDirectory() -> URL? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }
        let voicePiDir = appSupport.appendingPathComponent("VoicePi", isDirectory: true)
        try? FileManager.default.createDirectory(at: voicePiDir, withIntermediateDirectories: true)
        return voicePiDir
    }
}
