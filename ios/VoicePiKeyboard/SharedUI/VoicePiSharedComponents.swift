import SwiftUI

// MARK: - Card Container

/// Clean flat elevated surface in Sunny Parchment & Moonlight Obsidian.
/// Declares elevation through surface-vs-canvas luminance separation (no ghost border + heavy drop shadow).
/// Pass `padding: 0` when hosting grouped list rows with custom dividers.
public struct VoicePiCard<Content: View>: View {
    private let cornerRadius: CGFloat
    private let insets: EdgeInsets
    private let backgroundColor: Color
    private let borderColor: Color?
    private let content: Content

    public init(
        cornerRadius: CGFloat = VoicePiTheme.Layout.cardRadius,
        padding: CGFloat = VoicePiTheme.Layout.cardPadding,
        backgroundColor: Color = VoicePiTheme.Colors.surface,
        borderColor: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.insets = EdgeInsets(top: padding, leading: padding, bottom: padding, trailing: padding)
        self.backgroundColor = backgroundColor
        self.borderColor = borderColor
        self.content = content()
    }

    public init(
        cornerRadius: CGFloat = VoicePiTheme.Layout.cardRadius,
        insets: EdgeInsets,
        backgroundColor: Color = VoicePiTheme.Colors.surface,
        borderColor: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.insets = insets
        self.backgroundColor = backgroundColor
        self.borderColor = borderColor
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(insets)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(backgroundColor, in: shape)
            .overlay {
                if let borderColor {
                    shape.stroke(borderColor, lineWidth: 0.75)
                }
            }
    }
}

// MARK: - Pill Badge

public struct VoicePiPillBadge: View {
    public enum Style: Sendable {
        case accent
        case accentSolid
        case muted
        case live
        case warning
        case danger
    }

    private let title: String
    private let style: Style
    private let systemImage: String?
    private let showsLiveDot: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    public init(
        _ title: String,
        style: Style = .accent,
        systemImage: String? = nil,
        showsLiveDot: Bool = false
    ) {
        self.title = title
        self.style = style
        self.systemImage = systemImage
        self.showsLiveDot = showsLiveDot
    }

