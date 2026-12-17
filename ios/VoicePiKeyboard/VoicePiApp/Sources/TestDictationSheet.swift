import SwiftUI
import UIKit
import VoicePiCore

/// Clean dictation scratchpad sheet launched from `SessionHomeView`.
/// Supports both real four-mode keyboard testing and direct in-app warm-session dictation.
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
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                        statusHeader

                        if !previewDisplayText.isEmpty || session.snapshot.phase == .refining || session.snapshot.phase == .refinementFailed {
                            liveFeedbackSection
                        }

                        scratchpadSection
                    }
                    .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    .padding(.top, VoicePiTheme.Layout.space3)
                    .padding(.bottom, VoicePiTheme.Layout.space5)
                }
                .scrollIndicators(.hidden)

                bottomActionBar
            }
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle("试录")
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
                if isScratchpadFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("收起键盘") {
                            isScratchpadFocused = false
                        }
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

    // MARK: - Minimal Status Header

    private var statusHeader: some View {
        HStack(spacing: 12) {
            VoicePiWaveformBars(
                levels: session.snapshot.levels,
                barWidth: 3.5,
                spacing: 3.5,
                minHeight: 6,
                maxHeight: 20,
                color: session.isRecording ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.accent,
                isAnimating: session.isRecording
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(phaseTitle)
                    .font(VoicePiTheme.Typography.headline)
                    .foregroundStyle(VoicePiTheme.Colors.text)

                Text(appState.pipelineSummaryText)
                    .font(VoicePiTheme.Typography.caption.weight(.regular))
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            }

            Spacer()

            if session.isRecording {
                let secs = Int(session.snapshot.elapsedSeconds.rounded(.down))
                Text(String(format: "%02d:%02d", secs / 60, secs % 60))
                    .font(VoicePiTheme.Typography.tabularMono)
                    .foregroundStyle(VoicePiTheme.Colors.live)
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Live Preview & Refinement Recovery

    private var liveFeedbackSection: some View {
        VoicePiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                if !previewDisplayText.isEmpty {
                    Text(previewDisplayText)
                        .font(VoicePiTheme.Typography.body)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .lineSpacing(3)
                }

                if session.snapshot.phase == .refining {
                    Button {
                        session.useRaw(generation: session.snapshot.generation)
                    } label: {
                        Text("跳过润色，直接用原文")
                    }
                    .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 44))
                } else if session.snapshot.phase == .refinementFailed {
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
                            Text("重试润色")
                        }
                        .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true, height: 44))
                    }
                }
            }
        }
    }

    // MARK: - Scratchpad

    private var scratchpadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VoicePiCard(padding: 16) {
                ZStack(alignment: .topLeading) {
                    if scratchpadText.isEmpty {
                        Text("点这里试用 VoicePi 键盘，或直接按下方开始说话…")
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
                        .frame(minHeight: 180)
                }
            }

            if !scratchpadText.isEmpty {
                HStack(spacing: 16) {
                    Button {
                        UIPasteboard.general.string = scratchpadText
                        copiedFeedback = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedFeedback = false
                        }
                    } label: {
                        Label(copiedFeedback ? "已复制" : "复制", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(VoicePiTheme.Typography.subheadline)
                            .foregroundStyle(copiedFeedback ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.accent)
                            .frame(minHeight: VoicePiTheme.Layout.touchMin)
                    }
                    .buttonStyle(.plain)

                    Button {
                        scratchpadText = ""
                    } label: {
                        Text("清空")
                            .font(VoicePiTheme.Typography.subheadline)
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                            .frame(minHeight: VoicePiTheme.Layout.touchMin)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
                .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(VoicePiTheme.Colors.separator)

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
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.vertical, 14)
        }
        .background(VoicePiTheme.Colors.bg)
    }

    // MARK: - Helpers

    private var phaseTitle: String {
        switch session.snapshot.phase {
        case .inactive: return "准备就绪"
        case .standby: return "后台语音已就绪"
        case .recording: return "正在聆听…"
        case .finalizing: return "正在识别…"
        case .refining: return "文本润色中…"
        case .refinementFailed: return "润色失败 · 原文已保留"
        case .readyToCommit: return "已写入"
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
