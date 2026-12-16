import Foundation

extension DictionarySuggestionExtractor {
    func makeSuggestionUnicode(
        from replacement: (original: String, corrected: String),
        sourceApplication: String?,
        capturedAt: Date
    ) -> DictionarySuggestion? {
        let original = normalizeCandidateTermUnicode(replacement.original)
        guard !original.isEmpty else { return nil }

        guard (minimumReplacementLength...maximumReplacementLength).contains(original.count) else {
            return nil
        }

        let normalizedOriginal = DictionaryNormalization.normalized(original)
        let originalComparable = comparableTermFormUnicode(fromNormalized: normalizedOriginal)
        guard !normalizedOriginal.isEmpty, !originalComparable.isEmpty else {
            return nil
        }
        let origCompScalars = Array(originalComparable.unicodeScalars)

        var lcsScratch: [Int] = []
        let focused = focusedCorrectedTermUnicode(
            original: original,
            originalComparable: originalComparable,
            origCompScalars: origCompScalars,
            rawCorrected: replacement.corrected,
            lcsScratch: &lcsScratch
        )
        let corrected = focused.text
        guard !corrected.isEmpty,
              (minimumReplacementLength...maximumReplacementLength).contains(corrected.count)
        else { return nil }

        let normalizedCorrected = focused.normalized
        let correctedComparable = focused.comparable
        guard !normalizedCorrected.isEmpty, !correctedComparable.isEmpty,
              normalizedOriginal != normalizedCorrected
        else { return nil }

        let punctuationNormalizedOriginal = normalizeWithoutPunctuationUnicode(original)
        let punctuationNormalizedCorrected = normalizeWithoutPunctuationUnicode(corrected)
        guard !punctuationNormalizedOriginal.isEmpty, !punctuationNormalizedCorrected.isEmpty else {
            return nil
        }

        guard punctuationNormalizedOriginal.caseInsensitiveCompare(punctuationNormalizedCorrected) != .orderedSame else {
            return nil
        }

        guard !introducesMixedScriptNoise(original: original, corrected: corrected) else {
            return nil
        }

        if !focused.isKnownVariant {
            guard looksLikeTermVariantUnicode(
                originalComparable: originalComparable,
                origScalars: origCompScalars,
                correctedComparable: correctedComparable,
                corrScalars: focused.comparableScalars,
                lcsScratch: &lcsScratch
            ) else {
                return nil
            }
        }

        guard !looksLikeLargeRewriteUnicode(original: original, corrected: corrected) else {
            return nil
        }

        return DictionarySuggestion(
            validatedOriginalFragment: original,
            validatedCorrectedFragment: corrected,
            sourceApplication: sourceApplication,
            capturedAt: capturedAt
        )
    }

    func singleReplacementUnicode(
        in originalText: String,
        edited editedText: String
    ) -> (original: String, corrected: String)? {
        var origPrefix = originalText.startIndex
        var editPrefix = editedText.startIndex
        while origPrefix < originalText.endIndex,
              editPrefix < editedText.endIndex,
              originalText[origPrefix] == editedText[editPrefix] {
            originalText.formIndex(after: &origPrefix)
            editedText.formIndex(after: &editPrefix)
        }

        var origSuffix = originalText.endIndex
        var editSuffix = editedText.endIndex
        while origSuffix > origPrefix, editSuffix > editPrefix {
            let prevOrig = originalText.index(before: origSuffix)
            let prevEdit = editedText.index(before: editSuffix)
            if originalText[prevOrig] == editedText[prevEdit] {
                origSuffix = prevOrig
                editSuffix = prevEdit
            } else {
                break
            }
        }

        while origPrefix > originalText.startIndex, editPrefix > editedText.startIndex {
            let prevOrig = originalText.index(before: origPrefix)
            let prevEdit = editedText.index(before: editPrefix)
            if DictionaryScalarClassifier.isAlphanumericCharacter(originalText[prevOrig]),
               DictionaryScalarClassifier.isAlphanumericCharacter(editedText[prevEdit]) {
                origPrefix = prevOrig
                editPrefix = prevEdit
            } else {
                break
            }
        }

        while origSuffix < originalText.endIndex,
              editSuffix < editedText.endIndex,
              DictionaryScalarClassifier.isAlphanumericCharacter(originalText[origSuffix]),
              DictionaryScalarClassifier.isAlphanumericCharacter(editedText[editSuffix]) {
            originalText.formIndex(after: &origSuffix)
            editedText.formIndex(after: &editSuffix)
        }

        guard origPrefix < origSuffix, editPrefix < editSuffix else {
            return nil
        }

        return (
            original: String(originalText[origPrefix..<origSuffix]),
            corrected: String(editedText[editPrefix..<editSuffix])
        )
    }

