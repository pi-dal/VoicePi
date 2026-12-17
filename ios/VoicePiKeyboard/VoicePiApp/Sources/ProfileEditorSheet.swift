import SwiftUI
import VoicePiCore

struct ProfileEditorContext: Identifiable {
    let id = UUID()
    let profile: PromptProfile?
    let preselectedSlotIndex: Int?
}

/// Native `.insetGrouped` modal editor for creating or editing a `PromptProfile`.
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
            title: "中译英 · 学术",
            prompt: "将中文口述准确翻译为地道、简洁的英文科研与技术表达，保留专业术语与符号。"
        ),
        PresetTemplate(
            id: "code-math",
            title: "代码与公式",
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
            List {
                Section("模板信息") {
                    TextField("模板名称，如：日常润色", text: $title)
                        .voicePiGroupedRow()

                    TextField("润色指令（Prompt）…", text: $promptBody, axis: .vertical)
                        .lineLimit(5...10)
                        .voicePiGroupedRow()
                }

                if !isEditingExisting {
                    Section("快速套用") {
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
                                            .frame(minHeight: 36)
                                            .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .voicePiGroupedRow()
                    }
                }

                Section {
                    Picker("键盘快捷槽位", selection: $selectedSlotOption) {
                        Text("仅存模板库").tag(-1)
                        ForEach(0..<5, id: \.self) { idx in
                            Text("槽位 \(idx + 1)").tag(idx)
                        }
                    }
                    .voicePiGroupedRow()
                } footer: {
                    Text("放入快捷槽位后，可在键盘语音态直接点选切换。")
                }

                if isEditingExisting, appState.config.profiles.count > 1 {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text("删除此模板")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .voicePiGroupedRow()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .voicePiGroupedListCanvas()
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
