import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Dynamic Island and Lock Screen / Banner Live Activity for the VoicePi background
/// warm voice session. Styled strictly with `VoicePiTheme` Sunny & Moonlight tokens.
public struct VoicePiLiveActivityWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoicePiSessionAttributes.self) { context in
            VoicePiLockScreenLiveActivityView(state: context.state)
                .activityBackgroundTint(VoicePiTheme.Colors.surface)
                .activitySystemActionForegroundColor(VoicePiTheme.Colors.accent)
                .widgetURL(VoicePiLiveActivityPresentation.deepLinkURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VoicePiExpandedLeadingView(state: context.state)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VoicePiExpandedTrailingView(state: context.state)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VoicePiExpandedBottomView(state: context.state)
                }
            } compactLeading: {
                VoicePiCompactLeadingView(state: context.state)
            } compactTrailing: {
                VoicePiCompactTrailingView(state: context.state)
            } minimal: {
                VoicePiMinimalIslandView(state: context.state)
            }
            .widgetURL(VoicePiLiveActivityPresentation.deepLinkURL)
            .keylineTint(VoicePiLiveActivityPresentation.statusColor(for: context.state))
        }
    }
}

// MARK: - Presentation Helpers

private enum VoicePiLiveActivityPresentation {
    static let deepLinkURL = URL(string: "voicepi://session")

    static func phaseLabel(for state: VoicePiSessionAttributes.ContentState) -> String {
        switch state.phaseRawValue {
        case "standby":
            return "后台保活中"
        case "recording":
            return "流式聆听中"
        case "finalizing", "refining":
            return "精炼中"
        case "refinementFailed":
            return "精炼失败"
        case "readyToCommit":
            return "等待上屏"
        case "failed":
            return "识别异常"
        default:
            return "后台保活中"
        }
    }

    static func statusColor(for state: VoicePiSessionAttributes.ContentState) -> Color {
        switch state.phaseRawValue {
        case "standby", "recording":
            return VoicePiTheme.Colors.live
        case "finalizing", "refining", "refinementFailed":
            return VoicePiTheme.Colors.warning
        case "readyToCommit":
            return VoicePiTheme.Colors.accent
        case "failed":
            return VoicePiTheme.Colors.danger
        default:
            return VoicePiTheme.Colors.live
        }
    }

    static func compactSymbol(for state: VoicePiSessionAttributes.ContentState) -> String {
        if state.isRecording {
            return "mic.fill"
        }
        if state.isRefining {
            return "sparkles"
        }
        if state.phaseRawValue == "failed" || state.phaseRawValue == "refinementFailed" {
            return "exclamationmark.circle.fill"
        }
        return "waveform"
    }

    static func profileDisplayTitle(for state: VoicePiSessionAttributes.ContentState) -> String {
        let trimmed = state.activeProfileTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "日常润色" : trimmed
    }

    static func providerDisplayTitle(for state: VoicePiSessionAttributes.ContentState) -> String {
        let trimmed = state.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "VoicePi ASR" : trimmed
    }

    static func previewCopy(for state: VoicePiSessionAttributes.ContentState) -> (text: String, isLiveTranscript: Bool) {
        let trimmed = state.partialPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return (trimmed, true)
        }
        if state.isRecording {
            return ("正在流式转写 · \(providerDisplayTitle(for: state))", false)
        }
        if state.isRefining {
            return ("正在使用「\(profileDisplayTitle(for: state))」精炼文本…", false)
        }
        if state.phaseRawValue == "refinementFailed" {
            return ("精炼未完成，可在键盘中选择原文上屏或重试", false)
        }
        if state.phaseRawValue == "failed" {
            return ("语音会话遇到异常，可重试或结束保活", false)
        }
        return ("任意应用键盘内点 🎙️ 即可 0 跳转语音", false)
    }

    static func activeCountdownRange(for state: VoicePiSessionAttributes.ContentState) -> ClosedRange<Date>? {
        guard state.isStandby, let deadline = state.sleepDeadline else {
            return nil
        }
        let now = Date()
        guard deadline > now else {
            return nil
        }
        return now...deadline
    }
}

// MARK: - Live Timer Text

private struct VoicePiLiveTimerText: View {
    let state: VoicePiSessionAttributes.ContentState
    let font: Font
    let compact: Bool

    init(
        state: VoicePiSessionAttributes.ContentState,
        font: Font = VoicePiTheme.Typography.tabularSubheadline,
        compact: Bool = false
    ) {
        self.state = state
        self.font = font
        self.compact = compact
    }

