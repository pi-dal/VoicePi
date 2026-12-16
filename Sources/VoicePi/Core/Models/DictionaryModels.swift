import Foundation
import os

private enum FastUUIDGenerator {
    private struct State: @unchecked Sendable {
        static let batchCount = 256
        let storage: UnsafeMutableRawPointer
        var nextIndex: Int = batchCount

        init() {
            storage = UnsafeMutableRawPointer.allocate(byteCount: Self.batchCount * 16, alignment: 8)
        }
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    @inline(__always)
    static func next() -> UUID {
        var raw = state.withLock { s -> uuid_t in
            if s.nextIndex >= State.batchCount {
                arc4random_buf(s.storage, State.batchCount * 16)
                s.nextIndex = 0
            }
            let value = s.storage.advanced(by: s.nextIndex * 16).load(as: uuid_t.self)
            s.nextIndex += 1
            return value
        }
        raw.6 = (raw.6 & 0x0F) | 0x40
        raw.8 = (raw.8 & 0x3F) | 0x80
        return UUID(uuid: raw)
    }
}

enum DictionarySchemaVersion {
    static let current = 1
}

struct DictionaryEntry: Codable, Equatable, Identifiable {
    let id: UUID
    var canonical: String
    var aliases: [String]
    var tag: String?
    var isEnabled: Bool
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        canonical: String,
        aliases: [String] = [],
        tag: String? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.canonical = DictionaryNormalization.trimmed(canonical)
        self.aliases = DictionaryNormalization.uniqueAliases(aliases, excluding: self.canonical)
        self.tag = DictionaryNormalization.optionalTrimmed(tag)
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

struct DictionaryDocument: Codable, Equatable {
    var version: Int
    var entries: [DictionaryEntry]

    init(
        version: Int = DictionarySchemaVersion.current,
        entries: [DictionaryEntry] = []
    ) {
        self.version = version
        self.entries = entries
    }
}

struct DictionarySuggestion: Codable, Equatable, Identifiable {
    let id: UUID
    let originalFragment: String
    let correctedFragment: String
    let proposedCanonical: String
    let proposedAliases: [String]
    let sourceApplication: String?
    let capturedAt: Date

    init(
        id: UUID = UUID(),
        originalFragment: String,
        correctedFragment: String,
        proposedCanonical: String,
        proposedAliases: [String] = [],
        sourceApplication: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.id = id
        let trimmedOriginal = DictionaryNormalization.trimmed(originalFragment)
        let trimmedCorrected = DictionaryNormalization.trimmed(correctedFragment)
        self.originalFragment = trimmedOriginal
        self.correctedFragment = trimmedCorrected

        let canonicalCandidate = DictionaryNormalization.trimmed(proposedCanonical)
        let canonical = canonicalCandidate.isEmpty ? trimmedCorrected : canonicalCandidate

        self.proposedCanonical = canonical
        if proposedAliases.isEmpty {
            if !trimmedOriginal.isEmpty, trimmedOriginal != canonical {
                self.proposedAliases = [trimmedOriginal]
            } else {
                self.proposedAliases = []
            }
        } else {
            var allAliases = proposedAliases
            if !trimmedOriginal.isEmpty {
                allAliases.append(trimmedOriginal)
            }
            self.proposedAliases = DictionaryNormalization.uniqueAliases(
                allAliases,
                excluding: canonical
            )
        }
        self.sourceApplication = DictionaryNormalization.optionalTrimmed(sourceApplication)
        self.capturedAt = capturedAt
    }

    init(
        validatedOriginalFragment: String,
        validatedCorrectedFragment: String,
        sourceApplication: String?,
        capturedAt: Date
    ) {
        self.id = FastUUIDGenerator.next()
        self.originalFragment = validatedOriginalFragment
        self.correctedFragment = validatedCorrectedFragment
        self.proposedCanonical = validatedCorrectedFragment
        self.proposedAliases = (!validatedOriginalFragment.isEmpty && validatedOriginalFragment != validatedCorrectedFragment)
            ? [validatedOriginalFragment]
            : []
        self.sourceApplication = DictionaryNormalization.optionalTrimmed(sourceApplication)
        self.capturedAt = capturedAt
    }

    private init(
        rawID: UUID,
        rawOriginalFragment: String,
        rawCorrectedFragment: String,
        rawProposedCanonical: String,
        rawProposedAliases: [String],
        rawSourceApplication: String?,
        rawCapturedAt: Date
    ) {
        self.id = rawID
        self.originalFragment = rawOriginalFragment
        self.correctedFragment = rawCorrectedFragment
        self.proposedCanonical = rawProposedCanonical
        self.proposedAliases = rawProposedAliases
        self.sourceApplication = rawSourceApplication
        self.capturedAt = rawCapturedAt
    }

