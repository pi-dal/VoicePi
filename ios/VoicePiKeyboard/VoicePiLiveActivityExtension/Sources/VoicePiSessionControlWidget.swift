import SwiftUI
import WidgetKit

// MARK: - Control Value Provider

/// Reads the live warm-session heartbeat status from the shared App Group IPC
/// store so Control Center, Lock Screen, and Action Button toggles stay accurate.
public struct VoicePiWarmSessionValueProvider: ControlValueProvider, Sendable {
    public init() {}

    public var previewValue: Bool {
        true
    }

    public func currentValue() async throws -> Bool {
        VoicePiIntentRuntime.shared.isWarmSessionActive()
    }
}

// MARK: - iOS 18 ControlWidget

/// iOS 18 Control Center / Lock Screen / Action Button toggle for zero-hop
/// background voice session activation and Dynamic Island lifecycle control.
public struct VoicePiSessionControlWidget: ControlWidget {
    public static let kind: String = VoicePiControlWidgetKind.warmSession

    public init() {}

    public var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind,
            provider: VoicePiWarmSessionValueProvider()
        ) { isActive in
            ControlWidgetToggle(
                "VoicePi 后台语音",
                isOn: isActive,
                action: ToggleWarmVoiceSessionIntent()
            ) { isOn in
                Label(
                    isOn ? "保活中" : "已关闭",
                    systemImage: isOn ? "waveform.circle.fill" : "waveform.circle"
                )
                .controlWidgetActionHint(isOn ? "关闭后台语音会话" : "开启后台语音会话")
            }
            .tint(VoicePiTheme.Colors.live)
        }
        .displayName("VoicePi 后台语音")
        .description("0 跳转开启或关闭后台语音会话与灵动岛")
    }
}
