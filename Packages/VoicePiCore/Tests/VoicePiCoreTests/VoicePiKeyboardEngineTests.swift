import Foundation
import XCTest
@testable import VoicePiCore

final class VoicePiKeyboardEngineTests: XCTestCase {

    // MARK: - KeyboardModeController

    func testKeyboardModeControllerLanguageAndGreekTransitions() {
        var controller = KeyboardModeController(initialMode: .chinesePinyin)
        XCTAssertEqual(controller.currentMode, .chinesePinyin)
        XCTAssertEqual(controller.previousTypingMode, .chinesePinyin)

        controller.toggleChineseEnglish()
        XCTAssertEqual(controller.currentMode, .english)
        XCTAssertEqual(controller.previousTypingMode, .english)

        // Entering Greek remembers .english; toggling Greek returns to .english.
        controller.toggleGreek()
        XCTAssertEqual(controller.currentMode, .greek)
        XCTAssertEqual(controller.previousTypingMode, .english)

        controller.toggleGreek()
        XCTAssertEqual(controller.currentMode, .english)

        // Switch back to Chinese, enter Greek, return to Chinese.
        controller.toggleChineseEnglish()
        XCTAssertEqual(controller.currentMode, .chinesePinyin)
        controller.toggleGreek()
        XCTAssertEqual(controller.currentMode, .greek)
        XCTAssertEqual(controller.previousTypingMode, .chinesePinyin)

        // Tapping 中/EN while in Greek flips to the alternate language (.english).
        controller.toggleChineseEnglish()
        XCTAssertEqual(controller.currentMode, .english)
        XCTAssertEqual(controller.previousTypingMode, .english)
    }

    func testKeyboardModeControllerSymbolsAndMathReturnMode() {
        var controller = KeyboardModeController(initialMode: .chinesePinyin)

        // Enter symbols from Chinese -> toggle math -> exit back to Chinese.
        controller.enterSymbols()
        XCTAssertEqual(controller.currentMode, .symbolsPrimary)
        XCTAssertEqual(controller.effectiveLanguageMode, .chinesePinyin)

        controller.toggleMathSymbols()
        XCTAssertEqual(controller.currentMode, .symbolsMath)

        controller.toggleMathSymbols()
        XCTAssertEqual(controller.currentMode, .symbolsPrimary)

        controller.exitSymbols()
        XCTAssertEqual(controller.currentMode, .chinesePinyin)

        // Enter symbols from Greek -> exit returns to Greek, and leaving Greek still returns to Chinese.
        controller.toggleGreek()
        controller.enterSymbols()
        XCTAssertEqual(controller.currentMode, .symbolsPrimary)
        controller.exitSymbols()
        XCTAssertEqual(controller.currentMode, .greek)
        controller.toggleGreek()
        XCTAssertEqual(controller.currentMode, .chinesePinyin)
    }

    func testKeyboardModeControllerShiftAndOptionalGreekAutoRevert() {
        var controller = KeyboardModeController(
            initialMode: .english,
            autoRevertGreekAfterSingleChar: false
        )

        controller.handleShiftTap()
        XCTAssertEqual(controller.shiftMode, .shifted)
        controller.handleLetterTyped()
        XCTAssertEqual(controller.shiftMode, .off)

        controller.handleShiftTap()
        controller.handleShiftTap()
        XCTAssertEqual(controller.shiftMode, .capsLocked)
        controller.handleLetterTyped()
        XCTAssertEqual(controller.shiftMode, .capsLocked)

        // Manual Greek mode stays in Greek after typing.
        controller.toggleGreek()
        XCTAssertEqual(controller.currentMode, .greek)
        XCTAssertEqual(controller.shiftMode, .off)
        controller.handleLetterTyped()
        XCTAssertEqual(controller.currentMode, .greek)

        // With auto-revert enabled, typing one Greek letter returns to previousTypingMode (.english).
        controller.autoRevertGreekAfterSingleChar = true
        controller.handleShiftTap()
        XCTAssertEqual(controller.shiftMode, .shifted)
        controller.handleLetterTyped()
        XCTAssertEqual(controller.currentMode, .english)
        XCTAssertEqual(controller.shiftMode, .off)
    }

    // MARK: - GreekPhoneticLayout & GreekNameShortcuts

