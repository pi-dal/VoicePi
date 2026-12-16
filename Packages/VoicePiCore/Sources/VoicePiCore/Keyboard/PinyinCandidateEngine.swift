import Foundation

// MARK: - Candidate Models

/// Optional provenance badge surfaced on the keyboard candidate bar.
public enum KeyboardCandidateBadge: String, Codable, Equatable, Hashable, Sendable {
    case lexicon
    case greek
}

/// Ranked candidate produced by `PinyinCandidateEngine`.
public struct KeyboardCandidate: Equatable, Hashable, Sendable {
    public let text: String
    public let consumedPinyinLength: Int
    public let badge: KeyboardCandidateBadge?
    public let isRawLatin: Bool

    public init(
        text: String,
        consumedPinyinLength: Int,
        badge: KeyboardCandidateBadge? = nil,
        isRawLatin: Bool = false
    ) {
        self.text = text
        self.consumedPinyinLength = consumedPinyinLength
        self.badge = badge
        self.isRawLatin = isRawLatin
    }
}

// MARK: - Pinyin Candidate Engine

/// Pure-Swift 4-tier Mandarin Pinyin candidate ranker:
/// 1. `SharedLexiconEntry` matches boosted to top with `.lexicon` badge.
/// 2. Built-in multi-character phrases (exact + abbreviation/prefix matching).
/// 3. Built-in single-character readings (exact + mid-typing prefix matching).
/// 4. Greek name shortcuts (`.greek` badge) and raw Latin pass-through (`isRawLatin = true`).
public final class PinyinCandidateEngine: Sendable {
    private let phraseTable: [String: [String]]
    /// Maps space-separated initial letters (e.g. `"h t b h"`) to normalized phrase keys.
    private let abbreviationIndex: [String: [String]]
    /// Maps first letter to sorted single-syllable dictionary keys for prefix lookup (e.g. `"zhon"` -> `"zhong"`).
    private let singleSyllablesByInitial: [Character: [String]]

    public init(phraseTable: [String: [String]] = [:]) {
        var normalizedTable: [String: [String]] = [:]
        normalizedTable.reserveCapacity(phraseTable.count)

        for (rawKey, words) in phraseTable {
            let key = Self.normalizePinyinKey(rawKey)
            guard !key.isEmpty, !words.isEmpty else { continue }
            if var existing = normalizedTable[key] {
                for word in words where !existing.contains(word) {
                    existing.append(word)
                }
                normalizedTable[key] = existing
            } else {
                normalizedTable[key] = words
            }
        }

        var abbr: [String: [String]] = [:]
        var singleByInitial: [Character: [String]] = [:]

        for key in normalizedTable.keys.sorted() {
            let parts = key.split(separator: " ")
            guard !parts.isEmpty else { continue }
            if parts.count == 1, let first = key.first {
                singleByInitial[first, default: []].append(key)
            } else {
                let initialsKey = parts.compactMap { $0.first.map(String.init) }.joined(separator: " ")
                abbr[initialsKey, default: []].append(key)
            }
        }

        self.phraseTable = normalizedTable
        self.abbreviationIndex = abbr
        self.singleSyllablesByInitial = singleByInitial
    }

    /// Convenience factory decoding a compact `[String: [String]]` JSON dictionary.
    public static func fromJSONData(_ data: Data) throws -> PinyinCandidateEngine {
        let table = try JSONDecoder().decode([String: [String]].self, from: data)
        return PinyinCandidateEngine(phraseTable: table)
    }

