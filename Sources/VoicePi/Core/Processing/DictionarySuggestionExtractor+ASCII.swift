import Foundation

extension DictionarySuggestionExtractor {
    private enum ASCIISingleReplacementOutcome {
        case fallbackUnicode
        case identical
        case none
        case candidate(Range<Int>, Range<Int>)
    }

    private struct FocusedASCIICandidate {
        let info: AnalyzedASCIICandidate
        let compRange: Range<Int>
        let isKnownVariant: Bool
    }

    func extractSuggestionASCIIFragmentsChecked(
        rawInjected: UnsafeBufferPointer<UInt8>,
        rawEdited: UnsafeBufferPointer<UInt8>
    ) -> ASCIIFragmentsResult {
        guard let injectedRange = trimASCIIByteRangeChecked(rawInjected),
              let editedRange = trimASCIIByteRangeChecked(rawEdited) else {
            return .fallbackUnicode
        }
        guard !injectedRange.isEmpty, !editedRange.isEmpty else {
            return .none
        }

        switch singleReplacementASCIIRangesChecked(rawInjected, injectedRange, rawEdited, editedRange) {
        case .fallbackUnicode:
            return .fallbackUnicode
        case .identical:
            return .none
        case .candidate(let origSpan, let editSpan):
            guard isPureASCIISubrange(rawInjected, origSpan),
                  isPureASCIISubrange(rawEdited, editSpan) else {
                return .fallbackUnicode
            }
            let primary = makeSuggestionASCIIFragments(
                origBuf: rawInjected,
                origRange: origSpan,
                editBuf: rawEdited,
                editRange: editSpan
            )
            if primary.status == 1 {
                return primary
            }
        case .none:
            guard isPureASCIISubrange(rawInjected, injectedRange),
                  isPureASCIISubrange(rawEdited, editedRange) else {
                return .fallbackUnicode
            }
        }

        guard let (fbOrigSpan, fbEditSpan) = bestReplacementCandidateASCIIRanges(
            origBuf: rawInjected,
            origRange: injectedRange,
            editBuf: rawEdited,
            editRange: editedRange
        ) else {
            return .none
        }

        return makeSuggestionASCIIFragments(
            origBuf: rawInjected,
            origRange: fbOrigSpan,
            editBuf: rawEdited,
            editRange: fbEditSpan
        )
    }

