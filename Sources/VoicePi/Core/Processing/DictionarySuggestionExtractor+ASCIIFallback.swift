import Foundation

struct CompactASCIIToken {
    let rawStart: UInt16
    let rawEnd: UInt16
    let alnumStart: UInt16
    let alnumEnd: UInt16
    let compStart: UInt16
    let compEnd: UInt16
    let normHash: UInt32
    let compCharMask: UInt64
}

// 32-byte power-of-2 stride (exact half cache line; rawRange recovered from tokens[tokenStart]).
struct CompactASCIIFallbackWindow {
    let compCharMask: UInt64
    let compHash: UInt32
    let tokenMask: UInt32
    let normStart: UInt16
    let normEnd: UInt16
    let compStart: UInt16
    let compEnd: UInt16
    let tokenStart: UInt16
    let tokenCount: UInt8
    let firstCompByte: UInt8

    @inline(__always)
    var compCount: Int { Int(compEnd) - Int(compStart) }

    @inline(__always)
    var normRange: Range<Int> { Int(normStart)..<Int(normEnd) }

    @inline(__always)
    var compRange: Range<Int> { Int(compStart)..<Int(compEnd) }

    @inline(__always)
    var tokenRange: Range<Int> { Int(tokenStart)..<(Int(tokenStart) + Int(tokenCount)) }
}

struct CompactWindowPartition {
    let totalCount: Int
    let end1: Int
    let end2: Int
    let end3: Int
    let end4: Int
    let maxComp1: Int
    let maxComp2: Int
    let maxComp3: Int
    let maxComp4: Int
    let compLenMask: UInt64
}

extension DictionarySuggestionExtractor {
    @inline(__always)
    private static func nextPowerOfTwo(_ value: Int) -> Int {
        var v = max(16, value)
        v -= 1
        v |= v >> 1
        v |= v >> 2
        v |= v >> 4
        v |= v >> 8
        v |= v >> 16
        return v + 1
    }

    @inline(__always)
    private static func align8(_ bytes: Int) -> Int {
        (bytes + 7) & ~7
    }

    @inline(__always)
    private static func isBetterCandidate(
        score: Int,
        origIdx: Int,
        editIdx: Int,
        bestScore: Int,
        bestOrigIdx: Int,
        bestEditIdx: Int
    ) -> Bool {
        if score != bestScore { return score > bestScore }
        if origIdx != bestOrigIdx { return origIdx < bestOrigIdx }
        return editIdx < bestEditIdx
    }