    /// Produces ranked candidates for `rawInput` across all four ranking tiers.
    public func candidates(
        for rawInput: String,
        lexiconEntries: [SharedLexiconEntry] = [],
        lexiconBoostingEnabled: Bool = true,
        limit: Int = 20
    ) -> [KeyboardCandidate] {
        guard limit > 0 else { return [] }
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let segments = PinyinSegmenter.segmentWithSpans(trimmed)
        let segmentTexts = segments.map(\.text)

        let greekCandidates = greekTierCandidates(for: trimmed)
        let rawLatinCandidate = KeyboardCandidate(
            text: trimmed,
            consumedPinyinLength: trimmed.count,
            badge: nil,
            isRawLatin: true
        )

        // Always reserve room inside `limit` for Tier 4 (exact Greek shortcuts + raw Latin)
        // so neither is ever dropped by high-homophone single chars or tight limits.
        let tier4Reserve = greekCandidates.count + 1
        let chineseBudget = max(0, limit - tier4Reserve)

        var seen: Set<String> = []
        var result: [KeyboardCandidate] = []
        result.reserveCapacity(min(limit, 32))
        var chineseAppended = 0

        @discardableResult
        func appendChinese(_ candidate: KeyboardCandidate) -> Bool {
            guard chineseAppended < chineseBudget,
                  !candidate.text.isEmpty,
                  !seen.contains(candidate.text) else {
                return false
            }
            seen.insert(candidate.text)
            result.append(candidate)
            chineseAppended += 1
            return true
        }

        func appendTier4(_ candidate: KeyboardCandidate) {
            guard result.count < limit,
                  !candidate.text.isEmpty,
                  !seen.contains(candidate.text) else {
                return
            }
            seen.insert(candidate.text)
            result.append(candidate)
        }

        // Tier 1: SharedLexiconStore voiceHistory / userHistory boost
        let lexiconCandidates: [KeyboardCandidate] = (lexiconBoostingEnabled && !lexiconEntries.isEmpty && !segments.isEmpty)
            ? rankedLexiconMatches(segments: segments, segmentTexts: segmentTexts, entries: lexiconEntries)
            : []

        // Tier 2: Built-in multi-character phrases (longest matching prefix first)
        let phraseCandidates: [KeyboardCandidate] = !segments.isEmpty
            ? multiCharacterCandidates(segments: segments, segmentTexts: segmentTexts)
            : []

        if greekCandidates.isEmpty {
            // Standard 4-tier order when input is not an exact Greek letter name.
            for candidate in lexiconCandidates {
                appendChinese(candidate)
            }
            for candidate in phraseCandidates {
                appendChinese(candidate)
            }
        } else {
            // Exact Greek name hit (e.g. beta -> β, theta -> θ, sigma -> σ, pi -> π, lambda -> λ):
            // Keep full-input lexicon & full multi-syllable exact phrase matches first, then
            // promote Greek shortcuts ahead of partial prefix phrases and single-char fallbacks.
            let fullInputLength = trimmed.count
            let fullLexicon = lexiconCandidates.filter { $0.consumedPinyinLength == fullInputLength }
            let partialLexicon = lexiconCandidates.filter { $0.consumedPinyinLength < fullInputLength }
            let fullPhrases = segments.count >= 2
                ? phraseCandidates.filter { $0.consumedPinyinLength == fullInputLength }
                : []
            let partialPhrases = segments.count >= 2
                ? phraseCandidates.filter { $0.consumedPinyinLength < fullInputLength }
                : phraseCandidates

            for candidate in fullLexicon {
                appendChinese(candidate)
            }
            for candidate in fullPhrases {
                appendChinese(candidate)
            }
            for candidate in greekCandidates {
                appendTier4(candidate)
            }
            for candidate in partialLexicon {
                appendChinese(candidate)
            }
            for candidate in partialPhrases {
                appendChinese(candidate)
            }
        }

        // Tier 3: Built-in single-character readings, counting actually appended unique items.
        var singleOverflow: [KeyboardCandidate] = []
        if let firstSegment = segments.first {
            let singles = singleCharacterCandidates(firstSegment: firstSegment)
            for candidate in singles {
                guard !seen.contains(candidate.text) else { continue }
                if !appendChinese(candidate) {
                    singleOverflow.append(candidate)
                }
            }
        }

        // Tier 4: Raw Latin pass-through (always guaranteed a reserved slot within `limit`).
        appendTier4(rawLatinCandidate)

        // Backfill remaining slots only if Tier 4 items were deduplicated against earlier tiers.
        for candidate in singleOverflow where result.count < limit {
            guard !candidate.text.isEmpty, !seen.contains(candidate.text) else { continue }
            seen.insert(candidate.text)
            result.append(candidate)
        }

        return Array(result.prefix(limit))
    }

