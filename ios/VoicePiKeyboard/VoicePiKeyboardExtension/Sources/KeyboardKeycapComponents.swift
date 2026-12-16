import SwiftUI
import UIKit

// MARK: - Keycap Visual Primitives

enum KeycapStyle: Sendable {
    case character
    case alt
    case langActive
    case shiftActive
    case space
    case returnAccent
}

struct KeycapSurfaceModifier: ViewModifier {
    let style: KeycapStyle
    let height: CGFloat
    let isPressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: VoicePiTheme.Layout.keyRadius, style: .continuous)
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(backgroundColor, in: shape)
            .overlay {
                if style == .langActive {
                    shape.stroke(VoicePiTheme.Colors.accent, lineWidth: 1.5)
                }
            }
            .shadow(
                color: VoicePiTheme.Shadow.keyColor,
                radius: VoicePiTheme.Shadow.keyRadius,
                x: 0,
                y: VoicePiTheme.Shadow.keyY
            )
            .scaleEffect(isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(isPressed ? 0.84 : 1.0)
            .animation(reduceMotion ? nil : VoicePiTheme.Motion.quick, value: isPressed)
            .contentShape(shape)
    }

    private var backgroundColor: Color {
        switch style {
        case .character, .space:
            return isPressed ? VoicePiTheme.Colors.kbKeyAlt : VoicePiTheme.Colors.kbKey
        case .alt:
            return isPressed ? VoicePiTheme.Colors.fillStrong : VoicePiTheme.Colors.kbKeyAlt
        case .langActive:
            return VoicePiTheme.Colors.accentSoft
        case .shiftActive, .returnAccent:
            return VoicePiTheme.Colors.accent
        }
    }
}

private struct KeycapButtonStyle: ButtonStyle {
    let style: KeycapStyle
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(
                KeycapSurfaceModifier(
                    style: style,
                    height: height,
                    isPressed: configuration.isPressed
                )
            )
    }
}

struct KeycapButton: View {
    let title: String
    var subHint: String? = nil
    let style: KeycapStyle
    var height: CGFloat = VoicePiTheme.Layout.keyboardKeyHeight
    var accessibilityLabel: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(titleFont)
                    .foregroundStyle(foregroundColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let subHint {
                    Text(subHint)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 2.5)
                        .padding(.trailing, 4)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(KeycapButtonStyle(style: style, height: height))
        .accessibilityLabel(accessibilityLabel ?? title)
    }

    private var titleFont: Font {
        switch style {
        case .character:
            return VoicePiTheme.Typography.keycap
        case .alt, .returnAccent:
            return VoicePiTheme.Typography.subheadline.weight(.semibold)
        case .langActive:
            return VoicePiTheme.Typography.subheadline.weight(.bold)
        case .space:
            return VoicePiTheme.Typography.subheadline
        case .shiftActive:
            return VoicePiTheme.Typography.headline
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .character, .alt:
            return VoicePiTheme.Colors.text
        case .space:
            return VoicePiTheme.Colors.textSecondary
        case .langActive:
            return VoicePiTheme.Colors.accent
        case .shiftActive, .returnAccent:
            return VoicePiTheme.Colors.accentText
        }
    }
}

struct KeycapIconButton: View {
    let systemImage: String
    let style: KeycapStyle
    var height: CGFloat = VoicePiTheme.Layout.keyboardKeyHeight
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(foregroundColor)
        }
        .buttonStyle(KeycapButtonStyle(style: style, height: height))
        .accessibilityLabel(accessibilityLabel)
    }

    private var foregroundColor: Color {
        switch style {
        case .shiftActive, .returnAccent:
            return VoicePiTheme.Colors.accentText
        case .langActive:
            return VoicePiTheme.Colors.accent
        case .character, .alt, .space:
            return VoicePiTheme.Colors.text
        }
    }
}

/// Tactile Backspace key with instant initial delete and continuous long-press repeat.
///
/// Uses `@GestureState` so system gesture cancellation (Control Center, Notification Center,
/// alerts) always resets `isDragging` to `false` and immediately stops `repeatTask`.
struct RepeatDeleteKeyView: View {
    var height: CGFloat = VoicePiTheme.Layout.keyboardKeyHeight
    let onDelete: (_ playHaptic: Bool) -> Void

    @GestureState private var isDragging = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(VoicePiTheme.Colors.text)
            .modifier(
                KeycapSurfaceModifier(
                    style: .alt,
                    height: height,
                    isPressed: isDragging
                )
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, state, _ in
                        state = true
                    }
            )
            .onChange(of: isDragging) { _, active in
                if active {
                    beginRepeat()
                } else {
                    endRepeat()
                }
            }
            .onDisappear {
                endRepeat()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("删除")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onDelete(true)
            }
    }

    private func beginRepeat() {
        onDelete(true)

        repeatTask?.cancel()
        repeatTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled {
                onDelete(false)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func endRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}

/// Native `UIButton`-backed 🌐 Globe key for non-Face ID devices (`needsInputModeSwitchKey == true`),
/// wired to `UIInputViewController.handleInputModeList(from:with:)` for both tap-to-switch
/// and long-press system keyboard picker behavior.
struct SystemGlobeKeyView: UIViewRepresentable {
    let onAttachTarget: ((UIButton) -> Void)?
    let fallbackTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(fallbackTap: fallbackTap)
    }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        button.setImage(UIImage(systemName: "globe", withConfiguration: config), for: .normal)
        button.tintColor = VoicePiTheme.UIColors.text
        button.backgroundColor = VoicePiTheme.UIColors.kbKeyAlt
        button.layer.cornerRadius = VoicePiTheme.Layout.keyRadius
        button.layer.cornerCurve = .continuous
        button.accessibilityLabel = "切换系统输入法"
        attachTarget(to: button, coordinator: context.coordinator)
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {
        context.coordinator.fallbackTap = fallbackTap
        uiView.tintColor = VoicePiTheme.UIColors.text
        uiView.backgroundColor = VoicePiTheme.UIColors.kbKeyAlt
        attachTarget(to: uiView, coordinator: context.coordinator)
    }

    private func attachTarget(to button: UIButton, coordinator: Coordinator) {
        button.removeTarget(nil, action: nil, for: .allEvents)
        if let onAttachTarget {
            onAttachTarget(button)
        } else {
            button.addTarget(coordinator, action: #selector(Coordinator.handleFallbackTap), for: .touchUpInside)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var fallbackTap: () -> Void

        init(fallbackTap: @escaping () -> Void) {
            self.fallbackTap = fallbackTap
        }

        @objc func handleFallbackTap() {
            fallbackTap()
        }
    }
}
