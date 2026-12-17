import SwiftUI
import UIKit
import VoicePiCore

/// History & Usage detail view ("记录") pushed from `SessionHomeView`.
/// Uses native `.insetGrouped` list, `.searchable`, tap-to-copy, and swipe-to-delete.
struct HistoryUsageView: View {
    let appState: AppState

    @State private var searchQuery: String = ""
    @State private var copiedEntryID: UUID?

    private var filteredEntries: [HistoryEntry] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return appState.historyEntries }
        return appState.historyEntries.filter {
            $0.text.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        List {
            if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                overviewSection
            }

            historySection
        }
        .listStyle(.insetGrouped)
        .voicePiGroupedListCanvas()
        .navigationTitle("记录")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $searchQuery, prompt: "搜索转写内容")
    }

    // MARK: - Unified Overview (Inline Stats + Compact Heatmap)

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 0) {
                    statColumn(value: "\(appState.totalCommitDisplayCount)", label: "累计上屏")
                    verticalRule
                    statColumn(value: appState.formattedTotalAudioDuration, label: "语音时长")
                    verticalRule
                    statColumn(value: "\(appState.learnedPhraseCount)", label: "词库已学", accented: true)
                }

                Divider()
                    .overlay(VoicePiTheme.Colors.separator)

                UsageHeatmapView(
                    buckets: appState.dailyActivityBuckets,
                    averagePerDay: appState.averageDailyTranscripts
                )
            }
            .padding(.vertical, 8)
            .voicePiGroupedRow()
        }
    }

    private func statColumn(value: String, label: String, accented: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(VoicePiTheme.Typography.tabularTitle)
                .foregroundStyle(accented ? VoicePiTheme.Colors.accent : VoicePiTheme.Colors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(label)
                .font(VoicePiTheme.Typography.caption.weight(.regular))
                .foregroundStyle(VoicePiTheme.Colors.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var verticalRule: some View {
        Rectangle()
            .fill(VoicePiTheme.Colors.separator)
            .frame(width: 1, height: 32)
            .accessibilityHidden(true)
    }

    // MARK: - History Timeline

    private var historySection: some View {
        let items = filteredEntries

        return Section {
            if items.isEmpty {
                ContentUnavailableView(
                    searchQuery.isEmpty ? "暂无记录" : "无匹配结果",
                    systemImage: searchQuery.isEmpty ? "waveform" : "magnifyingglass",
                    description: Text(
                        searchQuery.isEmpty
                            ? "开始语音输入后，转写内容会自动保存在这里。"
                            : "试试其他关键词"
                    )
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(items) { entry in
                    historyRow(entry)
                        .voicePiGroupedRow()
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                appState.deleteHistoryEntry(id: entry.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                copyEntry(entry)
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            Button(role: .destructive) {
                                appState.deleteHistoryEntry(id: entry.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
            }
        } header: {
            if !items.isEmpty {
                Text("转写历史")
            }
        } footer: {
            if !items.isEmpty {
                Text("点按任意记录即可复制，左滑可删除。")
            }
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        Button {
            copyEntry(entry)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.text)
                    .font(VoicePiTheme.Typography.body)
                    .foregroundStyle(VoicePiTheme.Colors.text)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: VoicePiTheme.Layout.space2) {
                    Text(Self.formatEntryTimestamp(entry))
                        .font(VoicePiTheme.Typography.tabularCaption)
                        .foregroundStyle(VoicePiTheme.Colors.textTertiary)

                    Spacer()

                    if copiedEntryID == entry.id {
                        Label("已复制", systemImage: "checkmark")
                            .font(VoicePiTheme.Typography.caption)
                            .foregroundStyle(VoicePiTheme.Colors.live)
                    }
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制：\(entry.text)")
    }

    private func copyEntry(_ entry: HistoryEntry) {
        UIPasteboard.general.string = entry.text
        copiedEntryID = entry.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedEntryID == entry.id {
                copiedEntryID = nil
            }
        }
    }

    private static func formatEntryTimestamp(_ entry: HistoryEntry) -> String {
        let calendar = Calendar.current
        let datePart: String
        if calendar.isDateInToday(entry.createdAt) {
            datePart = entry.createdAt.formatted(date: .omitted, time: .shortened)
        } else {
            datePart = entry.createdAt.formatted(.dateTime.month().day().hour().minute())
        }
        let seconds = Double(entry.recordingDurationMilliseconds) / 1000.0
        if seconds > 0 {
            return String(format: "%@ · %.1fs", datePart, seconds)
        }
        return datePart
    }
}
