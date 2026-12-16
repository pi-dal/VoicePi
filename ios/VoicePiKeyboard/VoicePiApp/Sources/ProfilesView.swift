import SwiftUI
import VoicePiCore

/// Tab 2 · Prompt Profiles ("模板") — mirrors `app-profiles.html` with 5 keyboard slots
/// plus an unlimited profile library.
struct ProfilesView: View {
    let appState: AppState

    @State private var editorContext: ProfileEditorContext?
    @State private var slotPickerTargetSlot: Int?
    @State private var profilePendingSlotReplacement: PromptProfile?
    @State private var isManagingLibrary = false

    private struct KeyboardSlotItem: Identifiable {
        let index: Int
        let profile: PromptProfile?
        var id: Int { index }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                headerBar
                keyboardSlotsSection
                librarySection
            }
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.top, VoicePiTheme.Layout.space3)
            .padding(.bottom, VoicePiTheme.Layout.space5)
        }
        .scrollIndicators(.hidden)
        .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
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
            "选择要替换的键盘快捷槽位",
            isPresented: Binding(
                get: { profilePendingSlotReplacement != nil },
                set: { if !$0 { profilePendingSlotReplacement = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let profile = profilePendingSlotReplacement {
                ForEach(0..<5, id: \.self) { slotIdx in
                    let currentName = appState.config.keyboardActiveProfiles[slotIdx].profile?.title ?? "空槽位"
                    Button("槽位 \(slotIdx + 1)（当前：\(currentName)）") {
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

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
            Text("模板")
                .font(VoicePiTheme.Typography.largeTitle)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: VoicePiTheme.Layout.space2)

            Button {
                editorContext = ProfileEditorContext(
                    profile: nil,
                    preselectedSlotIndex: appState.firstEmptySlotIndex()
                )
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(VoicePiTheme.Typography.caption.weight(.bold))
                    Text("新建模板")
                        .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                }
                .foregroundStyle(VoicePiTheme.Colors.accentText)
                .padding(.horizontal, 15)
                .frame(minHeight: VoicePiTheme.Layout.touchMin)
                .background(VoicePiTheme.Colors.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("新建语音精炼模板")
        }
        .padding(.top, VoicePiTheme.Layout.space1)
    }

    // MARK: - Section 1: 5 Keyboard Active Slots

    private var keyboardSlotsSection: some View {
        let slots = appState.config.keyboardActiveProfiles.map {
            KeyboardSlotItem(index: $0.index, profile: $0.profile)
        }

        return VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader(
                "键盘快捷槽位（5 位置）",
                trailingText: "已占 \(appState.occupiedKeyboardSlotCount) / 5"
            )

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(slots) { item in
                        if item.index > 0 {
                            Divider()
                                .overlay(VoicePiTheme.Colors.separator)
                        }
                        if let profile = item.profile {
                            occupiedSlotRow(slotIndex: item.index, profile: profile)
                        } else {
                            emptySlotRow(slotIndex: item.index)
                        }
                    }
                }
            }
        }
    }

    private func occupiedSlotRow(slotIndex: Int, profile: PromptProfile) -> some View {
        let isSelected = slotIndex == appState.config.selectedKeyboardActiveIndex

        return HStack(spacing: 14) {
            Button {
                appState.selectActiveSlot(slotIndex)
            } label: {
                HStack(spacing: 14) {
                    slotNumberBadge(slotIndex + 1, isInUse: isSelected, isEmpty: false)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(profile.title)
                                .font(VoicePiTheme.Typography.headline)
                                .foregroundStyle(VoicePiTheme.Colors.text)
                                .lineLimit(1)

                            if isSelected {
                                Text("使用中")
                                    .font(VoicePiTheme.Typography.caption)
                                    .foregroundStyle(VoicePiTheme.Colors.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                            }
                        }

                        Text(profile.promptBody)
                            .font(VoicePiTheme.Typography.caption.weight(.regular))
                            .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("槽位 \(slotIndex + 1)，\(profile.title)\(isSelected ? "，使用中" : "")")

            Menu {
                Button {
                    appState.selectActiveSlot(slotIndex)
                } label: {
                    Label("设为当前使用", systemImage: "checkmark.circle")
                }
                Button {
                    editorContext = ProfileEditorContext(profile: profile, preselectedSlotIndex: slotIndex)
                } label: {
                    Label("编辑模板", systemImage: "pencil")
                }
                Button {
                    slotPickerTargetSlot = slotIndex
                } label: {
                    Label("更换槽位模板", systemImage: "arrow.left.arrow.right")
                }
                Button(role: .destructive) {
                    appState.removeProfileFromSlot(slotIndex)
                } label: {
                    Label("移出键盘槽位", systemImage: "minus.circle")
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(VoicePiTheme.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                    .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("管理槽位 \(slotIndex + 1)")
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
    }

    private func emptySlotRow(slotIndex: Int) -> some View {
        Button {
            slotPickerTargetSlot = slotIndex
        } label: {
            HStack(spacing: 14) {
                slotNumberBadge(slotIndex + 1, isInUse: false, isEmpty: true)

                Text("空槽位 · 从下方模板库指派")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text("添加")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(VoicePiTheme.Colors.fill, in: Capsule())
            }
            .padding(.horizontal, 18)
            .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("为键盘空槽位 \(slotIndex + 1) 指派模板")
    }

    private func slotNumberBadge(_ number: Int, isInUse: Bool, isEmpty: Bool) -> some View {
        Text("\(number)")
            .font(VoicePiTheme.Typography.tabularMono)
            .foregroundStyle(isInUse ? VoicePiTheme.Colors.accentText : VoicePiTheme.Colors.accent)
            .frame(width: 34, height: 34)
            .background(
                isInUse ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.fill,
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .opacity(isEmpty ? 0.5 : 1.0)
            .accessibilityHidden(true)
    }

    // MARK: - Section 2: Full Unlimited Profile Library

    private var librarySection: some View {
        let profiles = appState.config.profiles

        return VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("全部模板库（共 \(profiles.count) 个）") {
                Button {
                    isManagingLibrary.toggle()
                } label: {
                    Text(isManagingLibrary ? "完成" : "管理")
                        .font(VoicePiTheme.Typography.tabularCaption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .frame(minWidth: VoicePiTheme.Layout.touchMin, minHeight: VoicePiTheme.Layout.touchMin, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            VoicePiCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(profiles.enumerated()), id: \.element.id) { idx, profile in
                        if idx > 0 {
                            Divider()
                                .overlay(VoicePiTheme.Colors.separator)
                        }
                        libraryRow(profile)
                    }
                }
            }
        }
    }

    private func libraryRow(_ profile: PromptProfile) -> some View {
        let assignedSlot = appState.slotIndex(for: profile.id)

        return HStack(spacing: 12) {
            Button {
                editorContext = ProfileEditorContext(profile: profile, preselectedSlotIndex: assignedSlot)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.title)
                        .font(VoicePiTheme.Typography.headline)
                        .foregroundStyle(VoicePiTheme.Colors.text)
                        .lineLimit(1)

                    Text(profile.promptBody)
                        .font(VoicePiTheme.Typography.caption.weight(.regular))
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isManagingLibrary {
                Button(role: .destructive) {
                    appState.deleteProfile(id: profile.id)
                } label: {
                    Image(systemName: "trash")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.danger)
                        .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(appState.config.profiles.count <= 1)
                .opacity(appState.config.profiles.count <= 1 ? 0.35 : 1.0)
                .accessibilityLabel("删除模板 \(profile.title)")
            } else if let slot = assignedSlot {
                Menu {
                    Button {
                        editorContext = ProfileEditorContext(profile: profile, preselectedSlotIndex: slot)
                    } label: {
                        Label("编辑模板", systemImage: "pencil")
                    }
                    Button {
                        profilePendingSlotReplacement = profile
                    } label: {
                        Label("更换所在槽位", systemImage: "arrow.left.arrow.right")
                    }
                    Button(role: .destructive) {
                        appState.removeProfileFromSlot(slot)
                    } label: {
                        Label("移出槽位 \(slot + 1)", systemImage: "minus.circle")
                    }
                } label: {
                    Text("槽位 \(slot + 1)")
                        .font(VoicePiTheme.Typography.tabularCaption)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(VoicePiTheme.Colors.fill, in: Capsule())
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                }
            } else {
                Button {
                    if let emptySlot = appState.firstEmptySlotIndex() {
                        appState.assignProfile(id: profile.id, toSlot: emptySlot)
                    } else {
                        profilePendingSlotReplacement = profile
                    }
                } label: {
                    Text("放入槽位")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(VoicePiTheme.Colors.accentSoft, in: Capsule())
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("将 \(profile.title) 放入键盘槽位")
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoicePiTheme.Layout.space4) {
                    VoicePiSectionHeader("选择模板放入键盘槽位 \(slotIndex + 1)")

                    VoicePiCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(appState.config.profiles.enumerated()), id: \.element.id) { idx, profile in
                                if idx > 0 {
                                    Divider().overlay(VoicePiTheme.Colors.separator)
                                }
                                Button {
                                    appState.assignProfile(id: profile.id, toSlot: slotIndex)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(profile.title)
                                                .font(VoicePiTheme.Typography.headline)
                                                .foregroundStyle(VoicePiTheme.Colors.text)
                                            Text(profile.promptBody)
                                                .font(VoicePiTheme.Typography.caption.weight(.regular))
                                                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        if let current = appState.slotIndex(for: profile.id) {
                                            VoicePiPillBadge("槽位 \(current + 1)", style: .muted)
                                        } else {
                                            Image(systemName: "plus.circle.fill")
                                                .foregroundStyle(VoicePiTheme.Colors.accent)
                                        }
                                    }
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: VoicePiTheme.Layout.rowMinHeight)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button {
                        dismiss()
                        onCreateNew()
                    } label: {
                        Label("新建模板并放入槽位 \(slotIndex + 1)", systemImage: "plus")
                    }
                    .buttonStyle(VoicePiPrimaryButtonStyle(fullWidth: true))
                }
                .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
                .padding(.vertical, VoicePiTheme.Layout.space4)
            }
            .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
            .navigationTitle("指派键盘槽位 \(slotIndex + 1)")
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
