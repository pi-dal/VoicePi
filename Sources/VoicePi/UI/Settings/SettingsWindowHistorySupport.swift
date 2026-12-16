import AppKit
import Foundation

extension SettingsWindowSupport {
    static let historySearchPlaceholderText = "Search history..."

    static func historySummaryText(forEntryCount count: Int) -> String {
        guard count > 0 else {
            return "No history yet. Final transcript outputs will appear here after successful delivery."
        }

        let noun = count == 1 ? "entry" : "entries"
        return "Saved outputs: \(count) \(noun)"
    }

    static func historyUsageStatsText(for stats: HistoryUsageStats) -> String {
        guard stats.sessionCount > 0 else {
            return "Usage stats: No sessions yet."
        }

        let noun = stats.sessionCount == 1 ? "session" : "sessions"
        let recordingDurationText = historyRecordingDurationText(
            milliseconds: stats.totalRecordingDurationMilliseconds
        )
        return "Usage stats: \(stats.sessionCount) \(noun) • \(stats.totalCharacterCount) chars • \(stats.totalWordCount) words • \(recordingDurationText) recording"
    }

    static func historyRecordingDurationText(milliseconds: Int) -> String {
        let totalSeconds = max(0, milliseconds / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return "\(hours)h \(minutes)m \(seconds)s"
        }

        if minutes > 0 {
            return "\(minutes)m \(seconds)s"
        }

        return "\(seconds)s"
    }

    static func historySessionCountText(filteredCount: Int, totalCount: Int) -> String {
        let total = max(0, totalCount)
        let filtered = max(0, min(filteredCount, total))

        if filtered == total {
            let noun = total == 1 ? "session" : "sessions"
            return "\(total) \(noun)"
        }

        return "\(filtered) of \(total) sessions"
    }

    static func historyEmptyStateText(
        totalEntryCount: Int,
        filteredEntryCount: Int,
        query: String
    ) -> String {
        if totalEntryCount == 0 {
            return historySummaryText(forEntryCount: 0)
        }

        if filteredEntryCount > 0 {
            return ""
        }

        let trimmedQuery = DictionaryNormalization.trimmed(query)
        if !trimmedQuery.isEmpty {
            return "No history matches \"\(trimmedQuery)\"."
        }

        return "No history matches the current filters."
    }

    private static let historyRowTimestampLock = NSLock()
    private static let historyRowTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    static func historyListRowPresentation(for entry: HistoryEntry) -> HistoryListRowPresentation {
        let summary = historyListHeadlineAndExcerpt(for: entry.text)
        let timestampText = historyRowTimestampLock.withLock {
            historyRowTimestampFormatter.string(from: entry.createdAt)
        }
        return HistoryListRowPresentation(
            timestampText: timestampText,
            titleText: summary.title,
            excerptText: summary.excerpt,
            fileTypeText: "txt",
            durationText: historyRecordingDurationText(
                milliseconds: entry.recordingDurationMilliseconds
            ),
            charactersText: "\(entry.characterCount) chars",
            wordsText: "\(entry.wordCount) words"
        )
    }