    @inline(__always)
    private func singleReplacementASCIIRangesChecked(
        _ origBuf: UnsafeBufferPointer<UInt8>,
        _ origBounds: Range<Int>,
        _ editBuf: UnsafeBufferPointer<UInt8>,
        _ editBounds: Range<Int>
    ) -> ASCIISingleReplacementOutcome {
        guard let origBase = origBuf.baseAddress, let editBase = editBuf.baseAddress else {
            return .identical
        }
        var origStart = origBounds.lowerBound
        var editStart = editBounds.lowerBound
        let origLimit = origBounds.upperBound
        let editLimit = editBounds.upperBound

        #if _endian(little)
        let origRaw = UnsafeRawPointer(origBase)
        let editRaw = UnsafeRawPointer(editBase)
        while origStart + 8 <= origLimit && editStart + 8 <= editLimit {
            let wA = origRaw.loadUnaligned(fromByteOffset: origStart, as: UInt64.self)
            let wB = editRaw.loadUnaligned(fromByteOffset: editStart, as: UInt64.self)
            if ((wA | wB) & 0x8080_8080_8080_8080) != 0 {
                return .fallbackUnicode
            }
            let diff = wA ^ wB
            if diff != 0 {
                let advance = diff.trailingZeroBitCount >> 3
                origStart += advance
                editStart += advance
                break
            }
            origStart += 8
            editStart += 8
        }
        #endif

        while origStart < origLimit, editStart < editLimit {
            let a = origBase[origStart]
            let b = editBase[editStart]
            if (a | b) >= 0x80 { return .fallbackUnicode }
            if a != b { break }
            origStart += 1
            editStart += 1
        }
        if origStart == origLimit && editStart == editLimit {
            return .identical
        }

        var origEnd = origLimit
        var editEnd = editLimit
        #if _endian(little)
        while origEnd - origStart >= 8 && editEnd - editStart >= 8 {
            let wA = origRaw.loadUnaligned(fromByteOffset: origEnd - 8, as: UInt64.self)
            let wB = editRaw.loadUnaligned(fromByteOffset: editEnd - 8, as: UInt64.self)
            if ((wA | wB) & 0x8080_8080_8080_8080) != 0 {
                return .fallbackUnicode
            }
            let diff = wA ^ wB
            if diff != 0 {
                let advance = diff.leadingZeroBitCount >> 3
                origEnd -= advance
                editEnd -= advance
                break
            }
            origEnd -= 8
            editEnd -= 8
        }
        #endif

        while origEnd > origStart, editEnd > editStart {
            let a = origBase[origEnd - 1]
            let b = editBase[editEnd - 1]
            if (a | b) >= 0x80 { return .fallbackUnicode }
            if a != b { break }
            origEnd -= 1
            editEnd -= 1
        }

        while origStart > origBounds.lowerBound,
              editStart > editBounds.lowerBound,
              DictionaryScalarClassifier.isASCIIAlphanumeric(origBase[origStart - 1]),
              DictionaryScalarClassifier.isASCIIAlphanumeric(editBase[editStart - 1]) {
            origStart -= 1
            editStart -= 1
        }

        while origEnd < origLimit,
              editEnd < editLimit,
              DictionaryScalarClassifier.isASCIIAlphanumeric(origBase[origEnd]),
              DictionaryScalarClassifier.isASCIIAlphanumeric(editBase[editEnd]) {
            origEnd += 1
            editEnd += 1
        }

        guard origStart < origEnd, editStart < editEnd else {
            return .none
        }
        return .candidate(origStart..<origEnd, editStart..<editEnd)
    }

