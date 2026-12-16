import SwiftUI
import VoicePiCore

/// 48pt dual-state keyboard top bar (plus an optional 20pt segmented Chinese Pinyin strip
/// directly above it while composing).
///
/// Right side permanently pins the 36pt warm-session **🎙️ 语音** capsule button.
/// Left side dynamically presents:
/// 1. Inline Full Access / Cold-Start notice (when active)
/// 2. 5-second post-commit **撤销 / 换回原文** bar
/// 3. 7 high-frequency mathematical operators (`± ≈ ≠ ≤ ≥ → ∞`) in Greek mode
/// 4. Ranked candidate strip (`词库` & `希腊` badges) during Chinese/English composing
/// 5. Idle warm-session readiness badge + active Profile switcher chip
struct KeyboardTopBarView: View {
    let bridge: KeyboardSessionBridge

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if bridge.showsPinyinStrip {
                pinyinSyllableStrip
                    .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
            }

            HStack(spacing: VoicePiTheme.Layout.space2) {
                leftDynamicContent
                    .frame(maxWidth: .infinity, alignment: .leading)

                VoiceMicCapsuleButton(
                    isWarmAlive: bridge.isWarmAlive,
                    hasFullAccess: bridge.hasFullAccess,
                    action: bridge.handleVoiceButtonTap
                )
            }
            .padding(.horizontal, 10)
            .frame(height: VoicePiTheme.Layout.keyboardTopBarHeight)
            .background(VoicePiTheme.Colors.surface)

            Rectangle()
                .fill(VoicePiTheme.Colors.separator)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    // MARK: - 20pt Pinyin Syllable Strip

    private var pinyinSyllableStrip: some View {
        HStack(spacing: VoicePiTheme.Layout.space2) {
            Text(bridge.segmentedPinyinDisplay)
                .font(VoicePiTheme.Typography.mono)
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .lineLimit(1)
                .truncationMode(.head)

            Spacer(minLength: VoicePiTheme.Layout.space1)

            Text(bridge.hasLexiconHit ? "SharedLexicon 命中" : "点选或空格上屏")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: KeyboardViewController.pinyinStripExtraHeight)
        .background(VoicePiTheme.Colors.surface)
    }

    // MARK: - Left Dynamic Slot

    @ViewBuilder
    private var leftDynamicContent: some View {
        if let notice = bridge.inlineNotice {
            inlineNoticeBar(notice)
        } else if let banner = bridge.postCommitBanner {
            postCommitUndoBar(banner)
        } else if bridge.modeController.currentMode == .greek {
            mathOperatorStrip
        } else if !bridge.candidates.isEmpty {
            candidateStrip
        } else {
            idleStatusStrip
        }
    }

    // MARK: - Notice Strip

