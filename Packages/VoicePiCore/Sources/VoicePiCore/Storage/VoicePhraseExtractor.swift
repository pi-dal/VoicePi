import Foundation

// MARK: - Voice Phrase Extractor

/// Shared phrase extraction logic used by both iOS and macOS to convert
/// voice recognition history into SharedLexiconStore entries.
///
/// Strategy:
/// 1. Filter text: minimum length, CJK ratio
/// 2. Split at clause separators (。？！，、) — no cross-boundary combining
/// 3. CFStringTokenizer for word boundaries
/// 4. Keep multi-character (>=2) tokens as individual phrases
/// 5. Combine 2-3 consecutive multi-character tokens only
/// 6. No raw n-gram sliding window
public enum VoicePhraseExtractor {

    // MARK: - Configuration

    /// Minimum text length (characters) to consider for phrase extraction.
    public static var minTextLength: Int { 6 }

    /// Minimum Chinese-character proportion to keep a text.
    public static var minChineseRatio: Float { 0.5 }

    /// Minimum frequency for a phrase to enter the shared lexicon.
    public static var minFrequency: Int { 2 }

    /// Maximum number of entries in the shared lexicon.
    public static var maxLexiconEntries: Int { 2000 }

    // MARK: - Public API

    /// Check whether a history text should be processed for phrase extraction.
    public static func shouldProcess(_ text: String) -> Bool {
        let totalCount = text.count
        guard totalCount >= minTextLength else { return false }
        var cjkCount = 0
        for scalar in text.unicodeScalars where isCJK(scalar.value) {
            cjkCount += 1
        }
        return Float(cjkCount) / Float(totalCount) >= minChineseRatio
    }

    /// Extract meaningful multi-character Chinese phrases from text.
    ///
    /// - Parameter text: Raw Chinese text (e.g. a voice recognition result).
    /// - Returns: Set of extracted phrases suitable for lexicon entry creation.
    public static func extractPhrases(from text: String) -> Set<String> {
        let locale = CFLocaleCopyCurrent()
        guard let tokenizer = CFStringTokenizerCreate(
            nil, "" as CFString, CFRangeMake(0, 0),
            kCFStringTokenizerUnitWord, locale
        ) else {
            return []
        }
        return extractPhrases(from: text, using: tokenizer)
    }

    private static func extractPhrases(
        from text: String,
        using tokenizer: CFStringTokenizer
    ) -> Set<String> {
        let segments = text.components(separatedBy: clauseSeparators)
            .filter { $0.count >= 2 }
        guard !segments.isEmpty else { return [] }

        var phrases: Set<String> = []

        for segment in segments {
            let tokens = tokenizeChinese(segment, tokenizer: tokenizer)
            guard !tokens.isEmpty else { continue }

            // Single tokens of length >= 2
            for token in tokens {
                let trimmed = token.trimmingCharacters(in: CharacterSet.punctuationCharacters)
                guard trimmed.count >= 2, !isStopPhrase(trimmed) else { continue }
                phrases.insert(trimmed)
            }

            // Combine consecutive multi-character tokens (2-3)
            guard tokens.count >= 2 else { continue }
            for len in 2...min(3, tokens.count) {
                for start in 0...(tokens.count - len) {
                    let slice = tokens[start..<(start + len)]
                    guard slice.allSatisfy({ $0.count >= 2 }) else { continue }
                    let combined = slice.joined()
                    guard combined.count >= 2, combined.count <= 8,
                          !isStopPhrase(combined),
                          !garbagePhrases.contains(combined)
                    else { continue }
                    phrases.insert(combined)
                }
            }
        }

        return phrases
    }