    func bestReplacementCandidateASCIIRanges(
        origBuf: UnsafeBufferPointer<UInt8>,
        origRange: Range<Int>,
        editBuf: UnsafeBufferPointer<UInt8>,
        editRange: Range<Int>
    ) -> (Range<Int>, Range<Int>)? {
        let origTokCap = countASCIITokens(origBuf, origRange)
        let editTokCap = countASCIITokens(editBuf, editRange)
        guard origTokCap > 0, editTokCap > 0 else { return nil }

        let origArenaCap = max(1, origRange.count)
        let editArenaCap = max(1, editRange.count)
        let maxPowLen = max(origArenaCap, editArenaCap) + 1
        let maxOrigWin = max(1, 4 * origTokCap)
        let maxEditWin = max(1, 4 * editTokCap)
        let origTableCap = Self.nextPowerOfTwo(maxOrigWin * 2)
        let editTableCap = Self.nextPowerOfTwo(maxEditWin * 2)
        let useTokenMask = origTokCap <= 32

        // Compute contiguous 8-byte-aligned offsets inside ONE flat scratch slab (no DP LCS or bucket array).
        let offOrigTok = 0
        let offEditTok = offOrigTok + Self.align8(origTokCap * MemoryLayout<CompactASCIIToken>.stride)
        let offOrigWin = offEditTok + Self.align8(editTokCap * MemoryLayout<CompactASCIIToken>.stride)
        let offEditWin = offOrigWin + Self.align8(maxOrigWin * MemoryLayout<CompactASCIIFallbackWindow>.stride)
        let offOrigHash = offEditWin + Self.align8(maxEditWin * MemoryLayout<CompactASCIIFallbackWindow>.stride)
        let offEditHash = offOrigHash + Self.align8((origArenaCap + 1) * MemoryLayout<UInt32>.stride)
        let offPow = offEditHash + Self.align8((editArenaCap + 1) * MemoryLayout<UInt32>.stride)
        let offEditMask = offPow + Self.align8(maxPowLen * MemoryLayout<UInt32>.stride)
        let offOrigTable = offEditMask + Self.align8((useTokenMask ? editTokCap : 1) * MemoryLayout<UInt32>.stride)
        let offEditTable = offOrigTable + Self.align8(origTableCap * MemoryLayout<Int16>.stride)
        let offExactEdit = offEditTable + Self.align8(editTableCap * MemoryLayout<Int16>.stride)
        let offOrigComp = offExactEdit + Self.align8(maxOrigWin * MemoryLayout<Int16>.stride)
        let offEditComp = offOrigComp + Self.align8(origArenaCap)
        let totalBytes = offEditComp + Self.align8(editArenaCap)
        let totalWords = (totalBytes + 7) >> 3

        return withUnsafeTemporaryAllocation(of: UInt64.self, capacity: totalWords) { slab in
            let raw = UnsafeMutableRawPointer(slab.baseAddress!)

            let origTokPtr = raw.advanced(by: offOrigTok).bindMemory(to: CompactASCIIToken.self, capacity: origTokCap)
            let editTokPtr = raw.advanced(by: offEditTok).bindMemory(to: CompactASCIIToken.self, capacity: editTokCap)
            let origWinPtr = raw.advanced(by: offOrigWin).bindMemory(to: CompactASCIIFallbackWindow.self, capacity: maxOrigWin)
            let editWinPtr = raw.advanced(by: offEditWin).bindMemory(to: CompactASCIIFallbackWindow.self, capacity: maxEditWin)
            let origHashPtr = raw.advanced(by: offOrigHash).bindMemory(to: UInt32.self, capacity: origArenaCap + 1)
            let editHashPtr = raw.advanced(by: offEditHash).bindMemory(to: UInt32.self, capacity: editArenaCap + 1)
            let powPtr = raw.advanced(by: offPow).bindMemory(to: UInt32.self, capacity: maxPowLen)
            let editMaskPtr = raw.advanced(by: offEditMask).bindMemory(to: UInt32.self, capacity: useTokenMask ? editTokCap : 1)
            let origTablePtr = raw.advanced(by: offOrigTable).bindMemory(to: Int16.self, capacity: origTableCap)
            let editTablePtr = raw.advanced(by: offEditTable).bindMemory(to: Int16.self, capacity: editTableCap)
            let exactEditPtr = raw.advanced(by: offExactEdit).bindMemory(to: Int16.self, capacity: maxOrigWin)
            let origCompPtrMut = raw.advanced(by: offOrigComp).bindMemory(to: UInt8.self, capacity: origArenaCap)
            let editCompPtrMut = raw.advanced(by: offEditComp).bindMemory(to: UInt8.self, capacity: editArenaCap)

            var origCompLen = 0
            let origTokCount = tokenizeASCIICompact(
                origBuf, origRange,
                tokensOut: origTokPtr,
                compBase: origCompPtrMut,
                hashBase: origHashPtr,
                compLen: &origCompLen
            )
            var editCompLen = 0
            let editTokCount = tokenizeASCIICompact(
                editBuf, editRange,
                tokensOut: editTokPtr,
                compBase: editCompPtrMut,
                hashBase: editHashPtr,
                compLen: &editCompLen
            )
            guard origTokCount > 0, editTokCount > 0 else { return nil }

            let origTokens = UnsafeBufferPointer(start: origTokPtr, count: origTokCount)
            let editTokens = UnsafeBufferPointer(start: editTokPtr, count: editTokCount)
            let origCompPtr = UnsafeBufferPointer(start: origCompPtrMut, count: origCompLen)
            let editCompPtr = UnsafeBufferPointer(start: editCompPtrMut, count: editCompLen)

            let (origRegion, editRegion) = changedCompactTokenRegions(origTokens, origBuf, editTokens, editBuf)

            let neededPow = max(origCompLen, editCompLen) + 1
            powPtr[0] = 1
            let hashMult = Self.rollingHashBase32
            for k in 1..<neededPow {
                powPtr[k] = powPtr[k - 1] &* hashMult
            }

            if useTokenMask {
                for j in 0..<editTokCount {
                    let et = editTokPtr[j]
                    var mask: UInt32 = 0
                    for i in 0..<origTokCount {
                        if compactTokensNormalizedEqual(origTokPtr[i], origBuf, et, editBuf) {
                            mask |= (1 as UInt32) << UInt32(i)
                        }
                    }
                    editMaskPtr[j] = mask
                }
            }

            let actualOrigTableCap = Self.nextPowerOfTwo(max(1, min(maxOrigWin, 4 * origRegion.count + 6)) * 2)
            let actualEditTableCap = Self.nextPowerOfTwo(max(1, min(maxEditWin, 4 * editRegion.count + 6)) * 2)
            memset(origTablePtr, 0xFF, actualOrigTableCap * MemoryLayout<Int16>.stride)
            memset(editTablePtr, 0xFF, actualEditTableCap * MemoryLayout<Int16>.stride)

            let origPart = buildCompactASCIIWindows(
                tokens: origTokens,
                compPtr: origCompPtr,
                hashBase: origHashPtr,
                powBase: powPtr,
                region: origRegion,
                matchMaskBase: nil,
                isOrigSide: true,
                winBase: origWinPtr,
                tabBase: origTablePtr,
                tableMask: actualOrigTableCap - 1
            )
            let editPart = buildCompactASCIIWindows(
                tokens: editTokens,
                compPtr: editCompPtr,
                hashBase: editHashPtr,
                powBase: powPtr,
                region: editRegion,
                matchMaskBase: useTokenMask ? UnsafePointer(editMaskPtr) : nil,
                isOrigSide: false,
                winBase: editWinPtr,
                tabBase: editTablePtr,
                tableMask: actualEditTableCap - 1
            )
            let origWinCount = origPart.totalCount
            let editWinCount = editPart.totalCount
            guard origWinCount > 0, editWinCount > 0 else { return nil }

            let editTableMask = actualEditTableCap - 1
            let editCompLenMask = editPart.compLenMask
            var bestScore = Int.min
            var bestOrigIdx = Int.max
            var bestEditIdx = Int.max

            // Pass 1: O(1) exact-match lookup via editTable handles ALL cross-token matches & sets tight bestScore.
            for origIdx in 0..<origWinCount {
                let ow = origWinPtr[origIdx]
                let owCount = ow.compCount
                if (owCount < 64 && (editCompLenMask & ((1 as UInt64) &<< UInt64(owCount))) == 0)
                    || (1_000 + owCount * 100 - 10 < bestScore) {
                    exactEditPtr[origIdx] = -1
                    continue
                }
                let h = ow.compHash
                var slot = Int((h ^ (h >> 16)) & UInt32(editTableMask))
                var matchedEditIdx = -1
                while true {
                    let candIdx = Int(editTablePtr[slot])
                    if candIdx < 0 { break }
                    let ew = editWinPtr[candIdx]
                    if ew.compHash == h && ew.compCount == owCount
                        && asciiRangesEqual(origCompPtr, ow.compRange, editCompPtr, ew.compRange) {
                        matchedEditIdx = candIdx
                        break
                    }
                    slot = (slot + 1) & editTableMask
                }
                exactEditPtr[origIdx] = Int16(matchedEditIdx)
                guard matchedEditIdx >= 0 else { continue }

                let ew = editWinPtr[matchedEditIdx]
                let exactScore = 1_000 + owCount * 100 - Int(ew.tokenCount) * 10
                guard Self.isBetterCandidate(
                    score: exactScore, origIdx: origIdx, editIdx: matchedEditIdx,
                    bestScore: bestScore, bestOrigIdx: bestOrigIdx, bestEditIdx: bestEditIdx
                ) else { continue }

                if useTokenMask {
                    if (ow.tokenMask & ew.tokenMask) != 0 {
                        if ow.tokenCount == 1 && ew.tokenCount == 1 { continue }
                        if ow.tokenCount > 1 && ew.tokenCount > 1 { continue }
                    }
                } else if ow.tokenCount > 1 && ew.tokenCount > 1,
                          sharesCompactNormalizedToken(ow.tokenRange, origTokens, origBuf, ew.tokenRange, editTokens, editBuf) {
                    continue
                }
                guard !asciiNormalizedEqualCaseInsensitive(origBuf, ow.normRange, editBuf, ew.normRange) else {
                    continue
                }

                bestScore = exactScore
                bestOrigIdx = origIdx
                bestEditIdx = matchedEditIdx
            }

            // Pass 2: Windows are already contiguously partitioned by tokenCount (1..4); scan directly.
            @inline(__always)
            func scanBucket(
                tokenCount: Int,
                origStart: Int, origEnd: Int,
                editStart: Int, editEnd: Int,
                maxEditComp: Int
            ) {
                guard origStart < origEnd, editStart < editEnd, maxEditComp > 0 else { return }
                let tokenPenalty = tokenCount * 10
                let isMultiToken = tokenCount > 1

                for origIdx in origStart..<origEnd {
                    let ow = origWinPtr[origIdx]
                    let owCount = ow.compCount
                    let maxOverlap = min(owCount, maxEditComp)
                    let maxPossibleForOrig = 1_000 + maxOverlap * 100 - tokenPenalty
                    if maxPossibleForOrig < bestScore
                        || (maxPossibleForOrig == bestScore && origIdx > bestOrigIdx) {
                        continue
                    }

                    let skipEditIdx = Int(exactEditPtr[origIdx])
                    var editIdx = editStart
                    while editIdx < editEnd {
                        let curEditIdx = editIdx
                        editIdx += 1
                        if curEditIdx == skipEditIdx { continue }

                        let ew = editWinPtr[curEditIdx]
                        if isMultiToken && useTokenMask && (ow.tokenMask & ew.tokenMask) != 0 {
                            continue
                        }

                        let ewCount = ew.compCount
                        let minComp = min(owCount, ewCount)
                        let lengthPenalty = abs(ewCount - owCount)

                        let upperBoundWithContainment = 1_000 + minComp * 100 - tokenPenalty - lengthPenalty
                        if !Self.isBetterCandidate(
                            score: upperBoundWithContainment, origIdx: origIdx, editIdx: curEditIdx,
                            bestScore: bestScore, bestOrigIdx: bestOrigIdx, bestEditIdx: bestEditIdx
                        ) {
                            continue
                        }

                        if isMultiToken && !useTokenMask,
                           sharesCompactNormalizedToken(ow.tokenRange, origTokens, origBuf, ew.tokenRange, editTokens, editBuf) {
                            continue
                        }

                        let canEditContainOrig = ewCount >= owCount
                            && (ow.compCharMask & ~ew.compCharMask) == 0
                            && asciiSliceContains(editCompPtr, ew.compRange, origCompPtr, ow.compRange)
                        let canOrigContainEdit = !canEditContainOrig
                            && owCount >= ewCount
                            && (ew.compCharMask & ~ow.compCharMask) == 0
                            && asciiSliceContains(origCompPtr, ow.compRange, editCompPtr, ew.compRange)
                        let hasContainment = canEditContainOrig || canOrigContainEdit

                        let commonLength: Int
                        if hasContainment {
                            commonLength = minComp
                        } else {
                            let upperBoundNoContainment = minComp * 100 - tokenPenalty - lengthPenalty
                            guard Self.isBetterCandidate(
                                score: upperBoundNoContainment, origIdx: origIdx, editIdx: curEditIdx,
                                bestScore: bestScore, bestOrigIdx: bestOrigIdx, bestEditIdx: bestEditIdx
                            ) else { continue }
                            guard ow.firstCompByte == ew.firstCompByte,
                                  (ow.compCharMask & ew.compCharMask) != 0 else {
                                continue
                            }
                            let required = max(3, (minComp * 2) / 3)
                            var minNeeded = required
                            if bestScore > Int.min {
                                let rhs = bestScore + tokenPenalty + lengthPenalty
                                if rhs > 0 {
                                    let needsStrictlyGreater = origIdx > bestOrigIdx
                                        || (origIdx == bestOrigIdx && curEditIdx >= bestEditIdx)
                                    let scoreMin = (rhs + (needsStrictlyGreater ? 100 : 99)) / 100
                                    if scoreMin > minNeeded { minNeeded = scoreMin }
                                }
                            }
                            guard minNeeded <= minComp else { continue }
                            let lcs = longestCommonSubstringAtLeast(
                                origCompPtr, ow.compRange,
                                editCompPtr, ew.compRange,
                                minRequired: minNeeded
                            )
                            guard lcs >= minNeeded else { continue }
                            commonLength = lcs
                        }

                        let score = (hasContainment ? 1_000 : 0) + (commonLength * 100) - tokenPenalty - lengthPenalty
                        if Self.isBetterCandidate(
                            score: score, origIdx: origIdx, editIdx: curEditIdx,
                            bestScore: bestScore, bestOrigIdx: bestOrigIdx, bestEditIdx: bestEditIdx
                        ) {
                            bestScore = score
                            bestOrigIdx = origIdx
                            bestEditIdx = curEditIdx
                        }
                    }
                }
            }

            scanBucket(
                tokenCount: 1,
                origStart: 0, origEnd: origPart.end1,
                editStart: 0, editEnd: editPart.end1,
                maxEditComp: editPart.maxComp1
            )
            scanBucket(
                tokenCount: 2,
                origStart: origPart.end1, origEnd: origPart.end2,
                editStart: editPart.end1, editEnd: editPart.end2,
                maxEditComp: editPart.maxComp2
            )
            scanBucket(
                tokenCount: 3,
                origStart: origPart.end2, origEnd: origPart.end3,
                editStart: editPart.end2, editEnd: editPart.end3,
                maxEditComp: editPart.maxComp3
            )
            scanBucket(
                tokenCount: 4,
                origStart: origPart.end3, origEnd: origPart.end4,
                editStart: editPart.end3, editEnd: editPart.end4,
                maxEditComp: editPart.maxComp4
            )

            guard bestOrigIdx < origWinCount, bestEditIdx < editWinCount else {
                return nil
            }
            let bestOrigWin = origWinPtr[bestOrigIdx]
            let bestEditWin = editWinPtr[bestEditIdx]
            let origRawRange = Int(origTokPtr[Int(bestOrigWin.tokenStart)].rawStart)..<Int(origTokPtr[Int(bestOrigWin.tokenStart) + Int(bestOrigWin.tokenCount) - 1].rawEnd)
            let editRawRange = Int(editTokPtr[Int(bestEditWin.tokenStart)].rawStart)..<Int(editTokPtr[Int(bestEditWin.tokenStart) + Int(bestEditWin.tokenCount) - 1].rawEnd)
            return (origRawRange, editRawRange)
        }
    }

