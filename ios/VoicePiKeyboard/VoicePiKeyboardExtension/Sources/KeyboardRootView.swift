import SwiftUI

/// Root SwiftUI container for the four-mode VoicePi keyboard extension.
///
/// Switches cleanly in-place between the 4-mode typing deck and `VoiceOverlayDeckView`
/// within the native ~278pt extension envelope (expanding by 20pt only while the
/// Chinese Pinyin syllable strip is active) — zero double chin, zero jump.
struct KeyboardRootView: View {
    let bridge: KeyboardSessionBridge

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(VoicePiTheme.Colors.separator)
                .frame(height: 1)
                .accessibilityHidden(true)

            Group {
                if bridge.isVoiceOverlayVisible {
                    VoiceOverlayDeckView(bridge: bridge)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.99)))
                } else {
                    VStack(spacing: 0) {
                        KeyboardTopBarView(bridge: bridge)
                        KeyboardKeyGridView(bridge: bridge)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(VoicePiTheme.Colors.kbBg)
        .dynamicTypeSize(.xSmall ... .large)
        .animation(
            reduceMotion ? nil : VoicePiTheme.Motion.sheet,
            value: bridge.isVoiceOverlayVisible
        )
        .animation(
            reduceMotion ? nil : VoicePiTheme.Motion.quick,
            value: bridge.showsPinyinStrip
        )
    }
}
