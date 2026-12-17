---
name: VoicePi iOS
description: Sunny Parchment & Moonlight Obsidian — calm, tactile native iOS voice-session hub, four-mode keyboard, and Dynamic Island system.
colors:
  bg-light: "#F6F1E9"
  surface-light: "#FFFDF9"
  surface-elevated-light: "#FFFFFF"
  kb-bg-light: "#E7DFD2"
  kb-key-light: "#FFFDF9"
  kb-key-alt-light: "#D8CFC0"
  fill-light: "rgba(44, 90, 63, 0.08)"
  fill-strong-light: "rgba(44, 90, 63, 0.15)"
  separator-light: "rgba(27, 40, 32, 0.09)"
  text-light: "#1B2820"
  text-secondary-light: "#505A52"
  text-tertiary-light: "#606A62"
  accent-light: "#2C5A3F"
  accent-soft-light: "rgba(44, 90, 63, 0.12)"
  accent-text-light: "#FFFFFF"
  live-light: "#1E7344"
  warning-light: "#A65308"
  danger-light: "#B93122"
  glass-light: "rgba(255, 253, 249, 0.88)"
  glass-border-light: "rgba(27, 40, 32, 0.09)"
  bg-dark: "#131718"
  surface-dark: "#1B2123"
  surface-elevated-dark: "#242C2F"
  kb-bg-dark: "#161B1D"
  kb-key-dark: "#2F393D"
  kb-key-alt-dark: "#21282B"
  fill-dark: "rgba(111, 227, 135, 0.11)"
  fill-strong-dark: "rgba(111, 227, 135, 0.20)"
  separator-dark: "rgba(238, 244, 239, 0.10)"
  text-dark: "#EEF4EF"
  text-secondary-dark: "#A6B2AA"
  text-tertiary-dark: "#8B978F"
  accent-dark: "#6FE387"
  accent-soft-dark: "rgba(111, 227, 135, 0.15)"
  accent-text-dark: "#0B2212"
  live-dark: "#6FE387"
  warning-dark: "#FFB85C"
  danger-dark: "#FF7666"
  glass-dark: "rgba(27, 33, 35, 0.88)"
  glass-border-dark: "rgba(238, 244, 239, 0.12)"
typography:
  large-title:
    fontFamily: "SF Pro Display, PingFang SC, -apple-system, sans-serif"
    fontSize: "34px"
    fontWeight: 700
    lineHeight: 1.18
    letterSpacing: "-0.025em"
  title:
    fontFamily: "SF Pro Display, PingFang SC, -apple-system, sans-serif"
    fontSize: "22px"
    fontWeight: 700
    lineHeight: 1.27
  headline:
    fontFamily: "SF Pro Text, PingFang SC, -apple-system, sans-serif"
    fontSize: "17px"
    fontWeight: 600
    lineHeight: 1.35
  body:
    fontFamily: "SF Pro Text, PingFang SC, -apple-system, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.44
  subhead:
    fontFamily: "SF Pro Text, PingFang SC, -apple-system, sans-serif"
    fontSize: "14px"
    fontWeight: 500
    lineHeight: 1.43
  caption:
    fontFamily: "SF Pro Text, PingFang SC, -apple-system, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.33
  keycap:
    fontFamily: "SF Pro Display, PingFang SC, -apple-system, sans-serif"
    fontSize: "23px"
    fontWeight: 400
    lineHeight: 1.13
  mono:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "12.5px"
    fontWeight: 600
    lineHeight: 1.36
rounded:
  hero: "24px"
  card: "16px"
  row: "14px"
  key: "9px"
  pill: "999px"
spacing:
  space-1: "4px"
  space-2: "8px"
  space-3: "14px"
  space-4: "20px"
  space-5: "24px"
  space-6: "28px"
components:
  primary-button:
    backgroundColor: "{colors.accent-light}"
    textColor: "{colors.accent-text-light}"
    rounded: "{rounded.row}"
    height: "50px"
    padding: "0 18px"
  soft-button:
    backgroundColor: "{colors.fill-light}"
    textColor: "{colors.accent-light}"
    rounded: "{rounded.row}"
    height: "50px"
    padding: "0 18px"
  card:
    backgroundColor: "{colors.surface-light}"
    rounded: "{rounded.card}"
    padding: "20px"
  floating-tab-bar:
    backgroundColor: "{colors.glass-light}"
    rounded: "{rounded.pill}"
    height: "62px"
    padding: "0 8px"
---

# Design System: VoicePi iOS (Sunny & Moonlight Native)

## Overview

**Creative North Star: "Calm Acoustic Instrument on Warm Parchment & Obsidian"**