    func bestReplacementCandidateUnicode(
        in originalText: String,
        edited editedText: String
    ) -> (original: String, corrected: String)? {
        let origTokens = originalText.split(omittingEmptySubsequences: true) { $0.isWhitespace }.map { sub -> PreparedUnicodeToken in
            let raw = String(sub)
            let norm = DictionaryNormalization.normalized(raw)
            return PreparedUnicodeToken(raw: raw, normalized: norm, comparable: comparableTermFormUnicode(fromNormalized: norm))
        }
        let editTokens = editedText.split(omittingEmptySubsequences: true) { $0.isWhitespace }.map { sub -> PreparedUnicodeToken in
            let raw = String(sub)
            let norm = DictionaryNormalization.normalized(raw)
            return PreparedUnicodeToken(raw: raw, normalized: norm, comparable: comparableTermFormUnicode(fromNormalized: norm))
        }
        guard !origTokens.isEmpty, !editTokens.isEmpty else { return nil }

        let origRegion = changedUnicodeTokenRegion(origTokens, comparedTo: editTokens)
        let editRegion = changedUnicodeTokenRegion(editTokens, comparedTo: origTokens)
        let origWindows = unicodeTokenWindows(in: origTokens, constrainedTo: origRegion)
        let editWindows = unicodeTokenWindows(in: editTokens, constrainedTo: editRegion)
        guard !origWindows.isEmpty, !editWindows.isEmpty else { return nil }

        var editByComparable: [String: Int] = [:]
        editByComparable.reserveCapacity(editWindows.count)
        for (idx, ew) in editWindows.enumerated() {
            editByComparable[ew.comparable] = idx
        }

        var bestScore = Int.min
        var bestOrigIdx = Int.max
        var bestEditIdx = Int.max
        var lcsScratch: [Int] = []

        @inline(__always)
        func isBetter(_ score: Int, _ oIdx: Int, _ eIdx: Int) -> Bool {
            if score != bestScore { return score > bestScore }
            if oIdx != bestOrigIdx { return oIdx < bestOrigIdx }
            return eIdx < bestEditIdx
        }

        @inline(__always)
        func sharesToken(_ ow: UnicodeFallbackWindow, _ ew: UnicodeFallbackWindow) -> Bool {
            for i in ow.tokenRange {
                let on = origTokens[i].normalized
                for j in ew.tokenRange where on == editTokens[j].normalized {
                    return true
                }
            }
            return false
        }

        // Pass 1: O(1) exact comparable matches across all token counts.
        var origExactEditIdx = Array(repeating: -1, count: origWindows.count)
        for (oIdx, ow) in origWindows.enumerated() {
            guard let eIdx = editByComparable[ow.comparable] else { continue }
            origExactEditIdx[oIdx] = eIdx
            let ew = editWindows[eIdx]
            let exactScore = 1_000 + ow.comparableLength * 100 - ew.tokenCount * 10
            guard isBetter(exactScore, oIdx, eIdx) else { continue }
            if ow.normalizedForm == ew.normalizedForm { continue }
            if ow.tokenCount > 1 && ew.tokenCount > 1 && sharesToken(ow, ew) { continue }
            bestScore = exactScore
            bestOrigIdx = oIdx
            bestEditIdx = eIdx
        }

        // Pass 2: Same-token-count non-exact matches with upper-bound pruning.
        for (oIdx, ow) in origWindows.enumerated() {
            let maxForOrig = 1_000 + ow.comparableLength * 100 - ow.tokenCount * 10
            if maxForOrig < bestScore || (maxForOrig == bestScore && oIdx > bestOrigIdx) {
                continue
            }
            let skipEditIdx = origExactEditIdx[oIdx]
            for (eIdx, ew) in editWindows.enumerated() {
                if ew.tokenCount != ow.tokenCount || eIdx == skipEditIdx { continue }
                let minComp = min(ow.comparableLength, ew.comparableLength)
                let lengthPenalty = abs(ew.comparableLength - ow.comparableLength)
                let tokenPenalty = ew.tokenCount * 10
                let upperBoundWithContainment = 1_000 + minComp * 100 - tokenPenalty - lengthPenalty
                guard isBetter(upperBoundWithContainment, oIdx, eIdx) else { continue }

                if ow.normalizedForm == ew.normalizedForm { continue }
                if ow.tokenCount > 1 && sharesToken(ow, ew) { continue }

                let hasContainment = ew.comparable.contains(ow.comparable) || ow.comparable.contains(ew.comparable)
                let commonLength: Int
                if hasContainment {
                    commonLength = minComp
                } else {
                    let upperBoundNoContainment = minComp * 100 - tokenPenalty - lengthPenalty
                    guard isBetter(upperBoundNoContainment, oIdx, eIdx) else { continue }
                    guard ow.leadingScalar == ew.leadingScalar else { continue }
                    let required = max(3, (minComp * 2) / 3)
                    let lcs = longestCommonSubstringScalars(ow.comparableScalars, ew.comparableScalars, scratch: &lcsScratch)
                    guard lcs >= required else { continue }
                    commonLength = lcs
                }

                let score = (hasContainment ? 1_000 : 0) + (commonLength * 100) - tokenPenalty - lengthPenalty
                if isBetter(score, oIdx, eIdx) {
                    bestScore = score
                    bestOrigIdx = oIdx
                    bestEditIdx = eIdx
                }
            }
        }

        guard bestOrigIdx < origWindows.count, bestEditIdx < editWindows.count else {
            return nil
        }
        return (origWindows[bestOrigIdx].text, editWindows[bestEditIdx].text)
    }

