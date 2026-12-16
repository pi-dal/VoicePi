import SwiftUI
import UIKit
import VoicePiCore

/// Tab 1 · Session Hub ("会话") — mirrors `app-session.html` in Sunny & Moonlight Native.
struct SessionHomeView: View {
    let appState: AppState

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showTestDictationSheet = false
    @State private var copiedEntryID: UUID?

    private var session: WarmAudioSessionManager { appState.sessionManager }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                headerBar

                if appState.showReturnToPreviousAppBanner {
                    coldStartReturnBanner
                }

                if let errorMessage = session.lastErrorMessage, !errorMessage.isEmpty {
                    errorBanner(errorMessage)
                }

                warmSessionHeroCard
                activeProfileStripSection
                recentTranscriptsSection
            }
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.top, VoicePiTheme.Layout.space3)
            .padding(.bottom, VoicePiTheme.Layout.space5)
        }
        .scrollIndicators(.hidden)
        .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
        .sheet(isPresented: $showTestDictationSheet) {
            TestDictationSheet(appState: appState)
        }
    }

    // MARK: - Large Title Header

    @ViewBuilder
    private var headerBar: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space2) {
                headerTitle
                headerStatusBadge
            }
            .padding(.top, VoicePiTheme.Layout.space1)
        } else {
            HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
                headerTitle
                Spacer(minLength: VoicePiTheme.Layout.space2)
                headerStatusBadge
            }
            .padding(.top, VoicePiTheme.Layout.space1)
        }
    }

    private var headerTitle: some View {
        Text("VoicePi")
            .font(VoicePiTheme.Typography.largeTitle)
            .foregroundStyle(VoicePiTheme.Colors.text)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var headerStatusBadge: some View {
        if session.isWarmActive {
            VoicePiPillBadge(
                session.isRecording ? "正在聆听" : "后台保活中",
                style: .live,
                showsLiveDot: true
            )
        } else {
            VoicePiPillBadge("未保活", style: .muted)
        }
    }

    // MARK: - Cold-Start Return Banner (`voicepi://session/start`)

    private var coldStartReturnBanner: some View {
        HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.title3)
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("后台保活已开启")
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.text)
                Text("点击左上角返回原应用，即可在键盘内 0 跳转语音输入")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            }

            Spacer(minLength: 4)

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
            .accessibilityLabel("关闭返回提示")
        }
        .padding(.horizontal, VoicePiTheme.Layout.space3)
        .padding(.vertical, 10)
        .background(
            VoicePiTheme.Colors.accentSoft,
            in: RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
                .stroke(VoicePiTheme.Colors.accent.opacity(0.24), lineWidth: 1)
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
        .padding(.horizontal, VoicePiTheme.Layout.space3)
        .padding(.vertical, 12)
        .background(
            VoicePiTheme.Colors.warning.opacity(0.12),
            in: RoundedRectangle(cornerRadius: VoicePiTheme.Layout.rowRadius, style: .continuous)
        )
    }

    // MARK: - Warm Session Hero Card

    private var warmSessionHeroCard: some View {
        VoicePiCard(
            cornerRadius: VoicePiTheme.Layout.heroRadius,
            insets: EdgeInsets(top: 22, leading: 20, bottom: 20, trailing: 20)
        ) {
            VStack(alignment: .leading, spacing: 18) {
                heroHeaderRow
                pipelineLatencyStrip
                heroActionButtons
            }
        }
    }

    @ViewBuilder
    private var heroHeaderRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VoicePiAcousticRing(
                        isActive: session.isWarmActive,
                        isRecording: session.isRecording,
                        size: 64
                    )
                    Spacer()
                    warmSessionToggle
                }
                heroTitleBlock
            }
        } else {
            HStack(alignment: .center, spacing: 15) {
                VoicePiAcousticRing(
                    isActive: session.isWarmActive,
                    isRecording: session.isRecording,
                    size: 64
                )
                heroTitleBlock
                warmSessionToggle
            }
        }
    }

    private var heroTitleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heroTitle)
                .font(VoicePiTheme.Typography.headline)
                .foregroundStyle(VoicePiTheme.Colors.text)

            Text(heroSubtitle)
                .font(VoicePiTheme.Typography.tabularSubheadline)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var warmSessionToggle: some View {
        Toggle(isOn: warmSessionToggleBinding) {
            Text("后台语音保活开关")
        }
        .labelsHidden()
        .tint(VoicePiTheme.Colors.accent)
        .accessibilityLabel("后台语音会话保活")
        .accessibilityValue(session.isWarmActive ? "已开启" : "已关闭")
    }

    private var warmSessionToggleBinding: Binding<Bool> {
        Binding(
            get: { session.isWarmActive },
            set: { isOn in
                Task {
                    _ = await session.toggleWarmSession(isOn: isOn, config: appState.config)
                    appState.refreshDiagnostics()
                }
            }
        )
    }

    private var heroTitle: String {
        switch session.snapshot.phase {
        case .inactive:
            return "后台语音未开启"
        case .standby:
            return "语音会话已就绪"
        case .recording:
            return "正在实时聆听"
        case .finalizing:
            return "正在完成识别"
        case .refining:
            return "正在精炼文本"
        case .refinementFailed:
            return "精炼失败 · 可恢复"
        case .readyToCommit:
            return "文本已就绪"
        case .failed:
            return "会话中断"
        }
    }

    private var heroSubtitle: String {
        switch session.snapshot.phase {
        case .inactive:
            return "开启后键盘内 0 跳转 · \(appState.config.warmSession.idleTimeout.chineseTitle) 自动休眠"
        case .standby:
            if let countdown = session.formattedSleepCountdown {
                return "键盘内 0 跳转 · \(countdown) 后休眠"
            }
            return "键盘内 0 跳转 · \(appState.config.warmSession.idleTimeout.chineseTitle) 后休眠"
        case .recording:
            let secs = Int(session.snapshot.elapsedSeconds.rounded(.down))
            return String(format: "正在流式采集 · %02d:%02d", secs / 60, secs % 60)
        case .finalizing:
            return "正在汇总最终识别结果"
        case .refining:
            return "可在键盘中随时点击「用原文」"
        case .refinementFailed:
            return "保留原始转写，未静默上屏"
        case .readyToCommit:
            return "等待输入法上屏或查看结果"
        case .failed:
            return session.snapshot.errorMessage ?? "点击重试即可恢复"
        }
    }

    private var pipelineLatencyStrip: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    pipelineLabelRow(singleLine: false)
                    Text(latencyBadgeText)
                        .font(VoicePiTheme.Typography.tabularSubheadline.weight(.bold))
                        .foregroundStyle(latencyBadgeColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: VoicePiTheme.Layout.space2) {
                    pipelineLabelRow(singleLine: true)
                    Spacer(minLength: VoicePiTheme.Layout.space2)
                    Text(latencyBadgeText)
                        .font(VoicePiTheme.Typography.tabularSubheadline.weight(.bold))
                        .foregroundStyle(latencyBadgeColor)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(
            VoicePiTheme.Colors.fill,
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
    }

    private func pipelineLabelRow(singleLine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "bolt.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .accessibilityHidden(true)

            Text(appState.pipelineSummaryText)
                .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                .foregroundStyle(VoicePiTheme.Colors.text)
                .lineLimit(singleLine ? 1 : nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var latencyBadgeText: String {
        if let ms = session.lastFirstPartialMs ?? session.snapshot.firstPartialMs {
            return "\(ms) ms"
        }
        if !appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) {
            return "未配置"
        }
        return session.isWarmActive ? "就绪" : "待机"
    }

    private var latencyBadgeColor: Color {
        if !appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) {
            return VoicePiTheme.Colors.warning
        }
        return VoicePiTheme.Colors.accent
    }

    @ViewBuilder
    private var heroActionButtons: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                testDictationButton
                warmSessionSecondaryButton(fullWidth: true)
            }
        } else {
            HStack(spacing: 10) {
                testDictationButton
                warmSessionSecondaryButton(fullWidth: false)
            }
        }
    }

    private var testDictationButton: some View {
        Button {
            showTestDictationSheet = true
        } label: {
            Label("测试语音录入", systemImage: "mic.fill")
        }
        .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))
    }

    @ViewBuilder
    private func warmSessionSecondaryButton(fullWidth: Bool) -> some View {
        if session.isWarmActive {
            Button {
                appState.showReturnToPreviousAppBanner = false
                Task { await session.endWarmSessionAndWait() }
            } label: {
                Label("结束", systemImage: "power")
            }
            .buttonStyle(VoicePiSoftButtonStyle(fullWidth: fullWidth))
            .accessibilityLabel("结束后台语音保活")
        } else {
            Button {
                Task {
                    _ = await session.armWarmSession(config: appState.config)
                    appState.refreshDiagnostics()
                }
            } label: {
                Label("开启", systemImage: "bolt.fill")
            }
            .buttonStyle(VoicePiSoftButtonStyle(fullWidth: fullWidth))
            .accessibilityLabel("开启后台语音保活")
        }
    }

    // MARK: - Active 5-Slot Profile Quick-Switch Strip

    private var activeProfileStripSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("当前模板（键盘 5 槽位）", trailingText: "中 · EN · α")

            let activeSlots = appState.config.keyboardActiveProfiles.compactMap { item -> (Int, PromptProfile)? in
                guard let profile = item.profile else { return nil }
                return (item.index, profile)
            }

            if activeSlots.isEmpty {
                VoicePiCard(padding: 16) {
                    Text("尚未指派键盘槽位，前往「模板」页添加常用润色模板。")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(activeSlots, id: \.1.id) { slotIndex, profile in
                            let isSelected = slotIndex == appState.config.selectedKeyboardActiveIndex
                            Button {
                                appState.selectActiveSlot(slotIndex)
                            } label: {
                                Text(profile.title)
                                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                                    .foregroundStyle(
                                        isSelected ? VoicePiTheme.Colors.accentText : VoicePiTheme.Colors.textSecondary
                                    )
                                    .padding(.horizontal, 15)
                                    .frame(minHeight: VoicePiTheme.Layout.touchMin)
                                    .background(
                                        isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.surface,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(
                                                isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.separator,
                                                lineWidth: 1
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                            .accessibilityLabel("切换到模板 \(profile.title)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Recent Transcripts

    private var recentTranscriptsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("最近转写", trailingText: "今日 \(appState.todayTranscriptCount) 条")

            let recent = Array(appState.historyEntries.prefix(3))
            if recent.isEmpty {
                VoicePiCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("暂无语音转写记录")
                            .font(VoicePiTheme.Typography.headline)
                            .foregroundStyle(VoicePiTheme.Colors.text)
                        Text("点击上方「测试语音录入」，或在任意 App 中切到 VoicePi 键盘开始 0 跳转说话。")
                            .font(VoicePiTheme.Typography.subheadline)
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    }
                }
            } else {
                VoicePiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 {
                                Divider()
                                    .overlay(VoicePiTheme.Colors.separator)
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
                try? await Task.sleep(for: .seconds(1.6))
                if copiedEntryID == entry.id {
                    copiedEntryID = nil
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: VoicePiTheme.Layout.space2) {
                    Text(appState.config.activeProfile?.title ?? "日常润色")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)

                    Spacer(minLength: VoicePiTheme.Layout.space2)

                    if copiedEntryID == entry.id {
                        Text("已复制")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.live)
                    } else {
                        Text(Self.formatMeta(entry))
                            .font(VoicePiTheme.Typography.tabularCaption)
                            .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                    }
                }

                Text(entry.text)
                    .font(VoicePiTheme.Typography.body)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(3)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制转写：\(entry.text)")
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
