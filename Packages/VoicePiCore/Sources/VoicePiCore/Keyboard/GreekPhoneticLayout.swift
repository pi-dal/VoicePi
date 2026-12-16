import Foundation

// MARK: - Greek Key Spec

/// Single keycap specification for the Greek keyboard mode.
public struct GreekKeySpec: Equatable, Hashable, Sendable {
    public let lowercase: String
    public let uppercase: String
    public let latinHint: String?

    public init(lowercase: String, uppercase: String, latinHint: String? = nil) {
        self.lowercase = lowercase
        self.uppercase = uppercase
        self.latinHint = latinHint
    }

    /// Primary glyph emitted when tapped in the given shift state.
    public func glyph(shifted: Bool) -> String {
        shifted ? uppercase : lowercase
    }

    /// Subtle top-right corner hint showing the alternate-case glyph.
    public func secondaryHint(shifted: Bool) -> String {
        shifted ? lowercase : uppercase
    }
}

// MARK: - Greek Phonetic & Alphabetical Layouts

/// Canonical key layouts and math quick bar for the VoicePi Greek keyboard mode.
public enum GreekPhoneticLayout {
    /// Exact 26-key Phonetic QWERTY arrangement (10 / 9 / 7 rows):
    /// - Row 1: θ ω ε ρ τ ψ υ ι ο π  (Shift: Θ Ω Ε Ρ Τ Ψ Υ Ι Ο Π)
    /// - Row 2: α σ δ φ γ η ξ κ λ    (Shift: Α Σ Δ Φ Γ Η Ξ Κ Λ)
    /// - Row 3: ζ χ ς ∂ β ν μ        (Shift: Ζ Χ ∑ ∇ Β Ν Μ)
    public static let phoneticRows: [[GreekKeySpec]] = [
        [
            GreekKeySpec(lowercase: "θ", uppercase: "Θ", latinHint: "Q"),
            GreekKeySpec(lowercase: "ω", uppercase: "Ω", latinHint: "W"),
            GreekKeySpec(lowercase: "ε", uppercase: "Ε", latinHint: "E"),
            GreekKeySpec(lowercase: "ρ", uppercase: "Ρ", latinHint: "R"),
            GreekKeySpec(lowercase: "τ", uppercase: "Τ", latinHint: "T"),
            GreekKeySpec(lowercase: "ψ", uppercase: "Ψ", latinHint: "Y"),
            GreekKeySpec(lowercase: "υ", uppercase: "Υ", latinHint: "U"),
            GreekKeySpec(lowercase: "ι", uppercase: "Ι", latinHint: "I"),
            GreekKeySpec(lowercase: "ο", uppercase: "Ο", latinHint: "O"),
            GreekKeySpec(lowercase: "π", uppercase: "Π", latinHint: "P"),
        ],
        [
            GreekKeySpec(lowercase: "α", uppercase: "Α", latinHint: "A"),
            GreekKeySpec(lowercase: "σ", uppercase: "Σ", latinHint: "S"),
            GreekKeySpec(lowercase: "δ", uppercase: "Δ", latinHint: "D"),
            GreekKeySpec(lowercase: "φ", uppercase: "Φ", latinHint: "F"),
            GreekKeySpec(lowercase: "γ", uppercase: "Γ", latinHint: "G"),
            GreekKeySpec(lowercase: "η", uppercase: "Η", latinHint: "H"),
            GreekKeySpec(lowercase: "ξ", uppercase: "Ξ", latinHint: "J"),
            GreekKeySpec(lowercase: "κ", uppercase: "Κ", latinHint: "K"),
            GreekKeySpec(lowercase: "λ", uppercase: "Λ", latinHint: "L"),
        ],
        [
            GreekKeySpec(lowercase: "ζ", uppercase: "Ζ", latinHint: "Z"),
            GreekKeySpec(lowercase: "χ", uppercase: "Χ", latinHint: "X"),
            GreekKeySpec(lowercase: "ς", uppercase: "\u{2211}", latinHint: "C"), // ς -> ∑ (N-ary summation)
            GreekKeySpec(lowercase: "\u{2202}", uppercase: "\u{2207}", latinHint: "V"), // ∂ -> ∇
            GreekKeySpec(lowercase: "β", uppercase: "Β", latinHint: "B"),
            GreekKeySpec(lowercase: "ν", uppercase: "Ν", latinHint: "N"),
            GreekKeySpec(lowercase: "μ", uppercase: "Μ", latinHint: "M"),
        ],
    ]

    /// Optional 3×8 Greek alphabetical arrangement (`α..θ`, `ι..π`, `ρ..ω`).
    public static let alphabeticalRows: [[GreekKeySpec]] = [
        [
            GreekKeySpec(lowercase: "α", uppercase: "Α"),
            GreekKeySpec(lowercase: "β", uppercase: "Β"),
            GreekKeySpec(lowercase: "γ", uppercase: "Γ"),
            GreekKeySpec(lowercase: "δ", uppercase: "Δ"),
            GreekKeySpec(lowercase: "ε", uppercase: "Ε"),
            GreekKeySpec(lowercase: "ζ", uppercase: "Ζ"),
            GreekKeySpec(lowercase: "η", uppercase: "Η"),
            GreekKeySpec(lowercase: "θ", uppercase: "Θ"),
        ],
        [
            GreekKeySpec(lowercase: "ι", uppercase: "Ι"),
            GreekKeySpec(lowercase: "κ", uppercase: "Κ"),
            GreekKeySpec(lowercase: "λ", uppercase: "Λ"),
            GreekKeySpec(lowercase: "μ", uppercase: "Μ"),
            GreekKeySpec(lowercase: "ν", uppercase: "Ν"),
            GreekKeySpec(lowercase: "ξ", uppercase: "Ξ"),
            GreekKeySpec(lowercase: "ο", uppercase: "Ο"),
            GreekKeySpec(lowercase: "π", uppercase: "Π"),
        ],
        [
            GreekKeySpec(lowercase: "ρ", uppercase: "Ρ"),
            GreekKeySpec(lowercase: "σ", uppercase: "Σ"),
            GreekKeySpec(lowercase: "τ", uppercase: "Τ"),
            GreekKeySpec(lowercase: "υ", uppercase: "Υ"),
            GreekKeySpec(lowercase: "φ", uppercase: "Φ"),
            GreekKeySpec(lowercase: "χ", uppercase: "Χ"),
            GreekKeySpec(lowercase: "ψ", uppercase: "Ψ"),
            GreekKeySpec(lowercase: "ω", uppercase: "Ω"),
        ],
    ]