    /// Helper for English QWERTY mode: injects Greek name candidates alongside raw input
    /// and system spell completions (e.g. `"lambda"` -> `λ`, `lambda`, `Λ`).
    public static func englishCandidates(
        for word: String,
        spellCompletions: [String] = [],
        limit: Int = 8
    ) -> [KeyboardCandidate] {
        guard limit > 0 else { return [] }
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var seen: Set<String> = []
        var result: [KeyboardCandidate] = []

        func appendUnique(_ candidate: KeyboardCandidate) {
            guard !candidate.text.isEmpty, !seen.contains(candidate.text) else { return }
            seen.insert(candidate.text)
            result.append(candidate)
        }

        let greekGlyphs = GreekNameShortcuts.candidates(for: trimmed)
        if let primaryGreek = greekGlyphs.first {
            appendUnique(
                KeyboardCandidate(
                    text: primaryGreek,
                    consumedPinyinLength: trimmed.count,
                    badge: .greek,
                    isRawLatin: false
                )
            )
        }

        appendUnique(
            KeyboardCandidate(
                text: trimmed,
                consumedPinyinLength: trimmed.count,
                badge: nil,
                isRawLatin: true
            )
        )

        for extraGreek in greekGlyphs.dropFirst() {
            appendUnique(
                KeyboardCandidate(
                    text: extraGreek,
                    consumedPinyinLength: trimmed.count,
                    badge: .greek,
                    isRawLatin: false
                )
            )
        }

        for completion in spellCompletions {
            let cleaned = completion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            appendUnique(
                KeyboardCandidate(
                    text: cleaned,
                    consumedPinyinLength: trimmed.count,
                    badge: nil,
                    isRawLatin: true
                )
            )
        }

        return Array(result.prefix(limit))
    }

    // MARK: - Tier Builders

    private struct LexiconMatch {
        let entry: SharedLexiconEntry
        let segmentCount: Int
        let consumedLength: Int
        let isExact: Bool
    }

    private func rankedLexiconMatches(
        segments: [PinyinSegment],
        segmentTexts: [String],
        entries: [SharedLexiconEntry]
    ) -> [KeyboardCandidate] {
        var matches: [LexiconMatch] = []

        for entry in entries {
            let entrySyllables = Self.normalizePinyinKey(entry.pinyin)
                .split(separator: " ")
                .map(String.init)
            guard !entrySyllables.isEmpty, entrySyllables.count <= segments.count else {
                continue
            }

            let count = entrySyllables.count
            let prefixTexts = Array(segmentTexts[0..<count])
            if entrySyllables == prefixTexts {
                matches.append(
                    LexiconMatch(
                        entry: entry,
                        segmentCount: count,
                        consumedLength: segments[count - 1].endOffset,
                        isExact: true
                    )
                )
            } else if zip(prefixTexts, entrySyllables).allSatisfy({ $1.hasPrefix($0) }) {
                matches.append(
                    LexiconMatch(
                        entry: entry,
                        segmentCount: count,
                        consumedLength: segments[count - 1].endOffset,
                        isExact: false
                    )
                )
            }
        }

        matches.sort { lhs, rhs in
            if lhs.segmentCount != rhs.segmentCount {
                return lhs.segmentCount > rhs.segmentCount
            }
            if lhs.isExact != rhs.isExact {
                return lhs.isExact && !rhs.isExact
            }
            if lhs.entry.frequency != rhs.entry.frequency {
                return lhs.entry.frequency > rhs.entry.frequency
            }
            if lhs.entry.lastUsed != rhs.entry.lastUsed {
                return lhs.entry.lastUsed > rhs.entry.lastUsed
            }
            return lhs.entry.phrase < rhs.entry.phrase
        }

        return matches.map { match in
            KeyboardCandidate(
                text: match.entry.phrase,
                consumedPinyinLength: match.consumedLength,
                badge: .lexicon,
                isRawLatin: false
            )
        }
    }