    func tokenizeASCIICompact(
        _ buf: UnsafeBufferPointer<UInt8>,
        _ bounds: Range<Int>,
        tokensOut: UnsafeMutablePointer<CompactASCIIToken>,
        compBase: UnsafeMutablePointer<UInt8>,
        hashBase: UnsafeMutablePointer<UInt32>,
        compLen: inout Int
    ) -> Int {
        guard let base = buf.baseAddress else { return 0 }
        let clsTable = DictionaryScalarClassifier.asciiClassTable.utf8Start
        let bitTable = DictionaryScalarClassifier.asciiAlnumBitIndexTable.utf8Start
        var curHash: UInt32 = 0
        hashBase[0] = 0
        var tokenCount = 0
        var i = bounds.lowerBound
        let limit = bounds.upperBound
        let hashMult = Self.rollingHashBase32

        while i < limit {
            while i < limit && clsTable[Int(base[i])] == DictionaryScalarClassifier.asciiClassWhitespace { i += 1 }
            guard i < limit else { break }
            let start = i
            let compStart = compLen
            var alnumStart = -1
            var alnumEnd = -1
            var charMask: UInt64 = 0
            var normHash: UInt32 = 0x811c9dc5

            while i < limit {
                let b = base[i]
                let cls = clsTable[Int(b)]
                if cls == DictionaryScalarClassifier.asciiClassWhitespace { break }
                let lb = DictionaryScalarClassifier.asciiLowercased(b)
                normHash ^= UInt32(lb)
                normHash &*= 0x01000193
                if cls == DictionaryScalarClassifier.asciiClassAlnum {
                    if alnumStart < 0 { alnumStart = i }
                    alnumEnd = i + 1
                    compBase[compLen] = lb
                    curHash = curHash &* hashMult &+ (UInt32(lb) &+ 1)
                    compLen += 1
                    hashBase[compLen] = curHash
                    charMask |= (1 as UInt64) &<< UInt64(bitTable[Int(b)])
                }
                i += 1
            }

            tokensOut[tokenCount] = CompactASCIIToken(
                rawStart: UInt16(start),
                rawEnd: UInt16(i),
                alnumStart: alnumStart >= 0 ? UInt16(alnumStart) : UInt16(start),
                alnumEnd: alnumEnd >= 0 ? UInt16(alnumEnd) : UInt16(start),
                compStart: UInt16(compStart),
                compEnd: UInt16(compLen),
                normHash: normHash,
                compCharMask: charMask
            )
            tokenCount += 1
        }
        return tokenCount
    }

