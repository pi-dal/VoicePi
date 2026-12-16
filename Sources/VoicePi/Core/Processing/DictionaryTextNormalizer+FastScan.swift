import Foundation

extension DictionaryTextNormalizer {
    private enum UTF8BoundaryCheck {
        case boundary
        case interior
        case abortToGeneral
    }

    private struct FastMatchRecord {
        let start: UInt32
        let aliasLen: UInt16
        let ruleIdx: UInt16
    }

    static func applyCompiledFastPath(
        _ text: String,
        compiled: CompiledRuleIndex
    ) -> String? {
        guard let rulesBase = compiled.rulesBase,
              let headBase = compiled.headBase,
              let arenaBase = compiled.aliasBase,
              let maskBase = compiled.aliasCaseMaskBase,
              let canonBase = compiled.canonBase else {
            return text
        }
        return withExtendedLifetime(compiled) {
            var mutableText = text
            return mutableText.withUTF8 { src in
                guard let srcBase = src.baseAddress else { return text }
                return scanAndRewriteCompiled(
                    srcBase: srcBase,
                    srcCount: src.count,
                    originalText: text,
                    rulesBase: rulesBase,
                    arenaBase: arenaBase,
                    maskBase: maskBase,
                    canonBase: canonBase,
                    headBase: headBase
                )
            }
        }
    }

    @inline(__always)
    private static func fastCopyBytes(
        to dst: UnsafeMutableRawPointer,
        from src: UnsafeRawPointer,
        count: Int
    ) {
        if count <= 32 {
            var off = 0
            while off + 8 <= count {
                dst.storeBytes(
                    of: src.loadUnaligned(fromByteOffset: off, as: UInt64.self),
                    toByteOffset: off,
                    as: UInt64.self
                )
                off += 8
            }
            if off + 4 <= count {
                dst.storeBytes(
                    of: src.loadUnaligned(fromByteOffset: off, as: UInt32.self),
                    toByteOffset: off,
                    as: UInt32.self
                )
                off += 4
            }
            while off < count {
                dst.storeBytes(
                    of: src.load(fromByteOffset: off, as: UInt8.self),
                    toByteOffset: off,
                    as: UInt8.self
                )
                off += 1
            }
            return
        }
        dst.copyMemory(from: src, byteCount: count)
    }

    @inline(__always)
    private static func matchesAliasSWAR(
        srcBase: UnsafePointer<UInt8>,
        aliasBase: UnsafePointer<UInt8>,
        maskBase: UnsafePointer<UInt8>,
        length: Int
    ) -> Bool {
        if length == 1 { return true }
        let sRaw = UnsafeRawPointer(srcBase)
        let aRaw = UnsafeRawPointer(aliasBase)
        let mRaw = UnsafeRawPointer(maskBase)
        if length >= 8 {
            var off = 0
            while off + 8 < length {
                let s = sRaw.loadUnaligned(fromByteOffset: off, as: UInt64.self)
                let m = mRaw.loadUnaligned(fromByteOffset: off, as: UInt64.self)
                let a = aRaw.loadUnaligned(fromByteOffset: off, as: UInt64.self)
                if ((s | m) ^ a) != 0 { return false }
                off += 8
            }
            let tail = length - 8
            let s = sRaw.loadUnaligned(fromByteOffset: tail, as: UInt64.self)
            let m = mRaw.loadUnaligned(fromByteOffset: tail, as: UInt64.self)
            let a = aRaw.loadUnaligned(fromByteOffset: tail, as: UInt64.self)
            return ((s | m) ^ a) == 0
        }
        if length >= 4 {
            let s0 = sRaw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            let m0 = mRaw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            let a0 = aRaw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            if ((s0 | m0) ^ a0) != 0 { return false }
            if length == 4 { return true }
            let tail = length - 4
            let s1 = sRaw.loadUnaligned(fromByteOffset: tail, as: UInt32.self)
            let m1 = mRaw.loadUnaligned(fromByteOffset: tail, as: UInt32.self)
            let a1 = aRaw.loadUnaligned(fromByteOffset: tail, as: UInt32.self)
            return ((s1 | m1) ^ a1) == 0
        }
        let s0 = sRaw.loadUnaligned(fromByteOffset: 0, as: UInt16.self)
        let m0 = mRaw.loadUnaligned(fromByteOffset: 0, as: UInt16.self)
        let a0 = aRaw.loadUnaligned(fromByteOffset: 0, as: UInt16.self)
        if ((s0 | m0) ^ a0) != 0 { return false }
        if length == 2 { return true }
        return ((srcBase[2] | maskBase[2]) ^ aliasBase[2]) == 0
    }