    private func inlineNoticeBar(_ notice: KeyboardInlineNotice) -> some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: notice.isWarning ? "exclamationmark.triangle.fill" : "sparkles")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(notice.isWarning ? VoicePiTheme.Colors.warning : VoicePiTheme.Colors.accent)
                    .accessibilityHidden(true)

                Text(notice.message)
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: 34)
            .background(
                notice.isWarning
                    ? VoicePiTheme.Colors.warning.opacity(0.14)
                    : VoicePiTheme.Colors.accentSoft,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

            Button {
                bridge.clearInlineNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(VoicePiTheme.Colors.fill, in: Circle())
                    .frame(minWidth: VoicePiTheme.Layout.touchMin, minHeight: VoicePiTheme.Layout.touchMin)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
    }

    // MARK: - 5s Post-Commit Undo / Revert-to-Raw Bar

    private func postCommitUndoBar(_ banner: PostCommitUndoBanner) -> some View {
        HStack(spacing: 6) {
            Button {
                bridge.undoLastVoiceCommit()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(VoicePiTheme.Typography.caption)
                    Text("撤销")
                        .font(VoicePiTheme.Typography.caption)
                }
                .foregroundStyle(VoicePiTheme.Colors.text)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(VoicePiTheme.Colors.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("撤销刚刚插入的语音文本")

            if banner.canRevertToRaw {
                Button {
                    bridge.revertLastVoiceCommitToRaw()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.plaintext")
                            .font(VoicePiTheme.Typography.caption)
                        Text("换回原文")
                            .font(VoicePiTheme.Typography.caption)
                    }
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(VoicePiTheme.Colors.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(minHeight: VoicePiTheme.Layout.touchMin)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("将精炼文本替换为识别原文")
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - 7 Quick Math Operators (Greek Mode)

    private var mathOperatorStrip: some View {
        HStack(spacing: VoicePiTheme.Layout.space1) {
            ForEach(GreekPhoneticLayout.mathQuickBar, id: \.self) { symbol in
                Button {
                    bridge.handleMathOperatorTap(symbol)
                } label: {
                    Text(symbol)
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            VoicePiTheme.Colors.fill,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("数学符号 \(symbol)")
            }
        }
    }

    // MARK: - Candidate Strip (Chinese Pinyin & English)

    private var candidateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 5) {
                ForEach(bridge.candidates, id: \.self) { candidate in
                    let isPrimary = candidate == bridge.candidates.first
                    Button {
                        bridge.handleCandidateTap(candidate)
                    } label: {
                        HStack(spacing: 5) {
                            Text(candidate.text)
                                .font(isPrimary ? VoicePiTheme.Typography.headline : VoicePiTheme.Typography.body)
                                .foregroundStyle(isPrimary ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.text)
                                .lineLimit(1)

                            if let badge = candidate.badge {
                                Text(badge == .lexicon ? "词库" : "希腊")
                                    .font(VoicePiTheme.Typography.caption)
                                    .foregroundStyle(VoicePiTheme.Colors.accentText)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(VoicePiTheme.Colors.accent, in: Capsule())
                            }
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(
                            isPrimary ? VoicePiTheme.Colors.accentSoft : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Idle Warm Status + Active Profile Chip

    private var idleStatusStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(bridge.isWarmAlive ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.textTertiary)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)

                Text(bridge.isWarmAlive ? "保活就绪" : "待唤醒")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(bridge.isWarmAlive ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                bridge.isWarmAlive ? VoicePiTheme.Colors.accentSoft : VoicePiTheme.Colors.fill,
                in: Capsule()
            )

            Button {
                bridge.cycleActiveProfile()
            } label: {
                HStack(spacing: 4) {
                    Text(bridge.activeProfileTitle)
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .lineLimit(1)

                    if bridge.activeProfileSlots.count > 1 {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(VoicePiTheme.Colors.fill, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("当前模板 \(bridge.activeProfileTitle)，点按切换")

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Top-Right Warm Session Voice Capsule Button

private struct VoiceMicCapsuleButton: View {
    let isWarmAlive: Bool
    let hasFullAccess: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isWarmAlive {
                    Circle()
                        .fill(VoicePiTheme.Colors.accentText)
                        .frame(width: 6, height: 6)
                        .scaleEffect(isPulsing && !reduceMotion ? 1.2 : 0.88)
                        .accessibilityHidden(true)
                }

                Image(systemName: hasFullAccess ? "mic.fill" : "mic.slash.fill")
                    .font(VoicePiTheme.Typography.caption)
                    .accessibilityHidden(true)

                Text("语音")
                    .font(VoicePiTheme.Typography.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(isWarmAlive ? VoicePiTheme.Colors.accentText : VoicePiTheme.Colors.accent)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                isWarmAlive ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.accentSoft,
                in: Capsule()
            )
            .shadow(
                color: isWarmAlive ? VoicePiTheme.Colors.accent.opacity(0.24) : .clear,
                radius: 6,
                x: 0,
                y: 2
            )
            .frame(minHeight: VoicePiTheme.Layout.touchMin)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            isPulsing = isWarmAlive && !reduceMotion
        }
        .onChange(of: isWarmAlive) { _, alive in
            isPulsing = alive && !reduceMotion
        }
        .animation(
            isWarmAlive && !reduceMotion ? VoicePiTheme.Motion.pulse : nil,
            value: isPulsing
        )
        .accessibilityLabel(
            !hasFullAccess
                ? "语音输入，需要开启允许完全访问"
                : (isWarmAlive ? "开始零跳转语音输入" : "唤醒后台保活语音会话")
        )
    }
}