    @inline(__always)
    func compactTokensNormalizedEqual(
        _ a: CompactASCIIToken, _ aBuf: UnsafeBufferPointer<UInt8>,
        _ b: CompactASCIIToken, _ bBuf: UnsafeBufferPointer<UInt8>
    ) -> Bool {
        let aLen = Int(a.rawEnd) - Int(a.rawStart)
        let bLen = Int(b.rawEnd) - Int(b.rawStart)
        guard a.normHash == b.normHash, aLen == bLen else {
            return false
        }
        guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress else { return true }
        var i = Int(a.rawStart)
        var j = Int(b.rawStart)
        let end = Int(a.rawEnd)
        while i < end {
            if DictionaryScalarClassifier.asciiLowercased(aBase[i]) != DictionaryScalarClassifier.asciiLowercased(bBase[j]) {
                return false
            }
            i += 1
            j += 1
        }
        return true
    }

    func changedCompactTokenRegions(
        _ origTokens: UnsafeBufferPointer<CompactASCIIToken>,
        _ origBuf: UnsafeBufferPointer<UInt8>,
        _ editTokens: UnsafeBufferPointer<CompactASCIIToken>,
        _ editBuf: UnsafeBufferPointer<UInt8>
    ) -> (Range<Int>, Range<Int>) {
        let oCount = origTokens.count
        let eCount = editTokens.count
        let minLen = min(oCount, eCount)
        var prefix = 0
        while prefix < minLen, compactTokensNormalizedEqual(origTokens[prefix], origBuf, editTokens[prefix], editBuf) {
            prefix += 1
        }
        var suffix = 0
        let maxSuffix = min(oCount - prefix, eCount - prefix)
        while suffix < maxSuffix,
              compactTokensNormalizedEqual(
                  origTokens[oCount - 1 - suffix], origBuf,
                  editTokens[eCount - 1 - suffix], editBuf
              ) {
            suffix += 1
        }
        let oLower = max(0, prefix - 1)
        let oUpper = min(oCount, max(oLower + 1, oCount - suffix + 1))
        let eLower = max(0, prefix - 1)
        let eUpper = min(eCount, max(eLower + 1, eCount - suffix + 1))
        return (oLower..<oUpper, eLower..<eUpper)
    }