    static func filteredHistoryEntries(
        _ entries: [HistoryEntry],
        query: String,
        dateFilter: HistoryListDateFilter,
        sortOrder: HistoryListSortOrder,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [HistoryEntry] {
        let normalizedQuery = DictionaryNormalization.normalized(query)
        let bounds = dateFilter.cutoffBounds(now: now, calendar: calendar)

        let filtered = entries.filter { entry in
            if let bounds {
                switch dateFilter {
                case .allDates:
                    break
                case .today:
                    guard entry.createdAt >= bounds.start && entry.createdAt < bounds.end else {
                        return false
                    }
                case .last7Days, .last30Days:
                    guard entry.createdAt >= bounds.start && entry.createdAt <= bounds.end else {
                        return false
                    }
                }
            }

            guard !normalizedQuery.isEmpty else {
                return true
            }

            return DictionaryNormalization.normalized(entry.text).contains(normalizedQuery)
        }

        switch sortOrder {
        case .newestFirst:
            return filtered.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        case .oldestFirst:
            return filtered.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        case .longestRecording:
            return filtered.sorted { lhs, rhs in
                if lhs.recordingDurationMilliseconds != rhs.recordingDurationMilliseconds {
                    return lhs.recordingDurationMilliseconds > rhs.recordingDurationMilliseconds
                }
                return lhs.createdAt > rhs.createdAt
            }
        case .mostWords:
            return filtered.sorted { lhs, rhs in
                if lhs.wordCount != rhs.wordCount {
                    return lhs.wordCount > rhs.wordCount
                }
                return lhs.createdAt > rhs.createdAt
            }
        }
    }

    static func historyUsageMetricCards(for stats: HistoryUsageStats) -> [HistoryUsageMetricCardPresentation] {
        HistoryUsageMetric.allCases.map { metric in
            HistoryUsageMetricCardPresentation(
                metric: metric,
                title: metric.title,
                valueText: metric.cardValueText(stats: stats),
                subtitleText: metric.subtitle
            )
        }
    }

    static func historyUsageVisualization(
        entries: [HistoryEntry],
        metric: HistoryUsageMetric,
        now: Date = Date(),
        timeRange: HistoryUsageTimeRange,
        calendar: Calendar = .current
    ) -> HistoryUsageVisualization {
        historyUsageVisualization(
            entries: entries,
            metric: metric,
            now: now,
            granularity: timeRange.timelineGranularity,
            bucketCount: timeRange.timelineBucketCount,
            calendar: calendar
        )
    }

    static func historyUsageVisualization(
        entries: [HistoryEntry],
        metric: HistoryUsageMetric,
        now: Date = Date(),
        trailingDays: Int = 7,
        calendar: Calendar = .current
    ) -> HistoryUsageVisualization {
        let granularity = automaticHistoryTimelineGranularity(forTrailingDays: trailingDays)
        let bucketCount = automaticHistoryBucketCount(
            granularity: granularity,
            trailingDays: trailingDays
        )
        return historyUsageVisualization(
            entries: entries,
            metric: metric,
            now: now,
            granularity: granularity,
            bucketCount: bucketCount,
            calendar: calendar
        )
    }

    private static func historyUsageVisualization(
        entries: [HistoryEntry],
        metric: HistoryUsageMetric,
        now: Date,
        granularity: HistoryUsageTimelineGranularity,
        bucketCount: Int,
        calendar: Calendar
    ) -> HistoryUsageVisualization {
        let normalizedBucketCount = max(2, bucketCount)
        let latestBucket = historyTimelineBucketStart(
            for: now,
            granularity: granularity,
            calendar: calendar
        )
        let oldestBucket = historyAddingTimelineBuckets(
            from: latestBucket,
            granularity: granularity,
            offset: -(normalizedBucketCount - 1),
            calendar: calendar
        )
        let afterLatestBucket = historyAddingTimelineBuckets(
            from: latestBucket,
            granularity: granularity,
            offset: 1,
            calendar: calendar
        )

        var timelineValues: [Date: Double] = [:]
        var heatmap = Array(
            repeating: Array(repeating: 0.0, count: 24),
            count: 7
        )

        for entry in entries {
            // Fast-reject entries outside the active time window before expensive Calendar decomposition.
            guard entry.createdAt >= oldestBucket, entry.createdAt < afterLatestBucket else {
                continue
            }

            let bucket = historyTimelineBucketStart(
                for: entry.createdAt,
                granularity: granularity,
                calendar: calendar
            )
            guard bucket >= oldestBucket, bucket <= latestBucket else { continue }
            let value = metric.timelineValue(for: entry)
            timelineValues[bucket, default: 0] += value

            let comps = calendar.dateComponents([.weekday, .hour], from: entry.createdAt)
            guard let weekday = comps.weekday, let hour = comps.hour, (0..<24).contains(hour) else {
                continue
            }
            let row = historyHeatmapWeekdayRow(for: weekday)
            heatmap[row][hour] += value
        }

        var timeline: [HistoryUsageTimelinePoint] = []
        timeline.reserveCapacity(normalizedBucketCount)
        for index in 0..<normalizedBucketCount {
            let bucket = historyAddingTimelineBuckets(
                from: oldestBucket,
                granularity: granularity,
                offset: index,
                calendar: calendar
            )
            timeline.append(
                HistoryUsageTimelinePoint(
                    date: bucket,
                    value: timelineValues[bucket, default: 0]
                )
            )
        }

        return HistoryUsageVisualization(
            metric: metric,
            timeline: timeline,
            heatmap: heatmap,
            granularity: granularity
        )
    }

    private static func historyHeatmapWeekdayRow(for weekday: Int) -> Int {
        let sundayBased = weekday - 1
        let mondayBased = (sundayBased + 6) % 7
        return max(0, min(6, mondayBased))
    }

    private static func historyListHeadlineAndExcerpt(
        for text: String
    ) -> (title: String, excerpt: String) {
        var firstLine: String?
        var excerpt = ""

        text.enumerateLines { line, _ in
            let collapsed = historyCollapsedText(line)
            guard !collapsed.isEmpty else { return }
            if firstLine == nil {
                firstLine = collapsed
            } else {
                if !excerpt.isEmpty {
                    excerpt.append(" ")
                }
                excerpt.append(collapsed)
            }
        }

        if let firstLine {
            return (title: firstLine, excerpt: excerpt)
        }
        return (title: "", excerpt: "")
    }

    private static func historyCollapsedText(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !result.isEmpty {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    result.append(" ")
                    pendingSpace = false
                }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func automaticHistoryTimelineGranularity(
        forTrailingDays trailingDays: Int
    ) -> HistoryUsageTimelineGranularity {
        if trailingDays <= 1 {
            return .hour
        }
        if trailingDays <= 45 {
            return .day
        }
        if trailingDays <= 220 {
            return .week
        }
        return .month
    }

    private static func automaticHistoryBucketCount(
        granularity: HistoryUsageTimelineGranularity,
        trailingDays: Int
    ) -> Int {
        switch granularity {
        case .hour:
            return max(24, trailingDays * 24)
        case .day:
            return max(2, trailingDays)
        case .week:
            return max(2, Int(ceil(Double(trailingDays) / 7.0)))
        case .month:
            return max(2, Int(ceil(Double(trailingDays) / 30.0)))
        }
    }

    private static func historyTimelineBucketStart(
        for date: Date,
        granularity: HistoryUsageTimelineGranularity,
        calendar: Calendar
    ) -> Date {
        switch granularity {
        case .hour:
            let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            return calendar.date(from: components) ?? date
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components) ?? calendar.startOfDay(for: date)
        case .month:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components) ?? calendar.startOfDay(for: date)
        }
    }

    private static func historyAddingTimelineBuckets(
        from date: Date,
        granularity: HistoryUsageTimelineGranularity,
        offset: Int,
        calendar: Calendar
    ) -> Date {
        switch granularity {
        case .hour:
            return calendar.date(byAdding: .hour, value: offset, to: date) ?? date
        case .day:
            return calendar.date(byAdding: .day, value: offset, to: date) ?? date
        case .week:
            return calendar.date(byAdding: .weekOfYear, value: offset, to: date) ?? date
        case .month:
            return calendar.date(byAdding: .month, value: offset, to: date) ?? date
        }
    }
}
