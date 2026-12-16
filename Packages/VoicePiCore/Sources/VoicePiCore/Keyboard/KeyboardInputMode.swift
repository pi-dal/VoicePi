import Foundation

// MARK: - Keyboard Input Mode

/// Active surface mode of the four-mode VoicePi iOS keyboard extension.
public enum KeyboardInputMode: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case chinesePinyin
    case english
    case greek
    case symbolsPrimary
    case symbolsMath

    /// True when the mode renders a typing letter layout (Chinese Pinyin, English, or Greek).
    public var isTypingMode: Bool {
        switch self {
        case .chinesePinyin, .english, .greek:
            return true
        case .symbolsPrimary, .symbolsMath:
            return false
        }
    }

    /// True when the mode renders a symbol page (`123` or `#+=`).
    public var isSymbolMode: Bool {
        switch self {
        case .symbolsPrimary, .symbolsMath:
            return true
        case .chinesePinyin, .english, .greek:
            return false
        }
    }

    /// True when the mode is one of the two primary language typing modes (`中` or `EN`).
    public var isPrimaryLanguageMode: Bool {
        self == .chinesePinyin || self == .english
    }
}

// MARK: - Keyboard Mode Controller

/// Deterministic value-type state machine managing transitions between Chinese Pinyin,
/// English QWERTY, Greek Phonetic/Alphabetical, Primary Symbols (`123`), and Math Symbols (`#+=`),
/// together with `KeyboardShiftMode` and optional single-char Greek auto-revert.
public struct KeyboardModeController: Equatable, Sendable {
    public private(set) var currentMode: KeyboardInputMode
    public private(set) var previousTypingMode: KeyboardInputMode
    public var shiftMode: KeyboardShiftMode
    public var autoRevertGreekAfterSingleChar: Bool

    /// Remembers the exact mode active right before entering `123` / `#+=`
    /// (which may be `.greek`), without clobbering `previousTypingMode` (`中` / `EN`).
    private var preSymbolMode: KeyboardInputMode?

    public init(
        initialMode: KeyboardInputMode = .chinesePinyin,
        shiftMode: KeyboardShiftMode = .off,
        autoRevertGreekAfterSingleChar: Bool = false
    ) {
        self.currentMode = initialMode
        self.previousTypingMode = initialMode.isPrimaryLanguageMode ? initialMode : .chinesePinyin
        self.shiftMode = shiftMode
        self.autoRevertGreekAfterSingleChar = autoRevertGreekAfterSingleChar
        self.preSymbolMode = nil
    }

    /// The underlying primary language (`chinesePinyin` or `english`), useful for selecting
    /// full-width vs half-width punctuation on the `123` symbol page.
    public var effectiveLanguageMode: KeyboardInputMode {
        currentMode.isPrimaryLanguageMode ? currentMode : previousTypingMode
    }

    /// Toggles between `.chinesePinyin` and `.english`.
    /// When invoked from `.greek` or a symbol page, switches to the alternate primary language
    /// relative to `previousTypingMode`.
    public mutating func toggleChineseEnglish() {
        let target: KeyboardInputMode
        switch currentMode {
        case .chinesePinyin:
            target = .english
        case .english:
            target = .chinesePinyin
        case .greek, .symbolsPrimary, .symbolsMath:
            target = previousTypingMode == .chinesePinyin ? .english : .chinesePinyin
        }
        currentMode = target
        previousTypingMode = target
        preSymbolMode = nil
        shiftMode = .off
    }

    /// Toggles Greek mode on/off, preserving `previousTypingMode` so leaving Greek returns
    /// directly to whichever primary language (`chinesePinyin` or `english`) was active before.
    public mutating func toggleGreek() {
        if currentMode == .greek {
            currentMode = previousTypingMode.isPrimaryLanguageMode ? previousTypingMode : .chinesePinyin
        } else {
            if currentMode.isPrimaryLanguageMode {
                previousTypingMode = currentMode
            }
            currentMode = .greek
        }
        preSymbolMode = nil
        shiftMode = .off
    }

    /// Enters the primary `123` symbols page while preserving the return destination.
    public mutating func enterSymbols() {
        if !currentMode.isSymbolMode {
            preSymbolMode = currentMode
            if currentMode.isPrimaryLanguageMode {
                previousTypingMode = currentMode
            }
        }
        currentMode = .symbolsPrimary
        shiftMode = .off
    }

    /// Toggles between `123` (`.symbolsPrimary`) and `#+=` (`.symbolsMath`).
    /// If called while outside symbol pages, enters `.symbolsMath` directly while preserving return mode.
    public mutating func toggleMathSymbols() {
        switch currentMode {
        case .symbolsPrimary:
            currentMode = .symbolsMath
        case .symbolsMath:
            currentMode = .symbolsPrimary
        case .chinesePinyin, .english, .greek:
            preSymbolMode = currentMode
            if currentMode.isPrimaryLanguageMode {
                previousTypingMode = currentMode
            }
            currentMode = .symbolsMath
        }
        shiftMode = .off
    }

    /// Exits `123` / `#+=` back to the mode that was active before entering symbols.
    public mutating func exitSymbols() {
        guard currentMode.isSymbolMode else { return }
        currentMode = preSymbolMode ?? previousTypingMode
        preSymbolMode = nil
        shiftMode = .off
    }

    /// Advances `shiftMode` (`.off` -> `.shifted` -> `.capsLocked` -> `.off`).
    public mutating func handleShiftTap() {
        shiftMode.handleShiftTap()
    }

    /// Updates transient state after a letter key is tapped:
    /// - Drops single `.shifted` back to `.off` (preserving `.capsLocked`).
    /// - When in `.greek` and `autoRevertGreekAfterSingleChar == true`, automatically returns
    ///   to `previousTypingMode`.
    public mutating func handleLetterTyped() {
        shiftMode.handleLetterPress()
        if currentMode == .greek && autoRevertGreekAfterSingleChar {
            currentMode = previousTypingMode.isPrimaryLanguageMode ? previousTypingMode : .chinesePinyin
            shiftMode = .off
        }
    }
}
