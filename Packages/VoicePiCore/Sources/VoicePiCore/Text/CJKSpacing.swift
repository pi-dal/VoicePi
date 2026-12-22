import Foundation

/// Deterministic spacing between adjacent CJK characters and Western letters/digits.
///
/// Rules:
/// - Inserts a single ASCII space only where a CJK character touches a Western token.
/// - Idempotent: never doubles spaces and leaves already-spaced text untouched.
/// - Never pads punctuation, quotes, parentheses, or backticks.
/// - Treats `+`, `#`, `%` immediately following a Western letter/digit as part of that token
///   (`C++语言` -> `C++ 语言`, `100%的` -> `100% 的`), while leaving standalone `#话题#很好` untouched.
/// - Preserves combining marks / variation selectors with their base character (`Cafe\u{0301}很好` -> `Cafe\u{0301} 很好`).
/// - Leaves Hangul and full-width Latin/digits unchanged.
public enum CJKSpacing {
    public static func apply(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > 1, scalars.contains(where: isCJK) else {
            return text
        }

        var output = String.UnicodeScalarView()
        output.reserveCapacity(scalars.count + 8)
        output.append(scalars[0])

        for index in 1..<scalars.count {
            let current = scalars[index]
            if !isMark(current), let previousBase = baseIndex(before: index, in: scalars) {
                if isCJK(scalars[previousBase]) && isWestern(current) {
                    output.append(" ")
                } else if isCJK(current) && endsWesternToken(at: previousBase, in: scalars) {
                    output.append(" ")
                }
            }
            output.append(current)
        }

        return String(output)
    }

    private static func baseIndex(before index: Int, in scalars: [Unicode.Scalar]) -> Int? {
        var cursor = index - 1
        while cursor >= 0, isMark(scalars[cursor]) {
            cursor -= 1
        }
        return cursor >= 0 ? cursor : nil
    }

    private static func endsWesternToken(at index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        if isWestern(scalars[index]) {
            return true
        }
        guard isTokenSuffix(scalars[index]) else {
            return false
        }
        var cursor = index
        while cursor >= 0, isTokenSuffix(scalars[cursor]) || isMark(scalars[cursor]) {
            cursor -= 1
        }
        return cursor >= 0 && isWestern(scalars[cursor])
    }

    private static func isTokenSuffix(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "+" || scalar == "#" || scalar == "%"
    }

    public static func isWestern(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            return true
        case 0xD7, 0xF7:
            return false
        case 0xC0...0x24F:
            return true
        case 0x370...0x3FF, 0x400...0x4FF:
            return scalar.properties.isAlphabetic
        default:
            return false
        }
    }

    public static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2E80...0x2EFF,
             0x2F00...0x2FDF,
             0x3005, 0x3007,
             0x3041...0x3096,
             0x309D...0x309F,
             0x30A1...0x30FA,
             0x30FC...0x30FF,
             0x3105...0x312F,
             0x31A0...0x31BF,
             0x31F0...0x31FF,
             0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0x20000...0x323AF:
            return true
        default:
            return false
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x300...0x36F,
             0x1AB0...0x1AFF,
             0x1DC0...0x1DFF,
             0x20D0...0x20FF,
             0xFE00...0xFE0F,
             0xFE20...0xFE2F,
             0xE0100...0xE01EF:
            return true
        default:
            return false
        }
    }
}
