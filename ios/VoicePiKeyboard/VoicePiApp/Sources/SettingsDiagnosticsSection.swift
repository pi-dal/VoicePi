import SwiftUI
import VoicePiCore

// MARK: - Detail 3: Four-Mode Keyboard Preferences

struct KeyboardPreferencesDetailView: View {
    @Bindable var appState: AppState

    var body: some View {
        List {
            Section {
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
                .voicePiGroupedRow()

                Toggle("单字后退出希腊模式", isOn: Binding(
                    get: { appState.config.keyboardPreferences.autoRevertGreekAfterSingleChar },
                    set: { enabled in
                        appState.config.keyboardPreferences.autoRevertGreekAfterSingleChar = enabled
                        appState.persistConfig()
                    }
                ))
                .tint(VoicePiTheme.Colors.accent)
                .voicePiGroupedRow()
            } header: {
                Text("希腊字母")
            } footer: {
                Text("音译布局按发音对应英文键位（如 A→α、L→λ）；开启单字退出后输入一个符号即自动切回原键盘。")
            }

            Section {
                Toggle("语音词库置顶", isOn: Binding(
                    get: { appState.config.keyboardPreferences.lexiconBoostingEnabled },
                    set: { enabled in
                        appState.config.keyboardPreferences.lexiconBoostingEnabled = enabled
                        appState.persistConfig()
                    }
                ))
                .tint(VoicePiTheme.Colors.accent)
                .voicePiGroupedRow()

                Toggle("按键触感反馈", isOn: Binding(
                    get: { appState.config.keyboardPreferences.hapticsEnabled },
                    set: { enabled in
                        appState.config.keyboardPreferences.hapticsEnabled = enabled
                        appState.persistConfig()
                    }
                ))
                .tint(VoicePiTheme.Colors.accent)
                .voicePiGroupedRow()
            } header: {
                Text("输入体验")
            } footer: {
                Text("语音词库会自动学习高频词汇，在拼音输入时优先候选。")
            }
        }
        .listStyle(.insetGrouped)
        .voicePiGroupedListCanvas()
        .navigationTitle("四模键盘")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - Detail 4: Permissions & Setup Guide

struct PermissionsGuideDetailView: View {
    @Bindable var appState: AppState

    var body: some View {
        List {
            Section {
                microphoneRow
                keyboardRow
                liveActivityRow
            } header: {
                Text("系统权限")
            } footer: {
                Text("开启键盘「允许完全访问」后，可在任意应用中直接触发后台语音输入。")
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    guideLine(index: "1", text: "从屏幕右上角下拉打开「控制中心」，点按添加控制。")
                    guideLine(index: "2", text: "搜索并添加「VoicePi 后台语音会话」开关。")
                    guideLine(index: "3", text: "也可在「设置 → 操作按钮」中绑定，随时一键静默开启。")
                }
                .padding(.vertical, 6)
                .voicePiGroupedRow()
            } header: {
                Text("控制中心与操作按钮")
            }

            Section {
                Button {
                    appState.reopenOnboarding()
                } label: {
                    Label("重新打开首次配置", systemImage: "sparkles")
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                }
                .voicePiGroupedRow()
            }
        }
        .listStyle(.insetGrouped)
        .voicePiGroupedListCanvas()
        .navigationTitle("权限与引导")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private var microphoneRow: some View {
        Button {
            switch appState.diagnostics.microphone {
            case .undetermined:
                Task { await appState.requestMicrophonePermission() }
            case .denied:
                appState.openSystemSettings()
            case .granted:
                break
            }
        } label: {
            LabeledContent("麦克风") {
                Text(microphoneStatusLabel)
                    .foregroundStyle(
                        appState.diagnostics.microphone == .granted
                            ? VoicePiTheme.Colors.live
                            : VoicePiTheme.Colors.warning
                    )
            }
        }
        .buttonStyle(.plain)
        .voicePiGroupedRow()
    }

    private var microphoneStatusLabel: String {
        switch appState.diagnostics.microphone {
        case .granted: return "已授权"
        case .undetermined: return "申请授权"
        case .denied: return "去设置开启"
        }
    }

    private var keyboardRow: some View {
        Button {
            appState.openSystemSettings()
        } label: {
            LabeledContent("VoicePi 键盘") {
                Text(appState.diagnostics.keyboardEnabled ? "已添加" : "去配置")
                    .foregroundStyle(
                        appState.diagnostics.keyboardEnabled
                            ? VoicePiTheme.Colors.live
                            : VoicePiTheme.Colors.warning
                    )
            }
        }
        .buttonStyle(.plain)
        .voicePiGroupedRow()
    }

    private var liveActivityRow: some View {
        Button {
            appState.openSystemSettings()
        } label: {
            LabeledContent("灵动岛实时活动") {
                Text(appState.diagnostics.liveActivitiesEnabled ? "已开启" : "已关闭")
                    .foregroundStyle(
                        appState.diagnostics.liveActivitiesEnabled
                            ? VoicePiTheme.Colors.live
                            : VoicePiTheme.Colors.textSecondary
                    )
            }
        }
        .buttonStyle(.plain)
        .voicePiGroupedRow()
    }

    private func guideLine(index: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(index)
                .font(VoicePiTheme.Typography.tabularMono)
                .foregroundStyle(VoicePiTheme.Colors.accent)
            Text(text)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .lineSpacing(2)
        }
    }
}