    func testGreekPhoneticQWERTYExactRowsAndCompleteAlphabet() {
        let rows = GreekPhoneticLayout.rows(for: .phoneticQWERTY)
        XCTAssertEqual(rows.map(\.count), [10, 9, 7])

        let lowercaseRows = rows.map { $0.map(\.lowercase) }
        let uppercaseRows = rows.map { $0.map(\.uppercase) }

        XCTAssertEqual(lowercaseRows[0], ["θ", "ω", "ε", "ρ", "τ", "ψ", "υ", "ι", "ο", "π"])
        XCTAssertEqual(lowercaseRows[1], ["α", "σ", "δ", "φ", "γ", "η", "ξ", "κ", "λ"])
        XCTAssertEqual(lowercaseRows[2], ["ζ", "χ", "ς", "∂", "β", "ν", "μ"])

        XCTAssertEqual(uppercaseRows[0], ["Θ", "Ω", "Ε", "Ρ", "Τ", "Ψ", "Υ", "Ι", "Ο", "Π"])
        XCTAssertEqual(uppercaseRows[1], ["Α", "Σ", "Δ", "Φ", "Γ", "Η", "Ξ", "Κ", "Λ"])
        XCTAssertEqual(uppercaseRows[2], ["Ζ", "Χ", "\u{2211}", "\u{2207}", "Β", "Ν", "Μ"])

        // Distinct Unicode scalars: Greek Capital Sigma (U+03A3) vs N-ary Summation (U+2211).
        XCTAssertEqual(rows[1][1].uppercase, "\u{03A3}")
        XCTAssertEqual(rows[2][2].uppercase, "\u{2211}")
        XCTAssertNotEqual(rows[1][1].uppercase, rows[2][2].uppercase)

        // All 24 standard lowercase and uppercase Greek letters appear exactly once with zero duplicates.
        let expectedLower = Set(["α", "β", "γ", "δ", "ε", "ζ", "η", "θ", "ι", "κ", "λ", "μ",
                                 "ν", "ξ", "ο", "π", "ρ", "σ", "τ", "υ", "φ", "χ", "ψ", "ω"])
        let expectedUpper = Set(["Α", "Β", "Γ", "Δ", "Ε", "Ζ", "Η", "Θ", "Ι", "Κ", "Λ", "Μ",
                                 "Ν", "Ξ", "Ο", "Π", "Ρ", "Σ", "Τ", "Υ", "Φ", "Χ", "Ψ", "Ω"])

        let allLower = rows.flatMap { $0.map(\.lowercase) }
        let allUpper = rows.flatMap { $0.map(\.uppercase) }

        XCTAssertEqual(Set(allLower).count, 26)
        XCTAssertEqual(Set(allUpper).count, 26)
        XCTAssertTrue(expectedLower.isSubset(of: Set(allLower)))
        XCTAssertTrue(expectedUpper.isSubset(of: Set(allUpper)))
    }

    func testGreekAlphabeticalLayoutAndMathQuickBar() {
        let rows = GreekPhoneticLayout.rows(for: .alphabetical)
        XCTAssertEqual(rows.map(\.count), [8, 8, 8])
        XCTAssertEqual(rows[0].map(\.lowercase), ["α", "β", "γ", "δ", "ε", "ζ", "η", "θ"])
        XCTAssertEqual(rows[1].map(\.lowercase), ["ι", "κ", "λ", "μ", "ν", "ξ", "ο", "π"])
        XCTAssertEqual(rows[2].map(\.lowercase), ["ρ", "σ", "τ", "υ", "φ", "χ", "ψ", "ω"])
        XCTAssertEqual(Set(rows.flatMap { $0.map(\.uppercase) }).count, 24)

        XCTAssertEqual(GreekPhoneticLayout.mathQuickBar, ["±", "≈", "≠", "≤", "≥", "→", "∞"])
    }

    func testGreekNameShortcutsCoversAll24Letters() {
        XCTAssertEqual(GreekNameShortcuts.all.count, 24)
        XCTAssertEqual(Set(GreekNameShortcuts.all.map(\.lowercase)).count, 24)
        XCTAssertEqual(Set(GreekNameShortcuts.all.map(\.uppercase)).count, 24)

        for entry in GreekNameShortcuts.all {
            XCTAssertEqual(GreekNameShortcuts.lookup(entry.name), entry)
            XCTAssertEqual(GreekNameShortcuts.candidates(for: entry.name), [entry.lowercase, entry.uppercase])
            let capitalized = entry.name.prefix(1).uppercased() + entry.name.dropFirst()
            XCTAssertEqual(GreekNameShortcuts.candidates(for: capitalized), [entry.uppercase, entry.lowercase])
        }

        XCTAssertEqual(GreekNameShortcuts.candidates(for: "lamda"), ["λ", "Λ"])
        XCTAssertEqual(GreekNameShortcuts.candidates(for: "notgreek"), [])
    }

