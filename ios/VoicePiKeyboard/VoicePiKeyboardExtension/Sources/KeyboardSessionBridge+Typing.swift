import Foundation
import UIKit
import VoicePiCore

// MARK: - Supporting Presentation Models

/// Short-lived banner surfaced in the 48pt top bar immediately after a voice commit,
/// offering one-tap Undo and Revert-to-Raw during `postCommitUndoWindowSeconds` (default 5s).
struct PostCommitUndoBanner: Equatable, Sendable {
    let sequenceID: UInt64
    let insertedLength: Int
    let rawText: String
    let finalText: String

    var canRevertToRaw: Bool {
        let trimmedRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedRaw.isEmpty && rawText != finalText
    }
}

/// Inline status notice rendered inside the keyboard top bar without changing keyboard height.
enum KeyboardInlineNotice: Equatable, Sendable {
    case fullAccessRequired
    case coldStartHint
    case info(String)

    var message: String {
        switch self {
        case .fullAccessRequired:
            return "请开启「允许完全访问」以使用跨进程语音"
        case .coldStartHint:
            return "正在唤醒后台保活，也可从控制中心一键开启"
        case .info(let text):
            return text
        }
    }

    var isWarning: Bool {
        self == .fullAccessRequired
    }
}

/// Active profile slot displayed in the voice overlay 5-slot rail and idle status bar.
struct ActiveProfileSlot: Identifiable, Equatable, Sendable {
    let index: Int
    let profile: PromptProfile

    var id: String { profile.id }
}

// MARK: - Four-Mode Typing, Pinyin Engine & Candidate Logic

extension KeyboardSessionBridge {

    // MARK: - Typing Actions

    func handleCharacterTap(_ rawChar: String) {
        triggerLightHaptic()
        clearPostCommitBanner()
        clearInlineNotice()
        lastSpaceTapTime = nil

        switch modeController.currentMode {
        case .chinesePinyin:
            composingBuffer.append(rawChar.lowercased())
            refreshPinyinCandidates()
            notifyHeightChangeIfNeeded()

        case .english:
            let output = modeController.shiftMode.shouldUppercaseLetters
                ? rawChar.uppercased()
                : rawChar.lowercased()
            onInsertText?(output)
            modeController.handleLetterTyped()
            if output.allSatisfy(\.isASCII) && output.allSatisfy(\.isLetter) {
                englishComposingWord.append(output)
                refreshEnglishCandidates()
            } else {
                clearEnglishCandidates()
            }

        case .greek:
            onInsertText?(rawChar)
            modeController.handleLetterTyped()
            clearEnglishCandidates()

        case .symbolsPrimary, .symbolsMath:
            onInsertText?(rawChar)
            clearEnglishCandidates()
        }
    }

    func handleMathOperatorTap(_ symbol: String) {
        triggerLightHaptic()
        clearPostCommitBanner()
        lastSpaceTapTime = nil
        onInsertText?(symbol)
    }

    func handlePinyinSeparatorTap() {
        triggerLightHaptic()
        clearPostCommitBanner()
        lastSpaceTapTime = nil

        guard modeController.currentMode == .chinesePinyin else { return }
        if composingBuffer.isEmpty {
            onInsertText?("，")
        } else if !composingBuffer.hasSuffix("'") {
            composingBuffer.append("'")
            refreshPinyinCandidates()
        }
    }

    func handleCandidateTap(_ candidate: KeyboardCandidate) {
        triggerLightHaptic()
        clearPostCommitBanner()
        lastSpaceTapTime = nil

        switch modeController.currentMode {
        case .chinesePinyin:
            let consumedPrefix = String(
                composingBuffer.prefix(min(candidate.consumedPinyinLength, composingBuffer.count))
            )
            onInsertText?(candidate.text)

            let dropCount = min(candidate.consumedPinyinLength, composingBuffer.count)
            composingBuffer.removeFirst(dropCount)
            while composingBuffer.first == "'" {
                composingBuffer.removeFirst()
            }

            if !candidate.isRawLatin && candidate.badge != .greek && candidate.text.count >= 2 {
                boostUserLexicon(phrase: candidate.text, fallbackPinyin: consumedPrefix)
            }

            if composingBuffer.isEmpty {
                candidates = []
            } else {
                refreshPinyinCandidates()
            }
            notifyHeightChangeIfNeeded()

        case .english:
            if !englishComposingWord.isEmpty {
                onDeleteBackward?(englishComposingWord.count)
            }
            onInsertText?(candidate.text)
            clearEnglishCandidates()

        case .greek, .symbolsPrimary, .symbolsMath:
            onInsertText?(candidate.text)
        }
    }