    var body: some View {
        let tint = VoicePiLiveActivityPresentation.statusColor(for: state)
        Group {
            if state.isRecording {
                Text(state.formattedElapsed)
                    .foregroundStyle(VoicePiTheme.Colors.live)
            } else if let range = VoicePiLiveActivityPresentation.activeCountdownRange(for: state) {
                Text(timerInterval: range, countsDown: true)
                    .foregroundStyle(compact ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: compact ? 48 : 58, alignment: .trailing)
            } else if state.isStandby {
                Text(compact ? VoicePiLiveActivityPresentation.profileDisplayTitle(for: state) : "待命")
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            } else {
                Text(state.formattedElapsed)
                    .foregroundStyle(tint)
            }
        }
        .font(font)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// MARK: - Lock Screen / Banner View

private struct VoicePiLockScreenLiveActivityView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let statusColor = VoicePiLiveActivityPresentation.statusColor(for: state)
        let preview = VoicePiLiveActivityPresentation.previewCopy(for: state)

        VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space2 + 2) {
            HStack(alignment: .center, spacing: VoicePiTheme.Layout.space2) {
                VoicePiStatusDot(color: statusColor, size: 8)

                Text(VoicePiLiveActivityPresentation.phaseLabel(for: state))
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(1)

                Text(VoicePiLiveActivityPresentation.profileDisplayTitle(for: state))
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(VoicePiTheme.Colors.accentSoft, in: Capsule())

                Spacer(minLength: VoicePiTheme.Layout.space1)

                VoicePiLiveTimerText(state: state, font: VoicePiTheme.Typography.tabularCaption)
            }

            HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
                Text(preview.text)
                    .font(preview.isLiveTranscript ? VoicePiTheme.Typography.body : VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(
                        preview.isLiveTranscript
                            ? VoicePiTheme.Colors.text
                            : VoicePiTheme.Colors.textSecondary
                    )
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VoicePiWaveformBars(
                    levels: state.levels,
                    barCount: 5,
                    barWidth: 3,
                    spacing: 3,
                    minHeight: 4,
                    maxHeight: 20,
                    color: statusColor,
                    isAnimating: state.isRecording
                )
            }

            HStack(spacing: VoicePiTheme.Layout.space2) {
                Text(VoicePiLiveActivityPresentation.providerDisplayTitle(for: state))
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                    .lineLimit(1)

                Spacer(minLength: VoicePiTheme.Layout.space1)

                if state.isRecording {
                    Button(intent: StopRecordingLiveIntent()) {
                        Label("停麦上屏", systemImage: "stop.fill")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.accentText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(VoicePiTheme.Colors.accent, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止录音并上屏")
                }

                Button(intent: EndWarmSessionLiveIntent()) {
                    Label("结束保活", systemImage: "power")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(VoicePiTheme.Colors.fill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("结束后台语音保活")
            }
        }
        .padding(.horizontal, VoicePiTheme.Layout.space3 + 2)
        .padding(.vertical, VoicePiTheme.Layout.space3)
    }
}

// MARK: - Dynamic Island Regions

private struct VoicePiCompactLeadingView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let statusColor = VoicePiLiveActivityPresentation.statusColor(for: state)
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Image(systemName: VoicePiLiveActivityPresentation.compactSymbol(for: state))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(statusColor)
        }
        .padding(.leading, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(VoicePiLiveActivityPresentation.phaseLabel(for: state))
    }
}

private struct VoicePiCompactTrailingView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        Group {
            if state.isRecording {
                VoicePiWaveformBars(
                    levels: state.levels,
                    barCount: 5,
                    barWidth: 2.2,
                    spacing: 2,
                    minHeight: 3,
                    maxHeight: 13,
                    color: VoicePiTheme.Colors.live,
                    isAnimating: true
                )
            } else if state.isRefining {
                Text("精炼")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.warning)
                    .lineLimit(1)
            } else if let range = VoicePiLiveActivityPresentation.activeCountdownRange(for: state) {
                Text(timerInterval: range, countsDown: true)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(VoicePiTheme.Colors.live)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 46, alignment: .trailing)
                    .lineLimit(1)
            } else {
                Text(VoicePiLiveActivityPresentation.profileDisplayTitle(for: state))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(1)
                    .frame(maxWidth: 56, alignment: .trailing)
            }
        }
        .padding(.trailing, 4)
    }
}

private struct VoicePiMinimalIslandView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let statusColor = VoicePiLiveActivityPresentation.statusColor(for: state)
        HStack(spacing: 2) {
            Circle()
                .fill(statusColor)
                .frame(width: 5, height: 5)
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(statusColor)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(VoicePiLiveActivityPresentation.phaseLabel(for: state))
    }
}

private struct VoicePiExpandedLeadingView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let statusColor = VoicePiLiveActivityPresentation.statusColor(for: state)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                VoicePiStatusDot(color: statusColor, size: 7)
                Text(VoicePiLiveActivityPresentation.profileDisplayTitle(for: state))
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(1)
            }

            Text(VoicePiLiveActivityPresentation.providerDisplayTitle(for: state))
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .lineLimit(1)
        }
        .padding(.leading, 4)
    }
}

private struct VoicePiExpandedTrailingView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let statusColor = VoicePiLiveActivityPresentation.statusColor(for: state)
        VStack(alignment: .trailing, spacing: 4) {
            VoicePiLiveTimerText(state: state, font: VoicePiTheme.Typography.tabularCaption, compact: true)
            VoicePiWaveformBars(
                levels: state.levels,
                barCount: 5,
                barWidth: 2.5,
                spacing: 2.5,
                minHeight: 4,
                maxHeight: 14,
                color: statusColor,
                isAnimating: state.isRecording
            )
        }
        .padding(.trailing, 4)
    }
}

private struct VoicePiExpandedBottomView: View {
    let state: VoicePiSessionAttributes.ContentState

    var body: some View {
        let preview = VoicePiLiveActivityPresentation.previewCopy(for: state)
        VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space2) {
            Text(preview.text)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(
                    preview.isLiveTranscript
                        ? VoicePiTheme.Colors.text
                        : VoicePiTheme.Colors.textSecondary
                )
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: VoicePiTheme.Layout.space2) {
                if state.isRecording {
                    Button(intent: StopRecordingLiveIntent()) {
                        Label("停麦上屏", systemImage: "stop.fill")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.accentText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(VoicePiTheme.Colors.accent, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止录音并上屏")
                }

                Button(intent: EndWarmSessionLiveIntent()) {
                    Label("结束保活", systemImage: "power")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(VoicePiTheme.Colors.fill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("结束后台语音保活")
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - Status Indicator Dot

private struct VoicePiStatusDot: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.24))
                .frame(width: size + 6, height: size + 6)
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}