    // MARK: - PinyinSegmenter

    func testPinyinSegmenterLongestPrefixAndBacktracking() {
        XCTAssertEqual(PinyinSegmenter.segment("nihao"), ["ni", "hao"])
        XCTAssertEqual(PinyinSegmenter.segment("woxiangni"), ["wo", "xiang", "ni"])
        XCTAssertEqual(PinyinSegmenter.segment("beijing"), ["bei", "jing"])
        XCTAssertEqual(PinyinSegmenter.segment("shanghai"), ["shang", "hai"])
        XCTAssertEqual(PinyinSegmenter.segment("tiananmen"), ["tian", "an", "men"])
        XCTAssertEqual(PinyinSegmenter.segment("shuang"), ["shuang"])
        XCTAssertEqual(PinyinSegmenter.segment("nvpengyou"), ["nv", "peng", "you"])
        XCTAssertEqual(PinyinSegmenter.segment("lvxing"), ["lv", "xing"])

        // Backtracking avoids dead-end greedy splits (`fang+uan` -> `fan+guan`).
        XCTAssertEqual(PinyinSegmenter.segment("fanguan"), ["fan", "guan"])
        XCTAssertEqual(PinyinSegmenter.segment("yanguang"), ["yan", "guang"])
    }

    func testPinyinSegmenterApostropheDisambiguationAndSpans() {
        XCTAssertEqual(PinyinSegmenter.segment("xian"), ["xian"])
        XCTAssertEqual(PinyinSegmenter.segment("xi'an"), ["xi", "an"])
        XCTAssertEqual(PinyinSegmenter.segment("piao"), ["piao"])
        XCTAssertEqual(PinyinSegmenter.segment("pi'ao"), ["pi", "ao"])
        XCTAssertEqual(PinyinSegmenter.segment("fan'gan"), ["fan", "gan"])

        let spans = PinyinSegmenter.segmentWithSpans("xi'an")
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(spans[0].text, "xi")
        XCTAssertEqual(spans[0].endOffset, 3) // consumes "xi'"
        XCTAssertEqual(spans[1].text, "an")
        XCTAssertEqual(spans[1].endOffset, 5) // consumes "xi'an"
    }

    func testPinyinSegmenterAbbreviationsAndPartialPrefix() {
        XCTAssertEqual(PinyinSegmenter.segment("htbh"), ["h", "t", "b", "h"])
        XCTAssertEqual(PinyinSegmenter.segment("zgr"), ["z", "g", "r"])
        XCTAssertEqual(PinyinSegmenter.segment("zhg"), ["zh", "g"])
        XCTAssertEqual(PinyinSegmenter.segment("zhon"), ["zhon"])
        XCTAssertEqual(PinyinSegmenter.segment("nih"), ["ni", "h"])
        XCTAssertEqual(PinyinSegmenter.segment(""), [])
        XCTAssertEqual(PinyinSegmenter.segment("'''"), [])

        XCTAssertTrue(PinyinSegmenter.matchesAbbreviation(segments: ["h", "t", "b", "h"], phrasePinyin: "hou tai bao huo"))
        XCTAssertTrue(PinyinSegmenter.matchesAbbreviation(segments: ["zh", "g"], phrasePinyin: "zhong guo"))
        XCTAssertTrue(PinyinSegmenter.matchesAbbreviation(segments: ["ni", "h"], phrasePinyin: "ni hao"))
        XCTAssertFalse(PinyinSegmenter.matchesAbbreviation(segments: ["ni", "x"], phrasePinyin: "ni hao"))
    }

    // MARK: - PinyinCandidateEngine

