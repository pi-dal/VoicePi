import Foundation

struct AnalyzedASCIICandidate {
    let normRange: Range<Int>
    let normLen: Int
    let compCount: Int
    let compCharMask: UInt64
    let tokenCount: Int
    let hasPunctuation: Bool
    let needsWhitespaceCollapse: Bool
}

extension DictionarySuggestionExtractor {
    static let rollingHashBase32: UInt32 = 16_777_619

    @inline(__always)
    func trimASCIIByteRangeChecked(_ buf: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        let count = buf.count
        guard count > 0, let base = buf.baseAddress else { return 0..<0 }
        let clsTable = DictionaryScalarClassifier.asciiClassTable.utf8Start
        var start = 0
        while start < count {
            let b = base[start]
            if b >= 0x80 { return nil }
            if clsTable[Int(b)] != DictionaryScalarClassifier.asciiClassWhitespace { break }
            start += 1
        }
        var end = count
        while end > start {
            let b = base[end - 1]
            if b >= 0x80 { return nil }
            if clsTable[Int(b)] != DictionaryScalarClassifier.asciiClassWhitespace { break }
            end -= 1
        }
        return start..<end
    }

    @inline(__always)
    func isPureASCIISubrange(_ buf: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Bool {
        let count = range.count
        guard count > 0, let base = buf.baseAddress else { return true }
        let start = range.lowerBound
        let raw = UnsafeRawPointer(base.advanced(by: start))
        var i = 0
        while i + 8 <= count {
            if (raw.loadUnaligned(fromByteOffset: i, as: UInt64.self) & 0x8080_8080_8080_8080) != 0 {
                return false
            }
            i += 8
        }
        while i < count {
            if base[start + i] >= 0x80 { return false }
            i += 1
        }
        return true
    }

    @inline(__always)
    func analyzeASCIICandidate(
        _ buf: UnsafeBufferPointer<UInt8>,
        _ rawRange: Range<Int>,
        compOut: UnsafeMutableBufferPointer<UInt8>,
        maxNormLen: Int = Int.max,
        maxTokens: Int = Int.max
    ) -> AnalyzedASCIICandidate? {
        guard let base = buf.baseAddress, let compBase = compOut.baseAddress else { return nil }
        let clsTable = DictionaryScalarClassifier.asciiClassTable.utf8Start
        let bitTable = DictionaryScalarClassifier.asciiAlnumBitIndexTable.utf8Start
        var start = rawRange.lowerBound
        var end = rawRange.upperBound
        while start < end && clsTable[Int(base[start])] == DictionaryScalarClassifier.asciiClassWhitespace { start += 1 }
        while end > start && clsTable[Int(base[end - 1])] == DictionaryScalarClassifier.asciiClassWhitespace { end -= 1 }
        guard start < end else { return nil }

        var alnumStart = start
        while alnumStart < end && clsTable[Int(base[alnumStart])] != DictionaryScalarClassifier.asciiClassAlnum {
            alnumStart += 1
        }
        guard alnumStart < end else { return nil }

        var alnumEnd = end
        while alnumEnd > alnumStart && clsTable[Int(base[alnumEnd - 1])] != DictionaryScalarClassifier.asciiClassAlnum {
            alnumEnd -= 1
        }

        let normRange = alnumStart..<alnumEnd
        var compCount = 0
        var compCharMask: UInt64 = 0
        var normLen = 0
        var hasPunctuation = false
        var needsWhitespaceCollapse = false
        var prevSpace = false
        var tokenCount = 0
        var inToken = false

        var i = alnumStart
        while i < alnumEnd {
            let b = base[i]
            let cls = clsTable[Int(b)]
            if cls == DictionaryScalarClassifier.asciiClassWhitespace {
                inToken = false
                if b != 0x20 || prevSpace {
                    needsWhitespaceCollapse = true
                }
                if !prevSpace {
                    normLen += 1
                    if normLen > maxNormLen { return nil }
                    prevSpace = true
                }
            } else {
                if !inToken {
                    inToken = true
                    tokenCount += 1
                    if tokenCount > maxTokens { return nil }
                }
                normLen += 1
                if normLen > maxNormLen { return nil }
                prevSpace = false
                if cls == DictionaryScalarClassifier.asciiClassAlnum {
                    let lb = DictionaryScalarClassifier.asciiLowercased(b)
                    compBase[compCount] = lb
                    compCount += 1
                    compCharMask |= (1 as UInt64) &<< UInt64(bitTable[Int(b)])
                } else if cls == DictionaryScalarClassifier.asciiClassPunct {
                    hasPunctuation = true
                }
            }
            i += 1
        }

        guard compCount > 0 else { return nil }
        return AnalyzedASCIICandidate(
            normRange: normRange,
            normLen: normLen,
            compCount: compCount,
            compCharMask: compCharMask,
            tokenCount: tokenCount,
            hasPunctuation: hasPunctuation,
            needsWhitespaceCollapse: needsWhitespaceCollapse
        )
    }

    @inline(__always)
    func looksLikeLargeRewriteASCIIAnalyzed(
        _ a: AnalyzedASCIICandidate,
        _ aBuf: UnsafeBufferPointer<UInt8>,
        _ b: AnalyzedASCIICandidate,
        _ bBuf: UnsafeBufferPointer<UInt8>
    ) -> Bool {
        if a.tokenCount > 4 || b.tokenCount > 4 {
            return true
        }
        guard a.tokenCount > 1 && b.tokenCount > 1 else {
            return false
        }
        return sharesMultiTokenSpanASCII(aBuf, a.normRange, bBuf, b.normRange)
    }

    private func sharesMultiTokenSpanASCII(
        _ aBuf: UnsafeBufferPointer<UInt8>, _ aRange: Range<Int>,
        _ bBuf: UnsafeBufferPointer<UInt8>, _ bRange: Range<Int>
    ) -> Bool {
        guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress else { return false }
        var a0 = (0, 0), a1 = (0, 0), a2 = (0, 0), a3 = (0, 0)
        var aCount = 0
        var i = aRange.lowerBound
        while i < aRange.upperBound {
            while i < aRange.upperBound && DictionaryScalarClassifier.isASCIIWhitespace(aBase[i]) { i += 1 }
            guard i < aRange.upperBound else { break }
            let start = i
            while i < aRange.upperBound && !DictionaryScalarClassifier.isASCIIWhitespace(aBase[i]) { i += 1 }
            switch aCount {
            case 0: a0 = (start, i)
            case 1: a1 = (start, i)
            case 2: a2 = (start, i)
            default: a3 = (start, i)
            }
            aCount += 1
        }

        var j = bRange.lowerBound
        while j < bRange.upperBound {
            while j < bRange.upperBound && DictionaryScalarClassifier.isASCIIWhitespace(bBase[j]) { j += 1 }
            guard j < bRange.upperBound else { break }
            let bStart = j
            while j < bRange.upperBound && !DictionaryScalarClassifier.isASCIIWhitespace(bBase[j]) { j += 1 }
            let bLen = j - bStart
            for ai in 0..<aCount {
                let span: (Int, Int)
                switch ai {
                case 0: span = a0
                case 1: span = a1
                case 2: span = a2
                default: span = a3
                }
                if (span.1 - span.0) != bLen { continue }
                var k = 0
                var eq = true
                while k < bLen {
                    if DictionaryScalarClassifier.asciiLowercased(aBase[span.0 + k])
                        != DictionaryScalarClassifier.asciiLowercased(bBase[bStart + k]) {
                        eq = false
                        break
                    }
                    k += 1
                }
                if eq { return true }
            }
        }
        return false
    }

    @inline(__always)
    func makeNormalizedASCIIStringFast(
        from buf: UnsafeBufferPointer<UInt8>,
        range: Range<Int>,
        needsWhitespaceCollapse: Bool
    ) -> String {
        guard let base = buf.baseAddress else { return "" }
        let count = range.count
        if !needsWhitespaceCollapse {
            return String(unsafeUninitializedCapacity: count) { dest in
                dest.baseAddress!.update(from: base.advanced(by: range.lowerBound), count: count)
                return count
            }
        }
        return String(unsafeUninitializedCapacity: count) { dest in
            let dstBase = dest.baseAddress!
            var writeIdx = 0
            var prevSpace = false
            var i = range.lowerBound
            let limit = range.upperBound
            while i < limit {
                let b = base[i]
                if DictionaryScalarClassifier.isASCIIWhitespace(b) {
                    if writeIdx > 0 && !prevSpace {
                        dstBase[writeIdx] = 0x20
                        writeIdx += 1
                        prevSpace = true
                    }
                } else {
                    dstBase[writeIdx] = b
                    writeIdx += 1
                    prevSpace = false
                }
                i += 1
            }
            if writeIdx > 0 && dstBase[writeIdx - 1] == 0x20 {
                writeIdx -= 1
            }
            return writeIdx
        }
    }

    @inline(__always)
    func countASCIITokens(_ buf: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Int {
        guard let base = buf.baseAddress else { return 0 }
        var count = 0
        var inToken = false
        var i = range.lowerBound
        let limit = range.upperBound
        while i < limit {
            if DictionaryScalarClassifier.isASCIIWhitespace(base[i]) {
                inToken = false
            } else if !inToken {
                inToken = true
                count += 1
            }
            i += 1
        }
        return count
    }

    @inline(__always)
    func normalizedASCIILength(_ buf: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Int {
        guard let base = buf.baseAddress else { return 0 }
        var len = 0
        var prevSpace = false
        var i = range.lowerBound
        let limit = range.upperBound
        while i < limit {
            if DictionaryScalarClassifier.isASCIIWhitespace(base[i]) {
                if len > 0 && !prevSpace {
                    len += 1
                    prevSpace = true
                }
            } else {
                len += 1
                prevSpace = false
            }
            i += 1
        }
        return prevSpace && len > 0 ? len - 1 : len
    }

    func asciiNormalizedEqualCaseInsensitive(
        _ aBuf: UnsafeBufferPointer<UInt8>, _ aRange: Range<Int>,
        _ bBuf: UnsafeBufferPointer<UInt8>, _ bRange: Range<Int>
    ) -> Bool {
        guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress else {
            return aRange.isEmpty && bRange.isEmpty
        }
        var ai = aRange.lowerBound
        var bi = bRange.lowerBound
        let aEnd = aRange.upperBound
        let bEnd = bRange.upperBound

        while true {
            while ai < aEnd && DictionaryScalarClassifier.isASCIIWhitespace(aBase[ai]) { ai += 1 }
            while bi < bEnd && DictionaryScalarClassifier.isASCIIWhitespace(bBase[bi]) { bi += 1 }
            if ai == aEnd || bi == bEnd {
                return ai == aEnd && bi == bEnd
            }
            while ai < aEnd && bi < bEnd {
                let aSpace = DictionaryScalarClassifier.isASCIIWhitespace(aBase[ai])
                let bSpace = DictionaryScalarClassifier.isASCIIWhitespace(bBase[bi])
                if aSpace || bSpace {
                    guard aSpace == bSpace else { return false }
                    break
                }
                if DictionaryScalarClassifier.asciiLowercased(aBase[ai]) != DictionaryScalarClassifier.asciiLowercased(bBase[bi]) {
                    return false
                }
                ai += 1
                bi += 1
            }
            if ai < aEnd && !DictionaryScalarClassifier.isASCIIWhitespace(aBase[ai]) && bi == bEnd { return false }
            if bi < bEnd && !DictionaryScalarClassifier.isASCIIWhitespace(bBase[bi]) && ai == aEnd { return false }
        }
    }

    func asciiWithoutPunctuationEqualCaseInsensitive(
        _ aBuf: UnsafeBufferPointer<UInt8>, _ aRange: Range<Int>,
        _ bBuf: UnsafeBufferPointer<UInt8>, _ bRange: Range<Int>
    ) -> Bool {
        guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress else { return false }
        var ai = aRange.lowerBound
        var bi = bRange.lowerBound
        let aEnd = aRange.upperBound
        let bEnd = bRange.upperBound
        var aHadNonSpace = false
        var bHadNonSpace = false
        var aPendingSpace = false
        var bPendingSpace = false

        @inline(__always)
        func nextByte(
            _ base: UnsafePointer<UInt8>,
            _ idx: inout Int,
            _ end: Int,
            _ hadNonSpace: inout Bool,
            _ pendingSpace: inout Bool
        ) -> UInt8? {
            while idx < end {
                let b = base[idx]
                idx += 1
                if DictionaryScalarClassifier.isASCIIPunctuationOrSymbol(b) { continue }
                if DictionaryScalarClassifier.isASCIIWhitespace(b) {
                    if hadNonSpace { pendingSpace = true }
                    continue
                }
                if pendingSpace {
                    pendingSpace = false
                    idx -= 1
                    return 0x20
                }
                hadNonSpace = true
                return DictionaryScalarClassifier.asciiLowercased(b)
            }
            return nil
        }

        var count = 0
        while true {
            let ab = nextByte(aBase, &ai, aEnd, &aHadNonSpace, &aPendingSpace)
            let bb = nextByte(bBase, &bi, bEnd, &bHadNonSpace, &bPendingSpace)
            if ab != bb { return false }
            if ab == nil { return count > 0 }
            count += 1
        }
    }

    @inline(__always)
    func asciiRangesEqual(
        _ a: UnsafeBufferPointer<UInt8>, _ aRange: Range<Int>,
        _ b: UnsafeBufferPointer<UInt8>, _ bRange: Range<Int>
    ) -> Bool {
        let len = aRange.count
        guard len == bRange.count else { return false }
        guard len > 0, let aBase = a.baseAddress, let bBase = b.baseAddress else { return true }
        let aOff = aRange.lowerBound
        let bOff = bRange.lowerBound
        if len >= 8 {
            let aRaw = UnsafeRawPointer(aBase.advanced(by: aOff))
            let bRaw = UnsafeRawPointer(bBase.advanced(by: bOff))
            var offset = 0
            while offset + 8 <= len {
                if aRaw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                    != bRaw.loadUnaligned(fromByteOffset: offset, as: UInt64.self) {
                    return false
                }
                offset += 8
            }
            while offset < len {
                if aBase[aOff + offset] != bBase[bOff + offset] { return false }
                offset += 1
            }
            return true
        }
        var offset = 0
        while offset < len {
            if aBase[aOff + offset] != bBase[bOff + offset] { return false }
            offset += 1
        }
        return true
    }

    @inline(__always)
    func asciiSliceContains(
        _ h: UnsafeBufferPointer<UInt8>, _ hRange: Range<Int>,
        _ n: UnsafeBufferPointer<UInt8>, _ nRange: Range<Int>
    ) -> Bool {
        let nCount = nRange.count
        guard nCount > 0 else { return true }
        let hCount = hRange.count
        guard nCount <= hCount else { return false }
        guard let hBase = h.baseAddress, let nBase = n.baseAddress else { return false }
        let nStart = nRange.lowerBound
        let first = nBase[nStart]
        let lastIdx = nCount - 1
        let last = nBase[nStart + lastIdx]
        let lastStart = hRange.upperBound - nCount
        var i = hRange.lowerBound
        while i <= lastStart {
            if hBase[i] == first && hBase[i + lastIdx] == last {
                var offset = 1
                while offset < lastIdx && hBase[i + offset] == nBase[nStart + offset] {
                    offset += 1
                }
                if offset >= lastIdx { return true }
            }
            i += 1
        }
        return false
    }

    /// O(M) zero-scratch mandatory-core LCS when `2 * minRequired > min(lRange.count, rRange.count)`.
    /// Every common substring of length `>= minRequired` must contain the mandatory core slice
    /// `shorter[(sLen - minRequired)..<minRequired]`. Returns exact max length `>= minRequired`, or `0`.
    @inline(__always)
    func longestCommonSubstringAtLeast(
        _ lhs: UnsafeBufferPointer<UInt8>, _ lRange: Range<Int>,
        _ rhs: UnsafeBufferPointer<UInt8>, _ rRange: Range<Int>,
        minRequired: Int
    ) -> Int {
        let m = lRange.count
        let n = rRange.count
        guard minRequired > 0, m >= minRequired, n >= minRequired,
              let lBasePtr = lhs.baseAddress,
              let rBasePtr = rhs.baseAddress else {
            return 0
        }

        let sPtr: UnsafePointer<UInt8>
        let sLen: Int
        let bPtr: UnsafePointer<UInt8>
        let bLen: Int
        if m <= n {
            sPtr = lBasePtr.advanced(by: lRange.lowerBound)
            sLen = m
            bPtr = rBasePtr.advanced(by: rRange.lowerBound)
            bLen = n
        } else {
            sPtr = rBasePtr.advanced(by: rRange.lowerBound)
            sLen = n
            bPtr = lBasePtr.advanced(by: lRange.lowerBound)
            bLen = m
        }

        let coreStart = sLen - minRequired
        let coreEnd = minRequired
        let coreLen = coreEnd - coreStart
        guard coreLen >= 1 else {
            return 0
        }

        let firstCore = sPtr[coreStart]
        let lastCoreIdx = coreLen - 1
        let lastCore = sPtr[coreStart + lastCoreIdx]
        let maxPos = bLen - coreLen
        var best = 0
        var pos = 0

        while pos <= maxPos {
            if bPtr[pos] == firstCore && bPtr[pos + lastCoreIdx] == lastCore {
                var k = 1
                while k < lastCoreIdx && bPtr[pos + k] == sPtr[coreStart + k] {
                    k += 1
                }
                if k >= lastCoreIdx {
                    var left = 0
                    let maxLeft = min(coreStart, pos)
                    while left < maxLeft && bPtr[pos - 1 - left] == sPtr[coreStart - 1 - left] {
                        left += 1
                    }
                    var right = 0
                    let maxRight = min(sLen - coreEnd, bLen - (pos + coreLen))
                    while right < maxRight && bPtr[pos + coreLen + right] == sPtr[coreEnd + right] {
                        right += 1
                    }
                    let total = left + coreLen + right
                    if total > best {
                        best = total
                        if best == sLen { return best }
                    }
                }
            }
            pos += 1
        }
        return best >= minRequired ? best : 0
    }

    func longestCommonSubstringStack(
        _ lhs: UnsafeBufferPointer<UInt8>, _ lRange: Range<Int>,
        _ rhs: UnsafeBufferPointer<UInt8>, _ rRange: Range<Int>,
        scratch: UnsafeMutablePointer<Int>
    ) -> Int {
        let rCount = rRange.count
        guard !lRange.isEmpty, rCount > 0,
              let lBase = lhs.baseAddress,
              let rBasePtr = rhs.baseAddress else {
            return 0
        }
        for k in 0..<rCount { scratch[k] = 0 }
        let rBase = rRange.lowerBound
        var longest = 0
        var li = lRange.lowerBound
        let lLimit = lRange.upperBound
        while li < lLimit {
            let lByte = lBase[li]
            var j = rCount - 1
            while j >= 0 {
                if lByte == rBasePtr[rBase + j] {
                    let length = (j > 0 ? scratch[j - 1] : 0) + 1
                    scratch[j] = length
                    if length > longest { longest = length }
                } else {
                    scratch[j] = 0
                }
                j -= 1
            }
            li += 1
        }
        return longest
    }
}
