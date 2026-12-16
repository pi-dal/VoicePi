import SwiftUI
import VoicePiCore

/// 4-card scrollable onboarding sheet in Sunny & Moonlight Native:
/// 1. ASR API Key + Live Verification (Required) + Optional LLM Refinement toggle (default OFF until key entered)
/// 2. Microphone Permission (transparently explaining system orange indicator during warm standby)
/// 3. Enable VoicePi Keyboard + Allow Full Access (deep link to System Settings)
/// 4. Control Center / Action Button `AudioRecordingIntent` zero-jump setup guide
struct OnboardingSheetView: View {
    @Bindable var appState: AppState

    @Environment(\.dismiss) private var dismiss
    @State private var showASRKey = false
    @State private var showRefinementKey = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                    heroHeader
                    stepOneASRCard
                    stepTwoMicrophoneCard
                    stepThreeKeyboardCard
                    stepFourControlCenterCard
                    completeButton
                }
                .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                .padding(.vertical, VoicePiTheme.Layout.space4)
            }
            .scrollIndicators(.hidden)
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle("首次配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后设置") {
                        appState.completeOnboarding()
                        dismiss()
                    }
                }
            }
        }
        .tint(VoicePiTheme.Colors.accent)
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        HStack(spacing: 16) {
            VoicePiAcousticRing(isActive: true, isRecording: false, size: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text("欢迎使用 VoicePi")
                    .font(VoicePiTheme.Typography.title)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                Text("完成 4 步即可在任意 App 内 0 跳转语音输入与四模打字")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
            }
        }
        .padding(.top, VoicePiTheme.Layout.space1)
    }

    // MARK: - Step 1: ASR Key (Required) + Optional LLM Refinement

    private var stepOneASRCard: some View {
        VoicePiCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                stepBadgeHeader(number: "1", title: "配置语音识别（必填）", trailing: asrBadge)

                Picker("ASR 服务商", selection: Binding(
                    get: { appState.config.asrConfig.provider },
                    set: { appState.switchASRProvider(to: $0) }
                )) {
                    Text(ASRProvider.aliyun.shortTitle).tag(ASRProvider.aliyun)
                    Text(ASRProvider.volcengine.shortTitle).tag(ASRProvider.volcengine)
                    Text(ASRProvider.openAICompatible.shortTitle).tag(ASRProvider.openAICompatible)
                }
                .pickerStyle(.segmented)

                credentialInput(
                    label: appState.config.asrConfig.provider == .volcengine ? "Access Token / API Key" : "ASR API Key",
                    placeholder: "粘贴你的 API Key…",
                    text: Binding(
                        get: { appState.config.asrConfig.apiKey },
                        set: {
                            appState.config.asrConfig.apiKey = $0
                            appState.persistConfig()
                        }
                    ),
                    isSecret: true,
                    isRevealed: $showASRKey
                )

                if appState.config.asrConfig.provider == .volcengine {
                    credentialInput(
                        label: "火山引擎 App ID",
                        placeholder: "输入 App ID",
                        text: Binding(
                            get: { appState.config.asrConfig.volcengineAppID },
                            set: {
                                appState.config.asrConfig.volcengineAppID = $0
                                appState.persistConfig()
                            }
                        ),
                        isSecret: false,
                        isRevealed: .constant(true)
                    )
                }

                if case .failed(let error) = appState.asrVerification {
                    Text(error.localizedDescription)
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.danger)
                }

                Button {
                    Task { await appState.verifyASR() }
                } label: {
                    Label(
                        appState.asrVerification.isVerifying ? "正在验证连接…" : "验证 ASR 连接",
                        systemImage: "checkmark.shield"
                    )
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 46))
                .disabled(appState.asrVerification.isVerifying)

                Divider().overlay(VoicePiTheme.Colors.separator)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LLM 文本精炼（可选）")
                            .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                            .foregroundStyle(VoicePiTheme.Colors.text)
                        Text("默认关闭，填入 Key 后自动去口头禅并按模板润色")
                            .font(VoicePiTheme.Typography.caption.weight(.regular))
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Toggle("LLM 文本精炼", isOn: Binding(
                        get: { appState.config.refinementConfig.enabled },
                        set: { enabled in
                            appState.config.refinementConfig.enabled = enabled
                            appState.persistConfig()
                        }
                    ))
                    .labelsHidden()
                    .tint(VoicePiTheme.Colors.accent)
                }

                if appState.config.refinementConfig.enabled {
                    credentialInput(
                        label: "LLM API Key（OpenAI 兼容）",
                        placeholder: "sk-...",
                        text: Binding(
                            get: { appState.config.refinementConfig.apiKey },
                            set: {
                                appState.config.refinementConfig.apiKey = $0
                                appState.persistConfig()
                            }
                        ),
                        isSecret: true,
                        isRevealed: $showRefinementKey
                    )

                    Button {
                        Task { await appState.verifyRefinement() }
                    } label: {
                        Text(appState.refinementVerification.isVerifying ? "正在验证精炼接口…" : "验证精炼连接")
                    }
                    .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 44))
                    .disabled(appState.refinementVerification.isVerifying)
                }
            }
        }
    }

    // MARK: - Step 2: Microphone Permission & Orange Indicator Transparency

    private var stepTwoMicrophoneCard: some View {
        VoicePiCard(padding: 22) {
            VStack(alignment: .leading, spacing: 12) {
                stepBadgeHeader(
                    number: "2",
                    title: "麦克风与待命橙点说明",
                    trailing: VoicePiPillBadge(
                        appState.diagnostics.microphone.label,
                        style: appState.diagnostics.microphone == .granted ? .live : .warning
                    )
                )

                Text("开启后台语音会话保活时，iOS 顶部状态栏会显示系统橙色麦克风指示点。")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.text)

                Text("待命期间 VoicePi 默认启用输入静音并丢弃所有音频帧，不会录制或上传任何声音；空闲 15 分钟（可调 5/15/30 分钟）自动释放会话，AirPods 听歌保持高清 A2DP 立体声。")
                    .font(VoicePiTheme.Typography.caption.weight(.regular))
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .lineSpacing(3)

                if appState.diagnostics.microphone != .granted {
                    Button {
                        if appState.diagnostics.microphone == .denied {
                            appState.openSystemSettings()
                        } else {
                            Task { await appState.requestMicrophonePermission() }
                        }
                    } label: {
                        Label(
                            appState.diagnostics.microphone == .denied ? "前往系统设置开启麦克风" : "授权麦克风权限",
                            systemImage: "mic.fill"
                        )
                    }
                    .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 46))
                }
            }
        }
    }

    // MARK: - Step 3: Enable Keyboard + Allow Full Access

    private var stepThreeKeyboardCard: some View {
        VoicePiCard(padding: 22) {
            VStack(alignment: .leading, spacing: 12) {
                stepBadgeHeader(
                    number: "3",
                    title: "启用键盘与「允许完全访问」",
                    trailing: VoicePiPillBadge(
                        appState.diagnostics.keyboardEnabled ? "已添加" : "待配置",
                        style: appState.diagnostics.keyboardEnabled ? .live : .muted
                    )
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 打开系统设置 → VoicePi → 键盘。")
                    Text("2. 打开「VoicePi」键盘开关。")
                    Text("3. 打开「允许完全访问」以启用 App Group 零跳转语音同步。")
                }
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)

                Button {
                    appState.openSystemSettings()
                } label: {
                    Label("前往系统设置", systemImage: "gearshape.fill")
                }
                .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, height: 46))
            }
        }
    }

    // MARK: - Step 4: Control Center / Action Button AudioRecordingIntent Guide

    private var stepFourControlCenterCard: some View {
        VoicePiCard(padding: 22) {
            VStack(alignment: .leading, spacing: 12) {
                stepBadgeHeader(
                    number: "4",
                    title: "控制中心 / 操作按钮 0 跳转",
                    trailing: VoicePiPillBadge("iOS 18+", style: .accent)
                )

                Text("把「VoicePi 后台语音会话」开关添加到控制中心、锁屏底部或 iPhone 操作按钮，即可通过 AudioRecordingIntent 静默点亮保活与灵动岛——连冷启动都不必切换 App。")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .lineSpacing(3)
            }
        }
    }

    private var completeButton: some View {
        Button {
            appState.completeOnboarding()
            dismiss()
        } label: {
            Text("开始使用 VoicePi")
        }
        .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))
    }

    // MARK: - Subcomponents

    private var asrBadge: VoicePiPillBadge {
        switch appState.asrVerification {
        case .verified, .configured:
            return VoicePiPillBadge("已校验", style: .live)
        case .verifying:
            return VoicePiPillBadge("校验中", style: .warning)
        case .failed:
            return VoicePiPillBadge("需检查", style: .danger)
        case .unverified:
            return VoicePiPillBadge(
                appState.config.asrConfig.isConfigured(for: appState.config.asrConfig.provider) ? "已填写" : "必填",
                style: .accent
            )
        }
    }

    private func stepBadgeHeader(number: String, title: String, trailing: VoicePiPillBadge) -> some View {
        HStack(spacing: 10) {
            Text(number)
                .font(VoicePiTheme.Typography.tabularMono)
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .frame(width: 28, height: 28)
                .background(VoicePiTheme.Colors.accent, in: Circle())
                .accessibilityHidden(true)

            Text(title)
                .font(VoicePiTheme.Typography.headline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
    }

    private func credentialInput(
        label: String,
        placeholder: String,
        text: Binding<String>,
        isSecret: Bool,
        isRevealed: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)

            HStack(spacing: 6) {
                Group {
                    if !isSecret || isRevealed.wrappedValue {
                        TextField(placeholder, text: text)
                    } else {
                        SecureField(placeholder, text: text)
                    }
                }
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if isSecret {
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
            }
            .padding(.leading, 12)
            .padding(.trailing, isSecret ? 4 : 12)
            .frame(minHeight: VoicePiTheme.Layout.touchMin)
            .background(
                VoicePiTheme.Colors.fill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
    }
}
