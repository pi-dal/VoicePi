import SwiftUI
import VoicePiCore

struct ProfileEditorContext: Identifiable {
    let id = UUID()
    let profile: PromptProfile?
    let preselectedSlotIndex: Int?
}

/// Modal editor for creating or modifying a `PromptProfile` and assigning it to one of the 5 keyboard slots.
struct ProfileEditorSheet: View {
    let appState: AppState
    let context: ProfileEditorContext

    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var promptBody: String
    @State private var selectedSlotOption: Int // -1 = none, 0...4 = keyboard slot
    @State private var showDeleteConfirm = false

    private struct PresetTemplate: Identifiable {
        let id: String
        let title: String
        let prompt: String
    }

    private static let presets: [PresetTemplate] = [
        PresetTemplate(
            id: "daily",
            title: "日常润色",
            prompt: "去除口头禅、重复词和语气停顿，保持原本的表达意图和自然中文语序，不擅自扩写。"
        ),
        PresetTemplate(
            id: "wechat",
            title: "微信口语",
            prompt: "整理为自然轻松的聊天短句，去除卡顿和多余语气词，句末不强加书面句号。"
        ),
        PresetTemplate(
            id: "academic-en",
            title: "中译英 · 学术表达",
            prompt: "将中文口述准确翻译为地道、简洁的英文科研与技术表达，保留专业术语与符号。"
        ),
        PresetTemplate(
            id: "code-math",
            title: "代码与公式口述",
            prompt: "保留驼峰命名、API 标识符及希腊字母与数学公式（如 α, λ, σ, Δ, ≤, →），整理标点。"
        ),
    ]

    init(appState: AppState, context: ProfileEditorContext) {
        self.appState = appState
        self.context = context
        _title = State(initialValue: context.profile?.title ?? "")
        _promptBody = State(initialValue: context.profile?.promptBody ?? "")
        _selectedSlotOption = State(initialValue: context.preselectedSlotIndex ?? -1)
    }

    private var isEditingExisting: Bool {
        context.profile != nil
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                    nameAndPromptCard
                    if !isEditingExisting {
                        quickPresetsSection
                    }
                    slotAssignmentCard
                    if isEditingExisting, appState.config.profiles.count > 1 {
                        deleteButton
                    }
                }
                .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                .padding(.vertical, VoicePiTheme.Layout.space4)
            }
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle(isEditingExisting ? "编辑模板" : "新建模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveProfile()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
            .confirmationDialog(
                "确认删除该模板？",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除模板", role: .destructive) {
                    if let profile = context.profile {
                        appState.deleteProfile(id: profile.id)
                    }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .tint(VoicePiTheme.Colors.accent)
    }

    // MARK: - Form Fields

    private var nameAndPromptCard: some View {
        VoicePiCard(padding: 18) {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space4) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("模板名称")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)

                    TextField("例如：日常润色 / 代码公式", text: $title)
                        .font(VoicePiTheme.Typography.body)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .background(
                            VoicePiTheme.Colors.fill,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("LLM 精炼指令（Prompt）")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)

                    TextEditor(text: $promptBody)
                        .font(VoicePiTheme.Typography.body)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(minHeight: 132)
                        .background(
                            VoicePiTheme.Colors.fill,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
            }
        }
    }

    private var quickPresetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("快速套用常用模板")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.presets) { preset in
                        Button {
                            title = preset.title
                            promptBody = preset.prompt
                        } label: {
                            Text(preset.title)
                                .font(VoicePiTheme.Typography.caption)
                                .foregroundStyle(VoicePiTheme.Colors.accent)
                                .padding(.horizontal, 13)
                                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                                .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var slotAssignmentCard: some View {
        VoicePiCard(padding: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("键盘快捷槽位")
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                    Text("在键盘语音态一键切换前 5 个常用模板")
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Picker("键盘快捷槽位", selection: $selectedSlotOption) {
                    Text("仅存模板库").tag(-1)
                    ForEach(0..<5, id: \.self) { idx in
                        Text("槽位 \(idx + 1)").tag(idx)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            showDeleteConfirm = true
        } label: {
            Label("删除此模板", systemImage: "trash")
        }
        .buttonStyle(VoicePiSoftButtonStyle(fullWidth: true, tint: VoicePiTheme.Colors.danger))
    }

    // MARK: - Save

    private func saveProfile() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = promptBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }

        if var existing = context.profile {
            existing.title = cleanTitle
            existing.promptBody = cleanBody
            appState.updateProfile(existing)
            if selectedSlotOption >= 0 {
                appState.assignProfile(id: existing.id, toSlot: selectedSlotOption)
            } else if let prevSlot = appState.slotIndex(for: existing.id) {
                appState.removeProfileFromSlot(prevSlot)
            }
        } else {
            let slot = selectedSlotOption >= 0 ? selectedSlotOption : nil
            appState.createProfile(title: cleanTitle, promptBody: cleanBody, assignSlotIndex: slot)
        }
        dismiss()
    }
}
