import Foundation
import os

enum DictionaryTextNormalizer {
    struct CompactRule {
        let aliasOffset: UInt16
        let aliasLen: UInt16
        let canonOffset: UInt16
        let canonLen: UInt16
        var nextInBucket: Int16
        let flags: UInt8 // bit 0: isMultiToken, bit 1: cascadeSafe, bit 2: needsOverlapCheck
        let firstLower: UInt8
    }

    struct GeneralRule {
        let alias: String
        let aliasLength: Int
        let canonical: String
    }

    final class CompiledRuleIndex: @unchecked Sendable {
        let isFastPath: Bool
        let ruleCount: Int
        let storage: UnsafeMutableRawPointer?
        let rulesBase: UnsafePointer<CompactRule>?
        let headBase: UnsafePointer<Int16>?
        let aliasBase: UnsafePointer<UInt8>?
        let aliasCaseMaskBase: UnsafePointer<UInt8>?
        let canonBase: UnsafePointer<UInt8>?
        let maxAliasLen: Int
        let generalRules: [GeneralRule]

        init(
            isFastPath: Bool,
            rules: [CompactRule],
            aliasArena: [UInt8],
            aliasCaseMask: [UInt8],
            canonArena: [UInt8],
            dispatchHead: [Int16],
            maxAliasLen: Int,
            generalRules: [GeneralRule]
        ) {
            self.isFastPath = isFastPath
            self.ruleCount = rules.count
            self.maxAliasLen = maxAliasLen
            self.generalRules = generalRules

            if isFastPath && !rules.isEmpty {
                let rulesBytes = (rules.count * MemoryLayout<CompactRule>.stride + 7) & ~7
                let headBytes = (128 * MemoryLayout<Int16>.stride + 7) & ~7
                let aliasBytes = (max(1, aliasArena.count) + 7) & ~7
                let maskBytes = (max(1, aliasCaseMask.count) + 7) & ~7
                let canonBytes = (max(1, canonArena.count) + 7) & ~7
                let total = rulesBytes + headBytes + aliasBytes + maskBytes + canonBytes
                let raw = UnsafeMutableRawPointer.allocate(byteCount: total, alignment: 8)
                self.storage = raw

                let rPtr = raw.bindMemory(to: CompactRule.self, capacity: rules.count)
                rules.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress { rPtr.initialize(from: base, count: src.count) }
                }
                let hPtr = raw.advanced(by: rulesBytes).bindMemory(to: Int16.self, capacity: 128)
                dispatchHead.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress { hPtr.initialize(from: base, count: 128) }
                }
                let aPtr = raw.advanced(by: rulesBytes + headBytes).bindMemory(to: UInt8.self, capacity: max(1, aliasArena.count))
                aliasArena.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress, src.count > 0 { aPtr.initialize(from: base, count: src.count) }
                }
                let mPtr = raw.advanced(by: rulesBytes + headBytes + aliasBytes).bindMemory(to: UInt8.self, capacity: max(1, aliasCaseMask.count))
                aliasCaseMask.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress, src.count > 0 { mPtr.initialize(from: base, count: src.count) }
                }
                let cPtr = raw.advanced(by: rulesBytes + headBytes + aliasBytes + maskBytes).bindMemory(to: UInt8.self, capacity: max(1, canonArena.count))
                canonArena.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress, src.count > 0 { cPtr.initialize(from: base, count: src.count) }
                }

                self.rulesBase = UnsafePointer(rPtr)
                self.headBase = UnsafePointer(hPtr)
                self.aliasBase = UnsafePointer(aPtr)
                self.aliasCaseMaskBase = UnsafePointer(mPtr)
                self.canonBase = UnsafePointer(cPtr)
            } else {
                self.storage = nil
                self.rulesBase = nil
                self.headBase = nil
                self.aliasBase = nil
                self.aliasCaseMaskBase = nil
                self.canonBase = nil
            }
        }

        deinit {
            storage?.deallocate()
        }
    }

    private struct CacheSlot: @unchecked Sendable {
        var entries: [DictionaryEntry] = []
        var baseAddressBits: UInt = 0
        var count: Int = 0
        var compiled: CompiledRuleIndex?
    }

    private static let cache = OSAllocatedUnfairLock(initialState: CacheSlot())

    static func normalize(
        _ text: String,
        entries: [DictionaryEntry]
    ) -> String {
        guard !text.isEmpty, !entries.isEmpty else {
            return text
        }

        // For short texts (<= 1024 UTF-8 bytes), borrow the cached index inside the unfair lock
        // to avoid two atomic ARC retain/release ops on CompiledRuleIndex.
        if text.utf8.count <= 1024 {
            let count = entries.count
            let baseAddressBits: UInt = entries.withUnsafeBufferPointer {
                UInt(bitPattern: $0.baseAddress)
            }
            enum ShortCacheResult {
                case done(String)
                case miss
                case fallbackGeneral(CompiledRuleIndex)
            }
            let outcome: ShortCacheResult = cache.withLock { slot in
                guard slot.count == count, slot.baseAddressBits == baseAddressBits, let compiled = slot.compiled else {
                    return .miss
                }
                if compiled.isFastPath {
                    if compiled.ruleCount == 0 {
                        return .done(text)
                    }
                    if let result = applyCompiledFastPath(text, compiled: compiled) {
                        return .done(result)
                    }
                }
                return .fallbackGeneral(compiled)
            }
            switch outcome {
            case .done(let result):
                return result
            case .fallbackGeneral(let compiled):
                return normalizeWithGeneralRules(text, entries: entries, compiled: compiled)
            case .miss:
                break
            }
        }

        let compiled = compiledIndex(for: entries)
        if compiled.isFastPath {
            if compiled.ruleCount == 0 {
                return text
            }
            if let result = applyCompiledFastPath(text, compiled: compiled) {
                return result
            }
        }

        return normalizeWithGeneralRules(text, entries: entries, compiled: compiled)
    }

    private static func normalizeWithGeneralRules(
        _ text: String,
        entries: [DictionaryEntry],
        compiled: CompiledRuleIndex
    ) -> String {
        let generalRules = compiled.generalRules.isEmpty && compiled.isFastPath
            ? buildGeneralRules(from: entries)
            : compiled.generalRules
        guard !generalRules.isEmpty else { return text }

        var normalizedText = text
        for rule in generalRules {
            normalizedText = replaceWholeTermMatches(
                in: normalizedText,
                alias: rule.alias,
                canonical: rule.canonical
            )
        }
        return normalizedText
    }

    private static func compiledIndex(for entries: [DictionaryEntry]) -> CompiledRuleIndex {
        let count = entries.count
        let baseAddressBits: UInt = entries.withUnsafeBufferPointer {
            UInt(bitPattern: $0.baseAddress)
        }

        if let hit = cache.withLock({ slot -> CompiledRuleIndex? in
            if slot.count == count, slot.baseAddressBits == baseAddressBits, let compiled = slot.compiled {
                return compiled
            }
            return nil
        }) {
            return hit
        }

        let compiled = compile(entries)
        cache.withLock { slot in
            slot.entries = entries
            slot.count = count
            slot.baseAddressBits = slot.entries.withUnsafeBufferPointer {
                UInt(bitPattern: $0.baseAddress)
            }
            slot.compiled = compiled
        }
        return compiled
    }

    private static func compile(_ entries: [DictionaryEntry]) -> CompiledRuleIndex {
        var totalRawAliases = 0
        var totalAliasBytes = 0
        var totalCanonBytes = 0
        for entry in entries where entry.isEnabled {
            let aliasCount = entry.aliases.count
            guard aliasCount > 0 else { continue }
            totalRawAliases += aliasCount
            totalCanonBytes += entry.canonical.utf8.count
            for alias in entry.aliases {
                totalAliasBytes += alias.utf8.count
            }
        }

        guard totalRawAliases > 0 else {
            return CompiledRuleIndex(
                isFastPath: true,
                rules: [],
                aliasArena: [],
                aliasCaseMask: [],
                canonArena: [],
                dispatchHead: [],
                maxAliasLen: 0,
                generalRules: []
            )
        }

        if totalRawAliases <= 512 && totalAliasBytes <= 32_768 && totalCanonBytes <= 32_768 {
            if let fast = compileFastIndex(
                entries: entries,
                totalRawAliases: totalRawAliases,
                totalAliasBytes: totalAliasBytes,
                totalCanonBytes: totalCanonBytes
            ) {
                return fast
            }
        }

        return CompiledRuleIndex(
            isFastPath: false,
            rules: [],
            aliasArena: [],
            aliasCaseMask: [],
            canonArena: [],
            dispatchHead: [],
            maxAliasLen: 0,
            generalRules: buildGeneralRules(from: entries)
        )
    }

    private static func compileFastIndex(
        entries: [DictionaryEntry],
        totalRawAliases: Int,
        totalAliasBytes: Int,
        totalCanonBytes: Int
    ) -> CompiledRuleIndex? {
        var rules: [CompactRule] = []
        rules.reserveCapacity(totalRawAliases)
        var aliasArena: [UInt8] = []
        aliasArena.reserveCapacity(totalAliasBytes)
        var canonArena: [UInt8] = []
        canonArena.reserveCapacity(totalCanonBytes)
        var bucketHead = Array(repeating: Int16(-1), count: 128)
        var ruleEntryIndices: [Int] = []
        ruleEntryIndices.reserveCapacity(totalRawAliases)

        var maxAliasLen = 0
        var aliasTokenBloom: UInt64 = 0

        for entryIdx in 0..<entries.count {
            let entry = entries[entryIdx]
            guard entry.isEnabled, !entry.aliases.isEmpty else { continue }

            guard let canonTrim = fastTrimUTF8Bounds(entry.canonical) else {
                return nil
            }
            let canonLen = canonTrim.end - canonTrim.start
            guard canonLen > 0 else { continue }

            let canonOffset = canonArena.count
            var canonCopy = entry.canonical
            canonCopy.withUTF8 { cbuf in
                guard let cBase = cbuf.baseAddress else { return }
                canonArena.append(
                    contentsOf: UnsafeBufferPointer(start: cBase.advanced(by: canonTrim.start), count: canonLen)
                )
            }

            var addedAnyAliasForEntry = false
            for rawAlias in entry.aliases {
                var aliasCopy = rawAlias
                let status: Int = aliasCopy.withUTF8 { abuf in
                    let aCount = abuf.count
                    guard aCount > 0, let aBase = abuf.baseAddress else { return 0 }
                    var aStart = 0
                    while aStart < aCount {
                        let b = aBase[aStart]
                        if b >= 0x80 { return -1 }
                        if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                        aStart += 1
                    }
                    var aEnd = aCount
                    while aEnd > aStart {
                        let b = aBase[aEnd - 1]
                        if b >= 0x80 { return -1 }
                        if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                        aEnd -= 1
                    }
                    let trimmedLen = aEnd - aStart
                    guard trimmedLen > 0 else { return 0 }

                    if !DictionaryScalarClassifier.isASCIIAlphanumeric(aBase[aStart])
                        || !DictionaryScalarClassifier.isASCIIAlphanumeric(aBase[aEnd - 1]) {
                        return -1
                    }

                    if trimmedLen == canonLen {
                        var exactSame = true
                        var k = 0
                        while k < trimmedLen {
                            if aBase[aStart + k] != canonArena[canonOffset + k] {
                                exactSame = false
                                break
                            }
                            k += 1
                        }
                        if exactSame { return 0 }
                    }

                    let aliasOffset = aliasArena.count
                    var isMultiToken = false
                    var tokenHash: UInt64 = 0xcbf29ce484222325
                    var inToken = false
                    var k = 0
                    while k < trimmedLen {
                        let b = aBase[aStart + k]
                        if b >= 0x80 {
                            aliasArena.removeLast(k)
                            return -1
                        }
                        let lb = DictionaryScalarClassifier.asciiLowercased(b)
                        aliasArena.append(lb)
                        if DictionaryScalarClassifier.isASCIIAlphanumeric(b) {
                            if !inToken {
                                inToken = true
                                tokenHash = 0xcbf29ce484222325
                            }
                            tokenHash ^= UInt64(lb)
                            tokenHash &*= 0x100000001b3
                        } else {
                            isMultiToken = true
                            if inToken {
                                aliasTokenBloom |= bloomBit(tokenHash)
                                inToken = false
                            }
                        }
                        k += 1
                    }
                    if inToken {
                        aliasTokenBloom |= bloomBit(tokenHash)
                    }

                    let firstLower = aliasArena[aliasOffset]
                    let bucketIdx = Int(firstLower)

                    var cur = Int(bucketHead[bucketIdx])
                    while cur >= 0 {
                        if ruleEntryIndices[cur] == entryIdx && Int(rules[cur].aliasLen) == trimmedLen {
                            let exOff = Int(rules[cur].aliasOffset)
                            var eq = true
                            var m = 1
                            while m < trimmedLen {
                                if aliasArena[exOff + m] != aliasArena[aliasOffset + m] {
                                    eq = false
                                    break
                                }
                                m += 1
                            }
                            if eq {
                                aliasArena.removeLast(trimmedLen)
                                return 0
                            }
                        }
                        cur = Int(rules[cur].nextInBucket)
                    }

                    let newRuleIdx = rules.count
                    var prev = -1
                    var walk = Int(bucketHead[bucketIdx])
                    while walk >= 0 && Int(rules[walk].aliasLen) >= trimmedLen {
                        prev = walk
                        walk = Int(rules[walk].nextInBucket)
                    }

                    rules.append(
                        CompactRule(
                            aliasOffset: UInt16(aliasOffset),
                            aliasLen: UInt16(trimmedLen),
                            canonOffset: UInt16(canonOffset),
                            canonLen: UInt16(canonLen),
                            nextInBucket: Int16(walk),
                            flags: isMultiToken ? 1 : 0,
                            firstLower: firstLower
                        )
                    )
                    ruleEntryIndices.append(entryIdx)

                    if prev < 0 {
                        bucketHead[bucketIdx] = Int16(newRuleIdx)
                    } else {
                        rules[prev].nextInBucket = Int16(newRuleIdx)
                    }

                    if trimmedLen > maxAliasLen { maxAliasLen = trimmedLen }
                    addedAnyAliasForEntry = true
                    return 1
                }
                if status < 0 {
                    return nil
                }
            }
            if !addedAnyAliasForEntry {
                canonArena.removeLast(canonLen)
            }
        }

        var aliasCaseMask = [UInt8](repeating: 0, count: aliasArena.count)
        for idx in 0..<aliasArena.count {
            let b = aliasArena[idx]
            if b >= 0x61 && b <= 0x7A {
                aliasCaseMask[idx] = 0x20
            }
        }

        canonArena.withUnsafeBufferPointer { cBuf in
            guard let cBase = cBuf.baseAddress else { return }
            for idx in 0..<rules.count {
                let old = rules[idx]
                var newFlags = old.flags
                let cOff = Int(old.canonOffset)
                let cLen = Int(old.canonLen)
                if isCascadeSafeCanonical(cBase.advanced(by: cOff), count: cLen, aliasTokenBloom: aliasTokenBloom) {
                    newFlags |= 2
                }
                if (old.flags & 1) != 0 && Int(old.aliasLen) < maxAliasLen {
                    let aOff = Int(old.aliasOffset)
                    let aLen = Int(old.aliasLen)
                    var mayOverlap = false
                    var k = 1
                    while k < aLen && !mayOverlap {
                        let prev = aliasArena[aOff + k - 1]
                        let cur = aliasArena[aOff + k]
                        if !DictionaryScalarClassifier.isASCIIAlphanumeric(prev)
                            && DictionaryScalarClassifier.isASCIIAlphanumeric(cur) {
                            let tailLen = aLen - k
                            var rIdx = Int(bucketHead[Int(cur)])
                            while rIdx >= 0 {
                                let other = rules[rIdx]
                                let otherLen = Int(other.aliasLen)
                                if otherLen <= aLen { break }
                                let otherOff = Int(other.aliasOffset)
                                var m = 1
                                var prefixMatches = true
                                while m < tailLen {
                                    if aliasArena[otherOff + m] != aliasArena[aOff + k + m] {
                                        prefixMatches = false
                                        break
                                    }
                                    m += 1
                                }
                                if prefixMatches {
                                    mayOverlap = true
                                    break
                                }
                                rIdx = Int(other.nextInBucket)
                            }
                        }
                        k += 1
                    }
                    if mayOverlap {
                        newFlags |= 4
                    }
                }
                if newFlags != old.flags {
                    rules[idx] = CompactRule(
                        aliasOffset: old.aliasOffset,
                        aliasLen: old.aliasLen,
                        canonOffset: old.canonOffset,
                        canonLen: old.canonLen,
                        nextInBucket: old.nextInBucket,
                        flags: newFlags,
                        firstLower: old.firstLower
                    )
                }
            }
        }

        // Unified 128-entry dispatch table indexed by raw ASCII byte:
        // -2 = non-alphanumeric delimiter, -1 = alphanumeric with no rule, >= 0 = bucket head (populated for A-Z & a-z).
        var dispatchHead = [Int16](repeating: -2, count: 128)
        for b in 0..<128 {
            let byte = UInt8(b)
            if DictionaryScalarClassifier.isASCIIAlphanumeric(byte) {
                dispatchHead[b] = bucketHead[Int(DictionaryScalarClassifier.asciiLowercased(byte))]
            }
        }

        return CompiledRuleIndex(
            isFastPath: true,
            rules: rules,
            aliasArena: aliasArena,
            aliasCaseMask: aliasCaseMask,
            canonArena: canonArena,
            dispatchHead: dispatchHead,
            maxAliasLen: maxAliasLen,
            generalRules: []
        )
    }

    private static func buildGeneralRules(from entries: [DictionaryEntry]) -> [GeneralRule] {
        var rules: [GeneralRule] = []
        rules.reserveCapacity(entries.count * 2)

        for entry in entries where entry.isEnabled {
            let canonical = DictionaryNormalization.trimmed(entry.canonical)
            guard !canonical.isEmpty else { continue }
            let aliases = DictionaryNormalization.uniqueAliases(entry.aliases, excluding: canonical)
            for alias in aliases {
                rules.append(GeneralRule(alias: alias, aliasLength: alias.count, canonical: canonical))
            }
        }

        if rules.count > 1 {
            rules.sort { $0.aliasLength > $1.aliasLength }
        }
        return rules
    }

    private static func replaceWholeTermMatches(
        in text: String,
        alias: String,
        canonical: String
    ) -> String {
        guard !alias.isEmpty else { return text }

        var searchStart = text.startIndex
        var rewritten: String?
        var copiedUpTo = text.startIndex

        while searchStart < text.endIndex,
              let matchRange = text.range(
                  of: alias,
                  options: [.caseInsensitive],
                  range: searchStart..<text.endIndex
              ) {
            if isWholeTermMatch(in: text, range: matchRange) {
                if rewritten == nil {
                    var buffer = String()
                    buffer.reserveCapacity(text.utf8.count + canonical.utf8.count)
                    rewritten = buffer
                }
                rewritten?.append(contentsOf: text[copiedUpTo..<matchRange.lowerBound])
                rewritten?.append(canonical)
                copiedUpTo = matchRange.upperBound
                searchStart = matchRange.upperBound
            } else {
                searchStart = text.index(after: matchRange.lowerBound)
            }
        }

        guard var result = rewritten else { return text }
        if copiedUpTo < text.endIndex {
            result.append(contentsOf: text[copiedUpTo..<text.endIndex])
        }
        return result
    }

    private static func isWholeTermMatch(
        in text: String,
        range: Range<String.Index>
    ) -> Bool {
        if range.lowerBound > text.startIndex {
            let previous = text[text.index(before: range.lowerBound)]
            if DictionaryScalarClassifier.isAlphanumericCharacter(previous) {
                return false
            }
        }

        if range.upperBound < text.endIndex {
            let next = text[range.upperBound]
            if DictionaryScalarClassifier.isAlphanumericCharacter(next) {
                return false
            }
        }

        return true
    }
}