    private func multiCharacterCandidates(
        segments: [PinyinSegment],
        segmentTexts: [String]
    ) -> [KeyboardCandidate] {
        var candidates: [KeyboardCandidate] = []

        for spanCount in stride(from: segments.count, through: 2, by: -1) {
            let prefixTexts = Array(segmentTexts[0..<spanCount])
            let consumedLength = segments[spanCount - 1].endOffset
            let exactKey = prefixTexts.joined(separator: " ")

            // Exact phrase match first.
            if let exactWords = phraseTable[exactKey] {
                for word in exactWords where word.count > 1 {
                    candidates.append(
                        KeyboardCandidate(
                            text: word,
                            consumedPinyinLength: consumedLength,
                            badge: nil,
                            isRawLatin: false
                        )
                    )
                }
            }

            // Abbreviation / prefix phrase matches via initial-letter index.
            let initialsKey = prefixTexts.compactMap { $0.first.map(String.init) }.joined(separator: " ")
            if let bucketKeys = abbreviationIndex[initialsKey] {
                for candidateKey in bucketKeys where candidateKey != exactKey {
                    guard PinyinSegmenter.matchesAbbreviation(segments: prefixTexts, phrasePinyin: candidateKey),
                          let words = phraseTable[candidateKey] else {
                        continue
                    }
                    for word in words where word.count > 1 {
                        candidates.append(
                            KeyboardCandidate(
                                text: word,
                                consumedPinyinLength: consumedLength,
                                badge: nil,
                                isRawLatin: false
                            )
                        )
                    }
                }
            }
        }

        // Include any multi-character phrases keyed under a single syllable (rare edge case).
        if let first = segments.first, let words = phraseTable[first.text] {
            for word in words where word.count > 1 {
                candidates.append(
                    KeyboardCandidate(
                        text: word,
                        consumedPinyinLength: first.endOffset,
                        badge: nil,
                        isRawLatin: false
                    )
                )
            }
        }

        return candidates
    }

    private func singleCharacterCandidates(firstSegment: PinyinSegment) -> [KeyboardCandidate] {
        var candidates: [KeyboardCandidate] = []
        let key = firstSegment.text

        if let exactWords = phraseTable[key] {
            for word in exactWords where word.count == 1 {
                candidates.append(
                    KeyboardCandidate(
                        text: word,
                        consumedPinyinLength: firstSegment.endOffset,
                        badge: nil,
                        isRawLatin: false
                    )
                )
            }
        }

        // Mid-typing prefix lookup (e.g. `"zhon"` -> `"zhong"`, or `"zh"` -> `"zha"`, `"zhe"`, ...).
        if let initial = key.first, let syllableKeys = singleSyllablesByInitial[initial] {
            for syllableKey in syllableKeys where syllableKey != key && syllableKey.hasPrefix(key) {
                guard let words = phraseTable[syllableKey] else { continue }
                for word in words where word.count == 1 {
                    candidates.append(
                        KeyboardCandidate(
                            text: word,
                            consumedPinyinLength: firstSegment.endOffset,
                            badge: nil,
                            isRawLatin: false
                        )
                    )
                }
            }
        }

        return candidates
    }

    private func greekTierCandidates(for rawInput: String) -> [KeyboardCandidate] {
        GreekNameShortcuts.candidates(for: rawInput).map { glyph in
            KeyboardCandidate(
                text: glyph,
                consumedPinyinLength: rawInput.count,
                badge: .greek,
                isRawLatin: false
            )
        }
    }

    private static func normalizePinyinKey(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "'", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