    func withCapturedAt(_ capturedAt: Date) -> DictionarySuggestion {
        DictionarySuggestion(
            rawID: id,
            rawOriginalFragment: originalFragment,
            rawCorrectedFragment: correctedFragment,
            rawProposedCanonical: proposedCanonical,
            rawProposedAliases: proposedAliases,
            rawSourceApplication: sourceApplication,
            rawCapturedAt: capturedAt
        )
    }
}

struct DictionarySuggestionDocument: Codable, Equatable {
    var version: Int
    var suggestions: [DictionarySuggestion]

    init(
        version: Int = DictionarySchemaVersion.current,
        suggestions: [DictionarySuggestion] = []
    ) {
        self.version = version
        self.suggestions = suggestions
    }
}

enum DictionaryScalarClassifier {
    // 256-byte ASCII class table: bit 0 = whitespace (0x01), bit 1 = alnum (0x02), bit 2 = punct/symbol (0x04), >=0x80 = 0.
    static let asciiClassWhitespace: UInt8 = 0x01
    static let asciiClassAlnum: UInt8 = 0x02
    static let asciiClassPunct: UInt8 = 0x04

    static let asciiClassTable: StaticString = """
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{01}\u{01}\u{01}\u{01}\u{01}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{01}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\
        \u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{04}\u{04}\u{04}\u{04}\u{04}\u{04}\
        \u{04}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\
        \u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{04}\u{04}\u{04}\u{04}\u{04}\
        \u{04}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\
        \u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{02}\u{04}\u{04}\u{04}\u{04}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\
        \u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}
        """

    // 256-byte ASCII alnum bit-index table: a-z/A-Z -> 0..25, 0-9 -> 26..35, other -> 64.
    static let asciiAlnumBitIndexTable: StaticString = """
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{1A}\u{1B}\u{1C}\u{1D}\u{1E}\u{1F}\u{20}\u{21}\u{22}\u{23}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{00}\u{01}\u{02}\u{03}\u{04}\u{05}\u{06}\u{07}\u{08}\u{09}\u{0A}\u{0B}\u{0C}\u{0D}\u{0E}\
        \u{0F}\u{10}\u{11}\u{12}\u{13}\u{14}\u{15}\u{16}\u{17}\u{18}\u{19}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{00}\u{01}\u{02}\u{03}\u{04}\u{05}\u{06}\u{07}\u{08}\u{09}\u{0A}\u{0B}\u{0C}\u{0D}\u{0E}\
        \u{0F}\u{10}\u{11}\u{12}\u{13}\u{14}\u{15}\u{16}\u{17}\u{18}\u{19}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\
        \u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}\u{40}
        """

    @inline(__always)
    static func asciiClass(_ byte: UInt8) -> UInt8 {
        asciiClassTable.utf8Start[Int(byte)]
    }

    @inline(__always)
    static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        let lower = byte | 0x20
        return lower >= 0x61 && lower <= 0x7A
    }

    @inline(__always)
    static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        let lower = byte | 0x20
        return (lower >= 0x61 && lower <= 0x7A) || (byte >= 0x30 && byte <= 0x39)
    }

