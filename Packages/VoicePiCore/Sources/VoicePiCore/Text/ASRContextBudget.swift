import Foundation

/// Structured context captured right when dictation starts (window text + dictionary hotwords).
public struct ASRCaptureContext: Equatable, Sendable {
    /// Prioritized domain terms (e.g. from the user's dictionary) already capped to token budget.
    public var hotwords: [String]
    /// Window text snippets ordered newest-to-oldest (before cursor, selection, after cursor, visible text, app title).
    public var texts: [String]

    public init(hotwords: [String] = [], texts: [String] = []) {
        self.hotwords = hotwords
        self.texts = texts
    }

    public var isEmpty: Bool {
        hotwords.isEmpty && texts.isEmpty
    }
}

/// Lightweight token estimator and context serializer for ASR hotwords and window context.
public enum ASRTokenEstimator {
    public static let defaultHotwordTokenBudget = 100
    public static let defaultWindowContextTokenBudget = 800

    /// Estimates token cost without a full BPE tokenizer:
    /// CJK scalars ~= 1 token each; non-CJK non-whitespace runs ~= ceil(chars / 4).
    public static func estimateTokens(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        var cjkCount = 0
        var otherCount = 0
        for scalar in trimmed.unicodeScalars {
            if CJKSpacing.isCJK(scalar) {
                cjkCount += 1
            } else if !scalar.properties.isWhitespace {
                otherCount += 1
            }
        }
        let otherTokens = otherCount == 0 ? 0 : (otherCount + 3) / 4
        return max(1, cjkCount + otherTokens)
    }

    /// Trims, case-insensitively deduplicates, and selects terms in priority order until `budget` tokens are used.
    public static func fitHotwords(
        _ rawTerms: [String],
        budget: Int = defaultHotwordTokenBudget
    ) -> (kept: [String], dropped: Int) {
        guard budget > 0 else {
            let uniqueCount = deduplicatedNonEmpty(rawTerms).count
            return ([], uniqueCount)
        }

        let uniqueTerms = deduplicatedNonEmpty(rawTerms)
        var kept: [String] = []
        var used = 0

        for term in uniqueTerms {
            let cost = estimateTokens(term)
            if used + cost <= budget {
                kept.append(term)
                used += cost
            } else {
                break
            }
        }

        return (kept, max(0, uniqueTerms.count - kept.count))
    }

    /// Trims context items (newest-to-oldest) to stay within `budget` tokens.
    public static func trimContextItems(
        _ items: [String],
        budget: Int = defaultWindowContextTokenBudget
    ) -> [String] {
        guard budget > 0 else { return [] }
        var kept: [String] = []
        var used = 0

        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let cost = estimateTokens(trimmed)
            if used + cost <= budget {
                kept.append(trimmed)
                used += cost
            } else {
                let remaining = budget - used
                if remaining > 16 {
                    let prefix = prefixFittingBudget(trimmed, tokenBudget: remaining)
                    if !prefix.isEmpty {
                        kept.append(prefix)
                    }
                }
                break
            }
        }
        return kept
    }

    /// Removes characters rejected by OpenAI transcription keyword/prompt fields (`<`, `>`, CR, LF).
    public static func sanitizeOpenAIKeyword(_ term: String) -> String {
        let filtered = term.unicodeScalars.filter { scalar in
            scalar != "<" && scalar != ">" && scalar != "\r" && scalar != "\n"
        }
        return String(String.UnicodeScalarView(filtered))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Formats window context (oldest-first so cursor-before comes last) plus sanitized hotwords
    /// as a compact supplement for OpenAI-compatible transcription prompts.
    public static func openAIPromptSupplement(from context: ASRCaptureContext) -> String {
        guard !context.isEmpty else { return "" }

        var sections: [String] = []

        let keywords = context.hotwords
            .map(sanitizeOpenAIKeyword)
            .filter { !$0.isEmpty }
        if !keywords.isEmpty {
            sections.append("Vocabulary: \(keywords.joined(separator: ", "))")
        }

        // Order oldest-to-newest so the text immediately before the cursor lands at the end.
        let orderedTexts = context.texts
            .reversed()
            .map(sanitizeOpenAIKeyword)
            .filter { !$0.isEmpty }
        if !orderedTexts.isEmpty {
            sections.append(orderedTexts.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n")
    }

    /// Builds Volcengine SAUC 2.0 `request.corpus.context` JSON string.
    public static func volcengineCorpusContextJSON(from context: ASRCaptureContext) -> String? {
        guard !context.isEmpty else { return nil }

        var payload: [String: Any] = [:]
        let cleanHotwords = context.hotwords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanHotwords.isEmpty {
            payload["hotwords"] = cleanHotwords.map { ["word": $0] }
        }

        let cleanTexts = context.texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanTexts.isEmpty {
            payload["context_type"] = "dialog_ctx"
            payload["context_data"] = cleanTexts.map { ["text": $0] }
        }

        guard !payload.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return string
    }

    private static func deduplicatedNonEmpty(_ rawTerms: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(rawTerms.count)

        for raw in rawTerms {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func prefixFittingBudget(_ text: String, tokenBudget: Int) -> String {
        var output = ""
        var usedCJK = 0
        var usedOther = 0

        for character in text {
            var nextCJK = usedCJK
            var nextOther = usedOther
            for scalar in character.unicodeScalars {
                if CJKSpacing.isCJK(scalar) {
                    nextCJK += 1
                } else if !scalar.properties.isWhitespace {
                    nextOther += 1
                }
            }
            let nextTokens = nextCJK + (nextOther == 0 ? 0 : (nextOther + 3) / 4)
            if nextTokens > tokenBudget {
                break
            }
            output.append(character)
            usedCJK = nextCJK
            usedOther = nextOther
        }

        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
