import SwiftUI
import UIKit

/// Single source of truth for the VoicePi iOS "Sunny & Moonlight Native" design system.
/// Values mirror `.artideck/artifacts/artboard/ios-ui-redesign/pages/tokens.css`.
public enum VoicePiTheme {

    // MARK: - RGBA & WCAG Contrast Model

    public struct RGBA: Equatable, Hashable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
            self.red = min(max(red, 0.0), 1.0)
            self.green = min(max(green, 0.0), 1.0)
            self.blue = min(max(blue, 0.0), 1.0)
            self.alpha = min(max(alpha, 0.0), 1.0)
        }

        public init(r: Int, g: Int, b: Int, a: Double = 1.0) {
            self.init(
                red: Double(r) / 255.0,
                green: Double(g) / 255.0,
                blue: Double(b) / 255.0,
                alpha: a
            )
        }

        public init?(uiColor: UIColor) {
            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
                return nil
            }
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        }

        public var uiColor: UIColor {
            UIColor(red: red, green: green, blue: blue, alpha: alpha)
        }

        public var color: Color {
            Color(uiColor: uiColor)
        }

        /// Relative luminance per WCAG 2.1 sRGB definition.
        public var relativeLuminance: Double {
            func linearize(_ channel: Double) -> Double {
                channel <= 0.03928
                    ? channel / 12.92
                    : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linearize(red)
                + 0.7152 * linearize(green)
                + 0.0722 * linearize(blue)
        }

        /// Composites this color over an opaque background when `alpha < 1.0`.
        public func composited(over background: RGBA) -> RGBA {
            guard alpha < 1.0 else { return self }
            let inv = 1.0 - alpha
            return RGBA(
                red: red * alpha + background.red * inv,
                green: green * alpha + background.green * inv,
                blue: blue * alpha + background.blue * inv,
                alpha: 1.0
            )
        }

        /// WCAG 2.1 contrast ratio against an opaque background.
        public func contrastRatio(against background: RGBA) -> Double {
            let effectiveForeground = composited(over: background)
            let l1 = effectiveForeground.relativeLuminance
            let l2 = background.relativeLuminance
            let lighter = max(l1, l2)
            let darker = min(l1, l2)
            return (lighter + 0.05) / (darker + 0.05)
        }
    }

    // MARK: - Token Specification & Contrast Audit

    public struct TokenSpec: Identifiable, Equatable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        public let cssName: String
        public let light: RGBA
        public let dark: RGBA

        public init(name: String, cssName: String, light: RGBA, dark: RGBA) {
            self.name = name
            self.cssName = cssName
            self.light = light
            self.dark = dark
        }

        public var uiColor: UIColor {
            let lightRGBA = light
            let darkRGBA = dark
            return UIColor { traits in
                traits.userInterfaceStyle == .dark ? darkRGBA.uiColor : lightRGBA.uiColor
            }
        }

        public var color: Color {
            Color(uiColor: uiColor)
        }

        public func resolvedRGBA(for style: UIUserInterfaceStyle) -> RGBA {
            let resolved = uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            return RGBA(uiColor: resolved) ?? (style == .dark ? dark : light)
        }
    }

    public struct ContrastAuditPair: Identifiable, Equatable, Hashable, Sendable {
        public var id: String { "\(foreground.name)_on_\(background.name)" }
        public let foreground: TokenSpec
        public let background: TokenSpec
        public let minimumRatio: Double

        public init(foreground: TokenSpec, background: TokenSpec, minimumRatio: Double = 4.5) {
            self.foreground = foreground
            self.background = background
            self.minimumRatio = minimumRatio
        }

        public var lightContrastRatio: Double {
            foreground.light.contrastRatio(against: background.light)
        }

        public var darkContrastRatio: Double {
            foreground.dark.contrastRatio(against: background.dark)
        }

        public var passesLight: Bool {
            lightContrastRatio >= minimumRatio
        }

        public var passesDark: Bool {
            darkContrastRatio >= minimumRatio
        }
    }

    // MARK: - Canonical Token Specs (Sunny Light & Moonlight Dark)

    public enum TokenSpecs {
        public static let bg = TokenSpec(
            name: "bg",
            cssName: "--color-bg",
            light: RGBA(r: 0xF6, g: 0xF1, b: 0xE9),
            dark: RGBA(r: 0x13, g: 0x17, b: 0x18)
        )
        public static let surface = TokenSpec(
            name: "surface",
            cssName: "--color-surface",
            light: RGBA(r: 0xFF, g: 0xFD, b: 0xF9),
            dark: RGBA(r: 0x1B, g: 0x21, b: 0x23)
        )
        public static let surfaceElevated = TokenSpec(
            name: "surfaceElevated",
            cssName: "--color-surface-elevated",
            light: RGBA(r: 0xFF, g: 0xFF, b: 0xFF),
            dark: RGBA(r: 0x24, g: 0x2C, b: 0x2F)
        )
        public static let kbBg = TokenSpec(
            name: "kbBg",
            cssName: "--color-kb-bg",
            light: RGBA(r: 0xE7, g: 0xDF, b: 0xD2),
            dark: RGBA(r: 0x16, g: 0x1B, b: 0x1D)
        )
        public static let kbKey = TokenSpec(
            name: "kbKey",
            cssName: "--color-kb-key",
            light: RGBA(r: 0xFF, g: 0xFD, b: 0xF9),
            dark: RGBA(r: 0x2F, g: 0x39, b: 0x3D)
        )
        public static let kbKeyAlt = TokenSpec(
            name: "kbKeyAlt",
            cssName: "--color-kb-key-alt",
            light: RGBA(r: 0xD8, g: 0xCF, b: 0xC0),
            dark: RGBA(r: 0x21, g: 0x28, b: 0x2B)
        )
        public static let fill = TokenSpec(
            name: "fill",
            cssName: "--color-fill",
            light: RGBA(r: 44, g: 90, b: 63, a: 0.08),
            dark: RGBA(r: 111, g: 227, b: 135, a: 0.11)
        )
        public static let fillStrong = TokenSpec(
            name: "fillStrong",
            cssName: "--color-fill-strong",
            light: RGBA(r: 44, g: 90, b: 63, a: 0.15),
            dark: RGBA(r: 111, g: 227, b: 135, a: 0.20)
        )
        public static let separator = TokenSpec(
            name: "separator",
            cssName: "--color-separator",
            light: RGBA(r: 27, g: 40, b: 32, a: 0.09),
            dark: RGBA(r: 238, g: 244, b: 239, a: 0.10)
        )
        public static let text = TokenSpec(
            name: "text",
            cssName: "--color-text",
            light: RGBA(r: 0x1B, g: 0x28, b: 0x20),
            dark: RGBA(r: 0xEE, g: 0xF4, b: 0xEF)
        )
        public static let textSecondary = TokenSpec(
            name: "textSecondary",
            cssName: "--color-text-secondary",
            light: RGBA(r: 0x50, g: 0x5A, b: 0x52),
            dark: RGBA(r: 0xA6, g: 0xB2, b: 0xAA)
        )
        public static let textTertiary = TokenSpec(
            name: "textTertiary",
            cssName: "--color-text-tertiary",
            light: RGBA(r: 0x60, g: 0x6A, b: 0x62),
            dark: RGBA(r: 0x8B, g: 0x97, b: 0x8F)
        )
        public static let accent = TokenSpec(
            name: "accent",
            cssName: "--color-accent",
            light: RGBA(r: 0x2C, g: 0x5A, b: 0x3F),
            dark: RGBA(r: 0x6F, g: 0xE3, b: 0x87)
        )
        public static let accentSoft = TokenSpec(
            name: "accentSoft",
            cssName: "--color-accent-soft",
            light: RGBA(r: 44, g: 90, b: 63, a: 0.12),
            dark: RGBA(r: 111, g: 227, b: 135, a: 0.15)
        )
        public static let accentText = TokenSpec(
            name: "accentText",
            cssName: "--color-accent-text",
            light: RGBA(r: 0xFF, g: 0xFF, b: 0xFF),
            dark: RGBA(r: 0x0B, g: 0x22, b: 0x12)
        )
        public static let live = TokenSpec(
            name: "live",
            cssName: "--color-live",
            light: RGBA(r: 0x1E, g: 0x73, b: 0x44),
            dark: RGBA(r: 0x6F, g: 0xE3, b: 0x87)
        )
        public static let warning = TokenSpec(
            name: "warning",
            cssName: "--color-warning",
            light: RGBA(r: 0xA6, g: 0x53, b: 0x08),
            dark: RGBA(r: 0xFF, g: 0xB8, b: 0x5C)
        )
        public static let danger = TokenSpec(
            name: "danger",
            cssName: "--color-danger",
            light: RGBA(r: 0xB9, g: 0x31, b: 0x22),
            dark: RGBA(r: 0xFF, g: 0x76, b: 0x66)
        )
        public static let glass = TokenSpec(
            name: "glass",
            cssName: "--color-glass",
            light: RGBA(r: 255, g: 253, b: 249, a: 0.88),
            dark: RGBA(r: 27, g: 33, b: 35, a: 0.88)
        )
        public static let glassBorder = TokenSpec(
            name: "glassBorder",
            cssName: "--color-glass-border",
            light: RGBA(r: 27, g: 40, b: 32, a: 0.09),
            dark: RGBA(r: 238, g: 244, b: 239, a: 0.12)
        )
    }

    public static let allTokenSpecs: [TokenSpec] = [
        TokenSpecs.bg,
        TokenSpecs.surface,
        TokenSpecs.surfaceElevated,
        TokenSpecs.kbBg,
        TokenSpecs.kbKey,
        TokenSpecs.kbKeyAlt,
        TokenSpecs.fill,
        TokenSpecs.fillStrong,
        TokenSpecs.separator,
        TokenSpecs.text,
        TokenSpecs.textSecondary,
        TokenSpecs.textTertiary,
        TokenSpecs.accent,
        TokenSpecs.accentSoft,
        TokenSpecs.accentText,
        TokenSpecs.live,
        TokenSpecs.warning,
        TokenSpecs.danger,
        TokenSpecs.glass,
        TokenSpecs.glassBorder,
    ]

    public static let contrastAuditPairs: [ContrastAuditPair] = [
        ContrastAuditPair(foreground: TokenSpecs.text, background: TokenSpecs.bg),
        ContrastAuditPair(foreground: TokenSpecs.text, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.text, background: TokenSpecs.kbKey),
        ContrastAuditPair(foreground: TokenSpecs.text, background: TokenSpecs.kbKeyAlt),
        ContrastAuditPair(foreground: TokenSpecs.textSecondary, background: TokenSpecs.bg),
        ContrastAuditPair(foreground: TokenSpecs.textSecondary, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.textTertiary, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.textTertiary, background: TokenSpecs.bg),
        ContrastAuditPair(foreground: TokenSpecs.accent, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.accent, background: TokenSpecs.bg),
        ContrastAuditPair(foreground: TokenSpecs.accentText, background: TokenSpecs.accent),
        ContrastAuditPair(foreground: TokenSpecs.live, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.warning, background: TokenSpecs.surface),
        ContrastAuditPair(foreground: TokenSpecs.danger, background: TokenSpecs.surface),
    ]

    // MARK: - Dynamic UIColors & SwiftUI Colors

    public enum UIColors {
        public static let bg: UIColor = TokenSpecs.bg.uiColor
        public static let surface: UIColor = TokenSpecs.surface.uiColor
        public static let surfaceElevated: UIColor = TokenSpecs.surfaceElevated.uiColor
        public static let kbBg: UIColor = TokenSpecs.kbBg.uiColor
        public static let kbKey: UIColor = TokenSpecs.kbKey.uiColor
        public static let kbKeyAlt: UIColor = TokenSpecs.kbKeyAlt.uiColor
        public static let fill: UIColor = TokenSpecs.fill.uiColor
        public static let fillStrong: UIColor = TokenSpecs.fillStrong.uiColor
        public static let separator: UIColor = TokenSpecs.separator.uiColor
        public static let text: UIColor = TokenSpecs.text.uiColor
        public static let textSecondary: UIColor = TokenSpecs.textSecondary.uiColor
        public static let textTertiary: UIColor = TokenSpecs.textTertiary.uiColor
        public static let accent: UIColor = TokenSpecs.accent.uiColor
        public static let accentSoft: UIColor = TokenSpecs.accentSoft.uiColor
        public static let accentText: UIColor = TokenSpecs.accentText.uiColor
        public static let live: UIColor = TokenSpecs.live.uiColor
        public static let warning: UIColor = TokenSpecs.warning.uiColor
        public static let danger: UIColor = TokenSpecs.danger.uiColor
        public static let glass: UIColor = TokenSpecs.glass.uiColor
        public static let glassBorder: UIColor = TokenSpecs.glassBorder.uiColor
    }

    public enum Colors {
        public static let bg = Color(uiColor: UIColors.bg)
        public static let surface = Color(uiColor: UIColors.surface)
        public static let surfaceElevated = Color(uiColor: UIColors.surfaceElevated)
        public static let kbBg = Color(uiColor: UIColors.kbBg)
        public static let kbKey = Color(uiColor: UIColors.kbKey)
        public static let kbKeyAlt = Color(uiColor: UIColors.kbKeyAlt)
        public static let fill = Color(uiColor: UIColors.fill)
        public static let fillStrong = Color(uiColor: UIColors.fillStrong)
        public static let separator = Color(uiColor: UIColors.separator)
        public static let text = Color(uiColor: UIColors.text)
        public static let textSecondary = Color(uiColor: UIColors.textSecondary)
        public static let textTertiary = Color(uiColor: UIColors.textTertiary)
        public static let accent = Color(uiColor: UIColors.accent)
        public static let accentSoft = Color(uiColor: UIColors.accentSoft)
        public static let accentText = Color(uiColor: UIColors.accentText)
        public static let live = Color(uiColor: UIColors.live)
        public static let warning = Color(uiColor: UIColors.warning)
        public static let danger = Color(uiColor: UIColors.danger)
        public static let glass = Color(uiColor: UIColors.glass)
        public static let glassBorder = Color(uiColor: UIColors.glassBorder)
    }

    // MARK: - Layout, Spacing & Radii

    public enum Layout {
        // 4pt spacing scale
        public static let space1: CGFloat = 4
        public static let space2: CGFloat = 8
        public static let space3: CGFloat = 14
        public static let space4: CGFloat = 20
        public static let space5: CGFloat = 24
        public static let space6: CGFloat = 28

        // Page & component metrics
        public static let pageMargin: CGFloat = 20
        public static let sectionGap: CGFloat = 20
        public static let sectionSpacing: CGFloat = 28
        public static let cardPadding: CGFloat = 20
        public static let rowMinHeight: CGFloat = 60
        public static let primaryButtonHeight: CGFloat = 50

        // Concentric corner radii
        public static let heroRadius: CGFloat = 24
        public static let cardRadius: CGFloat = 16
        public static let rowRadius: CGFloat = 14
        public static let keyRadius: CGFloat = 9
        public static let pillRadius: CGFloat = 999

        // Four-mode keyboard geometry (~278pt extension + ~74pt Face ID system bar = ~352pt)
        public static let keyboardTopBarHeight: CGFloat = 48
        public static let keyboardKeyHeight: CGFloat = 46
        public static let keyboardRowSpacing: CGFloat = 10

        // Floating bottom tab bar & touch targets
        public static let floatingTabBarHeight: CGFloat = 62
        public static let floatingTabScrollBottomInset: CGFloat = 104
        public static let touchMin: CGFloat = 44
    }

    // MARK: - Semantic Dynamic Type Typography

    public enum Typography {
        public static let largeTitle: Font = .largeTitle.weight(.bold)
        public static let title: Font = .title2.weight(.bold)
        public static let headline: Font = .headline
        public static let body: Font = .body
        public static let subheadline: Font = .subheadline.weight(.medium)
        public static let caption: Font = .caption.weight(.semibold)
        public static let keycap: Font = .title2.weight(.regular)
        public static let mono: Font = .footnote.monospaced().weight(.semibold)

        // Tabular-digit variants for timers, latency readouts, counts, and slot numbers
        public static let tabularTitle: Font = .title2.weight(.bold).monospacedDigit()
        public static let tabularHeadline: Font = .headline.monospacedDigit()
        public static let tabularSubheadline: Font = .subheadline.weight(.medium).monospacedDigit()
        public static let tabularCaption: Font = .caption.weight(.semibold).monospacedDigit()
        public static let tabularMono: Font = .footnote.monospaced().monospacedDigit().weight(.semibold)
    }

    // MARK: - Elevation & Shadow

    public enum Shadow {
        public static let cardColor = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? RGBA(r: 0, g: 0, b: 0, a: 0.34).uiColor
                : RGBA(r: 27, g: 40, b: 32, a: 0.07).uiColor
        })
        public static let cardRadius: CGFloat = 12
        public static let cardY: CGFloat = 4

        public static let keyColor = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? RGBA(r: 0, g: 0, b: 0, a: 0.58).uiColor
                : RGBA(r: 27, g: 40, b: 32, a: 0.24).uiColor
        })
        public static let keyRadius: CGFloat = 0.5
        public static let keyY: CGFloat = 1.5

        public static let floatColor = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? RGBA(r: 0, g: 0, b: 0, a: 0.48).uiColor
                : RGBA(r: 27, g: 40, b: 32, a: 0.14).uiColor
        })
        public static let floatRadius: CGFloat = 20
        public static let floatY: CGFloat = 10
    }

    // MARK: - Motion

    public enum Motion {
        public static let quickDuration: Double = 0.14
        public static let sheetDuration: Double = 0.28
        public static let pulseDuration: Double = 1.40

        public static var quick: Animation {
            .timingCurve(0.2, 0.8, 0.2, 1.0, duration: quickDuration)
        }

        public static var sheet: Animation {
            .timingCurve(0.22, 1.0, 0.36, 1.0, duration: sheetDuration)
        }

        public static var pulse: Animation {
            .easeInOut(duration: pulseDuration).repeatForever(autoreverses: true)
        }
    }
}
