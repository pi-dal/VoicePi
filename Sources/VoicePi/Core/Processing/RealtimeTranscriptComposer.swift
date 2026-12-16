import Foundation

enum RealtimeTranscriptComposer {
    static func merge(cumulative: String, incoming: String) -> String {
        let base = DictionaryNormalization.trimmed(cumulative)
        let next = DictionaryNormalization.trimmed(incoming)

        if base.isEmpty { return next }
        if next.isEmpty { return base }
        if base == next { return base }

        let baseUTF8Count = base.utf8.count
        let nextUTF8Count = next.utf8.count

        if nextUTF8Count >= baseUTF8Count, (next.hasPrefix(base) || next.contains(base)) {
            return next
        }
        if baseUTF8Count >= nextUTF8Count, (base.hasPrefix(next) || base.contains(next)) {
            return base
        }

        if let cutIndex = overlapCutIndex(suffixSource: base, prefixSource: next) {
            return base + next[cutIndex...]
        }

        return appendRespectingBoundary(base, next)
    }

    static func joinWithSpace(_ segments: [String]) -> String {
        var result = String()
        var total = 0
        for s in segments { total += s.utf8.count + 1 }
        result.reserveCapacity(total)
        for segment in segments {
            let trimmed = DictionaryNormalization.trimmed(segment)
            guard !trimmed.isEmpty else { continue }
            if !result.isEmpty { result.append(" ") }
            result.append(trimmed)
        }
        return result
    }

    /// O(|prefixSource|) KMP overlap returning the exact cut `String.Index` in `prefixSource`, or `nil` if no overlap.
    private static func overlapCutIndex(suffixSource: String, prefixSource: String) -> String.Index? {
        var leftCopy = suffixSource
        var rightCopy = prefixSource
        let asciiOverlap: Int = leftCopy.withUTF8 { leftBuf in
            rightCopy.withUTF8 { rightBuf in
                let maxBytes = min(leftBuf.count, rightBuf.count)
                guard maxBytes > 0,
                      let leftBase = leftBuf.baseAddress,
                      let rightBase = rightBuf.baseAddress else {
                    return 0
                }
                let leftStart = leftBuf.count - maxBytes
                guard isPureASCIISlice(rightBase, count: maxBytes),
                      isPureASCIISlice(leftBase.advanced(by: leftStart), count: maxBytes) else {
                    return -1
                }
                return withUnsafeTemporaryAllocation(of: Int32.self, capacity: maxBytes) { lps in
                    guard let lpsBase = lps.baseAddress else { return -1 }
                    lpsBase[0] = 0
                    var len = 0
                    var i = 1
                    while i < maxBytes {
                        if rightBase[i] == rightBase[len] {
                            len += 1
                            lpsBase[i] = Int32(len)
                            i += 1
                        } else if len > 0 {
                            len = Int(lpsBase[len - 1])
                        } else {
                            lpsBase[i] = 0
                            i += 1
                        }
                    }

                    var matched = 0
                    var li = leftStart
                    let leftCount = leftBuf.count
                    while li < leftCount {
                        let b = leftBase[li]
                        while matched > 0 && rightBase[matched] != b {
                            matched = Int(lpsBase[matched - 1])
                        }
                        if rightBase[matched] == b {
                            matched += 1
                            if matched == maxBytes && li + 1 < leftCount {
                                matched = Int(lpsBase[matched - 1])
                            }
                        }
                        li += 1
                    }
                    return matched
                }
            }
        }

        if asciiOverlap >= 0 {
            guard asciiOverlap > 0 else { return nil }
            return prefixSource.utf8.index(prefixSource.startIndex, offsetBy: asciiOverlap)
        }

        let right = Array(prefixSource)
        guard !right.isEmpty else { return nil }

        // Walk backward at most `right.count` Characters from the end of `suffixSource` (O(|incoming|), not O(|cumulative|)).
        let leftWindowStart = suffixSource.index(
            suffixSource.endIndex,
            offsetBy: -right.count,
            limitedBy: suffixSource.startIndex
        ) ?? suffixSource.startIndex
        let left = Array(suffixSource[leftWindowStart...])
        let maxLength = min(left.count, right.count)
        guard maxLength > 0 else { return nil }
        let leftStart = left.count - maxLength

        var lps = [Int](repeating: 0, count: maxLength)
        var len = 0
        var i = 1
        while i < maxLength {
            if right[i] == right[len] {
                len += 1
                lps[i] = len
                i += 1
            } else if len > 0 {
                len = lps[len - 1]
            } else {
                lps[i] = 0
                i += 1
            }
        }

        var matched = 0
        var li = leftStart
        while li < left.count {
            let ch = left[li]
            while matched > 0 && right[matched] != ch {
                matched = lps[matched - 1]
            }
            if right[matched] == ch {
                matched += 1
                if matched == maxLength && li + 1 < left.count {
                    matched = lps[matched - 1]
                }
            }
            li += 1
        }
        guard matched > 0 else { return nil }
        return prefixSource.index(prefixSource.startIndex, offsetBy: matched)
    }

    @inline(__always)
    private static func isPureASCIISlice(_ base: UnsafePointer<UInt8>, count: Int) -> Bool {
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

    private static func appendRespectingBoundary(_ base: String, _ incoming: String) -> String {
        guard let lastByte = base.utf8.last, let firstByte = incoming.utf8.first else {
            return base + incoming
        }
        if lastByte < 0x80 && firstByte < 0x80 {
            let lastIsWord = DictionaryScalarClassifier.isASCIIAlphanumeric(lastByte) || lastByte == 0x5F
            let firstIsWord = DictionaryScalarClassifier.isASCIIAlphanumeric(firstByte) || firstByte == 0x5F
            if lastIsWord && firstIsWord {
                // Verify neither boundary byte is followed/preceded by a combining scalar (only needed for ASCII-plus-combining).
                if let last = base.last, let first = incoming.first,
                   last.isASCIIWordLike && first.isASCIIWordLike {
                    return "\(base) \(incoming)"
                }
            }
            return base + incoming
        }
        return base + incoming
    }
}

private extension Character {
    var isASCIIWordLike: Bool {
        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else {
            return false
        }
        let v = scalar.value
        return v < 128 && (DictionaryScalarClassifier.isASCIIAlphanumeric(UInt8(v)) || v == 0x5F)
    }
}