    private static func scanAndRewriteCompiled(
        srcBase: UnsafePointer<UInt8>,
        srcCount: Int,
        originalText: String,
        rulesBase: UnsafePointer<CompactRule>,
        arenaBase: UnsafePointer<UInt8>,
        maskBase: UnsafePointer<UInt8>,
        canonBase: UnsafePointer<UInt8>,
        headBase: UnsafePointer<Int16>
    ) -> String? {
        guard srcCount > 0 else { return originalText }
        let inlineCap = 16
        return withUnsafeTemporaryAllocation(of: FastMatchRecord.self, capacity: inlineCap) { inlineMatches in
            guard let inlineBase = inlineMatches.baseAddress else { return nil }
            var matchCount = 0
            var heapMatches: [FastMatchRecord] = []
            var usingHeap = false
            var finalByteCount = srcCount

            var i = 0
            while i < srcCount {
                let b = srcBase[i]
                if b < 0x80 {
                    let h = Int(headBase[Int(b)])
                    if h < 0 {
                        if h == -1 {
                            i += 1
                            while i < srcCount {
                                let nb = srcBase[i]
                                if nb >= 0x80 { break }
                                if headBase[Int(nb)] == -2 {
                                    i += 1
                                    break
                                }
                                i += 1
                            }
                        } else {
                            i += 1
                        }
                        continue
                    }

                    var matchedRuleIdx = -1
                    var ruleIdx = h
                    while ruleIdx >= 0 {
                        let rule = rulesBase[ruleIdx]
                        let rLen = Int(rule.aliasLen)
                        if i + rLen <= srcCount {
                            let aOff = Int(rule.aliasOffset)
                            if matchesAliasSWAR(
                                srcBase: srcBase.advanced(by: i),
                                aliasBase: arenaBase.advanced(by: aOff),
                                maskBase: maskBase.advanced(by: aOff),
                                length: rLen
                            ) {
                                let endCheck = checkUTF8WordBoundary(srcBase, count: srcCount, at: i + rLen)
                                switch endCheck {
                                case .abortToGeneral:
                                    return nil
                                case .interior:
                                    break
                                case .boundary:
                                    matchedRuleIdx = ruleIdx
                                }
                                if matchedRuleIdx >= 0 { break }
                            }
                        }
                        ruleIdx = Int(rule.nextInBucket)
                    }

                    if matchedRuleIdx >= 0 {
                        let rule = rulesBase[matchedRuleIdx]
                        guard (rule.flags & 2) != 0 else {
                            return nil
                        }
                        let rLen = Int(rule.aliasLen)
                        if (rule.flags & 4) != 0 {
                            if hasOverlappingLongerMatch(
                                srcBase: srcBase,
                                srcCount: srcCount,
                                matchStart: i,
                                matchLen: rLen,
                                arenaBase: arenaBase,
                                maskBase: maskBase,
                                rulesBase: rulesBase,
                                headBase: headBase
                            ) {
                                return nil
                            }
                        }

                        let rec = FastMatchRecord(
                            start: UInt32(i),
                            aliasLen: UInt16(rLen),
                            ruleIdx: UInt16(matchedRuleIdx)
                        )
                        if !usingHeap {
                            if matchCount < inlineCap {
                                inlineBase[matchCount] = rec
                                matchCount += 1
                            } else {
                                usingHeap = true
                                heapMatches.reserveCapacity(32)
                                for k in 0..<inlineCap {
                                    heapMatches.append(inlineBase[k])
                                }
                                heapMatches.append(rec)
                            }
                        } else {
                            heapMatches.append(rec)
                        }
                        finalByteCount += Int(rule.canonLen) - rLen

                        i += rLen
                        // checkUTF8WordBoundary already verified srcBase[i] (if ASCII) is a delimiter (-2).
                        if i < srcCount && srcBase[i] < 0x80 {
                            i += 1
                        }
                        continue
                    }

                    // Bucket didn't match: skip current ASCII word and any trailing ASCII delimiter.
                    i += 1
                    while i < srcCount {
                        let nb = srcBase[i]
                        if nb >= 0x80 { break }
                        if headBase[Int(nb)] == -2 {
                            i += 1
                            break
                        }
                        i += 1
                    }
                } else {
                    guard let decoded = decodeUTF8Scalar(srcBase, count: srcCount, at: i) else {
                        return nil
                    }
                    let v = decoded.scalar.value
                    if v == 0x0130 || v == 0x0131 || v == 0x017F || v == 0x212A
                        || isCombiningMark(decoded.scalar) {
                        return nil
                    }
                    i += decoded.byteLength
                    if DictionaryScalarClassifier.isAlphanumeric(decoded.scalar) {
                        while i < srcCount {
                            let nb = srcBase[i]
                            if nb >= 0x80 { break }
                            if headBase[Int(nb)] == -2 {
                                i += 1
                                break
                            }
                            i += 1
                        }
                    }
                }
            }

            let totalMatches = usingHeap ? heapMatches.count : matchCount
            guard totalMatches > 0 else { return originalText }

            return String(unsafeUninitializedCapacity: finalByteCount) { dst in
                guard let dstBase = dst.baseAddress else { return 0 }
                let dstRaw = UnsafeMutableRawPointer(dstBase)
                let srcRaw = UnsafeRawPointer(srcBase)
                let canonRaw = UnsafeRawPointer(canonBase)
                var writePos = 0
                var copiedUpTo = 0

                if !usingHeap {
                    var m = 0
                    while m < matchCount {
                        let rec = inlineBase[m]
                        let start = Int(rec.start)
                        let litLen = start - copiedUpTo
                        if litLen > 0 {
                            fastCopyBytes(
                                to: dstRaw.advanced(by: writePos),
                                from: srcRaw.advanced(by: copiedUpTo),
                                count: litLen
                            )
                            writePos += litLen
                        }
                        let rule = rulesBase[Int(rec.ruleIdx)]
                        let cLen = Int(rule.canonLen)
                        if cLen > 0 {
                            fastCopyBytes(
                                to: dstRaw.advanced(by: writePos),
                                from: canonRaw.advanced(by: Int(rule.canonOffset)),
                                count: cLen
                            )
                            writePos += cLen
                        }
                        copiedUpTo = start + Int(rec.aliasLen)
                        m += 1
                    }
                } else {
                    for rec in heapMatches {
                        let start = Int(rec.start)
                        let litLen = start - copiedUpTo
                        if litLen > 0 {
                            fastCopyBytes(
                                to: dstRaw.advanced(by: writePos),
                                from: srcRaw.advanced(by: copiedUpTo),
                                count: litLen
                            )
                            writePos += litLen
                        }
                        let rule = rulesBase[Int(rec.ruleIdx)]
                        let cLen = Int(rule.canonLen)
                        if cLen > 0 {
                            fastCopyBytes(
                                to: dstRaw.advanced(by: writePos),
                                from: canonRaw.advanced(by: Int(rule.canonOffset)),
                                count: cLen
                            )
                            writePos += cLen
                        }
                        copiedUpTo = start + Int(rec.aliasLen)
                    }
                }

                let tailLen = srcCount - copiedUpTo
                if tailLen > 0 {
                    fastCopyBytes(
                        to: dstRaw.advanced(by: writePos),
                        from: srcRaw.advanced(by: copiedUpTo),
                        count: tailLen
                    )
                    writePos += tailLen
                }
                return writePos
            }
        }
    }