    private func focusedCorrectedTermUnicode(
        original: String,
        originalComparable: String,
        origCompScalars: [Unicode.Scalar],
        rawCorrected: String,
        lcsScratch: inout [Int]
    ) -> (text: String, normalized: String, comparable: String, comparableScalars: [Unicode.Scalar], isKnownVariant: Bool) {
        let normalizedRawCorrected = normalizeCandidateTermUnicode(rawCorrected)
        guard !normalizedRawCorrected.isEmpty else { return ("", "", "", [], false) }

        let normalizedRawForm = DictionaryNormalization.normalized(normalizedRawCorrected)
        let rawComparable = comparableTermFormUnicode(fromNormalized: normalizedRawForm)
        let rawScalars = Array(rawComparable.unicodeScalars)
        guard !originalComparable.isEmpty, !rawComparable.isEmpty else {
            return (normalizedRawCorrected, normalizedRawForm, rawComparable, rawScalars, false)
        }

        guard original.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).count <= 2 else {
            return (normalizedRawCorrected, normalizedRawForm, rawComparable, rawScalars, false)
        }

        let rawTokenCount = normalizedRawCorrected.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).count
        if rawComparable == originalComparable && rawTokenCount == 1 {
            return (normalizedRawCorrected, normalizedRawForm, rawComparable, rawScalars, true)
        }

        let origLen = originalComparable.count
        let firstScalar = origCompScalars.first

        var bestText = normalizedRawCorrected
        var bestNorm = normalizedRawForm
        var bestComp = rawComparable
        var bestScalars = rawScalars
        let rawEval = evaluateUnicodeCandidate(
            originalComparable, origLen, origCompScalars,
            rawComparable, rawScalars, rawTokenCount,
            requireVariant: false,
            lcsScratch: &lcsScratch
        )
        var bestScore = rawEval?.score ?? .min
        var bestIsKnownVariant = rawEval?.isVariant ?? false

        var seen: Set<String> = [rawComparable]
        var idx = rawCorrected.startIndex
        while idx < rawCorrected.endIndex {
            let char = rawCorrected[idx]
            let nextIdx = rawCorrected.index(after: idx)
            defer { idx = nextIdx }

            guard DictionaryScalarClassifier.isAlphanumericCharacter(char) else { continue }
            if idx == rawCorrected.startIndex { continue }

            let cand = normalizeCandidateTermUnicode(String(rawCorrected[idx...]))
            guard !cand.isEmpty else { continue }
            let candNorm = DictionaryNormalization.normalized(cand)
            let candComp = comparableTermFormUnicode(fromNormalized: candNorm)
            guard !candComp.isEmpty else { continue }

            let candScalars = Array(candComp.unicodeScalars)
            if let firstScalar,
               candScalars.first != firstScalar,
               !candScalars.contains(firstScalar) {
                continue
            }
            guard seen.insert(candComp).inserted else { continue }

            let candTokens = cand.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).count
            guard let eval = evaluateUnicodeCandidate(
                originalComparable, origLen, origCompScalars,
                candComp, candScalars, candTokens,
                requireVariant: true,
                lcsScratch: &lcsScratch
            ) else {
                continue
            }
            if eval.score > bestScore || (eval.score == bestScore && cand.count < bestText.count) {
                bestText = cand
                bestNorm = candNorm
                bestComp = candComp
                bestScalars = candScalars
                bestScore = eval.score
                bestIsKnownVariant = true
            }
        }
        return (bestText, bestNorm, bestComp, bestScalars, bestIsKnownVariant)
    }

    private func evaluateUnicodeCandidate(
        _ origComp: String,
        _ origLen: Int,
        _ origScalars: [Unicode.Scalar],
        _ candComp: String,
        _ candScalars: [Unicode.Scalar],
        _ candTokenCount: Int,
        requireVariant: Bool,
        lcsScratch: inout [Int]
    ) -> (score: Int, isVariant: Bool)? {
        guard !candComp.isEmpty else { return nil }
        let candLen = candComp.count
        let isExact = origComp == candComp
        let hasContainment = isExact || candComp.contains(origComp) || origComp.contains(candComp)
        let commonLen: Int
        let isVariant: Bool
        if isExact {
            commonLen = origLen
            isVariant = true
        } else if hasContainment {
            commonLen = min(origLen, candLen)
            isVariant = true
        } else {
            let lcs = longestCommonSubstringScalars(origScalars, candScalars, scratch: &lcsScratch)
            let required = max(3, (min(origLen, candLen) * 2) / 3)
            isVariant = lcs >= required
            if requireVariant && !isVariant {
                return nil
            }
            commonLen = lcs
        }
        let score = candidateScore(
            originalLength: origLen,
            candidateLength: candLen,
            commonLength: commonLen,
            hasContainment: hasContainment,
            candidateTokenCount: candTokenCount
        )
        return (score, isVariant)
    }

    private func changedUnicodeTokenRegion(
        _ tokens: [PreparedUnicodeToken],
        comparedTo other: [PreparedUnicodeToken]
    ) -> Range<Int> {
        let minLen = min(tokens.count, other.count)
        var prefix = 0
        while prefix < minLen, tokens[prefix].normalized == other[prefix].normalized { prefix += 1 }
        var suffix = 0
        while suffix < (tokens.count - prefix),
              suffix < (other.count - prefix),
              tokens[tokens.count - 1 - suffix].normalized == other[other.count - 1 - suffix].normalized {
            suffix += 1
        }
        let lower = max(0, prefix - 1)
        let upper = min(tokens.count, max(lower + 1, tokens.count - suffix + 1))
        return lower..<upper
    }

    private func unicodeTokenWindows(
        in tokens: [PreparedUnicodeToken],
        constrainedTo region: Range<Int>
    ) -> [UnicodeFallbackWindow] {
        let maxWindowSize = min(4, tokens.count)
        var windows: [UnicodeFallbackWindow] = []
        var seen: Set<String> = []
        for windowSize in 1...maxWindowSize {
            guard tokens.count >= windowSize else { continue }
            for start in 0...(tokens.count - windowSize) {
                let range = start..<(start + windowSize)
                guard range.overlaps(region) else { continue }
                let comparable = windowSize == 1 ? tokens[start].comparable : tokens[range].map(\.comparable).joined()
                guard !comparable.isEmpty, seen.insert(comparable).inserted else { continue }
                let text = windowSize == 1 ? tokens[start].raw : tokens[range].map(\.raw).joined(separator: " ")
                let normText = normalizeCandidateTermUnicode(text)
                guard !normText.isEmpty else { continue }
                let normForm = windowSize == 1 && normText == text ? tokens[start].normalized : DictionaryNormalization.normalized(normText)
                let scalars = Array(comparable.unicodeScalars)
                windows.append(
                    UnicodeFallbackWindow(
                        text: text,
                        normalizedForm: normForm,
                        tokenRange: range,
                        comparable: comparable,
                        comparableScalars: scalars,
                        comparableLength: comparable.count,
                        leadingScalar: scalars.first,
                        tokenCount: windowSize
                    )
                )
            }
        }
        return windows
    }

    private func looksLikeTermVariantUnicode(
        originalComparable: String,
        origScalars: [Unicode.Scalar],
        correctedComparable: String,
        corrScalars: [Unicode.Scalar],
        lcsScratch: inout [Int]
    ) -> Bool {
        guard !originalComparable.isEmpty, !correctedComparable.isEmpty else { return false }
        if originalComparable == correctedComparable { return true }
        if originalComparable.contains(correctedComparable) || correctedComparable.contains(originalComparable) {
            return true
        }
        let shorter = min(originalComparable.count, correctedComparable.count)
        let required = max(3, (shorter * 2) / 3)
        return longestCommonSubstringScalars(origScalars, corrScalars, scratch: &lcsScratch) >= required
    }

    private func looksLikeLargeRewriteUnicode(original: String, corrected: String) -> Bool {
        let origTokens = original.split(omittingEmptySubsequences: true) { $0.isWhitespace }
        let corrTokens = corrected.split(omittingEmptySubsequences: true) { $0.isWhitespace }
        if origTokens.count > 4 || corrTokens.count > 4 { return true }
        if origTokens.count > 1, corrTokens.count > 1 {
            for ot in origTokens {
                let on = DictionaryNormalization.normalized(String(ot))
                for ct in corrTokens where on == DictionaryNormalization.normalized(String(ct)) {
                    return true
                }
            }
        }
        return false
    }

    private func introducesMixedScriptNoise(original: String, corrected: String) -> Bool {
        let op = letterScriptProfile(for: original)
        let cp = letterScriptProfile(for: corrected)
        return !op.isMixedAlphaScript && cp.isMixedAlphaScript
    }

    private func letterScriptProfile(for value: String) -> LetterScriptProfile {
        var hasASCIIAlpha = false
        var hasNonASCIIAlpha = false
        for scalar in value.unicodeScalars where DictionaryScalarClassifier.isLetter(scalar) {
            if scalar.isASCII { hasASCIIAlpha = true } else { hasNonASCIIAlpha = true }
            if hasASCIIAlpha && hasNonASCIIAlpha { break }
        }
        return LetterScriptProfile(hasASCIIAlpha: hasASCIIAlpha, hasNonASCIIAlpha: hasNonASCIIAlpha)
    }

    private func comparableTermFormUnicode(fromNormalized normalizedValue: String) -> String {
        var comparable = String()
        comparable.reserveCapacity(normalizedValue.utf8.count)
        for scalar in normalizedValue.unicodeScalars where DictionaryScalarClassifier.isAlphanumeric(scalar) {
            comparable.unicodeScalars.append(scalar)
        }
        return comparable
    }

    private func normalizeCandidateTermUnicode(_ value: String) -> String {
        let trimmed = DictionaryNormalization.trimmed(value)
        guard !trimmed.isEmpty else { return "" }
        let scalars = trimmed.unicodeScalars
        let start = scalars.firstIndex(where: { DictionaryScalarClassifier.isAlphanumeric($0) }) ?? scalars.startIndex
        let end = scalars.lastIndex(where: { DictionaryScalarClassifier.isAlphanumeric($0) }) ?? scalars.index(before: scalars.endIndex)
        var normalized = String()
        normalized.reserveCapacity(trimmed.utf8.count)
        var previousWasWhitespace = false
        for scalar in scalars[start...end] {
            if DictionaryScalarClassifier.isWhitespaceOrNewline(scalar) {
                if !normalized.isEmpty && !previousWasWhitespace {
                    normalized.append(" ")
                    previousWasWhitespace = true
                }
                continue
            }
            normalized.unicodeScalars.append(scalar)
            previousWasWhitespace = false
        }
        if normalized.last == " " { normalized.removeLast() }
        return normalized
    }

    private func normalizeWithoutPunctuationUnicode(_ value: String) -> String {
        var normalized = String()
        normalized.reserveCapacity(value.utf8.count)
        var previousWasWhitespace = false
        for scalar in value.unicodeScalars {
            if DictionaryScalarClassifier.isPunctuationOrSymbol(scalar) { continue }
            if DictionaryScalarClassifier.isWhitespaceOrNewline(scalar) {
                if !normalized.isEmpty && !previousWasWhitespace {
                    normalized.append(" ")
                    previousWasWhitespace = true
                }
                continue
            }
            normalized.unicodeScalars.append(scalar)
            previousWasWhitespace = false
        }
        if normalized.last == " " { normalized.removeLast() }
        return normalized
    }

    private func longestCommonSubstringScalars(
        _ lhsScalars: [Unicode.Scalar],
        _ rhsScalars: [Unicode.Scalar],
        scratch: inout [Int]
    ) -> Int {
        let rCount = rhsScalars.count
        guard !lhsScalars.isEmpty, rCount > 0 else { return 0 }
        if scratch.count < rCount {
            scratch = Array(repeating: 0, count: rCount)
        } else {
            for k in 0..<rCount { scratch[k] = 0 }
        }
        var longest = 0
        for ls in lhsScalars {
            var j = rCount - 1
            while j >= 0 {
                if ls == rhsScalars[j] {
                    let length = (j > 0 ? scratch[j - 1] : 0) + 1
                    scratch[j] = length
                    if length > longest { longest = length }
                } else {
                    scratch[j] = 0
                }
                j -= 1
            }
        }
        return longest
    }
}

private struct LetterScriptProfile {
    let hasASCIIAlpha: Bool
    let hasNonASCIIAlpha: Bool
    var isMixedAlphaScript: Bool { hasASCIIAlpha && hasNonASCIIAlpha }
}

private struct PreparedUnicodeToken {
    let raw: String
    let normalized: String
    let comparable: String
}

private struct UnicodeFallbackWindow {
    let text: String
    let normalizedForm: String
    let tokenRange: Range<Int>
    let comparable: String
    let comparableScalars: [Unicode.Scalar]
    let comparableLength: Int
    let leadingScalar: Unicode.Scalar?
    let tokenCount: Int
}