VoicePi iOS carries the macOS VoicePi identity — **Sunny Parchment & Botanical Pine** in Light mode and **Moonlight Obsidian & Acoustic Mint** in Dark mode — into a 100% native iOS 18+ architecture. The interface prioritizes scanability, relaxed tactile spacing, and immediate readiness over decoration.

### Five Lenses
- **Product:** Heavy bilingual (Chinese/English) and technical/scientific dictation on iPhone across WeChat, Notes, Safari, and AI chats with zero-hop background voice sessions and an integrated four-mode keyboard (Chinese Pinyin, English QWERTY, Phonetic Greek, Voice).
- **Character:** Calm Acoustic Readiness, Tactile Precision, Unhurried Clarity.
- **World:** Warm paper and deep pine ink in daylight (`Sunny`); deep slate-obsidian and acoustic mint glow at night (`Moonlight`), strictly paired with native iOS geometry and gestures.
- **Moments:** (1) The Session Hub's 64pt breathing acoustic ring and warm countdown card; (2) the in-place zero-hop voice overlay inside any host app synchronized with the Dynamic Island 5-bar waveform.
- **Signature:** One unified acoustic language across macOS floating capsule, iOS Dynamic Island, Session Hub, and keyboard voice deck — **5 reactive vertical waveform bars + live readiness pulse dot**.

## Colors

Single code source of truth: [`SharedUI/VoicePiTheme.swift`](SharedUI/VoicePiTheme.swift). Every semantic foreground/background pair is verified by `VoicePiTheme.contrastAuditPairs` to meet WCAG AA (≥ 4.5:1) in both Light and Dark modes.

| Swift Token (`VoicePiTheme.Colors`) | CSS Token | Sunny (Light) | Moonlight (Dark) | Role |
|---|---|---|---|---|
| `.bg` | `--color-bg` | `#F6F1E9` | `#131718` | Host app canvas background |
| `.surface` | `--color-surface` | `#FFFDF9` | `#1B2123` | Primary cards, grouped rows, keyboard top bar |
| `.surfaceElevated` | `--color-surface-elevated` | `#FFFFFF` | `#242C2F` | Elevated popovers, menus, highlighted previews |
| `.kbBg` | `--color-kb-bg` | `#E7DFD2` | `#161B1D` | Four-mode keyboard tray chassis |
| `.kbKey` | `--color-kb-key` | `#FFFDF9` | `#2F393D` | Primary character/Pinyin/Greek keycaps |
| `.kbKeyAlt` | `--color-kb-key-alt` | `#D8CFC0` | `#21282B` | Function keys (`123`, Shift, Backspace, Mode) |
| `.fill` | `--color-fill` | `rgba(44,90,63,0.08)` | `rgba(111,227,135,0.11)` | Soft buttons, muted badges, math strip keys |
| `.fillStrong` | `--color-fill-strong` | `rgba(44,90,63,0.15)` | `rgba(111,227,135,0.20)` | Pressed soft buttons, inactive icon wells |
| `.separator` | `--color-separator` | `rgba(27,40,32,0.09)` | `rgba(238,244,239,0.10)` | 1pt card hairlines and grouped list dividers |
| `.text` | `--color-text` | `#1B2820` | `#EEF4EF` | Titles, body copy, transcripts, keycap glyphs |
| `.textSecondary` | `--color-text-secondary` | `#505A52` | `#A6B2AA` | Subtitles, timestamps, secondary hints |
| `.textTertiary` | `--color-text-tertiary` | `#606A62` | `#8B978F` | Metadata, keycap top-right Shift sub-labels |
| `.accent` | `--color-accent` | `#2C5A3F` | `#6FE387` | Primary CTAs, active profile, Return/Send key |
| `.accentSoft` | `--color-accent-soft` | `rgba(44,90,63,0.12)` | `rgba(111,227,135,0.15)` | Active tab pill, primary candidate highlight |
| `.accentText` | `--color-accent-text` | `#FFFFFF` | `#0B2212` | High-contrast ink on `.accent` fills |
| `.live` | `--color-live` | `#1E7344` | `#6FE387` | Warm-session readiness dot & live waveform bars |
| `.warning` | `--color-warning` | `#A65308` | `#FFB85C` | Refining state, permission prompts, missing keys |
| `.danger` | `--color-danger` | `#B93122` | `#FF7666` | ASR/refinement errors, destructive actions |
| `.glass` | `--color-glass` | `rgba(255,253,249,0.88)` | `rgba(27,33,35,0.88)` | Floating bottom tab bar translucent tint |
| `.glassBorder` | `--color-glass-border` | `rgba(27,40,32,0.09)` | `rgba(238,244,239,0.12)` | Floating bottom tab bar hairline stroke |