    func testPinyinCandidateEngineFourTierRankingAndDeduplication() {
        let engine = PinyinCandidateEngine(phraseTable: [
            "ni hao": ["你好", "拟好"],
            "ni": ["你", "泥", "拟"],
            "pi": ["皮", "批"],
        ])

        let lexicon = [
            SharedLexiconEntry(
                phrase: "拟好",
                pinyin: "ni hao",
                source: .userHistory,
                frequency: 10,
                lastUsed: Date(timeIntervalSince1970: 2_000)
            ),
            SharedLexiconEntry(
                phrase: "你好呀",
                pinyin: "ni hao",
                source: .voiceHistory,
                frequency: 4,
                lastUsed: Date(timeIntervalSince1970: 1_000)
            ),
        ]

        let candidates = engine.candidates(for: "nihao", lexiconEntries: lexicon)

        // Tier 1: Lexicon boosted first (ordered by frequency), with .lexicon badge.
        XCTAssertEqual(candidates[0], KeyboardCandidate(text: "拟好", consumedPinyinLength: 5, badge: .lexicon, isRawLatin: false))
        XCTAssertEqual(candidates[1], KeyboardCandidate(text: "你好呀", consumedPinyinLength: 5, badge: .lexicon, isRawLatin: false))

        // Tier 2: Built-in multi-char phrases ("拟好" deduplicated because already in Tier 1).
        XCTAssertEqual(candidates[2], KeyboardCandidate(text: "你好", consumedPinyinLength: 5, badge: nil, isRawLatin: false))

        // Tier 3: Single-character matches for first syllable ("ni", consumes 2 chars).
        XCTAssertEqual(candidates[3], KeyboardCandidate(text: "你", consumedPinyinLength: 2, badge: nil, isRawLatin: false))
        XCTAssertEqual(candidates[4], KeyboardCandidate(text: "泥", consumedPinyinLength: 2, badge: nil, isRawLatin: false))
        XCTAssertEqual(candidates[5], KeyboardCandidate(text: "拟", consumedPinyinLength: 2, badge: nil, isRawLatin: false))

        // Tier 4: Raw Latin pass-through.
        XCTAssertEqual(candidates[6], KeyboardCandidate(text: "nihao", consumedPinyinLength: 5, badge: nil, isRawLatin: true))

        // Disabling lexicon boosting skips Tier 1 and places Tier 2 first.
        let unboosted = engine.candidates(
            for: "nihao",
            lexiconEntries: lexicon,
            lexiconBoostingEnabled: false
        )
        XCTAssertEqual(unboosted.first?.text, "你好")
        XCTAssertNil(unboosted.first?.badge)
    }

    func testPinyinCandidateEngineAbbreviationAndPrefixSpanConsumption() {
        let engine = PinyinCandidateEngine(phraseTable: [
            "hou tai bao huo": ["后台保护"],
            "ni hao": ["你好"],
            "ni": ["你"],
            "xi an": ["西安"],
            "xi": ["西"],
        ])

        let lexicon = [
            SharedLexiconEntry(
                phrase: "后台保活",
                pinyin: "hou tai bao huo",
                source: .voiceHistory,
                frequency: 6
            ),
        ]

        // Abbreviation input "htbh" boosts lexicon "后台保活" above dictionary "后台保护".
        let abbr = engine.candidates(for: "htbh", lexiconEntries: lexicon)
        XCTAssertEqual(abbr[0], KeyboardCandidate(text: "后台保活", consumedPinyinLength: 4, badge: .lexicon, isRawLatin: false))
        XCTAssertEqual(abbr[1], KeyboardCandidate(text: "后台保护", consumedPinyinLength: 4, badge: nil, isRawLatin: false))
        XCTAssertEqual(abbr.last, KeyboardCandidate(text: "htbh", consumedPinyinLength: 4, badge: nil, isRawLatin: true))

        // Longer buffer "nihaoshijie" offers partial multi-char prefix "你好" consuming 5 chars.
        let longer = engine.candidates(for: "nihaoshijie")
        XCTAssertEqual(longer[0], KeyboardCandidate(text: "你好", consumedPinyinLength: 5, badge: nil, isRawLatin: false))
        XCTAssertEqual(longer[1], KeyboardCandidate(text: "你", consumedPinyinLength: 2, badge: nil, isRawLatin: false))
        XCTAssertEqual(longer[2], KeyboardCandidate(text: "nihaoshijie", consumedPinyinLength: 11, badge: nil, isRawLatin: true))

        // Apostrophe disambiguation preserves exact consumed character lengths.
        let xian = engine.candidates(for: "xi'an")
        XCTAssertEqual(xian[0], KeyboardCandidate(text: "西安", consumedPinyinLength: 5, badge: nil, isRawLatin: false))
        XCTAssertEqual(xian[1], KeyboardCandidate(text: "西", consumedPinyinLength: 3, badge: nil, isRawLatin: false))
    }

