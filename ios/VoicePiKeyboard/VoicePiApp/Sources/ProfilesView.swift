import SwiftUI
import VoicePiCore

/// Tab 2 · Prompt Profiles ("模板") — single deduplicated native `.insetGrouped` list:
/// Section 1: Keyboard quick slots (up to 5 pinned, tap to activate)
/// Section 2: Remaining unassigned library profiles (only shown when non-empty)
struct ProfilesView: View {
    let appState: AppState

    @State private var editorContext: ProfileEditorContext?
    @State private var slotPickerTargetSlot: Int?
    @State private var profilePendingSlotReplacement: PromptProfile?

    private struct PinnedSlotRowItem: Identifiable {
        let slotIndex: Int
        let profile: PromptProfile
        var id: String { "\(slotIndex)-\(profile.id)" }
    }

    private var pinnedSlots: [PinnedSlotRowItem] {
        appState.config.keyboardActiveProfiles.compactMap { item in
            guard let profile = item.profile else { return nil }
            return PinnedSlotRowItem(slotIndex: item.index, profile: profile)
        }
    }

    private var unassignedProfiles: [PromptProfile] {
        appState.config.profiles.filter { appState.slotIndex(for: $0.id) == nil }
    }

    var body: some View {
        NavigationStack {
            List {
                pinnedSlotsSection

                if !unassignedProfiles.isEmpty {
                    otherProfilesSection
                }
            }
            .listStyle(.insetGrouped)
            .voicePiGroupedListCanvas()
            .navigationTitle("模板")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editorContext = ProfileEditorContext(
                            profile: nil,
                            preselectedSlotIndex: appState.firstEmptySlotIndex()
                        )
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建模板")
                }
            }
            .sheet(item: $editorContext) { context in
                ProfileEditorSheet(appState: appState, context: context)
            }
            .sheet(item: Binding(
                get: { slotPickerTargetSlot.map { SlotSheetTarget(slotIndex: $0) } },
                set: { slotPickerTargetSlot = $0?.slotIndex }
            )) { target in
                AssignToSlotPickerSheet(appState: appState, slotIndex: target.slotIndex) {
                    editorContext = ProfileEditorContext(profile: nil, preselectedSlotIndex: target.slotIndex)
                }
            }
            .confirmationDialog(
                "选择要替换的键盘槽位",
                isPresented: Binding(
                    get: { profilePendingSlotReplacement != nil },
                    set: { if !$0 { profilePendingSlotReplacement = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let profile = profilePendingSlotReplacement {
                    ForEach(0..<5, id: \.self) { slotIdx in
                        let currentName = appState.config.keyboardActiveProfiles[slotIdx].profile?.title ?? "空槽位"
                        Button("槽位 \(slotIdx + 1)（\(currentName)）") {
                            appState.assignProfile(id: profile.id, toSlot: slotIdx)
                            profilePendingSlotReplacement = nil
                        }
                    }
                }
                Button("取消", role: .cancel) {
                    profilePendingSlotReplacement = nil
                }
            }
        }
    }

    // MARK: - Section 1: Keyboard Quick Slots

    private var pinnedSlotsSection: some View {
        Section {
            ForEach(pinnedSlots) { item in
                let isSelected = item.slotIndex == appState.config.selectedKeyboardActiveIndex
                Button {
                    appState.selectActiveSlot(item.slotIndex)
                } label: {
                    HStack(spacing: 14) {
                        Text("\(item.slotIndex + 1)")
                            .font(VoicePiTheme.Typography.tabularMono)
                            .foregroundStyle(isSelected ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.textTertiary)
                            .frame(width: 22, alignment: .center)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.profile.title)
                                .font(VoicePiTheme.Typography.headline)
                                .foregroundStyle(VoicePiTheme.Colors.text)
                                .lineLimit(1)

                            if !item.profile.promptBody.isEmpty {
                                Text(item.profile.promptBody)
                                    .font(VoicePiTheme.Typography.caption.weight(.regular))
                                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                                .foregroundStyle(VoicePiTheme.Colors.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .voicePiGroupedRow()
                .accessibilityLabel("\(item.profile.title)\(isSelected ? "，当前使用" : "")")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        appState.removeProfileFromSlot(item.slotIndex)
                    } label: {
                        Label("移出", systemImage: "pin.slash")
                    }
                    .tint(VoicePiTheme.Colors.warning)

                    Button {
                        editorContext = ProfileEditorContext(
                            profile: item.profile,
                            preselectedSlotIndex: item.slotIndex
                        )
                    } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .tint(VoicePiTheme.Colors.accent)
                }
                .contextMenu {
                    Button {
                        appState.selectActiveSlot(item.slotIndex)
                    } label: {
                        Label("设为当前", systemImage: "checkmark.circle")
                    }
                    Button {
                        editorContext = ProfileEditorContext(
                            profile: item.profile,
                            preselectedSlotIndex: item.slotIndex
                        )
                    } label: {
                        Label("编辑模板", systemImage: "pencil")
                    }
                    Button {
                        appState.removeProfileFromSlot(item.slotIndex)
                    } label: {
                        Label("移出键盘快捷", systemImage: "pin.slash")
                    }
                    if appState.config.profiles.count > 1 {
                        Button(role: .destructive) {
                            appState.deleteProfile(id: item.profile.id)
                        } label: {
                            Label("删除模板", systemImage: "trash")
                        }
                    }
                }
            }

            if let emptySlot = appState.firstEmptySlotIndex() {
                Button {
                    if unassignedProfiles.isEmpty {
                        editorContext = ProfileEditorContext(profile: nil, preselectedSlotIndex: emptySlot)
                    } else {
                        slotPickerTargetSlot = emptySlot
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus")
                            .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                            .foregroundStyle(VoicePiTheme.Colors.accent)
                            .frame(width: 22, alignment: .center)

                        Text("添加快捷模板")
                            .font(VoicePiTheme.Typography.subheadline.weight(.medium))
                            .foregroundStyle(VoicePiTheme.Colors.accent)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .voicePiGroupedRow()
            }
        } header: {
            Text("键盘快捷 · \(appState.occupiedKeyboardSlotCount)/5")
        } footer: {
            Text("点按切换当前模板，左滑可编辑或移出快捷槽位。")
        }
    }

    // MARK: - Section 2: Unassigned Library Profiles (Zero Duplication)

    private var otherProfilesSection: some View {
        Section {
            ForEach(unassignedProfiles) { profile in
                Button {
                    editorContext = ProfileEditorContext(profile: profile, preselectedSlotIndex: nil)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(profile.title)
                            .font(VoicePiTheme.Typography.headline)
                            .foregroundStyle(VoicePiTheme.Colors.text)
                            .lineLimit(1)

                        if !profile.promptBody.isEmpty {
                            Text(profile.promptBody)
                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .voicePiGroupedRow()
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        pinProfileToKeyboard(profile)
                    } label: {
                        Label("快捷", systemImage: "pin")
                    }
                    .tint(VoicePiTheme.Colors.accent)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if appState.config.profiles.count > 1 {
                        Button(role: .destructive) {
                            appState.deleteProfile(id: profile.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                .contextMenu {
                    Button {
                        pinProfileToKeyboard(profile)
                    } label: {
                        Label("添加到键盘快捷", systemImage: "pin")
                    }
                    Button {
                        editorContext = ProfileEditorContext(profile: profile, preselectedSlotIndex: nil)
                    } label: {
                        Label("编辑模板", systemImage: "pencil")
                    }
                    if appState.config.profiles.count > 1 {
                        Button(role: .destructive) {
                            appState.deleteProfile(id: profile.id)
                        } label: {
                            Label("删除模板", systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            Text("其他模板")
        } footer: {
            Text("右滑可加入键盘快捷，点按可编辑内容。")
        }
    }

    private func pinProfileToKeyboard(_ profile: PromptProfile) {
        if let emptySlot = appState.firstEmptySlotIndex() {
            appState.assignProfile(id: profile.id, toSlot: emptySlot)
        } else {
            profilePendingSlotReplacement = profile
        }
    }
}

// MARK: - Slot Picker Sheet

private struct SlotSheetTarget: Identifiable {
    let slotIndex: Int
    var id: Int { slotIndex }
}

private struct AssignToSlotPickerSheet: View {
    let appState: AppState
    let slotIndex: Int
    let onCreateNew: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var candidates: [PromptProfile] {
        appState.config.profiles.filter { appState.slotIndex(for: $0.id) == nil }
    }

    var body: some View {
        NavigationStack {
            List {
                if !candidates.isEmpty {
                    Section("从模板库选择") {
                        ForEach(candidates) { profile in
                            Button {
                                appState.assignProfile(id: profile.id, toSlot: slotIndex)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.title)
                                        .font(VoicePiTheme.Typography.headline)
                                        .foregroundStyle(VoicePiTheme.Colors.text)
                                    if !profile.promptBody.isEmpty {
                                        Text(profile.promptBody)
                                            .font(VoicePiTheme.Typography.caption.weight(.regular))
                                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .voicePiGroupedRow()
                        }
                    }
                }

                Section {
                    Button {
                        dismiss()
                        onCreateNew()
                    } label: {
                        Label("新建模板并放入槽位 \(slotIndex + 1)", systemImage: "plus")
                            .foregroundStyle(VoicePiTheme.Colors.accent)
                    }
                    .voicePiGroupedRow()
                }
            }
            .listStyle(.insetGrouped)
            .voicePiGroupedListCanvas()
            .navigationTitle("添加到槽位 \(slotIndex + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(VoicePiTheme.Colors.accent)
    }
}
