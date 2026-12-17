import SwiftUI

/// Borderless 20-day 10×2 activity heatmap intended to sit inside a unified stats surface.
/// Renders clean rounded cells tinted exclusively via `VoicePiTheme.Colors.accent` opacity tiers
/// so both Sunny (Light) and Moonlight (Dark) maintain clarity with zero raw hex literals.
struct UsageHeatmapView: View {
    let buckets: [DailyActivityBucket]
    let averagePerDay: Int

    private static let columns: [GridItem] = Array(
        repeating: GridItem(.flexible(), spacing: 6),
        count: 10
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: VoicePiTheme.Layout.space2) {
                Text("近 20 天")
                    .font(VoicePiTheme.Typography.subheadline)
                    .foregroundStyle(VoicePiTheme.Colors.textSecondary)

                Spacer(minLength: VoicePiTheme.Layout.space2)

                Text("日均 \(averagePerDay) 次")
                    .font(VoicePiTheme.Typography.tabularCaption)
                    .foregroundStyle(VoicePiTheme.Colors.textTertiary)
            }

            LazyVGrid(columns: Self.columns, spacing: 6) {
                ForEach(paddedBuckets) { bucket in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(cellColor(for: bucket.intensityLevel))
                        .frame(height: 20)
                        .accessibilityLabel(accessibilityDescription(for: bucket))
                }
            }
        }
    }

    private var paddedBuckets: [DailyActivityBucket] {
        if buckets.count == 20 {
            return buckets
        }
        let today = Calendar.current.startOfDay(for: Date())
        let missing = max(0, 20 - buckets.count)
        let prefix = (0..<missing).map { idx in
            DailyActivityBucket(
                id: "pad-\(idx)",
                date: Calendar.current.date(byAdding: .day, value: -(20 - idx), to: today) ?? today,
                count: 0,
                intensityLevel: 0
            )
        }
        return Array((prefix + buckets).suffix(20))
    }

    private func cellColor(for level: Int) -> Color {
        switch level {
        case 0:
            return VoicePiTheme.Colors.accent.opacity(0.08)
        case 1:
            return VoicePiTheme.Colors.accent.opacity(0.24)
        case 2:
            return VoicePiTheme.Colors.accent.opacity(0.46)
        case 3:
            return VoicePiTheme.Colors.accent.opacity(0.72)
        default:
            return VoicePiTheme.Colors.accent
        }
    }

    private func accessibilityDescription(for bucket: DailyActivityBucket) -> String {
        let dayLabel = bucket.date.formatted(.dateTime.month().day())
        return "\(dayLabel)，\(bucket.count) 次语音转写"
    }
}