    private func makeSuggestionASCIIFragments(
        origBuf: UnsafeBufferPointer<UInt8>,
        origRange: Range<Int>,
        editBuf: UnsafeBufferPointer<UInt8>,
        editRange: Range<Int>
    ) -> ASCIIFragmentsResult {
        let origCap = max(1, origRange.count)
        let editCap = max(1, editRange.count)
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: origCap + editCap) { compSlab in
            guard let slabBase = compSlab.baseAddress else { return .none }
            let origCompBuf = UnsafeMutableBufferPointer(start: slabBase, count: origCap)
            guard let origInfo = analyzeASCIICandidate(
                    origBuf, origRange,
                    compOut: origCompBuf,
                    maxNormLen: maximumReplacementLength,
                    maxTokens: 4
                  ),
                  origInfo.normLen >= minimumReplacementLength else {
                return .none
            }
            let origCompPtr = UnsafeBufferPointer(start: slabBase, count: origInfo.compCount)

            let editCompBuf = UnsafeMutableBufferPointer(start: slabBase.advanced(by: origCap), count: editCap)
            guard let editInfo = analyzeASCIICandidate(editBuf, editRange, compOut: editCompBuf) else {
                return .none
            }
            let editCompFullPtr = UnsafeBufferPointer(start: editCompBuf.baseAddress, count: editInfo.compCount)

            let focused = focusCorrectedASCIIRange(
                origInfo: origInfo,
                origComp: origCompPtr,
                editBuf: editBuf,
                rawEditRange: editRange,
                editInfo: editInfo,
                rawEditComp: editCompFullPtr
            )
            let focusedInfo = focused.info
            let editCompRange = focused.compRange
            guard !editCompRange.isEmpty,
                  (minimumReplacementLength...maximumReplacementLength).contains(focusedInfo.normLen) else {
                return .none
            }

            if origInfo.normLen == focusedInfo.normLen && origInfo.tokenCount == focusedInfo.tokenCount {
                guard !asciiNormalizedEqualCaseInsensitive(origBuf, origInfo.normRange, editBuf, focusedInfo.normRange) else {
                    return .none
                }
            }
            if (origInfo.hasPunctuation || focusedInfo.hasPunctuation)
                && origInfo.compCount == editCompRange.count
                && origInfo.compCharMask == focusedInfo.compCharMask {
                guard !asciiWithoutPunctuationEqualCaseInsensitive(origBuf, origInfo.normRange, editBuf, focusedInfo.normRange) else {
                    return .none
                }
            }

            guard !looksLikeLargeRewriteASCIIAnalyzed(origInfo, origBuf, focusedInfo, editBuf) else {
                return .none
            }

            if !focused.isKnownVariant {
                let origCount = origInfo.compCount
                let editCount = editCompRange.count
                let isExact = origCount == editCount
                    && asciiRangesEqual(origCompPtr, 0..<origCount, editCompFullPtr, editCompRange)
                if !isExact {
                    let canOrigContain = origCount >= editCount
                        && (focusedInfo.compCharMask & ~origInfo.compCharMask) == 0
                        && asciiSliceContains(origCompPtr, 0..<origCount, editCompFullPtr, editCompRange)
                    let canEditContain = !canOrigContain
                        && editCount >= origCount
                        && (origInfo.compCharMask & ~focusedInfo.compCharMask) == 0
                        && asciiSliceContains(editCompFullPtr, editCompRange, origCompPtr, 0..<origCount)
                    if !canOrigContain && !canEditContain {
                        guard (origInfo.compCharMask & focusedInfo.compCharMask) != 0 else { return .none }
                        let shorter = min(origCount, editCount)
                        let required = max(3, (shorter * 2) / 3)
                        let lcs = longestCommonSubstringAtLeast(
                            origCompPtr, 0..<origCount,
                            editCompFullPtr, editCompRange,
                            minRequired: required
                        )
                        guard lcs >= required else { return .none }
                    }
                }
            }

            let originalString = makeNormalizedASCIIStringFast(
                from: origBuf,
                range: origInfo.normRange,
                needsWhitespaceCollapse: origInfo.needsWhitespaceCollapse
            )
            let correctedString = makeNormalizedASCIIStringFast(
                from: editBuf,
                range: focusedInfo.normRange,
                needsWhitespaceCollapse: focusedInfo.needsWhitespaceCollapse
            )

            return ASCIIFragmentsResult(
                status: 1,
                original: originalString,
                corrected: correctedString
            )
        }
    }

    @inline(__always)
    private func focusCorrectedASCIIRange(
        origInfo: AnalyzedASCIICandidate,
        origComp: UnsafeBufferPointer<UInt8>,
        editBuf: UnsafeBufferPointer<UInt8>,
        rawEditRange: Range<Int>,
        editInfo: AnalyzedASCIICandidate,
        rawEditComp: UnsafeBufferPointer<UInt8>
    ) -> FocusedASCIICandidate {
        let origCount = origComp.count
        let rawCompCount = rawEditComp.count
        guard origInfo.tokenCount <= 2 else {
            return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: false)
        }

        let isExactRaw = origCount == rawCompCount
            && asciiRangesEqual(origComp, 0..<origCount, rawEditComp, 0..<rawCompCount)
        if isExactRaw && editInfo.tokenCount == 1 {
            return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: true)
        }

        let firstOrigByte = origComp[0]
        var lastFirstOrigIdx = -1
        if let rawCompBase = rawEditComp.baseAddress {
            var rev = rawCompCount - 1
            while rev >= 1 {
                if rawCompBase[rev] == firstOrigByte {
                    lastFirstOrigIdx = rev
                    break
                }
                rev -= 1
            }
        }
        if lastFirstOrigIdx < 1 {
            return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: isExactRaw)
        }

        guard let editBase = editBuf.baseAddress else {
            return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: isExactRaw)
        }

        let normUpper = editInfo.normRange.upperBound
        return withUnsafeTemporaryAllocation(of: Int.self, capacity: max(1, rawCompCount)) { lcsScratch in
            let scratchPtr = lcsScratch.baseAddress!
            var bestRange = editInfo.normRange
            var bestCompStart = 0
            var bestLength = editInfo.normLen
            let rawHasContainment = isExactRaw
                || asciiSliceContains(rawEditComp, 0..<rawCompCount, origComp, 0..<origCount)
                || asciiSliceContains(origComp, 0..<origCount, rawEditComp, 0..<rawCompCount)
            let rawCommon: Int
            if isExactRaw {
                rawCommon = origCount
            } else if rawHasContainment {
                rawCommon = min(origCount, rawCompCount)
            } else {
                rawCommon = longestCommonSubstringStack(
                    origComp, 0..<origCount,
                    rawEditComp, 0..<rawCompCount,
                    scratch: scratchPtr
                )
            }
            var bestScore = candidateScore(
                originalLength: origCount,
                candidateLength: rawCompCount,
                commonLength: rawCommon,
                hasContainment: rawHasContainment,
                candidateTokenCount: editInfo.tokenCount
            )
            var didFocus = false
            var compIdx = 0
            var start = rawEditRange.lowerBound
            let limit = rawEditRange.upperBound

            while start < limit {
                let b = editBase[start]
                let curStart = start
                start += 1
                guard DictionaryScalarClassifier.isASCIIAlphanumeric(b) else { continue }
                let k = compIdx
                compIdx += 1
                if k == 0 { continue }
                if k > lastFirstOrigIdx { break }

                let candCompRange = k..<rawCompCount
                let candCount = rawCompCount - k
                let isExact = candCount == origCount
                    && asciiRangesEqual(rawEditComp, candCompRange, origComp, 0..<origCount)
                let hasContainment = isExact
                    || asciiSliceContains(rawEditComp, candCompRange, origComp, 0..<origCount)
                    || asciiSliceContains(origComp, 0..<origCount, rawEditComp, candCompRange)
                let commonLength: Int
                if isExact {
                    commonLength = origCount
                } else if hasContainment {
                    commonLength = min(origCount, candCount)
                } else {
                    let required = max(3, (min(origCount, candCount) * 2) / 3)
                    let lcs = longestCommonSubstringAtLeast(
                        origComp, 0..<origCount,
                        rawEditComp, candCompRange,
                        minRequired: required
                    )
                    guard lcs >= required else { continue }
                    commonLength = lcs
                }

                let candRange = curStart..<normUpper
                let score = candidateScore(
                    originalLength: origCount,
                    candidateLength: candCount,
                    commonLength: commonLength,
                    hasContainment: hasContainment,
                    candidateTokenCount: countASCIITokens(editBuf, candRange)
                )
                let candLen = normalizedASCIILength(editBuf, candRange)
                if score > bestScore || (score == bestScore && candLen < bestLength) {
                    bestRange = candRange
                    bestCompStart = k
                    bestLength = candLen
                    bestScore = score
                    didFocus = true
                }
            }

            if !didFocus {
                return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: rawHasContainment)
            }

            let focusedInfo = withUnsafeTemporaryAllocation(of: UInt8.self, capacity: max(1, bestRange.count)) { dummy in
                analyzeASCIICandidate(editBuf, bestRange, compOut: dummy)
            }
            if let focusedInfo {
                return FocusedASCIICandidate(info: focusedInfo, compRange: bestCompStart..<rawCompCount, isKnownVariant: true)
            }
            return FocusedASCIICandidate(info: editInfo, compRange: 0..<rawCompCount, isKnownVariant: false)
        }
    }
}
