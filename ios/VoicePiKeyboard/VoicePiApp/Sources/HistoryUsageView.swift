import SwiftUI
import UIKit
import VoicePiCore

/// Tab 3 · History & Lexicon ("记录") — mirrors `app-history.html` with 3 tabular KPI cards,
/// 20-day 10×2 heatmap, `SharedLexicon` status strip, and searchable history list.
struct HistoryUsageView: View {
    let appState: AppState

    @State private var searchQuery: String = ""
    @State private var showSearchField: Bool = false
    @State private var copiedEntryID: UUID?
    @State private var entryPendingDelete: HistoryEntry?

    private static let kpiColumns: [GridItem] = Array(
        repeating: GridItem(.flexible(), spacing: 10),
        count: 3
    )

    private var filteredEntries: [HistoryEntry] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return appState.historyEntries }
        return appState.historyEntries.filter {
            $0.text.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VoicePiTheme.Layout.sectionGap) {
                headerBar
                kpiGrid
                UsageHeatmapView(
                    buckets: appState.dailyActivityBuckets,
                    averagePerDay: appState.averageDailyTranscripts
                )
                lexiconBanner
                historyListSection
            }
            .padding(.horizontal, VoicePiTheme.Layout.pageMargin)
            .padding(.top, VoicePiTheme.Layout.space3)
            .padding(.bottom, VoicePiTheme.Layout.space5)
        }
        .scrollIndicators(.hidden)
        .background(VoicePiTheme.Colors.bg.ignoresSafeArea())
        .confirmationDialog(
            "删除这条转写记录？",
            isPresented: Binding(
                get: { entryPendingDelete != nil },
                set: { if !$0 { entryPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除记录", role: .destructive) {
                if let entry = entryPendingDelete {
                    appState.deleteHistoryEntry(id: entry.id)
                }
                entryPendingDelete = nil
            }
            Button("取消", role: .cancel) {
                entryPendingDelete = nil
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: VoicePiTheme.Layout.space3) {
            Text("记录")
                .font(VoicePiTheme.Typography.largeTitle)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: VoicePiTheme.Layout.space2)

            VoicePiPillBadge("近 20 天", style: .accent)
        }
        .padding(.top, VoicePiTheme.Layout.space1)
    }

    // MARK: - 3-Column Tabular KPI Grid

    private var kpiGrid: some View {
        LazyVGrid(columns: Self.kpiColumns, spacing: 10) {
            kpiCard(
                value: "\(appState.totalCommitDisplayCount)",
                label: "累计上屏",
                accented: false
            )
            kpiCard(
                value: appState.formattedTotalAudioDuration,
                label: "语音时长",
                accented: false
            )
            kpiCard(
                value: "\(appState.learnedPhraseCount)",
                label: "学习词条",
                accented: true
            )
        }
    }

    private func kpiCard(value: String, label: String, accented: Bool) -> some View {
        VoicePiCard(
            cornerRadius: 18,
            insets: EdgeInsets(top: 16, leading: 14, bottom: 16, trailing: 14)
        ) {
            VStack(alignment: .leading, spacing: 5) {
                Text(value)
                    .font(VoicePiTheme.Typography.tabularTitle)
                    .foregroundStyle(accented ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(label)
                    .font(VoicePiTheme.Typography.caption.weight(.medium))
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - SharedLexicon Status Strip

    private var lexiconBanner: some View {
        HStack(spacing: VoicePiTheme.Layout.space2) {
            Text("SharedLexicon 已提取 \(appState.learnedPhraseCount) 词")
                .font(VoicePiTheme.Typography.tabularSubheadline.weight(.semibold))
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .lineLimit(1)

            Spacer(minLength: VoicePiTheme.Layout.space2)

            Text("供拼音键盘置顶")
                .font(VoicePiTheme.Typography.caption)
                .foregroundStyle(VoicePiTheme.Colors.accent)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            VoicePiTheme.Colors.accentSoft,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(VoicePiTheme.Colors.accent.opacity(0.24), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Searchable History List

    private var historyListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VoicePiSectionHeader("转写历史") {
                Button {
                    showSearchField.toggle()
                    if !showSearchField {
                        searchQuery = ""
                    }
                } label: {
                    Label(showSearchField ? "收起搜索" : "搜索", systemImage: "magnifyingglass")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.accent)
                        .frame(minWidth: VoicePiTheme.Layout.touchMin, minHeight: VoicePiTheme.Layout.touchMin, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if showSearchField {
                searchBar
            }

            let items = filteredEntries
            if items.isEmpty {
                VoicePiCard(padding: 18) {
                    Text(searchQuery.isEmpty ? "暂无历史转写记录，开始说话后会自动保存在这里。" : "未找到包含「\(searchQuery)」的转写记录。")
                        .font(VoicePiTheme.Typography.subheadline)
                        .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                }
            } else {
                VoicePiCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 {
                                Divider()
                                    .overlay(VoicePiTheme.Colors.separator)
                            }
                            historyEntryRow(entry)
                        }
                    }
                }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: VoicePiTheme.Layout.space2) {
            Image(systemName: "magnifyingglass")
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                .accessibilityHidden(true)

            TextField("搜索转写内容…", text: $searchQuery)
                .font(VoicePiTheme.Typography.subheadline)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(VoicePiTheme.Colors.textTertiary)
                        .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索关键词")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: VoicePiTheme.Layout.touchMin)
        .background(
            VoicePiTheme.Colors.surface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(VoicePiTheme.Colors.separator, lineWidth: 1)
        )
    }

    private func historyEntryRow(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: VoicePiTheme.Layout.space2) {
                Text("\(appState.config.activeProfile?.title ?? "日常润色") · \(appState.config.asrConfig.provider.shortTitle)")
                    .font(VoicePiTheme.Typography.caption)
                    .foregroundStyle(VoicePiTheme.Colors.accent)
                    .lineLimit(1)

                Spacer(minLength: VoicePiTheme.Layout.space2)

                Text(Self.formatEntryTimestamp(entry))
                    .font(VoicePiTheme.Typography.tabularCaption)
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)
            }

            Text(entry.text)
                .font(VoicePiTheme.Typography.body)
                .foregroundStyle(VoicePiTheme.Colors.text)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: VoicePiTheme.Layout.space2) {
                Text("\(entry.characterCount + entry.wordCount) 字词")
                    .font(VoicePiTheme.Typography.tabularCaption)
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)

                Spacer()

                Button {
                    UIPasteboard.general.string = entry.text
                    copiedEntryID = entry.id
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedEntryID == entry.id {
                            copiedEntryID = nil
                        }
                    }
                } label: {
                    Label(copiedEntryID == entry.id ? "已复制" : "复制", systemImage: "doc.on.doc")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(
                            copiedEntryID == entry.id ? VoicePiTheme.Colors.live : VoicePiTheme.Colors.accent
                        )
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(VoicePiTheme.Colors.fill, in: Capsule())
                        .frame(minHeight: VoicePiTheme.Layout.touchMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制这条转写")

                Button(role: .destructive) {
                    entryPendingDelete = entry
                } label: {
                    Image(systemName: "trash")
                        .font(VoicePiTheme.Typography.caption)
                        .foregroundStyle(VoicePiTheme.Colors.danger)
                        .frame(width: 34, height: 34)
                        .background(VoicePiTheme.Colors.danger.opacity(0.10), in: Circle())
                        .frame(width: VoicePiTheme.Layout.touchMin, height: VoicePiTheme.Layout.touchMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除这条转写")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 17)
    }

    private static func formatEntryTimestamp(_ entry: HistoryEntry) -> String {
        let timeStr = entry.createdAt.formatted(date: .omitted, time: .shortened)
        let seconds = Double(entry.recordingDurationMilliseconds) / 1000.0
        if seconds > 0 {
            return String(format: "%@ · %.1fs", timeStr, seconds)
        }
        return timeStr
    }
}
