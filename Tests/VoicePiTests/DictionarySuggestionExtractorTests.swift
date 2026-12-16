import Foundation
import Testing
@testable import VoicePi

struct DictionarySuggestionExtractorTests {
    private let extractor = DictionarySuggestionExtractor()

    @Test
    func replacementFromPostgreToPostgreSQLProducesSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "Use postgre for local development.",
            editedText: "Use PostgreSQL for local development.",
            sourceApplication: "com.example.editor",
            capturedAt: Date(timeIntervalSince1970: 1_700_002_000)
        )

        #expect(suggestion != nil)
        #expect(suggestion?.proposedCanonical == "PostgreSQL")
        #expect(suggestion?.proposedAliases == ["postgre"])
    }

    @Test
    func replacementFromCloudFlareToCloudflareProducesSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "Please deploy to cloud flare before launch.",
            editedText: "Please deploy to Cloudflare before launch.",
            sourceApplication: nil,
            capturedAt: Date(timeIntervalSince1970: 1_700_002_010)
        )

        #expect(suggestion != nil)
        #expect(suggestion?.proposedCanonical == "Cloudflare")
        #expect(suggestion?.proposedAliases == ["cloud flare"])
    }

    @Test
    func punctuationOnlyChangesDoNotProduceSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "hello, world",
            editedText: "hello world",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion == nil)
    }

    @Test
    func fullSentenceRewriteDoesNotProduceSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "The deployment starts at 9am tomorrow morning.",
            editedText: "Please circle back when this is done next week.",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion == nil)
    }

    @Test
    func multipleDisjointReplacementsDoNotProduceSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "foo x bar y baz",
            editedText: "foo a bar b baz",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion == nil)
    }

    @Test
    func unrelatedWholeTermReplacementDoesNotProduceSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "postgre",
            editedText: "keyboard",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion == nil)
    }

    @Test
    func leadingChineseContextDoesNotLeakIntoCorrectedTerm() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "postgre",
            editedText: "之前写了一段PostgreSQL",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion != nil)
        #expect(suggestion?.proposedCanonical == "PostgreSQL")
        #expect(suggestion?.proposedAliases == ["postgre"])
    }

    @Test
    func leadingAsciiPrefixDoesNotLeakIntoCorrectedTerm() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "postgre",
            editedText: "abcpostgresql",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion != nil)
        #expect(suggestion?.proposedCanonical == "postgresql")
        #expect(suggestion?.proposedAliases == ["postgre"])
    }

    @Test
    func mixedScriptConcatenationDoesNotProduceSuggestion() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "你好",
            editedText: "M你好z",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(suggestion == nil)
    }

    @Test
    func replacementsOutsideAllowedLengthRangeDoNotProduceSuggestion() {
        let extractor = DictionarySuggestionExtractor(
            minimumReplacementLength: 3,
            maximumReplacementLength: 20
        )

        let tooShort = extractor.extractSuggestion(
            injectedText: "Use db",
            editedText: "Use DB",
            sourceApplication: nil,
            capturedAt: Date()
        )
        let tooLong = extractor.extractSuggestion(
            injectedText: "Use this_custom_word_that_is_unreasonably_long_for_the_dictionary",
            editedText: "Use ThisCustomWordThatIsUnreasonablyLongForTheDictionary",
            sourceApplication: nil,
            capturedAt: Date()
        )

        #expect(tooShort == nil)
        #expect(tooLong == nil)
    }

    @Test
    func multiEditFallbackExtractsBestTermReplacement() {
        let suggestion = extractor.extractSuggestion(
            injectedText: "ship the cloud flare migration with postgre metrics and fig ma handoff",
            editedText: "ship the Cloudflare migration with PostgreSQL metrics and Figma handoff",
            sourceApplication: "com.example.editor",
            capturedAt: Date(timeIntervalSince1970: 1_710_000_000)
        )

        #expect(suggestion != nil)
        #expect(suggestion?.proposedCanonical == "Cloudflare")
        #expect(suggestion?.proposedAliases == ["cloud flare"])
    }

    @Test
    func unicodeDiacriticAndFullwidthTermsNormalizeAndMatchCorrectly() {
        let entries = [
            DictionaryEntry(canonical: "Cloudflare", aliases: ["cloud flare", "Cloud flare"]),
            DictionaryEntry(canonical: "PostgreSQL", aliases: ["postgre", "postgres"]),
            DictionaryEntry(canonical: "Figma", aliases: ["fig ma"]),
            DictionaryEntry(canonical: "Café", aliases: ["cafe"])
        ]

        let asciiResult = DictionaryTextNormalizer.normalize(
            "ship the cloud flare migration with postgre metrics, not postgresql, then share the fig ma handoff",
            entries: entries
        )
        #expect(asciiResult == "ship the Cloudflare migration with PostgreSQL metrics, not postgresql, then share the Figma handoff")

        let unicodeResult = DictionaryTextNormalizer.normalize(
            "Meet at cafe near 東京 and cloud flare!",
            entries: entries
        )
        #expect(unicodeResult == "Meet at Café near 東京 and Cloudflare!")
        #expect(DictionaryNormalization.normalized("  ＣｌｏｕｄＦｌａｒｅ  ") == "cloudflare")
        #expect(DictionaryNormalization.normalized("Café") == "cafe")
    }

    @Test
    func singlePassNormalizerHandlesCJKBoundariesOverlapsAndCascades() {
        let mixedEntries = [
            DictionaryEntry(canonical: "Cloudflare", aliases: ["cloud flare"]),
            DictionaryEntry(canonical: "PostgreSQL", aliases: ["postgre", "postgres"]),
            DictionaryEntry(canonical: "星巴克", aliases: ["star bucks"])
        ]
        // CJK punctuation counts as a word boundary; adjacent CJK letters do not.
        #expect(
            DictionaryTextNormalizer.normalize(
                "我们用，postgre，和用postgre数据库，再去 star bucks 讨论 cloud flare。",
                entries: mixedEntries
            ) == "我们用，PostgreSQL，和用postgre数据库，再去 星巴克 讨论 Cloudflare。"
        )

        // Decomposed combining mark after ASCII alias is NOT a whole-term boundary.
        let cafeEntries = [DictionaryEntry(canonical: "Café", aliases: ["cafe"])]
        #expect(
            DictionaryTextNormalizer.normalize("Meet at cafe\u{0301}!", entries: cafeEntries)
                == "Meet at cafe\u{0301}!"
        )

        // Strictly longer overlapping alias starting inside shorter alias must still win.
        let overlapEntries = [
            DictionaryEntry(canonical: "Y", aliases: ["fo bar"]),
            DictionaryEntry(canonical: "X", aliases: ["bar baz"])
        ]
        #expect(
            DictionaryTextNormalizer.normalize("fo bar baz", entries: overlapEntries)
                == "fo X"
        )

        // Cascading replacements must still apply in descending-length multi-pass order.
        let cascadeEntries = [
            DictionaryEntry(canonical: "bar", aliases: ["foo"]),
            DictionaryEntry(canonical: "baz", aliases: ["bar"])
        ]
        #expect(
            DictionaryTextNormalizer.normalize("run foo now", entries: cascadeEntries)
                == "run baz now"
        )

        // Cross-boundary cascade: longer rule emits first token of shorter multi-word rule.
        let crossCascadeEntries = [
            DictionaryEntry(canonical: "fig", aliases: ["very long phrase"]),
            DictionaryEntry(canonical: "Figma", aliases: ["fig ma"])
        ]
        #expect(
            DictionaryTextNormalizer.normalize("open very long phrase ma now", entries: crossCascadeEntries)
                == "open Figma now"
        )
    }

    @Test
    func trimmedAndWithCapturedAtPreserveUnicodeAndFields() {
        #expect(DictionaryNormalization.trimmed("PostgreSQL") == "PostgreSQL")
        #expect(DictionaryNormalization.trimmed("  Hello 世界!  ") == "Hello 世界!")
        #expect(DictionaryNormalization.trimmed("\u{3000}你好\u{00A0}") == "你好")
        #expect(DictionaryNormalization.trimmed("   \t\n  ") == "")

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_500)
        let suggestion = DictionarySuggestion(
            originalFragment: "postgre",
            correctedFragment: "PostgreSQL",
            proposedCanonical: "PostgreSQL",
            sourceApplication: "Notes",
            capturedAt: t1
        )
        let updated = suggestion.withCapturedAt(t2)
        #expect(updated.id == suggestion.id)
        #expect(updated.originalFragment == "postgre")
        #expect(updated.correctedFragment == "PostgreSQL")
        #expect(updated.proposedCanonical == "PostgreSQL")
        #expect(updated.proposedAliases == ["postgre"])
        #expect(updated.sourceApplication == "Notes")
        #expect(updated.capturedAt == t2)
    }

    @Test
    func normalizerCacheInvalidatesOnInPlaceEntryMutations() {
        var entries = [
            DictionaryEntry(canonical: "Cloudflare", aliases: ["cloud flare"]),
            DictionaryEntry(canonical: "PostgreSQL", aliases: ["postgre"])
        ]
        #expect(
            DictionaryTextNormalizer.normalize("use cloud flare and postgre", entries: entries)
                == "use Cloudflare and PostgreSQL"
        )

        entries[0].canonical = "CloudFlareEdge"
        #expect(
            DictionaryTextNormalizer.normalize("use cloud flare and postgre", entries: entries)
                == "use CloudFlareEdge and PostgreSQL"
        )

        entries[1].isEnabled = false
        #expect(
            DictionaryTextNormalizer.normalize("use cloud flare and postgre", entries: entries)
                == "use CloudFlareEdge and postgre"
        )

        entries[0].aliases.append("cf edge")
        #expect(
            DictionaryTextNormalizer.normalize("use cf edge", entries: entries)
                == "use CloudFlareEdge"
        )

        entries.removeFirst()
        #expect(
            DictionaryTextNormalizer.normalize("use cloud flare and postgre", entries: entries)
                == "use cloud flare and postgre"
        )
    }
}