    @inline(__always)
    static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (byte >= 0x09 && byte <= 0x0D)
    }

    @inline(__always)
    static func isASCIIPunctuationOrSymbol(_ byte: UInt8) -> Bool {
        byte >= 0x21 && byte <= 0x7E && !isASCIIAlphanumeric(byte)
    }

    @inline(__always)
    static func asciiLowercased(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
    }

    @inline(__always)
    static func isPureASCII(_ value: String) -> Bool {
        var mutable = value
        return mutable.withUTF8 { buffer in
            isPureASCIIBytes(buffer)
        }
    }

    @inline(__always)
    static func isPureASCIIBytes(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = buffer.count
        guard count > 0, let base = buffer.baseAddress else { return true }
        let raw = UnsafeRawPointer(base)
        var i = 0
        while i + 8 <= count {
            if (raw.loadUnaligned(fromByteOffset: i, as: UInt64.self) & 0x8080_8080_8080_8080) != 0 {
                return false
            }
            i += 8
        }
        while i < count {
            if base[i] >= 0x80 { return false }
            i += 1
        }
        return true
    }

    @inline(__always)
    static func asciiAlnumBit(_ byte: UInt8) -> UInt64 {
        let idx = asciiAlnumBitIndexTable.utf8Start[Int(byte)]
        return idx < 64 ? ((1 as UInt64) &<< UInt64(idx)) : 0
    }

    @inline(__always)
    static func asciiAlnumBitConfirmed(_ byte: UInt8) -> UInt64 {
        (1 as UInt64) &<< UInt64(asciiAlnumBitIndexTable.utf8Start[Int(byte)])
    }

    @inline(__always)
    static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 128 {
            return isASCIIAlphanumeric(UInt8(v))
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 128 {
            return isASCIIAlpha(UInt8(v))
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    static func isWhitespaceOrNewline(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 128 {
            return isASCIIWhitespace(UInt8(v))
        }
        return scalar.properties.isWhitespace || v == 0x85 || v == 0x2028 || v == 0x2029
    }

    @inline(__always)
    static func isPunctuationOrSymbol(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 128 {
            return isASCIIPunctuationOrSymbol(UInt8(v))
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    static func isAlphanumericCharacter(_ character: Character) -> Bool {
        for scalar in character.unicodeScalars where !isAlphanumeric(scalar) {
            return false
        }
        return !character.unicodeScalars.isEmpty
    }
}

enum DictionaryNormalization {
    static let usesLocaleSensitiveASCIIFolding: Bool = {
        let identifier = Locale.current.identifier.lowercased()
        return identifier.hasPrefix("tr") || identifier.hasPrefix("az")
    }()

    static func trimmed(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        var mutable = value
        let fastResult: String? = mutable.withUTF8 { buf in
            let count = buf.count
            guard count > 0, let base = buf.baseAddress else { return "" }
            let first = base[0]
            let last = base[count - 1]
            if first < 0x80 && !DictionaryScalarClassifier.isASCIIWhitespace(first)
                && last < 0x80 && !DictionaryScalarClassifier.isASCIIWhitespace(last) {
                return value
            }
            var start = 0
            while start < count {
                let b = base[start]
                if b >= 0x80 { return nil }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                start += 1
            }
            if start == count {
                return ""
            }
            var end = count
            while end > start {
                let b = base[end - 1]
                if b >= 0x80 { return nil }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                end -= 1
            }
            if start == 0 && end == count {
                return value
            }
            let sliceCount = end - start
            return String(unsafeUninitializedCapacity: sliceCount) { dst in
                dst.baseAddress!.update(from: base.advanced(by: start), count: sliceCount)
                return sliceCount
            }
        }
        if let fastResult {
            return fastResult
        }

        let scalars = value.unicodeScalars
        var start = scalars.startIndex
        let endLimit = scalars.endIndex
        while start < endLimit && DictionaryScalarClassifier.isWhitespaceOrNewline(scalars[start]) {
            scalars.formIndex(after: &start)
        }
        if start == endLimit {
            return ""
        }
        var end = endLimit
        while end > start {
            let prev = scalars.index(before: end)
            if DictionaryScalarClassifier.isWhitespaceOrNewline(scalars[prev]) {
                end = prev
            } else {
                break
            }
        }
        if start == scalars.startIndex && end == endLimit {
            return value
        }
        return String(value[start..<end])
    }

    static func normalized(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        if !usesLocaleSensitiveASCIIFolding {
            var mutable = value
            let fastResult: String? = mutable.withUTF8 { buf in
                let count = buf.count
                guard count > 0, let base = buf.baseAddress else { return "" }
                var start = 0
                while start < count {
                    let b = base[start]
                    if b >= 0x80 { return nil }
                    if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                    start += 1
                }
                if start == count {
                    return ""
                }
                var end = count
                while end > start {
                    let b = base[end - 1]
                    if b >= 0x80 { return nil }
                    if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                    end -= 1
                }

                var hasUppercase = false
                var idx = start
                while idx < end {
                    let b = base[idx]
                    if b >= 0x80 { return nil }
                    if b >= 0x41 && b <= 0x5A {
                        hasUppercase = true
                    }
                    idx += 1
                }

                let sliceCount = end - start
                if !hasUppercase {
                    if start == 0 && end == count {
                        return value
                    }
                    return String(unsafeUninitializedCapacity: sliceCount) { dst in
                        dst.baseAddress!.update(from: base.advanced(by: start), count: sliceCount)
                        return sliceCount
                    }
                }

                return String(unsafeUninitializedCapacity: sliceCount) { dst in
                    let dstBase = dst.baseAddress!
                    var k = 0
                    while k < sliceCount {
                        dstBase[k] = DictionaryScalarClassifier.asciiLowercased(base[start + k])
                        k += 1
                    }
                    return sliceCount
                }
            }
            if let fastResult {
                return fastResult
            }
        }

        return trimmed(value)
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            )
    }

    static func optionalTrimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmedValue = trimmed(value)
        return trimmedValue.isEmpty ? nil : trimmedValue
    }

    static func uniqueAliases(_ aliases: [String], excluding canonical: String) -> [String] {
        guard !aliases.isEmpty else { return [] }
        let canonicalTrimmed = trimmed(canonical)

        if aliases.count == 1 {
            let trimmedAlias = trimmed(aliases[0])
            guard !trimmedAlias.isEmpty, trimmedAlias != canonicalTrimmed else { return [] }
            if let first = trimmedAlias.utf8.first, first < 0x80 {
                return [trimmedAlias]
            }
            return normalized(trimmedAlias).isEmpty ? [] : [trimmedAlias]
        }

        var seen: Set<String> = []
        seen.reserveCapacity(aliases.count)
        var result: [String] = []
        result.reserveCapacity(aliases.count)

        for alias in aliases {
            let trimmedAlias = trimmed(alias)
            guard !trimmedAlias.isEmpty else { continue }
            guard trimmedAlias != canonicalTrimmed else { continue }

            let normalizedAlias = normalized(trimmedAlias)
            guard !normalizedAlias.isEmpty else { continue }
            guard seen.insert(normalizedAlias).inserted else { continue }

            result.append(trimmedAlias)
        }

        return result
    }
}