    func handleSpaceTap() {
        triggerLightHaptic()
        clearPostCommitBanner()

        if modeController.currentMode == .chinesePinyin && !composingBuffer.isEmpty {
            if let top = candidates.first {
                handleCandidateTap(top)
            } else {
                flushComposingBufferIfNeeded()
            }
            lastSpaceTapTime = nil
            return
        }

        if modeController.currentMode == .english {
            let now = Date().timeIntervalSince1970
            if let previous = lastSpaceTapTime,
               (now - previous) <= Self.doubleSpaceWindowSeconds,
               shouldInsertDoubleSpacePeriod() {
                onDeleteBackward?(1)
                onInsertText?(". ")
                lastSpaceTapTime = nil
                clearEnglishCandidates()
                return
            }
            lastSpaceTapTime = now
            onInsertText?(" ")
            clearEnglishCandidates()
            return
        }

        lastSpaceTapTime = nil
        onInsertText?(" ")
    }

    func handleDeleteBackward(playHaptic: Bool = true) {
        if playHaptic {
            triggerLightHaptic()
        }
        clearPostCommitBanner()
        lastSpaceTapTime = nil

        if modeController.currentMode == .chinesePinyin && !composingBuffer.isEmpty {
            composingBuffer.removeLast()
            if composingBuffer.isEmpty {
                candidates = []
            } else {
                refreshPinyinCandidates()
            }
            notifyHeightChangeIfNeeded()
            return
        }

        onDeleteBackward?(1)

        if modeController.currentMode == .english {
            if !englishComposingWord.isEmpty {
                englishComposingWord.removeLast()
                refreshEnglishCandidates()
            } else {
                syncEnglishWordFromDocument()
            }
        }
    }

    func handleReturnTap() {
        triggerLightHaptic()
        clearPostCommitBanner()
        lastSpaceTapTime = nil

        if modeController.currentMode == .chinesePinyin && !composingBuffer.isEmpty {
            flushComposingBufferIfNeeded()
            return
        }

        clearEnglishCandidates()
        onInsertText?("\n")
    }

    // MARK: - Mode Switching

    func handleShiftTap() {
        triggerLightHaptic()
        modeController.handleShiftTap()
    }

    func toggleChineseEnglish() {
        triggerLightHaptic()
        flushComposingBufferIfNeeded()
        clearEnglishCandidates()
        lastSpaceTapTime = nil
        modeController.toggleChineseEnglish()
        notifyHeightChangeIfNeeded()
    }

    func toggleGreek() {
        triggerLightHaptic()
        flushComposingBufferIfNeeded()
        clearEnglishCandidates()
        lastSpaceTapTime = nil
        modeController.toggleGreek()
        notifyHeightChangeIfNeeded()
    }

    func toggleSymbols() {
        triggerLightHaptic()
        flushComposingBufferIfNeeded()
        clearEnglishCandidates()
        lastSpaceTapTime = nil
        if modeController.currentMode.isSymbolMode {
            modeController.exitSymbols()
        } else {
            modeController.enterSymbols()
        }
        notifyHeightChangeIfNeeded()
    }

    func toggleMathSymbols() {
        triggerLightHaptic()
        lastSpaceTapTime = nil
        modeController.toggleMathSymbols()
    }

    func advanceToNextInputMode() {
        triggerLightHaptic()
        flushComposingBufferIfNeeded()
        onAdvanceInputMode?()
    }

    // MARK: - Host Document Context Updates

    func handleHostTextContextChanged(returnKeyType: UIReturnKeyType) {
        self.returnKeyType = returnKeyType
        if modeController.currentMode == .english {
            syncEnglishWordFromDocument()
        }
    }

    // MARK: - Pinyin, English & Lexicon Engine Helpers

    func ensurePinyinEngineLoaded() -> PinyinCandidateEngine {
        if let pinyinEngine {
            return pinyinEngine
        }

        if let resourceURL = Bundle.main.url(forResource: "pinyin_compact", withExtension: "json"),
           let data = try? Data(contentsOf: resourceURL),
           let loaded = try? PinyinCandidateEngine.fromJSONData(data) {
            pinyinEngine = loaded
            return loaded
        }

        let fallback = PinyinCandidateEngine(phraseTable: [
            "ni hao": ["你好"],
            "wo": ["我"],
            "ni": ["你"],
            "de": ["的", "地", "得"],
            "shi": ["是", "时", "事"],
            "hou tai bao huo": ["后台保活"],
        ])
        pinyinEngine = fallback
        return fallback
    }

