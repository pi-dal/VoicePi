import Foundation

// MARK: - Realtime Transcript Composer

/// Merges incremental ASR partial results into a coherent transcript.
/// Ported from macOS Sources/VoicePi/Core/Processing/RealtimeTranscriptComposer.swift.
enum RealtimeTranscriptComposer {
    static func merge(cumulative: String, incoming: String) -> String {
        let base = normalized(cumulative)
        let next = normalized(incoming)

        if base.isEmpty { return next }
        if next.isEmpty { return base }
        if base == next { return base }

        if next.hasPrefix(base) || next.contains(base) {
            return next
        }
        if base.hasPrefix(next) || base.contains(next) {
            return base
        }

        let overlap = overlapLength(suffixSource: base, prefixSource: next)
        if overlap > 0 {
            let cutIndex = next.index(next.startIndex, offsetBy: overlap)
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
            let trimmed = normalized(segment)
            guard !trimmed.isEmpty else { continue }
            if !result.isEmpty { result.append(" ") }
            result.append(trimmed)
        }
        return result
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// O(N + M) KMP prefix-function overlap between suffix of `suffixSource` and prefix of `prefixSource`.
    private static func overlapLength(suffixSource: String, prefixSource: String) -> Int {
        let right = Array(prefixSource)
        let leftAll = Array(suffixSource)
        let maxLength = min(leftAll.count, right.count)
        guard maxLength > 0 else { return 0 }

        let leftStart = leftAll.count - maxLength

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
        while li < leftAll.count {
            let ch = leftAll[li]
            while matched > 0 && right[matched] != ch {
                matched = lps[matched - 1]
            }
            if right[matched] == ch {
                matched += 1
                if matched == maxLength && li + 1 < leftAll.count {
                    matched = lps[matched - 1]
                }
            }
            li += 1
        }
        return matched
    }

    private static func appendRespectingBoundary(_ base: String, _ incoming: String) -> String {
        guard
            let last = base.last,
            let first = incoming.first
        else {
            return base + incoming
        }

        if last.isASCIIWordLike && first.isASCIIWordLike {
            return "\(base) \(incoming)"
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
        return (v >= 0x30 && v <= 0x39)
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || v == 0x5F
    }
}
