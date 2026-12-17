import SwiftUI
import UIKit
import VoicePiCore

/// Tab 1 · Voice Hub ("语音") — calm single-focus instrument with quick profile switch
/// and recent transcripts linking to full `HistoryUsageView`.
struct SessionHomeView: View {
    @Bindable var appState: AppState

    @State private var showTestDictationSheet = false
    @State private var copiedEntryID: UUID?

    private var session: WarmAudioSessionManager { appState.sessionManager }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space5) {
                    if appState.showReturnToPreviousAppBanner {
                        coldStartReturnBanner
                            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    }

                    if let errorMessage = session.lastErrorMessage, !errorMessage.isEmpty {
                        errorBanner(errorMessage)
                            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    }

                    heroInstrumentCard
                        .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    activeProfileSection
                    recentTranscriptsSection
                        .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                }
                .padding(.top, VoicePiTheme.Layout.space2)
                .padding(.bottom, VoicePiTheme.Layout.space6)
            }
            .scrollIndicators(.hidden)
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle("VoicePi")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(isPresented: $appState.showHistoryDestination) {
                HistoryUsageView(appState: appState)
            }
            .sheet(isPresented: $showTestDictationSheet) {
                TestDictationSheet(appState: appState)
            }
        }
    }

    // MARK: - Banners

    private var coldStartReturnBanner: some View {
        HStack(spacing: VoicePiTheme.Layout.space3) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.title3)
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .accessibilityHidden(true)

            Text("已开启后台语音，返回原应用即可直接说话")
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                appState.showReturnToPreviousAppBanner = false
            } label: {
                Image(systemName: "xmark")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .background(
            VoicePiTheme.Colors.accentSoft,
            in: RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: VoicePiTheme.Layout.space2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(VoicePiTheme.Colors.warning)
                .accessibilityHidden(true)

            Text(message)
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            VoicePiTheme.Colors.warning.opacity(0.12),
            in: RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
        )
    }

    // MARK: - Hero Instrument Card

    private var heroInstrumentCard: some View {
        VoicePiCard(
            cornerRadius: VoicePiTheme.Layout.heroRadius,
            insets: EdgeInsets(top: 24, leading: 20, bottom: 16, trailing: 20)
        ) {
            VStack(spacing: 0) {
                Button {
                    toggleWarmSession()
                } label: {
                    VoicePiAcousticRing(
                        isActive: session.isWarmActive,
                        isRecording: session.isRecording,
                        size: 68
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.isWarmActive ? "关闭后台语音" : "开启后台语音")

                VStack(spacing: 5) {
                    Text(heroTitle)
                        .font(VoicePiTheme.Typography.title)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .multilineTextAlignment(.center)

                    Text(heroSubtitle)
                        .font(VoicePiTheme.Typography.tabularSubheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 14)

                VStack(spacing: 4) {
                    if session.isWarmActive {
                        Button {
                            showTestDictationSheet = true
                        } label: {
                            Label("试录一句", systemImage: "mic.fill")
                        }
                        .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))

                        Button {
                            appState.showReturnToPreviousAppBanner = false
                            Task { await session.endWarmSessionAndWait() }
                        } label: {
                            Text("结束后台语音")
                                .font(VoicePiTheme.Typography.subheadline)
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: VoicePiTheme.Layout.touchMin)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            toggleWarmSession()
                        } label: {
                            Label("开启后台语音", systemImage: "waveform")
                        }
                        .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))

                        Button {
                            showTestDictationSheet = true
                        } label: {
                            Text("先试录一句")
                                .font(VoicePiTheme.Typography.subheadline)
                                .foregroundStyle(VoicePiTheme.Colors.accent)
                                .frame(maxWidth: .infinity, minHeight: VoicePiTheme.Layout.touchMin)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 18)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func toggleWarmSession() {
        let nextState = !session.isWarmActive
        if !nextState {
            appState.showReturnToPreviousAppBanner = false
        }
        Task {
            _ = await session.toggleWarmSession(isOn: nextState, config: appState.config)
            appState.refreshDiagnostics()
        }
    }

    private var heroTitle: String {
        switch session.snapshot.phase {
        case .inactive:
            return "后台语音未开启"
        case .standby:
            return "语音已就绪"
        case .recording:
            return "正在聆听"
        case .finalizing:
            return "正在识别"
        case .refining:
            return "正在润色"
        case .refinementFailed:
            return "润色失败"
        case .readyToCommit:
            return "文本已就绪"
        case .failed:
            return "识别中断"
        }
    }

    private var heroSubtitle: String {
        let engine = engineBadgeSummary
        switch session.snapshot.phase {
        case .inactive:
            return "\(appState.config.warmSession.idleTimeout.chineseTitle)空闲休眠 · \(engine)"
        case .standby:
            let sleepText = session.formattedSleepCountdown ?? appState.config.warmSession.idleTimeout.chineseTitle
            if let ms = session.lastFirstPartialMs ?? session.snapshot.firstPartialMs {
                return "\(sleepText) 后休眠 · \(ms) ms"
            }
            return "\(sleepText) 后休眠 · \(engine)"
        case .recording:
            let secs = Int(session.snapshot.elapsedSeconds.rounded(.down))
            return String(format: "%02d:%02d · %@", secs / 60, secs % 60, engine)
        case .finalizing:
            return "正在整理转写结果"
        case .refining:
            return "键盘内可随时选用原文"
        case .refinementFailed:
            return "原文已保留，未静默上屏"
        case .readyToCommit:
            return "等待上屏"
        case .failed:
            return session.snapshot.errorMessage ?? "点按重试即可恢复"
        }
    }

    private var engineBadgeSummary: String {
        if !appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) {
            return "未配置识别服务"
        }
        return appState.pipelineSummaryText
    }

    // MARK: - Current Template Strip

    private var activeProfileSection: some View {
        let activeSlots = appState.config.keyboardActiveProfiles.compactMap { item -> (Int, PromptProfile)? in
            guard let profile = item.profile else { return nil }
            return (item.index, profile)
        }

        return VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("当前模板") {
                Button {
                    appState.selectedTab = .profiles
                } label: {
                    Text("管理")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)

            if activeSlots.isEmpty {
                Text("可在「模板」中添加键盘快捷模板")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .padding(.horizontal, VoicePiTheme.Layout.pageMargin + 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(activeSlots, id: \.1.id) { slotIndex, profile in
                            let isSelected = slotIndex == appState.config.selectedKeyboardActiveIndex
                            Button {
                                appState.selectActiveSlot(slotIndex)
                            } label: {
                                Text(profile.title)
                                    .font(VoicePiTheme.Typography.subheadline.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(
                                        isSelected ? VoicePiTheme.Colors.accentText : VoicePiTheme.Colors.text
                                    )
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: VoicePiTheme.Layout.touchMin)
                                    .background(
                                        isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.surface,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                            .accessibilityLabel("切换到模板 \(profile.title)")
                        }
                    }
                    .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Recent Transcripts

    private var recentTranscriptsSection: some View {
        let recent = Array(appState.historyEntries.prefix(3))

        return VStack(alignment: .leading, spacing: 12) {
            VoicePiSectionHeader("最近") {
                Button {
                    appState.showHistoryDestination = true
                } label: {
                    HStack(spacing: 3) {
                        Text("全部")
                        Image(systemName: "chevron.right")
                            .font(VoicePiTheme.Typography.caption)
                    }
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if recent.isEmpty {
                VoicePiCard(padding: 20) {
                    Text("还没有转写记录，点上方「试录一句」或切换 VoicePi 键盘开始说话。")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .lineSpacing(3)
                }
            } else {
                VoicePiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 {
                                Divider()
                                    .overlay(VoicePiTheme.Colors.separator)
                                    .padding(.leading, 18)
                            }
                            recentTranscriptRow(entry)
                        }
                    }
                }
            }
        }
    }

    private func recentTranscriptRow(_ entry: HistoryEntry) -> some View {
        Button {
            UIPasteboard.general.string = entry.text
            copiedEntryID = entry.id
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copiedEntryID == entry.id {
                    copiedEntryID = nil
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.text)
                    .font(VoicePiTheme.Typography.body)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(3)

                HStack {
                    if copiedEntryID == entry.id {
                        Label("已复制", systemImage: "checkmark")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.live)
                    } else {
                        Text(Self.formatMeta(entry))
                            .font(VoicePiTheme.Typography.tabularCaption)
                            .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制：\(entry.text)")
    }

    private static func formatMeta(_ entry: HistoryEntry) -> String {
        let elapsed = Date().timeIntervalSince(entry.createdAt)
        let timeString: String
        if elapsed < 120 {
            timeString = "刚刚"
        } else if elapsed < 3600 {
            timeString = "\(Int(elapsed / 60)) 分钟前"
        } else {
            timeString = entry.createdAt.formatted(date: .omitted, time: .shortened)
        }
        let durationSeconds = Double(entry.recordingDurationMilliseconds) / 1000.0
        if durationSeconds > 0 {
            return String(format: "%@ · %.1fs", timeString, durationSeconds)
        }
        return timeString
    }
}
