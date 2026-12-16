import Foundation

// MARK: - Pinyin Segment

/// A single segmented syllable, prefix, or initial consonant together with the character
/// offset consumed from the original input string when committing through this segment.
public struct PinyinSegment: Equatable, Hashable, Sendable {
    public let text: String
    /// Number of characters consumed from the start of the raw input (including trailing `'`).
    public let endOffset: Int
    public let isFullSyllable: Bool

    public init(text: String, endOffset: Int, isFullSyllable: Bool) {
        self.text = text
        self.endOffset = endOffset
        self.isFullSyllable = isFullSyllable
    }
}

// MARK: - Pinyin Segmenter

/// Pure-Swift Mandarin Pinyin segmenter supporting:
/// - Full standard toneless Mandarin syllable table (including `v` alias for `ü`).
/// - Longest-prefix segmentation with dynamic-programming boundary validation
///   (e.g., `"fanguan"` -> `["fan", "guan"]`, `"xian"` -> `["xian"]`).
/// - Manual `'` syllable disambiguation (e.g., `"xi'an"` -> `["xi", "an"]`).
/// - Initial-consonant abbreviation splitting (e.g., `"htbh"` -> `["h", "t", "b", "h"]`).
public enum PinyinSegmenter {
    /// Complete standard Mandarin toneless syllable table (plus `v` keyboard alias for `ü`).
    public static let validSyllables: Set<String> = [
        // Zero-initial (a / e / o / y / w)
        "a", "ai", "an", "ang", "ao",
        "e", "ei", "en", "eng", "er",
        "o", "ou",
        "ya", "yan", "yang", "yao", "ye", "yi", "yin", "ying", "yo", "yong", "you", "yu", "yuan", "yue", "yun",
        "wa", "wai", "wan", "wang", "wei", "wen", "weng", "wo", "wu",

        // b
        "ba", "bai", "ban", "bang", "bao", "bei", "ben", "beng",
        "bi", "bian", "biao", "bie", "bin", "bing", "bo", "bu",

        // p
        "pa", "pai", "pan", "pang", "pao", "pei", "pen", "peng",
        "pi", "pian", "piao", "pie", "pin", "ping", "po", "pou", "pu",

        // m
        "ma", "mai", "man", "mang", "mao", "me", "mei", "men", "meng",
        "mi", "mian", "miao", "mie", "min", "ming", "miu", "mo", "mou", "mu",

        // f
        "fa", "fan", "fang", "fei", "fen", "feng", "fo", "fou", "fu",

        // d
        "da", "dai", "dan", "dang", "dao", "de", "dei", "den", "deng",
        "di", "dia", "dian", "diao", "die", "ding", "diu",
        "dong", "dou", "du", "duan", "dui", "dun", "duo",

        // t
        "ta", "tai", "tan", "tang", "tao", "te", "tei", "teng",
        "ti", "tian", "tiao", "tie", "ting",
        "tong", "tou", "tu", "tuan", "tui", "tun", "tuo",

        // n
        "na", "nai", "nan", "nang", "nao", "ne", "nei", "nen", "neng",
        "ni", "nian", "niang", "niao", "nie", "nin", "ning", "niu",
        "nong", "nou", "nu", "nuan", "nun", "nuo", "nv", "nve", "nü", "nüe",

        // l
        "la", "lai", "lan", "lang", "lao", "le", "lei", "leng",
        "li", "lia", "lian", "liang", "liao", "lie", "lin", "ling", "liu",
        "lo", "long", "lou", "lu", "luan", "lun", "luo", "lv", "lve", "lü", "lüe",

        // g
        "ga", "gai", "gan", "gang", "gao", "ge", "gei", "gen", "geng",
        "gong", "gou", "gu", "gua", "guai", "guan", "guang", "gui", "gun", "guo",

        // k
        "ka", "kai", "kan", "kang", "kao", "ke", "kei", "ken", "keng",
        "kong", "kou", "ku", "kua", "kuai", "kuan", "kuang", "kui", "kun", "kuo",

        // h
        "ha", "hai", "han", "hang", "hao", "he", "hei", "hen", "heng",
        "hong", "hou", "hu", "hua", "huai", "huan", "huang", "hui", "hun", "huo",

        // j
        "ji", "jia", "jian", "jiang", "jiao", "jie", "jin", "jing", "jiong", "jiu",
        "ju", "juan", "jue", "jun",

        // q
        "qi", "qia", "qian", "qiang", "qiao", "qie", "qin", "qing", "qiong", "qiu",
        "qu", "quan", "que", "qun",

        // x
        "xi", "xia", "xian", "xiang", "xiao", "xie", "xin", "xing", "xiong", "xiu",
        "xu", "xuan", "xue", "xun",

        // zh
        "zha", "zhai", "zhan", "zhang", "zhao", "zhe", "zhei", "zhen", "zheng", "zhi",
        "zhong", "zhou", "zhu", "zhua", "zhuai", "zhuan", "zhuang", "zhui", "zhun", "zhuo",

        // ch
        "cha", "chai", "chan", "chang", "chao", "che", "chen", "cheng", "chi",
        "chong", "chou", "chu", "chua", "chuai", "chuan", "chuang", "chui", "chun", "chuo",

        // sh
        "sha", "shai", "shan", "shang", "shao", "she", "shei", "shen", "sheng", "shi",
        "shou", "shu", "shua", "shuai", "shuan", "shuang", "shui", "shun", "shuo",

        // r
        "ran", "rang", "rao", "re", "ren", "reng", "ri",
        "rong", "rou", "ru", "rua", "ruan", "rui", "run", "ruo",

        // z
        "za", "zai", "zan", "zang", "zao", "ze", "zei", "zen", "zeng", "zi",
        "zong", "zou", "zu", "zuan", "zui", "zun", "zuo",

        // c
        "ca", "cai", "can", "cang", "cao", "ce", "cen", "ceng", "ci",
        "cong", "cou", "cu", "cuan", "cui", "cun", "cuo",

        // s
        "sa", "sai", "san", "sang", "sao", "se", "sen", "seng", "si",
        "song", "sou", "su", "suan", "sui", "sun", "suo",
    ]

