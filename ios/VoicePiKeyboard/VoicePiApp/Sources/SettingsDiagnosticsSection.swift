import SwiftUI
import VoicePiCore

/// Four-Mode Keyboard preferences & Permission Health Diagnostics sections embedded in `SettingsView`.
struct SettingsDiagnosticsSection: View {
    @Bindable var appState: AppState

    @State private var showControlCenterGuide = false

    var body: some View {
        VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
            keyboardPreferencesSection
            diagnosticsSection
        }
    }

    // MARK: - Four-Mode Keyboard Preferences

    private var keyboardPreferencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("四模键盘偏好")

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("希腊字母键位")
                                .font(VoicePiTheme.Typography.headline)
                                .foregroundStyle(VoicePiTheme.Colors.text)
                            Text("音译 QWERTY（A→α, L→λ）或字母表顺序")
                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Picker("希腊字母键位", selection: Binding(
                            get: { appState.config.keyboardPreferences.greekLayoutStyle },
                            set: { style in
                                appState.config.keyboardPreferences.greekLayoutStyle = style
                                appState.persistConfig()
                            }
                        )) {
                            ForEach(GreekLayoutStyle.allCases) { style in
                                Text(style.chineseTitle).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(VoicePiTheme.Colors.accent)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)

                    Divider().overlay(VoicePiTheme.Colors.separator)

                    toggleRow(
                        title: "SharedLexicon 语音词库置顶",
                        subtitle: "中文拼音输入时优先推荐语音高频词汇",
                        isOn: Binding(
                            get: { appState.config.keyboardPreferences.lexiconBoostingEnabled },
                            set: { enabled in
                                appState.config.keyboardPreferences.lexiconBoostingEnabled = enabled
                                appState.persistConfig()
                            }
                        )
                    )

                    Divider().overlay(VoicePiTheme.Colors.separator)

                    toggleRow(
                        title: "按键触感反馈",
                        subtitle: "敲击键帽与切换四模时提供轻量振动反馈",
                        isOn: Binding(
                            get: { appState.config.keyboardPreferences.hapticsEnabled },
                            set: { enabled in
                                appState.config.keyboardPreferences.hapticsEnabled = enabled
                                appState.persistConfig()
                            }
                        )
                    )

                    Divider().overlay(VoicePiTheme.Colors.separator)

                    toggleRow(
                        title: "单字后自动退出希腊模式",
                        subtitle: "输入一个希腊字母后自动回到原先的中/英键盘",
                        isOn: Binding(
                            get: { appState.config.keyboardPreferences.autoRevertGreekAfterSingleChar },
                            set: { enabled in
                                appState.config.keyboardPreferences.autoRevertGreekAfterSingleChar = enabled
                                appState.persistConfig()
                            }
                        )
                    )
                }
            }
        }
    }

    // MARK: - Permission Health Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("权限诊断与快捷唤醒") {
                Text(appState.diagnostics.summaryLabel)
                    .font(VoicePiTheme.Typography.tabularCaption)
                    .foregroundStyle(
                        appState.diagnostics.healthyCount == appState.diagnostics.totalCount
                            ? VoicePiTheme.Colors.live
                            : VoicePiTheme.Colors.warning
                    )
            }

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    microphoneRow
                    Divider().overlay(VoicePiTheme.Colors.separator)
                    keyboardFullAccessRow
                    Divider().overlay(VoicePiTheme.Colors.separator)
                    liveActivityRow
                    Divider().overlay(VoicePiTheme.Colors.separator)
                    controlCenterGuideRow
                    Divider().overlay(VoicePiTheme.Colors.separator)
                    reopenOnboardingRow
                }
            }
        }
    }

    private var microphoneRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("麦克风权限")
                    .font(VoicePiTheme.Typography.headline)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                Text("用于后台保活与 0 跳转语音采集")
                    .font(VoicePiTheme.Typography.caption.weight(.regular))
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            switch appState.diagnostics.microphone {
            case .granted:
                VoicePiPillBadge("已授权", style: .live)
            case .undetermined:
                Button {
                    Task { await appState.requestMicrophonePermission() }
                } label: {
                    VoicePiPillBadge("申请授权", style: .accent)
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                }
                .buttonStyle(.plain)
            case .denied:
                Button {
                    appState.openSystemSettings()
                } label: {
                    VoicePiPillBadge("去设置开启", style: .warning)
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
    }

    private var keyboardFullAccessRow: some View {
        Button {
            appState.openSystemSettings()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("VoicePi 键盘与完全访问")
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                    Text("设置 → 通用 → 键盘 → VoicePi → 开启「允许完全访问」")
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VoicePiPillBadge(
                    appState.diagnostics.keyboardEnabled ? "已添加" : "去配置",
                    style: appState.diagnostics.keyboardEnabled ? .live : .warning
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var liveActivityRow: some View {
        Button {
            appState.openSystemSettings()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("实时活动（灵动岛）")
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                    Text("待命与录音状态在灵动岛和锁屏实时可见")
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VoicePiPillBadge(
                    appState.diagnostics.liveActivitiesEnabled ? "已开启" : "已关闭",
                    style: appState.diagnostics.liveActivitiesEnabled ? .live : .muted
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var controlCenterGuideRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showControlCenterGuide.toggle()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("控制中心 / 操作按钮 0 跳转指南")
                            .font(VoicePiTheme.Typography.headline)
                            .foregroundStyle(VoicePiTheme.Colors.text)
                        Text("AudioRecordingIntent 静默开启后台保活")
                            .font(VoicePiTheme.Typography.caption.weight(.regular))
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: showControlCenterGuide ? "chevron.up" : "chevron.down")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                        .frame(width: 28, height: 28)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showControlCenterGuide {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 从屏幕右上角下拉打开「控制中心」，长按空白处点「添加控制」。")
                    Text("2. 搜索并添加「VoicePi 后台语音会话」开关。")
                    Text("3. 也可在「系统设置 → 操作按钮 → 控制」中绑定此开关，实现连冷启动都 0 跳转。")
                }
                .font(VoicePiTheme.Typography.caption.weight(.regular))
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
    }

    private var reopenOnboardingRow: some View {
        Button {
            appState.reopenOnboarding()
        } label: {
            HStack(spacing: 12) {
                Label("重新打开首次配置引导", systemImage: "sparkles")
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(VoicePiTheme.Typography.headline)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                Text(subtitle)
                    .font(VoicePiTheme.Typography.caption.weight(.regular))
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(VoicePiTheme.Colors.accent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
    }
}
