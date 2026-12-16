import SwiftUI
import VoicePiCore

/// Four-row tactile typing grid for Chinese Pinyin, English QWERTY, Greek (Phonetic QWERTY
/// and Alphabetical), Primary Symbols (`123`), and Scientific Math Symbols (`#+=`).
///
/// Enforces relaxed Face ID zero-double-chin geometry:
/// - 4 rows × 46pt key height + 10pt vertical row gaps + 16pt top/bottom padding = 230pt
/// - Adaptive Row 4: 5 spacious keys on Face ID (`needsInputModeSwitchKey == false`),
///   or 6 keys inserting a 38pt `🌐` Globe key beside `123` on non-Face ID devices.
struct KeyboardKeyGridView: View {
    let bridge: KeyboardSessionBridge

    private static let qwertyRow1 = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
    private static let qwertyRow2 = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
    private static let qwertyRow3 = ["z", "x", "c", "v", "b", "n", "m"]

    private static let digitRow = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    private static let zhSymbolsRow2 = ["，", "。", "？", "！", "：", "；", "“", "”", "（", "）"]
    private static let enSymbolsRow2 = ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]
    private static let zhSymbolsRow3 = ["、", "—", "…", "《", "》", "·", "~"]
    private static let enSymbolsRow3 = [".", ",", "?", "!", "'", "_", "#"]

    var body: some View {
        VStack(spacing: VoicePiTheme.Layout.keyboardRowSpacing) {
            switch bridge.modeController.currentMode {
            case .chinesePinyin:
                chinesePinyinRows
            case .english:
                englishQwertyRows
            case .greek:
                greekRows
            case .symbolsPrimary:
                primarySymbolRows
            case .symbolsMath:
                mathSymbolRows
            }

            bottomControlRow
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Chinese Pinyin Rows

    @ViewBuilder
    private var chinesePinyinRows: some View {
        letterRow(Self.qwertyRow1, uppercased: false)
        letterRow(Self.qwertyRow2, uppercased: false)
            .padding(.horizontal, 18)

        HStack(spacing: 5.5) {
            KeycapButton(
                title: bridge.composingBuffer.isEmpty ? "，" : "分词",
                style: .alt,
                accessibilityLabel: bridge.composingBuffer.isEmpty ? "中文逗号" : "插入拼音分词符",
                action: bridge.handlePinyinSeparatorTap
            )
            .frame(width: 46)

            ForEach(Self.qwertyRow3, id: \.self) { key in
                KeycapButton(title: key, style: .character) {
                    bridge.handleCharacterTap(key)
                }
            }

            RepeatDeleteKeyView { playHaptic in
                bridge.handleDeleteBackward(playHaptic: playHaptic)
            }
            .frame(width: 46)
        }
    }

    // MARK: - English QWERTY Rows

    @ViewBuilder
    private var englishQwertyRows: some View {
        let shifted = bridge.modeController.shiftMode.shouldUppercaseLetters
        letterRow(Self.qwertyRow1, uppercased: shifted)
        letterRow(Self.qwertyRow2, uppercased: shifted)
            .padding(.horizontal, 18)

        HStack(spacing: 5.5) {
            shiftKeyButton
                .frame(width: 46)

            ForEach(Self.qwertyRow3, id: \.self) { key in
                let display = shifted ? key.uppercased() : key
                KeycapButton(title: display, style: .character) {
                    bridge.handleCharacterTap(key)
                }
            }

            RepeatDeleteKeyView { playHaptic in
                bridge.handleDeleteBackward(playHaptic: playHaptic)
            }
            .frame(width: 46)
        }
    }

    // MARK: - Greek Phonetic QWERTY & Alphabetical Rows

    @ViewBuilder
    private var greekRows: some View {
        let style = bridge.preferences.greekLayoutStyle
        let rows = GreekPhoneticLayout.rows(for: style)
        let shifted = bridge.modeController.shiftMode.shouldUppercaseLetters

        if rows.count == 3 {
            if style == .phoneticQWERTY {
                greekRow(rows[0], shifted: shifted, spacing: 5.5)
                greekRow(rows[1], shifted: shifted, spacing: 5.5)
                    .padding(.horizontal, 18)

                HStack(spacing: 5.5) {
                    shiftKeyButton
                        .frame(width: 46)

                    ForEach(rows[2], id: \.lowercase) { spec in
                        greekKeyButton(spec, shifted: shifted)
                    }

                    RepeatDeleteKeyView { playHaptic in
                        bridge.handleDeleteBackward(playHaptic: playHaptic)
                    }
                    .frame(width: 46)
                }
            } else {
                greekRow(rows[0], shifted: shifted, spacing: 6)
                greekRow(rows[1], shifted: shifted, spacing: 6)

                HStack(spacing: 4.5) {
                    shiftKeyButton
                        .frame(width: 42)

                    ForEach(rows[2], id: \.lowercase) { spec in
                        greekKeyButton(spec, shifted: shifted)
                    }

                    RepeatDeleteKeyView { playHaptic in
                        bridge.handleDeleteBackward(playHaptic: playHaptic)
                    }
                    .frame(width: 42)
                }
            }
        }
    }

    // MARK: - Primary Symbols (`123`)

    @ViewBuilder
    private var primarySymbolRows: some View {
        let isChinese = bridge.isChineseLayoutActive
        let row2 = isChinese ? Self.zhSymbolsRow2 : Self.enSymbolsRow2
        let row3 = isChinese ? Self.zhSymbolsRow3 : Self.enSymbolsRow3

        symbolRow(Self.digitRow, spacing: 5.5)
        symbolRow(row2, spacing: 5.5)

        HStack(spacing: 5.5) {
            KeycapButton(title: "#+=", style: .alt, accessibilityLabel: "切换到数学与科研符号") {
                bridge.toggleMathSymbols()
            }
            .frame(width: 50)

            ForEach(row3, id: \.self) { symbol in
                KeycapButton(title: symbol, style: .character) {
                    bridge.handleCharacterTap(symbol)
                }
            }

            RepeatDeleteKeyView { playHaptic in
                bridge.handleDeleteBackward(playHaptic: playHaptic)
            }
            .frame(width: 46)
        }
    }

    // MARK: - Scientific & Mathematical Symbols (`#+=`)

    @ViewBuilder
    private var mathSymbolRows: some View {
        let all = GreekPhoneticLayout.secondaryMathSymbols
        let row1 = Array(all.prefix(8))
        let row2 = Array(all.dropFirst(8).prefix(8))
        let row3 = Array(all.dropFirst(16))

        symbolRow(row1, spacing: 6)
        symbolRow(row2, spacing: 6)

        HStack(spacing: 5.5) {
            KeycapButton(title: "123", style: .alt, accessibilityLabel: "返回数字与常用标点") {
                bridge.toggleMathSymbols()
            }
            .frame(width: 50)

            ForEach(row3, id: \.self) { symbol in
                KeycapButton(title: symbol, style: .character) {
                    bridge.handleCharacterTap(symbol)
                }
            }

            RepeatDeleteKeyView { playHaptic in
                bridge.handleDeleteBackward(playHaptic: playHaptic)
            }
            .frame(width: 46)
        }
    }

    // MARK: - Adaptive Row 4 (5-Key Face ID / 6-Key Non-Face ID)

    private var bottomControlRow: some View {
        let showGlobe = bridge.needsInputModeSwitchKey
        let mode = bridge.modeController.currentMode

        let symbolsLabel = mode.isSymbolMode ? "返回" : "123"
        let langLabel: String = {
            switch mode {
            case .chinesePinyin:
                return "中"
            case .english:
                return "EN"
            case .greek, .symbolsPrimary, .symbolsMath:
                return "中/EN"
            }
        }()
        let spaceLabel = bridge.isChineseLayoutActive ? "空格" : "space"

        return HStack(spacing: showGlobe ? 5 : 6) {
            KeycapButton(
                title: symbolsLabel,
                style: mode.isSymbolMode ? .langActive : .alt,
                accessibilityLabel: mode.isSymbolMode ? "返回打字键盘" : "数字与符号"
            ) {
                bridge.toggleSymbols()
            }
            .frame(width: showGlobe ? 44 : 52)

            if showGlobe {
                SystemGlobeKeyView(
                    onAttachTarget: bridge.onAttachInputModeListTarget,
                    fallbackTap: bridge.advanceToNextInputMode
                )
                .frame(width: 38, height: VoicePiTheme.Layout.keyboardKeyHeight)
                .shadow(
                    color: VoicePiTheme.Shadow.keyColor,
                    radius: VoicePiTheme.Shadow.keyRadius,
                    x: 0,
                    y: VoicePiTheme.Shadow.keyY
                )
            }

            KeycapButton(
                title: langLabel,
                style: mode.isPrimaryLanguageMode ? .langActive : .alt,
                accessibilityLabel: "切换中文拼音与英文键盘"
            ) {
                bridge.toggleChineseEnglish()
            }
            .frame(width: showGlobe ? 50 : 58)

            KeycapButton(
                title: "α",
                style: mode == .greek ? .langActive : .alt,
                accessibilityLabel: mode == .greek ? "退出希腊字母键盘" : "切换到希腊字母键盘"
            ) {
                bridge.toggleGreek()
            }
            .frame(width: showGlobe ? 40 : 46)

            KeycapButton(
                title: spaceLabel,
                style: .space,
                accessibilityLabel: "空格"
            ) {
                bridge.handleSpaceTap()
            }
            .frame(maxWidth: .infinity)

            KeycapButton(
                title: bridge.returnKeyLabel,
                style: .returnAccent,
                accessibilityLabel: bridge.returnKeyLabel
            ) {
                bridge.handleReturnTap()
            }
            .frame(width: showGlobe ? 68 : 78)
        }
    }

    // MARK: - Row Builders

    private func letterRow(_ keys: [String], uppercased: Bool) -> some View {
        HStack(spacing: 5.5) {
            ForEach(keys, id: \.self) { key in
                let label = uppercased ? key.uppercased() : key
                KeycapButton(title: label, style: .character) {
                    bridge.handleCharacterTap(key)
                }
            }
        }
    }

    private func symbolRow(_ symbols: [String], spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(symbols, id: \.self) { symbol in
                KeycapButton(title: symbol, style: .character) {
                    bridge.handleCharacterTap(symbol)
                }
            }
        }
    }

    private func greekRow(_ specs: [GreekKeySpec], shifted: Bool, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(specs, id: \.lowercase) { spec in
                greekKeyButton(spec, shifted: shifted)
            }
        }
    }

    private func greekKeyButton(_ spec: GreekKeySpec, shifted: Bool) -> some View {
        let glyph = spec.glyph(shifted: shifted)
        let hint = spec.secondaryHint(shifted: shifted)
        return KeycapButton(
            title: glyph,
            subHint: hint,
            style: .character,
            accessibilityLabel: glyph
        ) {
            bridge.handleCharacterTap(glyph)
        }
    }

    private var shiftKeyButton: some View {
        let shiftMode = bridge.modeController.shiftMode
        let icon: String = {
            switch shiftMode {
            case .off:
                return "shift"
            case .shifted:
                return "shift.fill"
            case .capsLocked:
                return "capslock.fill"
            }
        }()
        let style: KeycapStyle = shiftMode == .off ? .alt : .shiftActive
        return KeycapIconButton(
            systemImage: icon,
            style: style,
            accessibilityLabel: shiftMode == .capsLocked ? "大写锁定已开启" : (shiftMode == .shifted ? "大写已开启" : "切换大小写")
        ) {
            bridge.handleShiftTap()
        }
    }
}
