import SwiftUI
import VoicePiCore

/// Tab 3 · Settings ("设置") — calm native `.insetGrouped` root with 3 scannable sections
/// that drill down via `NavigationStack` into focused configuration views.
struct SettingsView: View {
    @Bindable var appState: AppState

    private var appVersionLabel: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "VoicePi iOS v\(short)"
    }

    var body: some View {
        NavigationStack {
            List {
                engineSection
                warmSessionSection
                keyboardAndPermissionsSection
            }
            .listStyle(.insetGrouped)
            .voicePiGroupedListCanvas()
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    // MARK: - Section 1: Speech & Refinement Engines

    private var engineSection: some View {
        Section("语音引擎") {
            NavigationLink {
                ASRSettingsDetailView(appState: appState)
            } label: {
                LabeledContent("语音识别") {
                    Text(asrSummaryValue)
                        .foregroundStyle(
                            appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider)
                                ? VoicePiTheme.Colors.textSecondary
                                : VoicePiTheme.Colors.warning
                        )
                }
            }
            .voicePiGroupedRow()

            NavigationLink {
                RefinementSettingsDetailView(appState: appState)
            } label: {
                LabeledContent("文本润色") {
                    Text(appState.config.refinementConfig.isEffectivelyActive ? "已开启" : "关闭")
                        .foregroundStyle(
                            appState.config.refinementConfig.isEffectivelyActive
                                ? VoicePiTheme.Colors.accent
                                : VoicePiTheme.Colors.textSecondary
                        )
                }
            }
            .voicePiGroupedRow()
        }
    }

    private var asrSummaryValue: String {
        if !appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) {
            return "未配置"
        }
        return appState.config.asrConfig.provider.shortTitle
    }

    // MARK: - Section 2: Warm Session

    private var warmSessionSection: some View {
        Section {
            Picker("空闲休眠", selection: Binding(
                get: { appState.config.warmSession.idleTimeout },
                set: { timeout in
                    appState.config.warmSession.idleTimeout = timeout
                    appState.persistConfig()
                }
            )) {
                ForEach(WarmSessionIdleTimeout.allCases) { option in
                    Text(option.chineseTitle).tag(option)
                }
            }
            .voicePiGroupedRow()

            Toggle("灵动岛状态", isOn: Binding(
                get: { appState.config.warmSession.showLiveActivity },
                set: { enabled in
                    appState.config.warmSession.showLiveActivity = enabled
                    appState.persistConfig()
                }
            ))
            .tint(VoicePiTheme.Colors.accent)
            .voicePiGroupedRow()

            Toggle("蓝牙耳机麦克风", isOn: Binding(
                get: { appState.config.warmSession.allowBluetoothHFP },
                set: { enabled in
                    appState.config.warmSession.allowBluetoothHFP = enabled
                    appState.persistConfig()
                }
            ))
            .tint(VoicePiTheme.Colors.accent)
            .voicePiGroupedRow()
        } header: {
            Text("后台语音")
        } footer: {
            Text("关闭蓝牙麦克风时默认使用机身收音，听歌期间 AirPods 保持高清立体声。")
        }
    }

    // MARK: - Section 3: Keyboard & Permissions

    private var keyboardAndPermissionsSection: some View {
        Section {
            NavigationLink {
                KeyboardPreferencesDetailView(appState: appState)
            } label: {
                LabeledContent("四模键盘") {
                    Text(appState.config.keyboardPreferences.greekLayoutStyle.chineseTitle)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
            }
            .voicePiGroupedRow()

            NavigationLink {
                PermissionsGuideDetailView(appState: appState)
            } label: {
                LabeledContent("权限与引导") {
                    Text(appState.diagnostics.summaryLabel)
                        .font(VoicePiTheme.Typography.tabularSubheadline)
                        .foregroundStyle(
                            appState.diagnostics.healthyCount == appState.diagnostics.totalCount
                                ? VoicePiTheme.Colors.live
                                : VoicePiTheme.Colors.warning
                        )
                }
            }
            .voicePiGroupedRow()
        } header: {
            Text("键盘与权限")
        } footer: {
            Text(appVersionLabel)
                .font(VoicePiTheme.Typography.caption.weight(.regular))
                .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 12)
        }
    }
}

// MARK: - Detail 1: ASR Engine Configuration

struct ASRSettingsDetailView: View {
    @Bindable var appState: AppState
    @State private var showAPIKey = false