    /// Returns the row matrix for the selected `GreekLayoutStyle`.
    public static func rows(for style: GreekLayoutStyle) -> [[GreekKeySpec]] {
        switch style {
        case .phoneticQWERTY:
            return phoneticRows
        case .alphabetical:
            return alphabeticalRows
        }
    }

    /// 7 high-frequency mathematical operators pinned to the 48pt top bar in Greek mode.
    public static let mathQuickBar: [String] = [
        "±", "≈", "≠", "≤", "≥", "→", "∞",
    ]

    /// Scientific and mathematical operators available on the `#+=` secondary symbol page.
    public static let secondaryMathSymbols: [String] = [
        "×", "÷", "∞", "∂", "∇", "∫", "∑", "∏",
        "√", "∝", "∈", "∉", "⊂", "⊆", "∪", "∩",
        "²", "³", "⁻¹", "→", "↔", "⇒", "⇔",
    ]
}

// MARK: - Greek Name Shortcuts

/// Single Greek letter name shortcut entry (`"lambda"` -> `λ` / `Λ`).
public struct GreekLetterShortcut: Equatable, Hashable, Sendable {
    public let name: String
    public let lowercase: String
    public let uppercase: String

    public init(name: String, lowercase: String, uppercase: String) {
        self.name = name
        self.lowercase = lowercase
        self.uppercase = uppercase
    }
}

/// Maps all 24 canonical Greek letter names (`alpha`..`omega`) to lowercase and uppercase
/// Greek candidates for inline insertion in Chinese Pinyin and English QWERTY modes.
public enum GreekNameShortcuts {
    public static let all: [GreekLetterShortcut] = [
        GreekLetterShortcut(name: "alpha", lowercase: "α", uppercase: "Α"),
        GreekLetterShortcut(name: "beta", lowercase: "β", uppercase: "Β"),
        GreekLetterShortcut(name: "gamma", lowercase: "γ", uppercase: "Γ"),
        GreekLetterShortcut(name: "delta", lowercase: "δ", uppercase: "Δ"),
        GreekLetterShortcut(name: "epsilon", lowercase: "ε", uppercase: "Ε"),
        GreekLetterShortcut(name: "zeta", lowercase: "ζ", uppercase: "Ζ"),
        GreekLetterShortcut(name: "eta", lowercase: "η", uppercase: "Η"),
        GreekLetterShortcut(name: "theta", lowercase: "θ", uppercase: "Θ"),
        GreekLetterShortcut(name: "iota", lowercase: "ι", uppercase: "Ι"),
        GreekLetterShortcut(name: "kappa", lowercase: "κ", uppercase: "Κ"),
        GreekLetterShortcut(name: "lambda", lowercase: "λ", uppercase: "Λ"),
        GreekLetterShortcut(name: "mu", lowercase: "μ", uppercase: "Μ"),
        GreekLetterShortcut(name: "nu", lowercase: "ν", uppercase: "Ν"),
        GreekLetterShortcut(name: "xi", lowercase: "ξ", uppercase: "Ξ"),
        GreekLetterShortcut(name: "omicron", lowercase: "ο", uppercase: "Ο"),
        GreekLetterShortcut(name: "pi", lowercase: "π", uppercase: "Π"),
        GreekLetterShortcut(name: "rho", lowercase: "ρ", uppercase: "Ρ"),
        GreekLetterShortcut(name: "sigma", lowercase: "σ", uppercase: "Σ"),
        GreekLetterShortcut(name: "tau", lowercase: "τ", uppercase: "Τ"),
        GreekLetterShortcut(name: "upsilon", lowercase: "υ", uppercase: "Υ"),
        GreekLetterShortcut(name: "phi", lowercase: "φ", uppercase: "Φ"),
        GreekLetterShortcut(name: "chi", lowercase: "χ", uppercase: "Χ"),
        GreekLetterShortcut(name: "psi", lowercase: "ψ", uppercase: "Ψ"),
        GreekLetterShortcut(name: "omega", lowercase: "ω", uppercase: "Ω"),
    ]

    private static let lookupTable: [String: GreekLetterShortcut] = {
        var table = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
        // Common alternate spelling for lambda.
        if let lambda = table["lambda"] {
            table["lamda"] = lambda
        }
        return table
    }()

    /// Case-insensitive lookup for a Greek letter name (e.g. `"alpha"`, `"Lambda"`, `"OMEGA"`).
    public static func lookup(_ input: String) -> GreekLetterShortcut? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lookupTable[trimmed.lowercased()]
    }

    /// Returns ordered Greek glyph candidates for `input`.
    /// Lowercase input yields `[lowercase, uppercase]`; capitalized input yields `[uppercase, lowercase]`.
    public static func candidates(for input: String) -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = lookup(trimmed) else { return [] }
        if let first = trimmed.first, first.isUppercase {
            return [match.uppercase, match.lowercase]
        }
        return [match.lowercase, match.uppercase]
    }
}