    @inline(__always)
    static func bloomBit(_ hash: UInt64) -> UInt64 {
        (1 as UInt64) << ((hash ^ (hash >> 32)) & 63)
    }

    @inline(__always)
    static func fastTrimUTF8Bounds(_ value: String) -> (start: Int, end: Int)? {
        var copy = value
        return copy.withUTF8 { buf in
            let count = buf.count
            guard count > 0, let base = buf.baseAddress else { return (0, 0) }
            let first = base[0]
            let last = base[count - 1]
            if first < 0x80 && !DictionaryScalarClassifier.isASCIIWhitespace(first)
                && last < 0x80 && !DictionaryScalarClassifier.isASCIIWhitespace(last) {
                return (0, count)
            }
            var start = 0
            while start < count {
                let b = base[start]
                if b >= 0x80 {
                    guard let decoded = decodeUTF8Scalar(base, count: count, at: start) else { return nil }
                    if DictionaryScalarClassifier.isWhitespaceOrNewline(decoded.scalar) {
                        start += decoded.byteLength
                        continue
                    }
                    break
                }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                start += 1
            }
            var end = count
            while end > start {
                let b = base[end - 1]
                if b >= 0x80 {
                    var lead = end - 1
                    while lead > start && (base[lead] & 0xC0) == 0x80 { lead -= 1 }
                    guard let decoded = decodeUTF8Scalar(base, count: end, at: lead) else { return nil }
                    if DictionaryScalarClassifier.isWhitespaceOrNewline(decoded.scalar) {
                        end = lead
                        continue
                    }
                    break
                }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { break }
                end -= 1
            }
            return (start, end)
        }
    }