    /// Convert extracted phrases into shared lexicon entries with frequency.
    ///
    /// - Parameters:
    ///   - entries: History entries with Chinese text to extract from.
    ///   - minFrequency: Minimum occurrence count to include.
    ///   - source: Lexicon source to label the entries with.
    /// - Returns: Sorted lexicon entries (most frequent first).
    public static func buildLexiconEntries(
        fromHistoryEntries entries: [(text: String, date: Date)],
        minFrequency: Int = 2,
        source: LexiconSource = .voiceHistory
    ) -> [SharedLexiconEntry] {
        guard !entries.isEmpty else { return [] }

        let locale = CFLocaleCopyCurrent()
        guard let tokenizer = CFStringTokenizerCreate(
            nil, "" as CFString, CFRangeMake(0, 0),
            kCFStringTokenizerUnitWord, locale
        ) else {
            return []
        }

        var frequencyMap: [String: (count: Int, latestDate: Date)] = [:]
        frequencyMap.reserveCapacity(entries.count * 4)

        for (text, date) in entries {
            guard Self.shouldProcess(text) else { continue }
            let phrases = Self.extractPhrases(from: text, using: tokenizer)
            for phrase in phrases {
                if var existing = frequencyMap[phrase] {
                    existing.count += 1
                    if date > existing.latestDate {
                        existing.latestDate = date
                    }
                    frequencyMap[phrase] = existing
                } else {
                    frequencyMap[phrase] = (1, date)
                }
            }
        }

        let effectiveMinFrequency = max(1, minFrequency)
        let candidates = frequencyMap
            .filter { $0.value.count >= effectiveMinFrequency }
            .sorted { $0.value.count > $1.value.count }

        var results: [SharedLexiconEntry] = []
        results.reserveCapacity(min(candidates.count, Self.maxLexiconEntries))
        for (phrase, data) in candidates {
            guard results.count < Self.maxLexiconEntries else { break }
            guard let pinyin = PhrasePinyinConverter.phraseToPinyinKey(phrase) else { continue }
            results.append(
                SharedLexiconEntry(
                    phrase: phrase,
                    pinyin: pinyin,
                    source: source,
                    frequency: data.count,
                    lastUsed: data.latestDate
                )
            )
        }
        return results
    }

    // MARK: - Internal

    /// Characters that separate clauses — prevents cross-boundary token combining.
    private static let clauseSeparators = CharacterSet(charactersIn: "，。、？！；：")

    /// Phrases known to be garbage from cross-boundary single-character combination.
    private static let garbagePhrases: Set<String> = ["好我", "好我想", "请帮", "好请"]

    /// Tokenize Chinese text using a reusable CFStringTokenizer (system word segmenter).
    /// Returns only CJK token ranges (filters out punctuation/whitespace).
    private static func tokenizeChinese(_ text: String, tokenizer: CFStringTokenizer) -> [String] {
        let cfText = text as CFString
        CFStringTokenizerSetString(tokenizer, cfText, CFRangeMake(0, CFStringGetLength(cfText)))

        var tokens: [String] = []
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while tokenType != .init(rawValue: 0) {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location != kCFNotFound {
                let sub = CFStringCreateWithSubstring(nil, cfText, range) as String
                var cjkCount = 0
                for scalar in sub.unicodeScalars where isCJK(scalar.value) {
                    cjkCount += 1
                }
                if Float(cjkCount) / Float(max(sub.count, 1)) >= 0.5 {
                    tokens.append(sub)
                }
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        return tokens
    }

    /// Filter out fragments that start/end with common function words.
    private static let stopWordSet: Set<Character> = [
        "的", "了", "在", "是", "我", "有", "和", "就", "不", "也",
        "这", "他", "她", "它", "们", "个", "上", "下", "中", "时",
        "来", "去", "会", "能", "让", "把", "被", "从", "对", "到",
        "说", "看", "要", "一", "那", "人", "很", "都", "还",
    ]

    private static let trailingStop: Set<Character> = ["的", "了", "在", "也", "这", "那", "吧", "吗", "很", "都"]

    private static func isStopPhrase(_ phrase: String) -> Bool {
        guard phrase.count >= 2 else { return true }
        if let first = phrase.first, stopWordSet.contains(first) { return true }
        if let last = phrase.last, trailingStop.contains(last) { return true }
        return false
    }

    private static func isCJK(_ value: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(value)
            || (0x3400...0x4DBF).contains(value)
            || (0xF900...0xFAFF).contains(value)
    }
}
