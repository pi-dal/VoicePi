import SwiftUI
import UIKit
import VoicePiCore

/// Interactive scratchpad sheet launched from `SessionHomeView` ("测试语音录入").
/// Supports both testing the VoicePi four-mode system keyboard in a real `TextEditor`
/// and running an end-to-end warm-session dictation right inside the Host App.
struct TestDictationSheet: View {
    let appState: AppState

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isScratchpadFocused: Bool
    @State private var scratchpadText: String = ""
    @State private var copiedFeedback = false
    @State private var initiatedFromInAppButton = false

    private var session: WarmAudioSessionManager { appState.sessionManager }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                    liveStatusCard
                    scratchpadCard
                    actionControls
                }
                .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                .padding(.vertical, VoicePiTheme.Layout.space4)
            }
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle("测试语音录入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        if initiatedFromInAppButton && session.isRecording {
                            session.cancelRecording()
                        }
                        initiatedFromInAppButton = false
                        dismiss()
                    }
                }
            }
            .onDisappear {
                initiatedFromInAppButton = false
            }
            .onChange(of: session.snapshot.sequenceID) { _, _ in
                consumeReadyCommitIfPresent()
            }
            .onChange(of: session.snapshot.phase) { _, newPhase in
                if newPhase == .readyToCommit {
                    consumeReadyCommitIfPresent()
                } else if newPhase == .standby || newPhase == .inactive || newPhase == .failed {
                    initiatedFromInAppButton = false
                }
            }
        }
        .tint(VoicePiTheme.Colors.accent)
    }

    // MARK: - Live Acoustic & Streaming Preview Card

    private var liveStatusCard: some View {
        VoicePiCard(padding: 18) {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space3) {
                HStack(spacing: VoicePiTheme.Layout.space3) {
                    VoicePiWaveformBars(
                        levels: session.snapshot.levels,
                        barWidth: 4,
                        spacing: 4,
                        minHeight: 6,
                        maxHeight: 24,
                        color: session.isRecording ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.accent,
                        isAnimating: session.isRecording
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(phaseTitle)
                            .font(VoicePiTheme.Typography.headline)
                            .foregroundStyle(VoicePiTheme.Colors.text)
                        Text(appState.pipelineSummaryText)
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    }

                    Spacer()

                    if session.isRecording {
                        let secs = Int(session.snapshot.elapsedSeconds.rounded(.down))
                        VoicePiPillBadge(
                            String(format: "%02d:%02d", secs / 60, secs % 60),
                            style: .live,
                            showsLiveDot: true
                        )
                    } else if session.snapshot.phase == .refining {
                        VoicePiPillBadge("精炼中", style: .warning)
                    } else if session.snapshot.phase == .refinementFailed {
                        VoicePiPillBadge("精炼失败", style: .danger)
                    }
                }

                if !previewDisplayText.isEmpty {
                    Text(previewDisplayText)
                        .font(VoicePiTheme.Typography.body)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            VoicePiTheme.Colors.fill,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }

                if session.snapshot.phase == .refining {
                    Button {
                        session.useRaw(generation: session.snapshot.generation)
                    } label: {
                        Label("跳过精炼 · 用原文上屏", systemImage: "bolt.horizontal.fill")
                    }
                    .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 44))
                } else if session.snapshot.phase == .refinementFailed {
                    refinementRecoveryControls
                }
            }
        }
    }

    private var refinementRecoveryControls: some View {
        VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space2) {
            if let message = session.snapshot.errorMessage {
                Text(message)
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.danger)
            }
            HStack(spacing: 10) {
                Button {
                    session.useRaw(generation: session.snapshot.generation)
                } label: {
                    Text("用原文上屏")
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 44))

                Button {
                    session.retryRefinement(generation: session.snapshot.generation, config: appState.config)
                } label: {
                    Text("重试精炼")
                }
                .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true, height: 44))
            }
        }
    }

    // MARK: - Interactive Scratchpad TextEditor

    private var scratchpadCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("测试输入区（可切换 VoicePi 四模键盘体验）")

            VoicePiCard(padding: 14) {
                ZStack(alignment: .topLeading) {
                    if scratchpadText.isEmpty {
                        Text("点击这里唤起 VoicePi 四模键盘打字/语音，或点下方按钮直接开始试录…")
                            .font(VoicePiTheme.Typography.body)
                            .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $scratchpadText)
                        .font(VoicePiTheme.Typography.body)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .scrollContentBackground(.hidden)
                        .focused($isScratchpadFocused)
                        .frame(minHeight: 140)
                }
            }

            HStack(spacing: VoicePiTheme.Layout.space2) {
                Button {
                    UIPasteboard.general.string = scratchpadText
                    copiedFeedback = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "已复制" : "复制文本", systemImage: "doc.on.doc")
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: false, height: 44))
                .disabled(scratchpadText.isEmpty)

                Button {
                    scratchpadText = ""
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: false, height: 44, tint: VoicePiTheme.Colors.textSecondary))
                .disabled(scratchpadText.isEmpty)

                Spacer()

                if isScratchpadFocused {
                    Button("收起键盘") {
                        isScratchpadFocused = false
                    }
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .frame(minHeight: 44)
                }
            }
        }
    }

    // MARK: - Primary Dictation Trigger

    private var actionControls: some View {
        HStack(spacing: 10) {
            if session.isRecording {
                Button {
                    session.stopRecording()
                } label: {
                    Label("停止并写入", systemImage: "stop.circle.fill")
                }
                .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))

                Button {
                    initiatedFromInAppButton = false
                    session.cancelRecording()
                } label: {
                    Text("取消")
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: false, tint: VoicePiTheme.Colors.danger))
            } else {
                Button {
                    initiatedFromInAppButton = true
                    Task {
                        let started = await session.startRecording(
                            profileID: appState.config.activeProfile?.id,
                            config: appState.config
                        )
                        if !started {
                            initiatedFromInAppButton = false
                        }
                    }
                } label: {
                    Label("开始试录", systemImage: "mic.fill")
                }
                .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))
                .disabled(session.snapshot.phase == .finalizing || session.snapshot.phase == .refining)
            }
        }
    }

    // MARK: - Helpers

    private var phaseTitle: String {
        switch session.snapshot.phase {
        case .inactive: return "准备就绪（点击开始将自动点亮保活）"
        case .standby: return "后台会话已就绪"
        case .recording: return "正在实时聆听…"
        case .finalizing: return "正在汇总转写…"
        case .refining: return "LLM 文本精炼中…"
        case .refinementFailed: return "精炼失败 · 原文已保留"
        case .readyToCommit: return "已写入输入区"
        case .failed: return "识别出错"
        }
    }

    private var previewDisplayText: String {
        switch session.snapshot.phase {
        case .recording, .finalizing:
            return session.snapshot.partialText
        case .refining, .refinementFailed:
            return session.snapshot.rawText
        case .failed:
            return session.snapshot.errorMessage ?? ""
        default:
            return ""
        }
    }

    private func consumeReadyCommitIfPresent() {
        // Only auto-consume commits initiated by this sheet's button; when dictating via the
        // VoicePi Keyboard Extension inside TextEditor, let KeyboardSessionBridge insert once.
        guard initiatedFromInAppButton else { return }
        guard let commit = session.consumeReadyCommitForInAppTest() else { return }
        initiatedFromInAppButton = false
        if scratchpadText.isEmpty {
            scratchpadText = commit.finalText
        } else {
            let separator = scratchpadText.hasSuffix("\n") || scratchpadText.hasSuffix(" ") ? "" : "\n"
            scratchpadText.append(separator + commit.finalText)
        }
    }
}
