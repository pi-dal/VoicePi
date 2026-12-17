import SwiftUI
import VoicePiCore

/// Zero-jump in-place Voice Overlay matching `kb-voice-live.html` (~278pt height).
///
/// Layout stack:
/// 1. Live streaming preview card with `Use Raw` pill and recoverable `refinementFailed` banner
/// 2. 5-slot active Profile rail
/// 3. 109pt live acoustic waveform Stop/Commit stage flanked by quick side keys
///    (`⌨️ 返回打字`, `撤销`, `⌫`, `发送`)
struct VoiceOverlayDeckView: View {
    let bridge: KeyboardSessionBridge

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            livePreviewCard
            profileRail
            controlDeck
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Live Preview & Refinement Recovery Card

    private var livePreviewCard: some View {
        let phase = bridge.sessionSnapshot.phase
        let isError = phase == .refinementFailed || phase == .failed
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(for: phase))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)

                Text(statusHeaderTitle(for: phase))
                    .font(VoicePiTheme.Typography.tabularCaption)
                    .foregroundStyle(statusColor(for: phase))
                    .lineLimit(1)

                Spacer(minLength: VoicePiTheme.Layout.space1)

                previewTrailingActions(for: phase)
            }
            .frame(minHeight: VoicePiTheme.Layout.touchMin)

            if phase == .refinementFailed {
                refinementFailureBody
            } else if phase == .failed, let preserved = bridge.preservedPartialTextOnFailure {
                failedPreservedBody(preservedText: preserved)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(previewBodyText(for: phase))
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(
                            isError
                                ? VoicePiTheme.Colors.danger
                                : (hasPreviewTranscript ? VoicePiTheme.Colors.text : VoicePiTheme.Colors.textSecondary)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 106, alignment: .topLeading)
        .background(VoicePiTheme.Colors.surface, in: cardShape)
        .overlay(
            cardShape.stroke(
                isError
                    ? VoicePiTheme.Colors.danger.opacity(0.4)
                    : VoicePiTheme.Colors.separator,
                lineWidth: 0.75
            )
        )
    }

    @ViewBuilder
    private func previewTrailingActions(for phase: VoicePiSessionPhase) -> some View {
        switch phase {
        case .refining:
            recoveryPillButton(
                title: "用原文",
                foreground: VoicePiTheme.Colors.text,
                background: VoicePiTheme.Colors.fill,
                accessibilityLabel: "跳过润色并用识别原文上屏",
                action: bridge.useRaw
            )

        case .recording, .finalizing:
            recoveryPillButton(
                title: "取消",
                foreground: VoicePiTheme.Colors.textSecondary,
                background: VoicePiTheme.Colors.fill,
                accessibilityLabel: "取消本次录音",
                action: bridge.cancelRecording
            )

        case .refinementFailed:
            HStack(spacing: 6) {
                recoveryPillButton(
                    title: "用原文上屏",
                    foreground: VoicePiTheme.Colors.accentText,
                    background: VoicePiTheme.Colors.accent,
                    accessibilityLabel: "用识别原文直接上屏",
                    action: bridge.useRaw
                )

                recoveryPillButton(
                    title: "重试精炼",
                    foreground: VoicePiTheme.Colors.accent,
                    background: VoicePiTheme.Colors.accentSoft,
                    accessibilityLabel: "重新尝试精炼",
                    action: bridge.retryRefinement
                )
            }

        case .failed:
            if bridge.preservedPartialTextOnFailure != nil {
                recoveryPillButton(
                    title: "用原文上屏",
                    foreground: VoicePiTheme.Colors.accentText,
                    background: VoicePiTheme.Colors.accent,
                    accessibilityLabel: "将已保留的部分识别文本上屏",
                    action: bridge.commitPreservedPartialOnFailure
                )
            }

        case .inactive, .standby, .readyToCommit:
            EmptyView()
        }
    }

    private func recoveryPillButton(
        title: String,
        foreground: Color,
        background: Color,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(foreground)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(background, in: Capsule())
                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var refinementFailureBody: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !bridge.sessionSnapshot.rawText.isEmpty {
                Text(bridge.sessionSnapshot.rawText)
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(2)
            }
            if let message = bridge.sessionSnapshot.errorMessage, !message.isEmpty {
                Text(message)
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.danger)
                    .lineLimit(1)
            }
        }
    }

    private func failedPreservedBody(preservedText: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(preservedText)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .lineLimit(2)
            if let message = bridge.sessionSnapshot.errorMessage, !message.isEmpty {
                Text(message)
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.danger)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 5-Slot Active Profile Rail

    private var profileRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(bridge.activeProfileSlots) { slot in
                    let isSelected = slot.profile.id == bridge.selectedProfileID
                    Button {
                        bridge.selectProfile(id: slot.profile.id)
                    } label: {
                        Text(slot.profile.title)
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(
                                isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.textSecondary
                            )
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(
                                isSelected ? VoicePiTheme.Colors.accentSoft : VoicePiTheme.Colors.surface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.separator,
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
        }
        .frame(height: 32)
    }

    // MARK: - 109pt Acoustic Stage + Side Quick Keys

    private var controlDeck: some View {
        HStack(spacing: 10) {
            VStack(spacing: 9) {
                KeycapIconButton(
                    systemImage: "keyboard",
                    style: .alt,
                    height: 50,
                    accessibilityLabel: "返回打字键盘",
                    action: bridge.dismissVoiceOverlay
                )

                KeycapIconButton(
                    systemImage: "arrow.uturn.backward",
                    style: .alt,
                    height: 50,
                    accessibilityLabel: "撤销上一次语音插入",
                    action: bridge.undoLastVoiceCommit
                )
                .disabled(bridge.postCommitBanner == nil)
                .opacity(bridge.postCommitBanner == nil ? 0.45 : 1.0)
            }
            .frame(width: 56)

            acousticStage
                .frame(maxWidth: .infinity)
                .frame(height: 109)

            VStack(spacing: 9) {
                RepeatDeleteKeyView(height: 50) { playHaptic in
                    bridge.handleDeleteBackward(playHaptic: playHaptic)
                }

                KeycapIconButton(
                    systemImage: "paperplane.fill",
                    style: .returnAccent,
                    height: 50,
                    accessibilityLabel: bridge.returnKeyLabel,
                    action: bridge.handleReturnTap
                )
            }
            .frame(width: 56)
        }
        .frame(height: 109)
    }

    private var acousticStage: some View {
        let phase = bridge.sessionSnapshot.phase
        let stageShape = RoundedRectangle(cornerRadius: VoicePiTheme.Layout.cardRadius, style: .continuous)

        return VStack(spacing: 9) {
            primaryStageButton(for: phase)

            Text(stageSubtitle(for: phase))
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VoicePiTheme.Colors.accentSoft, in: stageShape)
    }

    @ViewBuilder
    private func primaryStageButton(for phase: VoicePiSessionPhase) -> some View {
        switch phase {
        case .recording:
            Button(action: bridge.stopRecording) {
                HStack(spacing: 10) {
                    VoicePiWaveformBars(
                        levels: bridge.sessionSnapshot.levels,
                        barWidth: 3,
                        spacing: 3,
                        minHeight: 5,
                        maxHeight: 17,
                        color: VoicePiTheme.Colors.accentText,
                        isAnimating: !reduceMotion
                    )
                    Text("停止并上屏")
                        .font(VoicePiTheme.Typography.subheadline.weight(.bold))
                }
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(VoicePiTheme.Colors.accent, in: Capsule())
            }
            .buttonStyle(.plain)

        case .finalizing, .refining:
            HStack(spacing: 8) {
                ProgressView()
                    .tint(VoicePiTheme.Colors.accentText)
                    .controlSize(.small)
                Text(phase == .refining ? "润色中…" : "整理中…")
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
            }
            .foregroundStyle(VoicePiTheme.Colors.accentText)
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background(VoicePiTheme.Colors.accent, in: Capsule())

        case .refinementFailed:
            Button(action: bridge.retryRefinement) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                        .font(VoicePiTheme.Typography.subheadline.weight(.bold))
                    Text("重试精炼")
                        .font(VoicePiTheme.Typography.subheadline.weight(.bold))
                }
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .padding(.horizontal, 22)
                .frame(height: 44)
                .background(VoicePiTheme.Colors.accent, in: Capsule())
            }
            .buttonStyle(.plain)

        case .inactive, .standby, .readyToCommit, .failed:
            Button(action: bridge.handleVoiceButtonTap) {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill")
                        .font(VoicePiTheme.Typography.subheadline.weight(.bold))
                    Text("开始说话")
                        .font(VoicePiTheme.Typography.subheadline.weight(.bold))
                }
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .padding(.horizontal, 22)
                .frame(height: 44)
                .background(VoicePiTheme.Colors.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Formatting & Status Helpers

    private var hasPreviewTranscript: Bool {
        !bridge.sessionSnapshot.partialText.isEmpty || !bridge.sessionSnapshot.rawText.isEmpty
    }

    private func statusColor(for phase: VoicePiSessionPhase) -> Color {
        switch phase {
        case .recording, .standby, .readyToCommit:
            return VoicePiTheme.Colors.live
        case .finalizing, .refining:
            return VoicePiTheme.Colors.warning
        case .refinementFailed, .failed:
            return VoicePiTheme.Colors.danger
        case .inactive:
            return VoicePiTheme.Colors.textSecondary
        }
    }

    private func statusHeaderTitle(for phase: VoicePiSessionPhase) -> String {
        switch phase {
        case .recording:
            return "聆听中 · \(bridge.providerShortName) · \(bridge.formattedElapsedDuration)"
        case .finalizing:
            return "整理中 · \(bridge.providerShortName)"
        case .refining:
            return "润色中 · \(bridge.activeProfileTitle)"
        case .refinementFailed:
            return "润色失败 · 原文已保留"
        case .failed:
            return bridge.preservedPartialTextOnFailure != nil
                ? "录音中断 · 已保留部分文本"
                : "识别出错"
        case .standby:
            return "已就绪"
        case .readyToCommit:
            return "正在上屏…"
        case .inactive:
            return "后台语音未开启"
        }
    }

    private func previewBodyText(for phase: VoicePiSessionPhase) -> String {
        switch phase {
        case .failed:
            return bridge.sessionSnapshot.errorMessage ?? "语音识别出错，请重试或返回键盘"
        case .recording, .finalizing, .refining, .readyToCommit:
            if !bridge.sessionSnapshot.partialText.isEmpty {
                return bridge.sessionSnapshot.partialText
            }
            if !bridge.sessionSnapshot.rawText.isEmpty {
                return bridge.sessionSnapshot.rawText
            }
            return "请开始说话…"
        case .standby:
            return "点按下方按钮即可直接说话"
        case .inactive:
            return "点按下方按钮唤醒后台语音"
        case .refinementFailed:
            return bridge.sessionSnapshot.rawText
        }
    }

    private func stageSubtitle(for phase: VoicePiSessionPhase) -> String {
        switch phase {
        case .recording:
            return "说完点按即可上屏"
        case .refining:
            return "可点上方「用原文」直接上屏"
        case .refinementFailed:
            return "原文已保留，可直接使用或重试"
        case .finalizing:
            return "正在生成最终文本…"
        case .failed:
            return bridge.preservedPartialTextOnFailure != nil
                ? "已保留部分内容，可点上方「用原文上屏」"
                : "可点按重试或切回打字键盘"
        case .standby, .readyToCommit, .inactive:
            return "点按开始说话"
        }
    }
}
