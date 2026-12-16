import SwiftUI
import VoicePiCore

/// Tab 4 · Settings & Diagnostics ("设置") — mirrors `app-settings.html` in Sunny & Moonlight Native.
struct SettingsView: View {
    @Bindable var appState: AppState

    @State private var showASRKey = false
    @State private var showRefinementKey = false
    @State private var showASREditor = false
    @State private var showRefinementEditor = false

    private var appVersionBadge: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0"
        return "v\(short) iOS"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                headerBar
                asrAndRefinementSection
                warmSessionSection
                SettingsDiagnosticsSection(appState: appState)
            }
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.top, VoicePiTheme.Layout.space3)
            .padding(.bottom, VoicePiTheme.Layout.space5)
        }
        .scrollIndicators(.hidden)
        .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
            Text("设置")
                .font(VoicePiTheme.Typography.largeTitle)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: VoicePiTheme.Layout.space2)

            VoicePiPillBadge(appVersionBadge, style: .accent)
        }
        .padding(.top, VoicePiTheme.Layout.space1)
    }

    // MARK: - Section 1: ASR Engine + Optional LLM Refinement

    private var asrAndRefinementSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("语音识别引擎（ASR）") {
                verificationStatusLabel(appState.asrVerification)
            }

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    providerSegmentedRow
                    Divider().overlay(VoicePiTheme.Colors.separator)
                    asrSummaryRow

                    if showASREditor || !appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) {
                        Divider().overlay(VoicePiTheme.Colors.separator)
                        asrCredentialsForm
                    }

                    Divider().overlay(VoicePiTheme.Colors.separator)
                    refinementToggleRow

                    if appState.config.refinementConfig.enabled
                        && (showRefinementEditor || appState.config.refinementConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        Divider().overlay(VoicePiTheme.Colors.separator)
                        refinementCredentialsForm
                    }
                }
            }
        }
    }

    private var providerSegmentedRow: some View {
        Picker("ASR 服务商", selection: Binding(
            get: { appState.config.asrConfig.provider },
            set: { appState.switchASRProvider(to: $0) }
        )) {
            Text(ASRProvider.aliyun.shortTitle).tag(ASRProvider.aliyun)
            Text(ASRProvider.volcengine.shortTitle).tag(ASRProvider.volcengine)
            Text(ASRProvider.openAICompatible.shortTitle).tag(ASRProvider.openAICompatible)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private var asrSummaryRow: some View {
        HStack(spacing: 12) {
            Button {
                showASREditor.toggle()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(asrEngineHeadline)
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .lineLimit(1)

                    Text("\(maskedKey(appState.config.asrConfig.apiKey)) · \(appState.config.asrConfig.provider.streamingDescription)")
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Task { await appState.verifyASR() }
            } label: {
                Group {
                    if appState.asrVerification.isVerifying {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("测试连接")
                            .font(VoicePiTheme.Typography.caption)
                    }
                }
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(appState.asrVerification.isVerifying)
            .accessibilityLabel("测试 ASR API 连接")
        }
        .padding(.horizontal, 18)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
    }

    private var asrCredentialsForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            secretFieldRow(
                label: appState.config.asrConfig.provider == .volcengine ? "Access Token / API Key" : "API Key",
                placeholder: "sk-...",
                text: Binding(
                    get: { appState.config.asrConfig.apiKey },
                    set: {
                        appState.config.asrConfig.apiKey = $0
                        appState.persistConfig()
                    }
                ),
                isRevealed: $showASRKey
            )

            if appState.config.asrConfig.provider == .volcengine {
                plainFieldRow(
                    label: "火山引擎 App ID（必填）",
                    placeholder: "例如：1234567890",
                    text: Binding(
                        get: { appState.config.asrConfig.volcengineAppID },
                        set: {
                            appState.config.asrConfig.volcengineAppID = $0
                            appState.persistConfig()
                        }
                    )
                )
            }

            plainFieldRow(
                label: "模型名称",
                placeholder: appState.config.asrConfig.provider.defaultModel,
                text: Binding(
                    get: { appState.config.asrConfig.model },
                    set: {
                        appState.config.asrConfig.model = $0
                        appState.persistConfig()
                    }
                )
            )

            plainFieldRow(
                label: "接口地址（Base URL）",
                placeholder: appState.config.asrConfig.provider.defaultBaseURL,
                text: Binding(
                    get: { appState.config.asrConfig.baseURL },
                    set: {
                        appState.config.asrConfig.baseURL = $0
                        appState.persistConfig()
                    }
                )
            )

            if case .failed(let error) = appState.asrVerification {
                Text(error.localizedDescription)
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.danger)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var refinementToggleRow: some View {
        HStack(spacing: 12) {
            Button {
                if appState.config.refinementConfig.enabled {
                    showRefinementEditor.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("LLM 文本精炼")
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)

                    Text("\(appState.config.refinementConfig.model) · 支持 Use Raw 与失败恢复")
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle(isOn: Binding(
                get: { appState.config.refinementConfig.enabled },
                set: { enabled in
                    appState.config.refinementConfig.enabled = enabled
                    if enabled {
                        showRefinementEditor = true
                    }
                    appState.persistConfig()
                }
            )) {
                Text("启用 LLM 文本精炼")
            }
            .labelsHidden()
            .tint(VoicePiTheme.Colors.accent)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
    }

    private var refinementCredentialsForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("精炼接口配置")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                Spacer()
                verificationStatusLabel(appState.refinementVerification)
            }

            secretFieldRow(
                label: "精炼 API Key",
                placeholder: "sk-...",
                text: Binding(
                    get: { appState.config.refinementConfig.apiKey },
                    set: {
                        appState.config.refinementConfig.apiKey = $0
                        appState.persistConfig()
                    }
                ),
                isRevealed: $showRefinementKey
            )

            plainFieldRow(
                label: "精炼模型",
                placeholder: "gpt-4o-mini",
                text: Binding(
                    get: { appState.config.refinementConfig.model },
                    set: {
                        appState.config.refinementConfig.model = $0
                        appState.persistConfig()
                    }
                )
            )

            plainFieldRow(
                label: "精炼 Base URL",
                placeholder: "https://api.openai.com",
                text: Binding(
                    get: { appState.config.refinementConfig.baseURL },
                    set: {
                        appState.config.refinementConfig.baseURL = $0
                        appState.persistConfig()
                    }
                )
            )

            HStack {
                if case .failed(let error) = appState.refinementVerification {
                    Text(error.localizedDescription)
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer()
                }

                Button {
                    Task { await appState.verifyRefinement() }
                } label: {
                    Text(appState.refinementVerification.isVerifying ? "校验中…" : "测试精炼连接")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                }
                .buttonStyle(.plain)
                .disabled(appState.refinementVerification.isVerifying)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Section 2: Warm Session & Live Activity

    private var warmSessionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("后台保活与灵动岛")

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("空闲自动休眠")
                                .font(VoicePiTheme.Typography.headline)
                                .foregroundStyle(VoicePiTheme.Colors.text)
                            Text("超时后自动释放音频会话并关闭灵动岛")
                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Picker("空闲自动休眠", selection: Binding(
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
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(VoicePiTheme.Colors.accent)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)

                    Divider().overlay(VoicePiTheme.Colors.separator)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("灵动岛与锁屏实时活动")
                                .font(VoicePiTheme.Typography.headline)
                                .foregroundStyle(VoicePiTheme.Colors.text)
                            Text("实时展示待命倒计时与 5 条声波，支持一键停麦")
                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Toggle(isOn: Binding(
                            get: { appState.config.warmSession.showLiveActivity },
                            set: { enabled in
                                appState.config.warmSession.showLiveActivity = enabled
                                appState.persistConfig()
                            }
                        )) {
                            Text("灵动岛实时活动")
                        }
                        .labelsHidden()
                        .tint(VoicePiTheme.Colors.accent)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)

                    Divider().overlay(VoicePiTheme.Colors.separator)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("优先使用蓝牙耳机麦克风（会降低媒体音质）")
                                .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                                .foregroundStyle(VoicePiTheme.Colors.text)
                            Text("默认关闭并使用机身麦克风，保活期间 AirPods 保持 A2DP 高清立体声")
                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Toggle(isOn: Binding(
                            get: { appState.config.warmSession.allowBluetoothHFP },
                            set: { enabled in
                                appState.config.warmSession.allowBluetoothHFP = enabled
                                appState.persistConfig()
                            }
                        )) {
                            Text("允许蓝牙 HFP 麦克风")
                        }
                        .labelsHidden()
                        .tint(VoicePiTheme.Colors.accent)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
                }
            }
        }
    }

    // MARK: - Field & Status Helpers

    private var asrEngineHeadline: String {
        let model = appState.config.asrConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayModel = model.isEmpty ? appState.config.asrConfig.provider.defaultModel : model
        switch appState.config.asrConfig.provider {
        case .aliyun:
            return "DashScope · \(displayModel)"
        case .volcengine:
            return "火山引擎 · \(displayModel)"
        case .openAICompatible:
            return "OpenAI · \(displayModel)"
        }
    }

    private func maskedKey(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "未填写 Key" }
        if trimmed.count <= 8 {
            return "••••••••"
        }
        return "\(trimmed.prefix(3))••••••••\(trimmed.suffix(4))"
    }

    @ViewBuilder
    private func verificationStatusLabel(_ state: VerificationState) -> some View {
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
            Text("校验中…")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.warning)
        case .failed:
            Label("校验失败", systemImage: "exclamationmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.danger)
        case .unverified:
            Text("未校验")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textTertiary)
        }
    }

    private func plainFieldRow(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)

            TextField(placeholder, text: text)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                .background(
                    VoicePiTheme.Colors.fill,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
    }

    private func secretFieldRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        isRevealed: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)

            HStack(spacing: 6) {
                Group {
                    if isRevealed.wrappedValue {
                        TextField(placeholder, text: text)
                    } else {
                        SecureField(placeholder, text: text)
                    }
                }
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button {
                    isRevealed.wrappedValue.toggle()
                } label: {
                    Image(systemName: isRevealed.wrappedValue ? "eye.slash" : "eye")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRevealed.wrappedValue ? "隐藏密钥" : "显示密钥")
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: VoicePiTheme.Layout.touchMin)
            .background(
                VoicePiTheme.Colors.fill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
    }
}