    var body: some View {
        List {
            Section {
                Picker("服务商", selection: Binding(
                    get: { appState.config.asrConfig.provider },
                    set: { appState.switchASRProvider(to: $0) }
                )) {
                    Text(ASRProvider.aliyun.shortTitle).tag(ASRProvider.aliyun)
                    Text(ASRProvider.volcengine.shortTitle).tag(ASRProvider.volcengine)
                    Text(ASRProvider.openAICompatible.shortTitle).tag(ASRProvider.openAICompatible)
                }
                .pickerStyle(.segmented)
                .voicePiGroupedRow()
            } header: {
                Text("识别服务商")
            } footer: {
                Text(appState.config.asrConfig.provider.streamingDescription)
            }

            Section("连接参数") {
                HStack(spacing: 8) {
                    Group {
                        if showAPIKey {
                            TextField(
                                appState.config.asrConfig.provider == .volcengine ? "Access Token" : "API Key",
                                text: Binding(
                                    get: { appState.config.asrConfig.apiKey },
                                    set: {
                                        appState.config.asrConfig.apiKey = $0
                                        appState.persistConfig()
                                    }
                                )
                            )
                        } else {
                            SecureField(
                                appState.config.asrConfig.provider == .volcengine ? "Access Token" : "API Key",
                                text: Binding(
                                    get: { appState.config.asrConfig.apiKey },
                                    set: {
                                        appState.config.asrConfig.apiKey = $0
                                        appState.persistConfig()
                                    }
                                )
                            )
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showAPIKey ? "隐藏密钥" : "显示密钥")
                }
                .voicePiGroupedRow()

                if appState.config.asrConfig.provider == .volcengine {
                    TextField("App ID", text: Binding(
                        get: { appState.config.asrConfig.volcengineAppID },
                        set: {
                            appState.config.asrConfig.volcengineAppID = $0
                            appState.persistConfig()
                        }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .voicePiGroupedRow()
                }

                LabeledContent("模型") {
                    TextField(
                        appState.config.asrConfig.provider.defaultModel,
                        text: Binding(
                            get: { appState.config.asrConfig.model },
                            set: {
                                appState.config.asrConfig.model = $0
                                appState.persistConfig()
                            }
                        )
                    )
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .voicePiGroupedRow()

                LabeledContent("接口地址") {
                    TextField(
                        appState.config.asrConfig.provider.defaultBaseURL,
                        text: Binding(
                            get: { appState.config.asrConfig.baseURL },
                            set: {
                                appState.config.asrConfig.baseURL = $0
                                appState.persistConfig()
                            }
                        )
                    )
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .voicePiGroupedRow()
            }

            Section {
                Button {
                    Task { await appState.verifyASR() }
                } label: {
                    HStack {
                        Text(appState.asrVerification.isVerifying ? "正在测试连接…" : "测试连接")
                            .foregroundStyle(VoicePiTheme.Colors.accent)
                        Spacer()
                        SettingsVerificationBadge(state: appState.asrVerification)
                    }
                }
                .disabled(appState.asrVerification.isVerifying)
                .voicePiGroupedRow()
            } footer: {
                if case .failed(let error) = appState.asrVerification {
                    Text(error.localizedDescription)
                        .foregroundStyle(VoicePiTheme.Colors.danger)
                }
            }
        }
        .listStyle(.insetGrouped)
        .voicePiGroupedListCanvas()
        .navigationTitle("语音识别")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - Detail 2: LLM Refinement Configuration

struct RefinementSettingsDetailView: View {
    @Bindable var appState: AppState
    @State private var showAPIKey = false

    var body: some View {
        List {
            Section {
                Toggle("启用文本润色", isOn: Binding(
                    get: { appState.config.refinementConfig.enabled },
                    set: { enabled in
                        appState.config.refinementConfig.enabled = enabled
                        appState.persistConfig()
                    }
                ))
                .tint(VoicePiTheme.Colors.accent)
                .voicePiGroupedRow()
            } footer: {
                Text("开启后按当前模板自动去除口头禅并润色；若接口超时或出错，会保留识别原文供手动选择或重试。")
            }

            if appState.config.refinementConfig.enabled {
                Section("OpenAI 兼容接口") {
                    HStack(spacing: 8) {
                        Group {
                            if showAPIKey {
                                TextField("API Key", text: Binding(
                                    get: { appState.config.refinementConfig.apiKey },
                                    set: {
                                        appState.config.refinementConfig.apiKey = $0
                                        appState.persistConfig()
                                    }
                                ))
                            } else {
                                SecureField("API Key", text: Binding(
                                    get: { appState.config.refinementConfig.apiKey },
                                    set: {
                                        appState.config.refinementConfig.apiKey = $0
                                        appState.persistConfig()
                                    }
                                ))
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button {
                            showAPIKey.toggle()
                        } label: {
                            Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showAPIKey ? "隐藏密钥" : "显示密钥")
                    }
                    .voicePiGroupedRow()

                    LabeledContent("模型") {
                        TextField("gpt-4o-mini", text: Binding(
                            get: { appState.config.refinementConfig.model },
                            set: {
                                appState.config.refinementConfig.model = $0
                                appState.persistConfig()
                            }
                        ))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .voicePiGroupedRow()

                    LabeledContent("接口地址") {
                        TextField("https://api.openai.com", text: Binding(
                            get: { appState.config.refinementConfig.baseURL },
                            set: {
                                appState.config.refinementConfig.baseURL = $0
                                appState.persistConfig()
                            }
                        ))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .voicePiGroupedRow()
                }

                Section {
                    Button {
                        Task { await appState.verifyRefinement() }
                    } label: {
                        HStack {
                            Text(appState.refinementVerification.isVerifying ? "正在测试连接…" : "测试连接")
                                .foregroundStyle(VoicePiTheme.Colors.accent)
                            Spacer()
                            SettingsVerificationBadge(state: appState.refinementVerification)
                        }
                    }
                    .disabled(appState.refinementVerification.isVerifying)
                    .voicePiGroupedRow()
                } footer: {
                    if case .failed(let error) = appState.refinementVerification {
                        Text(error.localizedDescription)
                            .foregroundStyle(VoicePiTheme.Colors.danger)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .voicePiGroupedListCanvas()
        .navigationTitle("文本润色")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - Verification Status Helper

private struct SettingsVerificationBadge: View {
    let state: VerificationState

    var body: some View {
        switch state {
        case .verified:
            Label("已校验", systemImage: "checkmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.live)
        case .configured:
            Label("已就绪", systemImage: "checkmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.live)
        case .verifying:
            ProgressView()
                .controlSize(.small)
        case .failed:
            Label("失败", systemImage: "exclamationmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.danger)
        case .unverified:
            EmptyView()
        }
    }
}