    /// Valid Mandarin initial consonants (including two-letter `zh`, `ch`, `sh`).
    public static let validInitials: Set<String> = [
        "b", "p", "m", "f", "d", "t", "n", "l",
        "g", "k", "h", "j", "q", "x",
        "zh", "ch", "sh", "r", "z", "c", "s",
        "y", "w",
    ]

    /// Proper prefixes (length >= 2) of valid syllables for mid-typing tail matching (e.g. `"zhon"`).
    public static let validSyllablePrefixes: Set<String> = {
        var prefixes: Set<String> = []
        for syllable in validSyllables {
            let chars = Array(syllable)
            guard chars.count >= 3 else { continue }
            for length in 2..<chars.count {
                prefixes.insert(String(chars[0..<length]))
            }
        }
        return prefixes
    }()

    private static let maxSyllableLength = 6

    /// Returns `true` when `token` (case-insensitive) is a valid complete Mandarin syllable.
    public static func isValidSyllable(_ token: String) -> Bool {
        validSyllables.contains(token.lowercased())
    }

    /// Returns `true` when `token` (case-insensitive) is a valid syllable or prefix of one.
    public static func isValidSyllablePrefix(_ token: String) -> Bool {
        let lower = token.lowercased()
        return validSyllables.contains(lower)
            || validSyllablePrefixes.contains(lower)
            || validInitials.contains(lower)
    }

    /// Segments a continuous or `'`-separated pinyin input string into syllable/initial tokens.
    public static func segment(_ input: String) -> [String] {
        segmentWithSpans(input).map(\.text)
    }

    /// Segments `input` and tracks exact character consumption offsets in the original string.
    public static func segmentWithSpans(_ input: String) -> [PinyinSegment] {
        let rawChars = Array(input)
        guard !rawChars.isEmpty else { return [] }

        var result: [PinyinSegment] = []
        var index = 0

        while index < rawChars.count {
            // Skip delimiters (`'` or whitespace).
            while index < rawChars.count && isDelimiter(rawChars[index]) {
                index += 1
            }
            guard index < rawChars.count else { break }

            let chunkStart = index
            while index < rawChars.count && !isDelimiter(rawChars[index]) {
                index += 1
            }
            let chunkEnd = index

            // Absorb immediately following delimiters into the last segment of this chunk
            // so selecting a prefix cleanly clears separating apostrophes (e.g. `"xi'"` -> `"an"`).
            var trailingEnd = chunkEnd
            while trailingEnd < rawChars.count && isDelimiter(rawChars[trailingEnd]) {
                trailingEnd += 1
            }

            let lowerChunk = rawChars[chunkStart..<chunkEnd].map { Character($0.lowercased()) }
            let localSegments = segmentContinuousChunk(lowerChunk)

            var cursor = chunkStart
            for (segIdx, seg) in localSegments.enumerated() {
                cursor += seg.charCount
                let endOffset = (segIdx == localSegments.count - 1) ? trailingEnd : cursor
                result.append(
                    PinyinSegment(
                        text: seg.text,
                        endOffset: endOffset,
                        isFullSyllable: seg.isFullSyllable
                    )
                )
            }
        }

        return result
    }