    @inline(__always)
    static func isCascadeSafeCanonical(
        _ base: UnsafePointer<UInt8>,
        count: Int,
        aliasTokenBloom: UInt64
    ) -> Bool {
        guard count > 0 else { return false }
        let first = base[0]
        if first < 0x80 {
            if !DictionaryScalarClassifier.isASCIIAlphanumeric(first) { return false }
        } else {
            guard let decoded = decodeUTF8Scalar(base, count: count, at: 0),
                  !isCombiningMark(decoded.scalar),
                  DictionaryScalarClassifier.isAlphanumeric(decoded.scalar) else {
                return false
            }
        }
        let last = base[count - 1]
        if last < 0x80 {
            if !DictionaryScalarClassifier.isASCIIAlphanumeric(last) { return false }
        } else {
            var lead = count - 1
            while lead > 0 && (base[lead] & 0xC0) == 0x80 { lead -= 1 }
            guard let decoded = decodeUTF8Scalar(base, count: count, at: lead),
                  !isCombiningMark(decoded.scalar),
                  DictionaryScalarClassifier.isAlphanumeric(decoded.scalar) else {
                return false
            }
        }

        var i = 0
        var inToken = false
        var tokenHasNonASCII = false
        var tokenHash: UInt64 = 0xcbf29ce484222325
        while i < count {
            let b = base[i]
            if b < 0x80 {
                if DictionaryScalarClassifier.isASCIIAlphanumeric(b) {
                    if !inToken {
                        inToken = true
                        tokenHasNonASCII = false
                        tokenHash = 0xcbf29ce484222325
                    }
                    let lb = DictionaryScalarClassifier.asciiLowercased(b)
                    tokenHash ^= UInt64(lb)
                    tokenHash &*= 0x100000001b3
                } else if inToken {
                    if !tokenHasNonASCII && (aliasTokenBloom & bloomBit(tokenHash)) != 0 {
                        return false
                    }
                    inToken = false
                }
                i += 1
            } else {
                guard let decoded = decodeUTF8Scalar(base, count: count, at: i) else { return false }
                if DictionaryScalarClassifier.isAlphanumeric(decoded.scalar) {
                    inToken = true
                    tokenHasNonASCII = true
                } else if inToken {
                    if !tokenHasNonASCII && (aliasTokenBloom & bloomBit(tokenHash)) != 0 {
                        return false
                    }
                    inToken = false
                }
                i += decoded.byteLength
            }
        }
        if inToken && !tokenHasNonASCII && (aliasTokenBloom & bloomBit(tokenHash)) != 0 {
            return false
        }
        return true
    }