    public var body: some View {
        HStack(spacing: 6) {
            if showsLiveDot {
                ZStack {
                    if !reduceMotion {
                        Circle()
                            .fill(dotColor.opacity(0.24))
                            .frame(width: 14, height: 14)
                            .scaleEffect(isPulsing ? 1.18 : 0.85)
                            .opacity(isPulsing ? 0.35 : 0.9)
                    }
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                .accessibilityHidden(true)
            }

            if let systemImage {
                Image(systemName: systemImage)
                    .font(VoicePiTheme.Typography.caption)
                    .accessibilityHidden(true)
            }

            Text(title)
                .font(VoicePiTheme.Typography.tabularCaption)
                .lineLimit(1)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(backgroundColor, in: Capsule())
        .onAppear {
            guard showsLiveDot, !reduceMotion else { return }
            isPulsing = true
        }
        .onChange(of: showsLiveDot) { _, active in
            isPulsing = active && !reduceMotion
        }
        .animation(
            showsLiveDot && !reduceMotion ? VoicePiTheme.Motion.pulse : nil,
            value: isPulsing
        )
    }

    private var foregroundColor: Color {
        switch style {
        case .accent:
            return VoicePiTheme.Colors.accent
        case .accentSolid:
            return VoicePiTheme.Colors.accentText
        case .muted:
            return VoicePiTheme.Colors.textSecondary
        case .live:
            return VoicePiTheme.Colors.live
        case .warning:
            return VoicePiTheme.Colors.warning
        case .danger:
            return VoicePiTheme.Colors.danger
        }
    }

    private var backgroundColor: Color {
        switch style {
        case .accent:
            return VoicePiTheme.Colors.accentSoft
        case .accentSolid:
            return VoicePiTheme.Colors.accent
        case .muted:
            return VoicePiTheme.Colors.fill
        case .live:
            return VoicePiTheme.Colors.accentSoft
        case .warning:
            return VoicePiTheme.Colors.warning.opacity(0.14)
        case .danger:
            return VoicePiTheme.Colors.danger.opacity(0.14)
        }
    }

    private var dotColor: Color {
        switch style {
        case .accentSolid:
            return VoicePiTheme.Colors.accentText
        case .warning:
            return VoicePiTheme.Colors.warning
        case .danger:
            return VoicePiTheme.Colors.danger
        case .muted:
            return VoicePiTheme.Colors.textTertiary
        case .accent, .live:
            return VoicePiTheme.Colors.live
        }
    }
}

// MARK: - Acoustic Ring (64pt Signature Readiness Indicator)

public struct VoicePiAcousticRing: View {
    private let isActive: Bool
    private let isRecording: Bool
    private let size: CGFloat
    private let systemImage: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing = false

    public init(
        isActive: Bool,
        isRecording: Bool = false,
        size: CGFloat = 64,
        systemImage: String = "waveform"
    ) {
        self.isActive = isActive
        self.isRecording = isRecording
        self.size = size
        self.systemImage = systemImage
    }

    public var body: some View {
        let coreSize = size * (44.0 / 64.0)
        let activeColor = isRecording ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.accent
        let coreFill = isActive ? activeColor : VoicePiTheme.Colors.fillStrong
        let iconColor = isActive ? VoicePiTheme.Colors.accentText : VoicePiTheme.Colors.textSecondary

        ZStack {
            if isActive && !reduceMotion {
                Circle()
                    .stroke(activeColor.opacity(isRecording ? 0.34 : 0.22), lineWidth: 1.5)
                    .frame(width: size, height: size)
                    .scaleEffect(isBreathing ? (isRecording ? 1.16 : 1.09) : 0.96)
                    .opacity(isBreathing ? 0.18 : 0.85)
            }

            Circle()
                .fill(isActive ? VoicePiTheme.Colors.accentSoft : VoicePiTheme.Colors.fill)
                .frame(width: size, height: size)

            Circle()
                .fill(coreFill)
                .frame(width: coreSize, height: coreSize)
                .overlay(
                    Image(systemName: systemImage)
                        .font(.system(size: coreSize * 0.44, weight: .semibold))
                        .foregroundStyle(iconColor)
                )
        }
        .frame(width: size, height: size)
        .onAppear {
            isBreathing = isActive && !reduceMotion
        }
        .onChange(of: isActive) { _, active in
            isBreathing = active && !reduceMotion
        }
        .onChange(of: isRecording) { _, _ in
            isBreathing = isActive && !reduceMotion
        }
        .animation(
            isActive && !reduceMotion ? VoicePiTheme.Motion.pulse : nil,
            value: isBreathing
        )
        .accessibilityHidden(true)
    }
}

// MARK: - 5-Bar Acoustic Waveform

public struct VoicePiWaveformBars: View {
    private let levels: [Float]
    private let barCount: Int
    private let barWidth: CGFloat
    private let spacing: CGFloat
    private let minHeight: CGFloat
    private let maxHeight: CGFloat
    private let color: Color
    private let isAnimating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        levels: [Float],
        barCount: Int = 5,
        barWidth: CGFloat = 3,
        spacing: CGFloat = 3,
        minHeight: CGFloat = 4,
        maxHeight: CGFloat = 18,
        color: Color = VoicePiTheme.Colors.live,
        isAnimating: Bool = true
    ) {
        self.levels = levels
        self.barCount = max(1, barCount)
        self.barWidth = barWidth
        self.spacing = spacing
        self.minHeight = minHeight
        self.maxHeight = max(minHeight, maxHeight)
        self.color = color
        self.isAnimating = isAnimating
    }

    public var body: some View {
        let normalized = normalizedLevels
        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { index in
                let value = CGFloat(normalized[index])
                let height = minHeight + (maxHeight - minHeight) * value
                Capsule(style: .continuous)
                    .fill(color)
                    .frame(width: barWidth, height: height)
            }
        }
        .frame(height: maxHeight, alignment: .center)
        .animation(
            isAnimating && !reduceMotion ? VoicePiTheme.Motion.quick : nil,
            value: normalized
        )
        .accessibilityHidden(true)
    }

    private var normalizedLevels: [Float] {
        if levels.isEmpty {
            return Array(repeating: 0.2, count: barCount)
        }
        return (0..<barCount).map { index in
            let raw = index < levels.count ? levels[index] : levels[index % levels.count]
            guard raw.isFinite else { return 0.2 }
            return min(max(raw, 0.0), 1.0)
        }
    }
}

// MARK: - Section Header

public struct VoicePiSectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VoicePiTheme.Layout.space2) {
            Text(title)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: VoicePiTheme.Layout.space2)

            trailing
        }
        .padding(.horizontal, VoicePiTheme.Layout.space1)
    }
}

public extension VoicePiSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) {
            EmptyView()
        }
    }
}

public extension VoicePiSectionHeader where Trailing == Text {
    init(_ title: String, trailingText: String) {
        self.init(title) {
            Text(trailingText)
                .font(VoicePiTheme.Typography.tabularCaption)
                .foregroundStyle(VoicePiTheme.Colors.accent)
        }
    }
}

// MARK: - Button Styles

public struct VoicePiPrimaryButtonStyle: ButtonStyle {
    private let fullWidth: Bool
    private let height: CGFloat

    public init(
        fullWidth: Bool = true,
        height: CGFloat = VoicePiTheme.Layout.primaryButtonHeight
    ) {
        self.fullWidth = fullWidth
        self.height = max(height, VoicePiTheme.Layout.touchMin)
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, fullWidth: fullWidth, height: height)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let fullWidth: Bool
        let height: CGFloat

        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
            configuration.label
                .font(VoicePiTheme.Typography.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
                .background(VoicePiTheme.Colors.accent, in: shape)
                .opacity(!isEnabled ? 0.45 : (configuration.isPressed ? 0.88 : 1.0))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
                .animation(reduceMotion ? nil : VoicePiTheme.Motion.quick, value: configuration.isPressed)
                .contentShape(shape)
        }
    }
}