    func refreshPinyinCandidates() {
        guard !composingBuffer.isEmpty else {
            candidates = []
            return
        }
        let engine = ensurePinyinEngineLoaded()
        candidates = engine.candidates(
            for: composingBuffer,
            lexiconEntries: lexiconEntries,
            lexiconBoostingEnabled: preferences.lexiconBoostingEnabled,
            limit: 20
        )
    }

    func flushComposingBufferIfNeeded() {
        guard !composingBuffer.isEmpty else { return }
        let raw = composingBuffer
        composingBuffer = ""
        candidates = []
        onInsertText?(raw)
        notifyHeightChangeIfNeeded()
    }

    private func refreshEnglishCandidates() {
        let word = englishComposingWord
        guard !word.isEmpty else {
            candidates = []
            return
        }

        let nsWord = word as NSString
        let range = NSRange(location: 0, length: nsWord.length)
        let completions = textChecker.completions(
            forPartialWordRange: range,
            in: word,
            language: "en_US"
        ) ?? []

        var suggestions = Array(completions.prefix(6))
        if suggestions.isEmpty && word.count >= 3 {
            let misspelled = textChecker.rangeOfMisspelledWord(
                in: word,
                range: range,
                startingAt: 0,
                wrap: false,
                language: "en_US"
            )
            if misspelled.location != NSNotFound,
               let guesses = textChecker.guesses(forWordRange: misspelled, in: word, language: "en_US") {
                suggestions = Array(guesses.prefix(4))
            }
        }

        candidates = PinyinCandidateEngine.englishCandidates(
            for: word,
            spellCompletions: suggestions,
            limit: 8
        )
    }

    private func syncEnglishWordFromDocument() {
        guard let before = documentContextBeforeInput?(), !before.isEmpty else {
            clearEnglishCandidates()
            return
        }
        var scalars: [Character] = []
        for ch in before.reversed() {
            if ch.isASCII && ch.isLetter {
                scalars.append(ch)
                if scalars.count >= 32 { break }
            } else {
                break
            }
        }
        if scalars.isEmpty {
            clearEnglishCandidates()
        } else {
            englishComposingWord = String(scalars.reversed())
            refreshEnglishCandidates()
        }
    }

    private func clearEnglishCandidates() {
        englishComposingWord = ""
        if modeController.currentMode != .chinesePinyin {
            candidates = []
        }
    }

    private func shouldInsertDoubleSpacePeriod() -> Bool {
        guard let context = documentContextBeforeInput?(), context.count >= 2 else {
            return false
        }
        guard context.last == " " else { return false }
        let previousChar = context[context.index(before: context.index(before: context.endIndex))]
        return previousChar.isLetter || previousChar.isNumber
    }

    private func boostUserLexicon(phrase: String, fallbackPinyin: String) {
        let pinyinKey = PhrasePinyinConverter.phraseToPinyinKey(phrase)
            ?? PinyinSegmenter.spacedKey(for: fallbackPinyin)
        guard !pinyinKey.isEmpty else { return }

        let now = Date()
        if let index = lexiconEntries.firstIndex(where: { $0.phrase == phrase && $0.source == .userHistory }) {
            lexiconEntries[index].frequency += 1
            lexiconEntries[index].lastUsed = now
        } else {
            lexiconEntries.append(
                SharedLexiconEntry(
                    phrase: phrase,
                    pinyin: pinyinKey,
                    source: .userHistory,
                    frequency: 1,
                    lastUsed: now
                )
            )
        }

        let updatedUserEntries = lexiconEntries
            .filter { $0.source == .userHistory }
            .sorted { lhs, rhs in
                if lhs.frequency != rhs.frequency { return lhs.frequency > rhs.frequency }
                return lhs.lastUsed > rhs.lastUsed
            }
            .prefix(Self.maxUserHistoryEntries)
        let entriesToPersist = Array(updatedUserEntries)
        let store = lexiconStore

        Task.detached(priority: .utility) {
            store.replaceSource(.userHistory, with: entriesToPersist)
        }
    }
}