    func testPinyinCandidateEngineGreekShortcutsAndEnglishHelper() throws {
        let json = Data(#"{"pi": ["皮", "批"], "yi": ["一", "以", "已", "意", "义", "艺", "易", "益", "亿", "议", "译", "仪", "移", "遗", "疑", "宜", "依", "衣", "医", "椅", "蚁", "亦", "翼", "忆"]}"#.utf8)
        let engine = try PinyinCandidateEngine.fromJSONData(json)

        // Greek name with no Chinese reading produces Greek shortcuts + raw Latin.
        let lambda = engine.candidates(for: "lambda")
        XCTAssertEqual(lambda, [
            KeyboardCandidate(text: "λ", consumedPinyinLength: 6, badge: .greek, isRawLatin: false),
            KeyboardCandidate(text: "Λ", consumedPinyinLength: 6, badge: .greek, isRawLatin: false),
            KeyboardCandidate(text: "lambda", consumedPinyinLength: 6, badge: nil, isRawLatin: true),
        ])

        // "pi" promotes exact Greek shortcuts (π, Π) ahead of single-char fallbacks, keeping raw Latin.
        let pi = engine.candidates(for: "pi")
        XCTAssertEqual(pi.map(\.text), ["π", "Π", "皮", "批", "pi"])
        XCTAssertEqual(pi[0].badge, .greek)
        XCTAssertEqual(pi[1].badge, .greek)
        XCTAssertTrue(pi[4].isRawLatin)

        // High-homophone syllable still keeps raw Latin visible inside the limit window.
        let yi = engine.candidates(for: "yi", limit: 12)
        XCTAssertEqual(yi.count, 12)
        XCTAssertTrue(yi.contains(where: { $0.text == "yi" && $0.isRawLatin }))

        // English QWERTY mode helper surfaces Greek alongside raw word and spell completions.
        let english = PinyinCandidateEngine.englishCandidates(
            for: "lambda",
            spellCompletions: ["lambdas"]
        )
        XCTAssertEqual(english.map(\.text), ["λ", "lambda", "Λ", "lambdas"])
        XCTAssertEqual(english[0].badge, .greek)
        XCTAssertTrue(english[1].isRawLatin)
        XCTAssertEqual(english[2].badge, .greek)
    }

    func testPinyinCandidateEngineMidTypingPrefixRecencyAndBoundaries() {
        let engine = PinyinCandidateEngine(phraseTable: [
            "zhong": ["中", "种"],
            "ni hao": ["你好"],
            "ni": ["你"],
        ])

        // Mid-typing single-syllable prefix "zhon" suggests "中" / "种" before raw Latin.
        let zhon = engine.candidates(for: "zhon")
        XCTAssertEqual(zhon.map(\.text), ["中", "种", "zhon"])

        // Mixed full syllable + initial ("nih") matches "ni hao".
        let nih = engine.candidates(for: "nih")
        XCTAssertEqual(nih.first, KeyboardCandidate(text: "你好", consumedPinyinLength: 3, badge: nil, isRawLatin: false))

        // Equal frequency lexicon entries sort by most recent lastUsed.
        let lexicon = [
            SharedLexiconEntry(phrase: "旧词", pinyin: "ni hao", source: .userHistory, frequency: 3, lastUsed: Date(timeIntervalSince1970: 100)),
            SharedLexiconEntry(phrase: "新词", pinyin: "ni hao", source: .userHistory, frequency: 3, lastUsed: Date(timeIntervalSince1970: 500)),
        ]
        let ranked = engine.candidates(for: "nihao", lexiconEntries: lexicon)
        XCTAssertEqual(ranked.prefix(2).map(\.text), ["新词", "旧词"])

        // Empty / zero-limit edge cases.
        XCTAssertEqual(engine.candidates(for: ""), [])
        XCTAssertEqual(engine.candidates(for: "   "), [])
        XCTAssertEqual(engine.candidates(for: "nihao", limit: 0), [])

        // GreekKeySpec glyph / secondaryHint helpers.
        let key = GreekPhoneticLayout.phoneticRows[0][0]
        XCTAssertEqual(key.glyph(shifted: false), "θ")
        XCTAssertEqual(key.glyph(shifted: true), "Θ")
        XCTAssertEqual(key.secondaryHint(shifted: false), "Θ")
        XCTAssertEqual(key.secondaryHint(shifted: true), "θ")
    }

    func testPinyinCandidateEnginePromotesGreekAheadOfNoisySingleCharsAndReservesTier4Budget() {
        // Generate real 1-character CJK scalars (120 per prefix) to simulate a full dictionary
        // where single-initial prefixes expand to 100+ single characters.
        func makeSingleChars(startScalar: UInt32, count: Int) -> [String] {
            (0..<UInt32(count)).compactMap { offset in
                UnicodeScalar(startScalar + offset).map { String($0) }
            }
        }

        let bChars = makeSingleChars(startScalar: 0x4E00, count: 120)
        let tChars = makeSingleChars(startScalar: 0x4F00, count: 120)
        let siChars = makeSingleChars(startScalar: 0x5000, count: 120)
        let engine = PinyinCandidateEngine(phraseTable: [
            "ba": Array(bChars[0..<60]),
            "bi": Array(bChars[60..<120]),
            "ta": Array(tChars[0..<60]),
            "ti": Array(tChars[60..<120]),
            "si": siChars,
            "si ge": ["四个"], // partial 2-segment prefix of "sigma" ("si" + "g") must not bury σ
            "e ta": ["饿他"],  // exact full multi-syllable match for "eta"
            "e": ["饿", "额", "鹅"],
            "ni hao": ["你好", "拟好", "尼好", "逆好", "腻好"],
            "ni": ["你", "泥", "拟", "逆", "尼"],
        ])

        // 1. Greek names ("beta", "theta", "sigma") appear at slots 0..1 ahead of noisy single chars
        //    and partial prefix phrases, and raw Latin is always preserved within `limit`.
        for (input, expectedLower, expectedUpper) in [
            ("beta", "β", "Β"),
            ("theta", "θ", "Θ"),
            ("sigma", "σ", "Σ"),
        ] {
            let results = engine.candidates(for: input, limit: 12)
            XCTAssertEqual(results.count, 12, "Expected full budget for \(input)")
            XCTAssertEqual(results[0].text, expectedLower)
            XCTAssertEqual(results[0].badge, .greek)
            XCTAssertEqual(results[1].text, expectedUpper)
            XCTAssertEqual(results[1].badge, .greek)
            XCTAssertEqual(results.last?.text, input)
            XCTAssertEqual(results.last?.isRawLatin, true)
        }

        // 2. When an exact full multi-syllable phrase matches ("e ta" -> "饿他"), Greek shortcuts
        //    follow the multi-char phrase match and precede single-character fallbacks ("饿", "额", "鹅").
        let eta = engine.candidates(for: "eta", limit: 10)
        XCTAssertEqual(eta.map(\.text), ["饿他", "η", "Η", "饿", "额", "鹅", "eta"])
        XCTAssertEqual(eta[1].badge, .greek)
        XCTAssertEqual(eta[2].badge, .greek)
        XCTAssertTrue(eta[6].isRawLatin)

        // 3. Even when Tier 1 + Tier 2 exceed `limit` (including `limit < 6`), Tier 4 raw Latin
        //    is strictly reserved and never dropped.
        let smallLimit = engine.candidates(for: "nihao", limit: 4)
        XCTAssertEqual(smallLimit.count, 4)
        XCTAssertEqual(smallLimit.map(\.text), ["你好", "拟好", "尼好", "nihao"])
        XCTAssertTrue(smallLimit.last?.isRawLatin == true)

        // 4. Duplicate single-char lexicon hits do NOT consume single-char enumeration budget.
        let dupLexicon = [
            SharedLexiconEntry(phrase: "你", pinyin: "ni", source: .userHistory, frequency: 9),
            SharedLexiconEntry(phrase: "泥", pinyin: "ni", source: .userHistory, frequency: 8),
        ]
        let niBudgeted = engine.candidates(for: "ni", lexiconEntries: dupLexicon, limit: 5)
        XCTAssertEqual(niBudgeted.map(\.text), ["你", "泥", "拟", "逆", "ni"])
        XCTAssertEqual(niBudgeted[0].badge, .lexicon)
        XCTAssertEqual(niBudgeted[1].badge, .lexicon)
        XCTAssertNil(niBudgeted[2].badge)
        XCTAssertNil(niBudgeted[3].badge)
        XCTAssertTrue(niBudgeted[4].isRawLatin)
    }
}