    private static func hasOverlappingLongerMatch(
        srcBase: UnsafePointer<UInt8>,
        srcCount: Int,
        matchStart: Int,
        matchLen: Int,
        arenaBase: UnsafePointer<UInt8>,
        maskBase: UnsafePointer<UInt8>,
        rulesBase: UnsafePointer<CompactRule>,
        headBase: UnsafePointer<Int16>
    ) -> Bool {
        let matchEnd = matchStart + matchLen
        var k = matchStart + 1
        while k < matchEnd {
            let prev = srcBase[k - 1]
            let cur = srcBase[k]
            if cur < 0x80 && prev < 0x80 && headBase[Int(prev)] == -2 {
                var rIdx = Int(headBase[Int(cur)])
                while rIdx >= 0 {
                    let r = rulesBase[rIdx]
                    let rLen = Int(r.aliasLen)
                    if rLen <= matchLen { break }
                    if k + rLen <= srcCount {
                        let aOff = Int(r.aliasOffset)
                        if matchesAliasSWAR(
                            srcBase: srcBase.advanced(by: k),
                            aliasBase: arenaBase.advanced(by: aOff),
                            maskBase: maskBase.advanced(by: aOff),
                            length: rLen
                        ) {
                            let endCheck = checkUTF8WordBoundary(srcBase, count: srcCount, at: k + rLen)
                            if endCheck != .interior { return true }
                        }
                    }
                    rIdx = Int(r.nextInBucket)
                }
            }
            k += 1
        }
        return false
    }

    @inline(__always)
    private static func checkUTF8WordBoundary(
        _ base: UnsafePointer<UInt8>,
        count: Int,
        at index: Int
    ) -> UTF8BoundaryCheck {
        if index >= count { return .boundary }
        let b = base[index]
        if b < 0x80 {
            return DictionaryScalarClassifier.isASCIIAlphanumeric(b) ? .interior : .boundary
        }
        guard let decoded = decodeUTF8Scalar(base, count: count, at: index) else {
            return .abortToGeneral
        }
        if isCombiningMark(decoded.scalar) {
            return .abortToGeneral
        }
        return DictionaryScalarClassifier.isAlphanumeric(decoded.scalar) ? .interior : .boundary
    }

    @inline(__always)
    private static func decodeUTF8Scalar(
        _ base: UnsafePointer<UInt8>,
        count: Int,
        at index: Int
    ) -> (scalar: Unicode.Scalar, byteLength: Int)? {
        let b0 = base[index]
        if b0 < 0x80 {
            return (Unicode.Scalar(UInt32(b0))!, 1)
        }
        if (b0 & 0xE0) == 0xC0 {
            guard index + 1 < count else { return nil }
            let v = (UInt32(b0 & 0x1F) << 6) | UInt32(base[index + 1] & 0x3F)
            guard let s = Unicode.Scalar(v) else { return nil }
            return (s, 2)
        }
        if (b0 & 0xF0) == 0xE0 {
            guard index + 2 < count else { return nil }
            let v = (UInt32(b0 & 0x0F) << 12)
                | (UInt32(base[index + 1] & 0x3F) << 6)
                | UInt32(base[index + 2] & 0x3F)
            guard let s = Unicode.Scalar(v) else { return nil }
            return (s, 3)
        }
        if (b0 & 0xF8) == 0xF0 {
            guard index + 3 < count else { return nil }
            let v = (UInt32(b0 & 0x07) << 18)
                | (UInt32(base[index + 1] & 0x3F) << 12)
                | (UInt32(base[index + 2] & 0x3F) << 6)
                | UInt32(base[index + 3] & 0x3F)
            guard let s = Unicode.Scalar(v) else { return nil }
            return (s, 4)
        }
        return nil
    }

    @inline(__always)
    private static func isCombiningMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}