public struct VoicePiSoftButtonStyle: ButtonStyle {
    private let fullWidth: Bool
    private let height: CGFloat
    private let tint: Color

    public init(
        fullWidth: Bool = false,
        height: CGFloat = VoicePiTheme.Layout.primaryButtonHeight,
        tint: Color = VoicePiTheme.Colors.accent
    ) {
        self.fullWidth = fullWidth
        self.height = max(height, VoicePiTheme.Layout.touchMin)
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, fullWidth: fullWidth, height: height, tint: tint)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let fullWidth: Bool
        let height: CGFloat
        let tint: Color

        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
            configuration.label
                .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(tint)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
                .background(
                    configuration.isPressed ? VoicePiTheme.Colors.fillStrong : VoicePiTheme.Colors.fill,
                    in: shape
                )
                .opacity(isEnabled ? 1.0 : 0.45)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
                .animation(reduceMotion ? nil : VoicePiTheme.Motion.quick, value: configuration.isPressed)
                .contentShape(shape)
        }
    }
}

// MARK: - Floating Tab Bar & Bottom Scroll Fade

public protocol VoicePiTabItem: Hashable, Identifiable, Sendable {
    var title: String { get }
    var systemImage: String { get }
    var activeSystemImage: String { get }
}

public extension VoicePiTabItem {
    var activeSystemImage: String { systemImage }
}

public struct VoicePiBottomScrollFade: View {
    private let height: CGFloat

    public init(height: CGFloat = 112) {
        self.height = height
    }

    public var body: some View {
        LinearGradient(
            stops: [
                .init(color: VoicePiTheme.Colors.bg.opacity(0.0), location: 0.0),
                .init(color: VoicePiTheme.Colors.bg, location: 0.56),
                .init(color: VoicePiTheme.Colors.bg, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

public struct VoicePiFloatingTabBar<Tab: VoicePiTabItem>: View {
    @Binding private var selection: Tab
    private let tabs: [Tab]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(selection: Binding<Tab>, tabs: [Tab]) {
        self._selection = selection
        self.tabs = tabs
    }

    public init(selection: Binding<Tab>) where Tab: CaseIterable {
        self._selection = selection
        self.tabs = Array(Tab.allCases)
    }

    public var body: some View {
        let barShape = Capsule(style: .continuous)
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let isSelected = selection == tab
                Button {
                    if reduceMotion {
                        selection = tab
                    } else {
                        withAnimation(VoicePiTheme.Motion.quick) {
                            selection = tab
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.activeSystemImage : tab.systemImage)
                            .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                            .symbolRenderingMode(.hierarchical)
                        Text(tab.title)
                            .font(VoicePiTheme.Typography.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(
                        isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.textSecondary
                    )
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? VoicePiTheme.Colors.accentSoft : .clear)
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .accessibilityShowsLargeContentViewer {
                    Label(tab.title, systemImage: isSelected ? tab.activeSystemImage : tab.systemImage)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: VoicePiTheme.Layout.floatingTabBarHeight)
        .background(.ultraThinMaterial, in: barShape)
        .background(VoicePiTheme.Colors.glass, in: barShape)
        .overlay(barShape.stroke(VoicePiTheme.Colors.glassBorder, lineWidth: 1))
        .shadow(
            color: VoicePiTheme.Shadow.floatColor,
            radius: VoicePiTheme.Shadow.floatRadius,
            x: 0,
            y: VoicePiTheme.Shadow.floatY
        )
        .padding(.horizontal, 18)
        .padding(.bottom, VoicePiTheme.Layout.space2)
    }
}

public extension View {
    /// Applies Sunny Parchment & Moonlight Obsidian styling to a native `.insetGrouped` `List` or `Form`.
    func voicePiGroupedListCanvas() -> some View {
        scrollContentBackground(.hidden)
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
    }

    /// Styles an individual `List` row surface with the semantic `surface` token and hairline divider.
    func voicePiGroupedRow() -> some View {
        listRowBackground(VoicePiTheme.Colors.surface)
            .listRowSeparatorTint(VoicePiTheme.Colors.separator)
    }

    /// Attaches the floating glass tab bar and bottom scroll fade without interfering
    /// with NavigationStack edge-swipe gestures or double-applying safe-area insets.
    func voicePiFloatingTabBar<Tab: VoicePiTabItem>(
        selection: Binding<Tab>,
        tabs: [Tab]
    ) -> some View {
        overlay(alignment: .bottom) {
            VoicePiBottomScrollFade()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VoicePiFloatingTabBar(selection: selection, tabs: tabs)
        }
    }

    func voicePiFloatingTabBar<Tab: VoicePiTabItem & CaseIterable>(
        selection: Binding<Tab>
    ) -> some View {
        voicePiFloatingTabBar(selection: selection, tabs: Array(Tab.allCases))
    }
}