    /// Space-separated canonical key for dictionary lookup (e.g. `"nihao"` -> `"ni hao"`).
    public static func spacedKey(for input: String) -> String {
        segment(input).joined(separator: " ")
    }

    /// Display string for the keyboard composing bar (e.g. `"nihao"` -> `"ni'hao"`).
    public static func displayString(for input: String) -> String {
        segment(input).joined(separator: "'")
    }

    /// Returns `true` when `segments` match a space-separated `phrasePinyin` key via exact
    /// syllable or prefix/initial abbreviation matching (e.g. `["h","t","b","h"]` matches `"hou tai bao huo"`).
    public static func matchesAbbreviation(segments: [String], phrasePinyin: String) -> Bool {
        let targets = phrasePinyin
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !segments.isEmpty, segments.count == targets.count else { return false }
        for (segment, target) in zip(segments, targets) {
            if !target.hasPrefix(segment.lowercased()) {
                return false
            }
        }
        return true
    }

    // MARK: - Chunk DP Solver

    private struct LocalToken {
        let text: String
        let charCount: Int
        let isFullSyllable: Bool
    }

    private struct DPState {
        let penalty: Int
        let segmentCount: Int
        let firstLength: Int
        let token: LocalToken
        let nextIndex: Int

        func isBetter(than other: DPState) -> Bool {
            if penalty != other.penalty {
                return penalty < other.penalty
            }
            if segmentCount != other.segmentCount {
                return segmentCount < other.segmentCount
            }
            return firstLength > other.firstLength
        }
    }

    private static func segmentContinuousChunk(_ chars: [Character]) -> [LocalToken] {
        let count = chars.count
        guard count > 0 else { return [] }

        var best = [DPState?](repeating: nil, count: count + 1)

        for start in stride(from: count - 1, through: 0, by: -1) {
            let maxEnd = min(count, start + maxSyllableLength)
            var candidates: [(end: Int, text: String, penalty: Int, isFull: Bool)] = []

            for end in stride(from: maxEnd, through: start + 1, by: -1) {
                let slice = String(chars[start..<end])
                let length = end - start

                if validSyllables.contains(slice) {
                    candidates.append((end, slice, 0, true))
                } else if end == count && length >= 2 && validSyllablePrefixes.contains(slice) {
                    candidates.append((end, slice, 1, false))
                } else if validInitials.contains(slice) {
                    candidates.append((end, slice, 2, false))
                } else if length == 1 {
                    candidates.append((end, slice, 5, false))
                }
            }

            var chosen: DPState?
            for candidate in candidates {
                let tailPenalty: Int
                let tailCount: Int
                if candidate.end == count {
                    tailPenalty = 0
                    tailCount = 0
                } else if let next = best[candidate.end] {
                    tailPenalty = next.penalty
                    tailCount = next.segmentCount
                } else {
                    continue
                }

                let state = DPState(
                    penalty: candidate.penalty + tailPenalty,
                    segmentCount: 1 + tailCount,
                    firstLength: candidate.end - start,
                    token: LocalToken(
                        text: candidate.text,
                        charCount: candidate.end - start,
                        isFullSyllable: candidate.isFull
                    ),
                    nextIndex: candidate.end
                )

                if let existing = chosen {
                    if state.isBetter(than: existing) {
                        chosen = state
                    }
                } else {
                    chosen = state
                }
            }

            best[start] = chosen
        }

        var tokens: [LocalToken] = []
        var cursor = 0
        while cursor < count, let state = best[cursor] {
            tokens.append(state.token)
            cursor = state.nextIndex
        }
        return tokens
    }

    private static func isDelimiter(_ char: Character) -> Bool {
        char == "'" || char == "\u{2019}" || char.isWhitespace
    }
}