**The Single Token Truth Rule.** No SwiftUI or UIKit view outside `VoicePiTheme.swift` may embed raw hex colors or `Color(red:green:blue:)`. Every surface, border, and glyph reads from `VoicePiTheme.Colors` or `VoicePiTheme.UIColors`.

## Typography

**Display & Body:** System SF Pro (`SF Pro Display` / `SF Pro Text`) paired with `PingFang SC` for CJK clarity.
**Measurements & Timers:** `SF Mono` and `.monospacedDigit()` on every numeric counter, latency readout, slot badge, and countdown timer.

All text uses SwiftUI semantic Dynamic Type styles from `VoicePiTheme.Typography`:
- **Large Title** (`.largeTitle`, Bold): Top-level tab headers (`VoicePi`, `模板`, `记录`, `设置`).
- **Title** (`.title2`, Bold): Section/hero titles and card headings.
- **Headline** (`.headline`, Semibold): List row titles, primary buttons, pipeline strip titles.
- **Body** (`.body`, Regular): Transcript bodies, profile descriptions, live streaming previews.
- **Subheadline** (`.subheadline`, Medium): Secondary row text, section headers, chips, candidate items.
- **Caption** (`.caption`, Semibold): Timestamps, badges, floating tab labels, keyboard hints.
- **Keycap** (`.title2`, Regular): Character keys (`a-z`, `α-ω`) with upper-right Shift sub-labels in `mono`.

## Layout

Built on a relaxed 4pt spatial rhythm (`4 / 8 / 14 / 20 / 24 / 28pt`) with `20pt` horizontal page margins, `20pt` section gaps, `≥ 60pt` grouped list rows, and `≥ 44pt` minimum touch targets.

| Surface | Navigation & Chrome | Spacing & Geometry | Core Components |
|---|---|---|---|
| **Tab 1 · Voice Hub** | Native `TabView` (3 tabs: 语音 / 模板 / 设置) + `NavigationStack` Large Title `VoicePi` | `20pt` margins, `28pt` section rhythm, flat borderless Hero (`24pt` radius), single primary CTA | `VoicePiAcousticRing` (72pt), flat `VoicePiCard`, template pill strip, recent 3 transcripts linking to `HistoryUsageView` |
| **Detail · History** | Pushed from Voice Hub `"全部"`, native `.searchable` | Native `.insetGrouped` `List`, unified inline stats + 20-day heatmap, swipe-to-delete | `UsageHeatmapView`, tap-to-copy history rows |
| **Tab 2 · Templates** | `NavigationStack` Large Title `模板` + `+` toolbar button | Deduplicated native `.insetGrouped` `List` (pinned slots 1–5 + unassigned others) | Tap-to-activate checkmark rows, swipe actions, `ProfileEditorSheet` |
| **Tab 3 · Settings** | `NavigationStack` Large Title `设置`, 3-section grouped root with drill-down sub-pages | Native `.insetGrouped` `List`, concise single-line rows with section footers | `ASRSettingsDetailView`, `RefinementSettingsDetailView`, `KeyboardPreferencesDetailView`, `PermissionsGuideDetailView` |
| **Onboarding** | 4-step focused paged sheet with progress bar | One task per step, generous whitespace, collapsible optional LLM config | Step 1 ASR → Step 2 Mic → Step 3 Keyboard → Step 4 Control Center |
| **Four-Mode Keyboard** | Extension height `~278pt` (`48pt` top bar + 4×`46pt` key rows + `10pt` row spacing) + Face ID iOS system bar `~74pt` = `~352pt` | Zero double chin; 5-key bottom row (`123 · 中/EN · α · Space · Return`), `🎙️` pill fixed on right of `48pt` top bar (non-Face ID adds `🌐` next to `123`) | `KeyboardTopBarView`, `KeyboardKeyGridView`, `VoiceOverlayDeckView` (`109pt` flat voice stage) |
| **Live Activity / Dynamic Island** | Compact, Minimal, Expanded & Lock Screen presentations | Throttled updates `≤ 2 Hz`, pure ActivityKit `VoicePiSessionAttributes` | `VoicePiWaveformBars` (5 bars), countdown timer, Stop / End interactive intents |

## Elevation & Depth

Surfaces declare elevation once through clean luminance contrast (`surface` on `bg`, no stacked 1pt border + heavy drop shadow ghost cards). Keycaps carry a crisp tactile bottom lip (`1.5pt` drop via `VoicePiTheme.Shadow.keyColor`). Navigation bars and the 3-tab bottom bar use native iOS system chrome and materials.