    func buildCompactASCIIWindows(
        tokens: UnsafeBufferPointer<CompactASCIIToken>,
        compPtr: UnsafeBufferPointer<UInt8>,
        hashBase: UnsafePointer<UInt32>,
        powBase: UnsafePointer<UInt32>,
        region: Range<Int>,
        matchMaskBase: UnsafePointer<UInt32>?,
        isOrigSide: Bool,
        winBase: UnsafeMutablePointer<CompactASCIIFallbackWindow>,
        tabBase: UnsafeMutablePointer<Int16>,
        tableMask: Int
    ) -> CompactWindowPartition {
        let tCount = tokens.count
        let maxWindowSize = min(4, tCount)
        guard let tokBase = tokens.baseAddress, let compBase = compPtr.baseAddress else {
            return CompactWindowPartition(
                totalCount: 0, end1: 0, end2: 0, end3: 0, end4: 0,
                maxComp1: 0, maxComp2: 0, maxComp3: 0, maxComp4: 0, compLenMask: 0
            )
        }

        var winCount = 0
        var end1 = 0, end2 = 0, end3 = 0, end4 = 0
        var maxComp1 = 0, maxComp2 = 0, maxComp3 = 0, maxComp4 = 0
        var compLenMask: UInt64 = 0

        for windowSize in 1...maxWindowSize {
            let startMin = max(0, region.lowerBound - windowSize + 1)
            let startMax = min(tCount - windowSize, region.upperBound - 1)
            var bucketMaxComp = 0
            if startMin <= startMax {
                for start in startMin...startMax {
                    let end = start + windowSize
                    let t0 = tokBase[start]
                    let tLast = windowSize == 1 ? t0 : tokBase[end - 1]
                    let compStart = Int(t0.compStart)
                    let compEnd = Int(tLast.compEnd)
                    let compCount = compEnd - compStart
                    guard compCount > 0 else { continue }

                    let h = hashBase[compEnd] &- hashBase[compStart] &* powBase[compCount]
                    var slot = Int((h ^ (h >> 16)) & UInt32(tableMask))
                    var duplicate = false
                    while true {
                        let existingIdx = Int(tabBase[slot])
                        if existingIdx < 0 { break }
                        let existing = winBase[existingIdx]
                        if existing.compHash == h && existing.compCount == compCount
                            && asciiRangesEqual(compPtr, existing.compRange, compPtr, compStart..<compEnd) {
                            duplicate = true
                            break
                        }
                        slot = (slot + 1) & tableMask
                    }
                    if duplicate { continue }

                    var charMask: UInt64 = 0
                    var normStart: UInt16 = 0
                    var normEnd: UInt16 = 0
                    var foundAlnum = false
                    var tMask: UInt32 = 0

                    if isOrigSide, end <= 32 {
                        tMask = (((1 as UInt32) << UInt32(windowSize)) &- 1) << UInt32(start)
                    }

                    @inline(__always)
                    func absorbToken(_ idx: Int) {
                        let tok = tokBase[idx]
                        charMask |= tok.compCharMask
                        if tok.alnumStart < tok.alnumEnd {
                            if !foundAlnum {
                                normStart = tok.alnumStart
                                foundAlnum = true
                            }
                            normEnd = tok.alnumEnd
                        }
                        if !isOrigSide, let mBase = matchMaskBase {
                            tMask |= mBase[idx]
                        }
                    }

                    switch windowSize {
                    case 1:
                        absorbToken(start)
                    case 2:
                        absorbToken(start)
                        absorbToken(start + 1)
                    case 3:
                        absorbToken(start)
                        absorbToken(start + 1)
                        absorbToken(start + 2)
                    default:
                        absorbToken(start)
                        absorbToken(start + 1)
                        absorbToken(start + 2)
                        absorbToken(start + 3)
                    }
                    guard foundAlnum else { continue }

                    tabBase[slot] = Int16(winCount)
                    winBase[winCount] = CompactASCIIFallbackWindow(
                        compCharMask: charMask,
                        compHash: h,
                        tokenMask: tMask,
                        normStart: normStart,
                        normEnd: normEnd,
                        compStart: UInt16(compStart),
                        compEnd: UInt16(compEnd),
                        tokenStart: UInt16(start),
                        tokenCount: UInt8(windowSize),
                        firstCompByte: compBase[compStart]
                    )
                    winCount += 1
                    if compCount > bucketMaxComp { bucketMaxComp = compCount }
                    if compCount < 64 {
                        compLenMask |= (1 as UInt64) &<< UInt64(compCount)
                    }
                }
            }
            switch windowSize {
            case 1: end1 = winCount; maxComp1 = bucketMaxComp
            case 2: end2 = winCount; maxComp2 = bucketMaxComp
            case 3: end3 = winCount; maxComp3 = bucketMaxComp
            default: end4 = winCount; maxComp4 = bucketMaxComp
            }
        }
        if maxWindowSize < 2 { end2 = winCount }
        if maxWindowSize < 3 { end3 = winCount }
        if maxWindowSize < 4 { end4 = winCount }
        return CompactWindowPartition(
            totalCount: winCount,
            end1: end1,
            end2: end2,
            end3: end3,
            end4: end4,
            maxComp1: maxComp1,
            maxComp2: maxComp2,
            maxComp3: maxComp3,
            maxComp4: maxComp4,
            compLenMask: compLenMask
        )
    }

    @inline(__always)
    func sharesCompactNormalizedToken(
        _ aRange: Range<Int>, _ aTokens: UnsafeBufferPointer<CompactASCIIToken>, _ aBuf: UnsafeBufferPointer<UInt8>,
        _ bRange: Range<Int>, _ bTokens: UnsafeBufferPointer<CompactASCIIToken>, _ bBuf: UnsafeBufferPointer<UInt8>
    ) -> Bool {
        for i in aRange {
            let at = aTokens[i]
            for j in bRange {
                if compactTokensNormalizedEqual(at, aBuf, bTokens[j], bBuf) {
                    return true
                }
            }
        }
        return false
    }
}
