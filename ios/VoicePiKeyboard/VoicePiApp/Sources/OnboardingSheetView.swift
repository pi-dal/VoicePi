import SwiftUI
import VoicePiCore

/// Focused 4-step paged onboarding sheet in Sunny & Moonlight Native:
/// 1. ASR API Key (+ optional collapsible LLM refinement)
/// 2. Microphone permission & orange-indicator transparency
/// 3. Enable VoicePi keyboard + Allow Full Access
/// 4. Control Center / Action Button quick wake-up
struct OnboardingSheetView: View {
    @Bindable var appState: AppState

    @Environment(\.dismiss) private var dismiss
    @State private var currentStep = 0
    @State private var showASRKey = false
    @State private var showRefinementKey = false
    @State private var showOptionalRefinement = false

    private let totalSteps = 4

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                stepProgressBar
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                ScrollView {
                    VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionSpacing) {
                        switch currentStep {
                        case 0:
                            stepASR
                        case 1:
                            stepMicrophone
                        case 2:
                            stepKeyboard
                        default:
                            stepControlCenter
                        }
                    }
                    .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                    .padding(.top, 20)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)

                bottomActionBar
            }
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if currentStep > 0 {
                        Button("上一步") {
                            currentStep -= 1
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("稍后") {
                        appState.completeOnboarding()
                        dismiss()
                    }
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
            }
        }
        .tint(VoicePiTheme.Colors.accent)
    }

    // MARK: - Progress Bar

    private var stepProgressBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<totalSteps, id: \.self) { index in
                Capsule()
                    .fill(index <= currentStep ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.fillStrong)
                    .frame(height: 4)
            }
        }
        .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(currentStep + 1) 步，共 \(totalSteps) 步")
    }

    // MARK: - Step 1: ASR Key

    private var stepASR: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHero(
                icon: "waveform",
                title: "连接语音识别",
                subtitle: "选择识别服务商并填入 API Key，即可实时语音转写。"
            )

            VoicePiCard(padding: 18) {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("服务商", selection: Binding(
                        get: { appState.config.asrConfig.provider },
                        set: { appState.switchASRProvider(to: $0) }
                    )) {
                        Text(ASRProvider.aliyun.shortTitle).tag(ASRProvider.aliyun)
                        Text(ASRProvider.volcengine.shortTitle).tag(ASRProvider.volcengine)
                        Text(ASRProvider.openAICompatible.shortTitle).tag(ASRProvider.openAICompatible)
                    }
                    .pickerStyle(.segmented)

                    credentialInput(
                        label: appState.config.asrConfig.provider == .volcengine ? "Access Token" : "API Key",
                        placeholder: "粘贴密钥…",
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
                            label: "App ID",
                            placeholder: "输入火山引擎 App ID",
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

                    HStack {
                        Button {
                            Task { await appState.verifyASR() }
                        } label: {
                            Text(appState.asrVerification.isVerifying ? "校验中…" : "测试连接")
                                .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                                .foregroundStyle(VoicePiTheme.Colors.accent)
                                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                        }
                        .buttonStyle(.plain)
                        .disabled(appState.asrVerification.isVerifying)

                        Spacer()

                        verificationFeedback(appState.asrVerification)
                    }

                    if case .failed(let error) = appState.asrVerification {
                        Text(error.localizedDescription)
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.danger)
                    }
                }
            }

            VoicePiCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    Button {
                        showOptionalRefinement.toggle()
                    } label: {
                        HStack {
                            Text("可选：配置文本润色（LLM）")
                                .font(VoicePiTheme.Typography.subheadline.weight(.medium))
                                .foregroundStyle(VoicePiTheme.Colors.text)
                            Spacer()
                            Image(systemName: showOptionalRefinement ? "chevron.up" : "chevron.down")
                                .font(VoicePiTheme.Typography.caption)
                                .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showOptionalRefinement {
                        Toggle("启用文本润色", isOn: Binding(
                            get: { appState.config.refinementConfig.enabled },
                            set: { enabled in
                                appState.config.refinementConfig.enabled = enabled
                                appState.persistConfig()
                            }
                        ))
                        .tint(VoicePiTheme.Colors.accent)

                        if appState.config.refinementConfig.enabled {
                            credentialInput(
                                label: "OpenAI 兼容 API Key",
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
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 2: Microphone Permission

    private var stepMicrophone: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHero(
                icon: "mic.fill",
                title: "授权麦克风",
                subtitle: "开启后台语音待命后，可在键盘内直接说话，无需切回主应用。"
            )

            VoicePiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("关于状态栏橙色指示点")
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)

                    Text("待命期间系统会显示橙色麦克风点，此时默认静音且丢弃所有音频帧，不会录音或上传；空闲超时（5 / 15 / 30 分钟）自动关闭，AirPods 听歌保持高清音质。")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .lineSpacing(4)

                    if appState.diagnostics.microphone == .granted {
                        Label("已获得麦克风权限", systemImage: "checkmark.circle.fill")
                            .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                            .foregroundStyle(VoicePiTheme.Colors.live)
                            .padding(.top, 4)
                    } else {
                        Button {
                            if appState.diagnostics.microphone == .denied {
                                appState.openSystemSettings()
                            } else {
                                Task { await appState.requestMicrophonePermission() }
                            }
                        } label: {
                            Label(
                                appState.diagnostics.microphone == .denied ? "前往系统设置开启" : "立即授权麦克风",
                                systemImage: "mic.fill"
                            )
                        }
                        .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true))
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: - Step 3: Keyboard Setup

    private var stepKeyboard: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHero(
                icon: "keyboard",
                title: "启用 VoicePi 键盘",
                subtitle: "在系统设置中开启键盘并允许完全访问，即可随时语音输入。"
            )

            VoicePiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    numberedInstruction("1", "打开「系统设置 → VoicePi → 键盘」。")
                    numberedInstruction("2", "开启「VoicePi」键盘。")
                    numberedInstruction("3", "打开「允许完全访问」以同步后台语音。")

                    Button {
                        appState.openSystemSettings()
                    } label: {
                        Label("前往系统设置", systemImage: "gearshape")
                    }
                    .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true))
                    .padding(.top, 6)
                }
            }
        }
    }

    // MARK: - Step 4: Control Center Shortcut

    private var stepControlCenter: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHero(
                icon: "sparkles",
                title: "随时一键唤醒",
                subtitle: "将 VoicePi 开关加入控制中心或操作按钮，连冷启动都不用切换应用。"
            )

            VoicePiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    numberedInstruction("1", "右上角下拉打开「控制中心」，点按添加控制。")
                    numberedInstruction("2", "搜索并添加「VoicePi 后台语音会话」。")
                    numberedInstruction("3", "也可在「设置 → 操作按钮」绑定此开关。")
                }
            }
        }
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(VoicePiTheme.Colors.separator)

            Button {
                if currentStep < totalSteps - 1 {
                    currentStep += 1
                } else {
                    appState.completeOnboarding()
                    dismiss()
                }
            } label: {
                Text(currentStep < totalSteps - 1 ? "继续" : "开始使用 VoicePi")
            }
            .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.vertical, 14)
        }
        .background(VoicePiTheme.Colors.bg)
    }

    // MARK: - Helpers

    private func stepHero(icon: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VoicePiAcousticRing(isActive: true, isRecording: false, size: 56, systemImage: icon)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(VoicePiTheme.Typography.largeTitle)
                    .foregroundStyle(VoicePiTheme.Colors.text)

                Text(subtitle)
                    .font(VoicePiTheme.Typography.body)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .lineSpacing(3)
            }
        }
    }

    private func numberedInstruction(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number)
                .font(VoicePiTheme.Typography.tabularMono)
                .foregroundStyle(VoicePiTheme.Colors.accent)
            Text(text)
                .font(VoicePiTheme.Typography.body)
                .foregroundStyle(VoicePiTheme.Colors.text)
        }
    }

    @ViewBuilder
    private func verificationFeedback(_ state: VerificationState) -> some View {
        switch state {
        case .verified, .configured:
            Label("已校验", systemImage: "checkmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.live)
        case .verifying:
            ProgressView().controlSize(.small)
        case .failed:
            Label("需检查", systemImage: "exclamationmark.circle.fill")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.danger)
        case .unverified:
            EmptyView()
        }
    }

    private func credentialInput(
        label: String,
        placeholder: String,
        text: Binding<String>,
        isSecret: Bool,
        isRevealed: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
                .font(VoicePiTheme.Typography.body)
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