## Shapes

Concentric continuous corners (`style: .continuous`):
- **Hero surface:** `24pt` (`VoicePiTheme.Layout.heroRadius`)
- **Grouped cards & surfaces:** `16pt` (`VoicePiTheme.Layout.cardRadius`)
- **Primary/Soft buttons & banners:** `14pt` (`VoicePiTheme.Layout.rowRadius`)
- **Keyboard keycaps:** `9pt` (`VoicePiTheme.Layout.keyRadius`)
- **Pills & template chips:** full capsule (`999pt`)

## Components

Shared primitives live in [`SharedUI/VoicePiSharedComponents.swift`](SharedUI/VoicePiSharedComponents.swift) and compile across `VoicePiApp`, `VoicePiKeyboardExtension`, and `VoicePiLiveActivityExtension`:

- **`VoicePiCard`**: Default surface container (`22pt` radius, `20pt` padding; pass `padding: 0` for grouped row lists).
- **`VoicePiPillBadge`**: Capsule indicator (`.accent`, `.accentSolid`, `.muted`, `.live`, `.warning`, `.danger`) with optional SF Symbol or Reduce-Motion-aware live pulse dot.
- **`VoicePiAcousticRing`**: 64pt breathing readiness ring + 44pt accent core for Session Hub and voice onboarding.
- **`VoicePiWaveformBars`**: 5 reactive vertical bars normalized from `[Float]` audio RMS levels; collapses motion cleanly under Reduce Motion.
- **`VoicePiSectionHeader`**: Secondary section title with optional accent tabular trailing label or custom action.
- **`VoicePiPrimaryButtonStyle` / `VoicePiSoftButtonStyle`**: `50pt` (`≥ 44pt`) tactile buttons with press feedback, disabled opacity, and Reduce Motion compliance.
- **`VoicePiFloatingTabBar<Tab>` + `VoicePiBottomScrollFade`**: 4-tab floating glass capsule (`62pt` height, `48pt` tab hit height) paired with `.voicePiFloatingTabBar(selection:)` safe-area chrome that preserves `NavigationStack` swipe-back gestures.

## Do's and Don'ts

### Do
- **Do** read every color, radius, spacing constant, font, and animation from `VoicePiTheme`.
- **Do** honor `@Environment(\.accessibilityReduceMotion)` on every pulsing ring, waveform animation, and press transition.
- **Do** apply `.monospacedDigit()` to every countdown, latency badge, duration, and slot counter.
- **Do** keep `VoicePiKeyboardExtension` strictly under 25 MB RSS with zero audio hardware or WebSocket networking.

### Don't
- **Don't** scatter raw hex colors (`Color(hex:)`, `Color(red:green:blue:)`) or hardcoded Light-only colors in views.
- **Don't** regress to web-style top underline tabs or cramped `42pt` keycaps.
- **Don't** cram 6 keys onto the keyboard bottom row or draw a duplicate chin bar on Face ID devices (`needsInputModeSwitchKey == false`).
- **Don't** add an "indefinite / never sleep" background session option (capped at `5 / 15 / 30 min` for App Store 2.5.4 compliance).
- **Don't** silently insert raw ASR text when LLM refinement fails; always enter a recoverable state offering **Use Raw** and **Retry**.

## Pre-Ship Checklist

- [ ] `VoicePiThemeContractTests` passes: all 20 tokens resolve in Light & Dark and all 14 `contrastAuditPairs` pass WCAG AA (≥ 4.5:1).
- [ ] Static scan confirms zero raw hex color literals in iOS view files outside `VoicePiTheme.swift`.
- [ ] All interactive controls meet `≥ 44×44pt` touch target sizing and pass Dynamic Type large-text visual inspection without clipping.
- [ ] Reduce Motion disables looping pulse animations in `VoicePiAcousticRing`, `VoicePiPillBadge`, and `VoicePiWaveformBars`.
- [ ] Four-mode keyboard renders at native `~352pt` total height on Face ID iPhone without a double chin; non-Face ID dynamically shows `🌐`.
- [ ] Both Light (`Sunny`) and Dark (`Moonlight`) screenshots verified on iOS Simulator against approved artboards (`app-session`, `app-profiles`, `app-history`, `app-settings`, `kb-*`).
- [ ] `Scripts/verify-voicepi-entitlements.sh` confirms `group.com.pidal.voicepi.shared` on all 3 bundles (`VoicePiApp.app`, `VoicePiKeyboardExtension.appex`, `VoicePiLiveActivityExtension.appex`).
