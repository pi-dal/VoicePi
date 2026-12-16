import AppKit
import Foundation

@MainActor
final class FlippedLayoutView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class HistoryUsageLineChartView: NSView, NSViewToolTipOwner {
    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    private static let darkBackground = NSColor(calibratedWhite: 0.16, alpha: 0.9)
    private static let lightBackground = NSColor(calibratedWhite: 1.0, alpha: 0.66)
    private static let darkRuleColor = NSColor.white.withAlphaComponent(0.08)
    private static let lightRuleColor = NSColor.black.withAlphaComponent(0.08)
    private static let axisValueAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10),
        .foregroundColor: NSColor.secondaryLabelColor
    ]
    private static let timelineAxisAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 9),
        .foregroundColor: NSColor.secondaryLabelColor
    ]
    private static let emptyMessageAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12),
        .foregroundColor: NSColor.secondaryLabelColor
    ]

    private static let tooltipHourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:00"
        return formatter
    }()

    private static let tooltipDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let tooltipMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    private static let axisHourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let axisDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return formatter
    }()

    private static let axisMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yy/MM"
        return formatter
    }()

    var metricTitle: String = "Value" {
        didSet {
            guard oldValue != metricTitle else { return }
            needsDisplay = true
        }
    }

    var points: [Point] = [] {
        didSet {
            guard oldValue != points else { return }
            needsDisplay = true
        }
    }

    var granularity: HistoryUsageTimelineGranularity = .day {
        didSet {
            guard oldValue != granularity else { return }
            needsDisplay = true
        }
    }

    var accentColor: NSColor = .systemBlue {
        didSet {
            guard oldValue != accentColor else { return }
            needsDisplay = true
        }
    }

    private var dynamicToolTipTag: NSView.ToolTipTag?
    private var lastToolTipBounds: NSRect = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateDynamicToolTipRectIfNeeded()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func plotRectForBounds() -> NSRect {
        let plotInset = NSEdgeInsets(top: 16, left: 10, bottom: 24, right: 10)
        return NSRect(
            x: bounds.minX + plotInset.left,
            y: bounds.minY + plotInset.bottom,
            width: max(1, bounds.width - plotInset.left - plotInset.right),
            height: max(1, bounds.height - plotInset.top - plotInset.bottom)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (isDark ? Self.darkBackground : Self.lightBackground).setFill()
        dirtyRect.fill()

        let plotRect = plotRectForBounds()

        let gridPath = NSBezierPath()
        gridPath.lineWidth = 1
        for index in 0...3 {
            let y = plotRect.minY + (CGFloat(index) / 3) * plotRect.height
            gridPath.move(to: NSPoint(x: plotRect.minX, y: y))
            gridPath.line(to: NSPoint(x: plotRect.maxX, y: y))
        }
        (isDark ? Self.darkRuleColor : Self.lightRuleColor).setStroke()
        gridPath.stroke()

        guard points.count >= 2 else {
            drawEmptyMessage("No trend data yet", in: plotRect)
            return
        }

        var maxValue: Double = 1
        var minValue: Double = 0
        for point in points {
            if point.value > maxValue { maxValue = point.value }
            if point.value < minValue { minValue = point.value }
        }
        let valueRange = max(1, maxValue - minValue)

        let linePath = NSBezierPath()
        let areaPath = NSBezierPath()
        let dotsPath = NSBezierPath()
        let dotRadius: CGFloat = 2.2
        let dotDiameter = dotRadius * 2
        areaPath.move(to: NSPoint(x: plotRect.minX, y: plotRect.minY))

        let denominator = CGFloat(max(1, points.count - 1))
        for (index, point) in points.enumerated() {
            let progress = CGFloat(index) / denominator
            let x = plotRect.minX + progress * plotRect.width
            let yProgress = CGFloat((point.value - minValue) / valueRange)
            let y = plotRect.minY + yProgress * plotRect.height
            let location = NSPoint(x: x, y: y)

            if index == 0 {
                linePath.move(to: location)
            } else {
                linePath.line(to: location)
            }
            areaPath.line(to: location)
            dotsPath.appendOval(
                in: NSRect(
                    x: x - dotRadius,
                    y: y - dotRadius,
                    width: dotDiameter,
                    height: dotDiameter
                )
            )
        }

        areaPath.line(to: NSPoint(x: plotRect.maxX, y: plotRect.minY))
        areaPath.close()

        let lineColor = accentColor
        lineColor.withAlphaComponent(0.16).setFill()
        areaPath.fill()

        linePath.lineWidth = 2
        lineColor.setStroke()
        linePath.stroke()

        lineColor.setFill()
        dotsPath.fill()

        let valueLabel = "\(Int(maxValue.rounded()))"
        valueLabel.draw(
            at: NSPoint(x: plotRect.minX + 2, y: plotRect.maxY - 12),
            withAttributes: Self.axisValueAttributes
        )

        drawTimelineAxisLabels(in: plotRect)
    }

    private func drawEmptyMessage(_ text: String, in rect: NSRect) {
        let size = text.size(withAttributes: Self.emptyMessageAttributes)
        let point = NSPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2
        )
        text.draw(at: point, withAttributes: Self.emptyMessageAttributes)
    }

    private func updateDynamicToolTipRectIfNeeded() {
        guard bounds != lastToolTipBounds else { return }
        if let tag = dynamicToolTipTag {
            removeToolTip(tag)
            dynamicToolTipTag = nil
        }
        lastToolTipBounds = bounds
        guard !bounds.isEmpty else { return }
        dynamicToolTipTag = addToolTip(bounds, owner: self, userData: nil)
    }

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        guard points.count >= 2 else { return "" }
        let plotRect = plotRectForBounds()
        guard plotRect.contains(point) else { return "" }
        let progress = max(0, min(1, (point.x - plotRect.minX) / max(1, plotRect.width)))
        let index = min(points.count - 1, max(0, Int((progress * CGFloat(points.count - 1)).rounded())))
        return pointTooltipText(for: points[index])
    }

    func tooltipRegions(for locations: [NSPoint], in plotRect: NSRect) -> [NSRect] {
        guard !locations.isEmpty else { return [] }
        guard locations.count > 1 else { return [plotRect] }

        return locations.enumerated().map { index, _ in
            let minX = index == 0
                ? plotRect.minX
                : (locations[index - 1].x + locations[index].x) / 2
            let maxX = index == locations.count - 1
                ? plotRect.maxX
                : (locations[index].x + locations[index + 1].x) / 2

            return NSRect(
                x: minX,
                y: plotRect.minY,
                width: max(1, maxX - minX),
                height: plotRect.height
            )
        }
    }

    private func pointTooltipText(for point: Point) -> String {
        "\(pointDateLabel(for: point.date))\n\(metricTitle): \(pointValueLabel(point.value))"
    }

    private func pointDateLabel(for date: Date) -> String {
        switch granularity {
        case .hour:
            return Self.tooltipHourFormatter.string(from: date)
        case .day:
            return Self.tooltipDayFormatter.string(from: date)
        case .week:
            return "Week of \(Self.tooltipDayFormatter.string(from: date))"
        case .month:
            return Self.tooltipMonthFormatter.string(from: date)
        }
    }

    private func pointValueLabel(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.000_1 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.2f", value)
    }

    private func drawTimelineAxisLabels(in plotRect: NSRect) {
        guard points.count >= 2 else { return }

        let tickCount = min(6, max(2, points.count))
        let step = max(1, Int(ceil(Double(points.count - 1) / Double(tickCount - 1))))
        var indices = Array(stride(from: 0, to: points.count, by: step))
        if indices.last != points.count - 1 {
            indices.append(points.count - 1)
        }

        let formatter: DateFormatter
        switch granularity {
        case .hour:
            formatter = Self.axisHourFormatter
        case .day, .week:
            formatter = Self.axisDayFormatter
        case .month:
            formatter = Self.axisMonthFormatter
        }

        let attributes = Self.timelineAxisAttributes

        for index in indices {
            let progress = CGFloat(index) / CGFloat(max(1, points.count - 1))
            let x = plotRect.minX + progress * plotRect.width
            let label = formatter.string(from: points[index].date)
            let size = label.size(withAttributes: attributes)
            let centeredX = min(
                max(plotRect.minX, x - size.width / 2),
                plotRect.maxX - size.width
            )
            label.draw(
                at: NSPoint(x: centeredX, y: bounds.minY + 6),
                withAttributes: attributes
            )
        }
    }
}

@MainActor
final class HistoryUsageHeatmapView: NSView, NSViewToolTipOwner {
    struct TooltipEntry: Equatable {
        let rect: NSRect
        let text: String
    }

    private static let darkBackground = NSColor(calibratedWhite: 0.16, alpha: 0.9)
    private static let lightBackground = NSColor(calibratedWhite: 1.0, alpha: 0.66)
    private static let darkEmptyCell = NSColor.white.withAlphaComponent(0.04)
    private static let lightEmptyCell = NSColor.black.withAlphaComponent(0.04)
    private static let labelAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 9),
        .foregroundColor: NSColor.secondaryLabelColor
    ]
    private static let axisTicks: [(Int, String)] = [(0, "0"), (6, "6"), (12, "12"), (18, "18"), (23, "23")]

    var metricTitle: String = "Value" {
        didSet {
            guard oldValue != metricTitle else { return }
            needsDisplay = true
        }
    }

    var values: [[Double]] = Array(repeating: Array(repeating: 0, count: 24), count: 7) {
        didSet {
            guard oldValue != values else { return }
            needsDisplay = true
        }
    }

    var accentColor: NSColor = .systemBlue {
        didSet {
            guard oldValue != accentColor else { return }
            needsDisplay = true
        }
    }

    private let weekdayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private var dynamicToolTipTag: NSView.ToolTipTag?
    private var lastToolTipBounds: NSRect = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateDynamicToolTipRectIfNeeded()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func gridRectForBounds() -> NSRect {
        let labelWidth: CGFloat = 34
        let topLabelHeight: CGFloat = 16
        let bottomPadding: CGFloat = 8
        let rightPadding: CGFloat = 8
        return NSRect(
            x: bounds.minX + labelWidth,
            y: bounds.minY + bottomPadding,
            width: max(1, bounds.width - labelWidth - rightPadding),
            height: max(1, bounds.height - topLabelHeight - bottomPadding - 2)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (isDark ? Self.darkBackground : Self.lightBackground).setFill()
        dirtyRect.fill()

        let topLabelHeight: CGFloat = 16
        let gridRect = gridRectForBounds()

        let rowCount = 7
        let columnCount = 24
        let rowHeight = gridRect.height / CGFloat(rowCount)
        let columnWidth = gridRect.width / CGFloat(columnCount)
        let cellWidth = max(0.5, columnWidth - 1)
        let cellHeight = max(0.5, rowHeight - 1)

        var maxValue: Double = 0
        for row in values {
            for val in row where val > maxValue {
                maxValue = val
            }
        }

        let emptyCellsPath = NSBezierPath()
        var nonEmptyCells: [(rect: NSRect, intensity: Double)] = []

        for row in 0..<rowCount {
            let weekdayLabel = weekdayLabels[row]
            let rowBottomY = gridRect.maxY - CGFloat(row + 1) * rowHeight
            let labelPoint = NSPoint(
                x: bounds.minX + 2,
                y: rowBottomY + (rowHeight - 10) / 2
            )
            weekdayLabel.draw(at: labelPoint, withAttributes: Self.labelAttributes)

            let rowValues = row < values.count ? values[row] : []
            let cellY = rowBottomY + 0.5
            for column in 0..<columnCount {
                let value = column < rowValues.count ? rowValues[column] : 0
                let intensity = maxValue > 0 ? max(0, min(1, value / maxValue)) : 0
                let cellRect = NSRect(
                    x: gridRect.minX + CGFloat(column) * columnWidth + 0.5,
                    y: cellY,
                    width: cellWidth,
                    height: cellHeight
                )
                if intensity == 0 {
                    emptyCellsPath.appendRect(cellRect)
                } else {
                    nonEmptyCells.append((cellRect, intensity))
                }
            }
        }

        (isDark ? Self.darkEmptyCell : Self.lightEmptyCell).setFill()
        emptyCellsPath.fill()

        let baseAccent = accentColor
        for cell in nonEmptyCells {
            baseAccent.withAlphaComponent(CGFloat(0.18 + cell.intensity * 0.72)).setFill()
            cell.rect.fill()
        }

        for (hour, label) in Self.axisTicks {
            let x = gridRect.minX + CGFloat(hour) * columnWidth
            label.draw(at: NSPoint(x: x, y: bounds.maxY - topLabelHeight), withAttributes: Self.labelAttributes)
        }
    }

    private func updateDynamicToolTipRectIfNeeded() {
        guard bounds != lastToolTipBounds else { return }
        if let tag = dynamicToolTipTag {
            removeToolTip(tag)
            dynamicToolTipTag = nil
        }
        lastToolTipBounds = bounds
        guard !bounds.isEmpty else { return }
        dynamicToolTipTag = addToolTip(bounds, owner: self, userData: nil)
    }

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        let gridRect = gridRectForBounds()
        guard gridRect.contains(point) else { return "" }
        let rowCount = 7
        let columnCount = 24
        let columnWidth = gridRect.width / CGFloat(columnCount)
        let rowHeight = gridRect.height / CGFloat(rowCount)
        let column = min(columnCount - 1, max(0, Int((point.x - gridRect.minX) / max(0.001, columnWidth))))
        let row = min(rowCount - 1, max(0, Int((gridRect.maxY - point.y) / max(0.001, rowHeight))))
        let value = (row < values.count && column < values[row].count) ? values[row][column] : 0
        return heatmapTooltipText(row: row, hour: column, value: value)
    }

    func tooltipEntries(in gridRect: NSRect) -> [TooltipEntry] {
        let rowCount = 7
        let columnCount = 24
        let rowHeight = gridRect.height / CGFloat(rowCount)
        let columnWidth = gridRect.width / CGFloat(columnCount)
        var entries: [TooltipEntry] = []
        entries.reserveCapacity(rowCount * columnCount)

        for row in 0..<rowCount {
            for column in 0..<columnCount {
                let value = (row < values.count && column < values[row].count) ? values[row][column] : 0
                let cellRect = NSRect(
                    x: gridRect.minX + CGFloat(column) * columnWidth + 0.5,
                    y: gridRect.maxY - CGFloat(row + 1) * rowHeight + 0.5,
                    width: max(0.5, columnWidth - 1),
                    height: max(0.5, rowHeight - 1)
                )
                entries.append(.init(
                    rect: cellRect,
                    text: heatmapTooltipText(row: row, hour: column, value: value)
                ))
            }
        }

        return entries
    }

    private func heatmapTooltipText(row: Int, hour: Int, value: Double) -> String {
        let startHour = hour < 10 ? "0\(hour):00" : "\(hour):00"
        let nextHour = (hour + 1) % 24
        let endHour = nextHour < 10 ? "0\(nextHour):00" : "\(nextHour):00"
        return "\(weekdayLabels[row]) \(startHour)-\(endHour)\n\(metricTitle): \(valueLabel(value))"
    }

    private func valueLabel(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.000_1 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.2f", value)
    }
}

@MainActor
final class ThemedSurfaceView: NSView {
    enum Style {
        case card
        case header
        case pill
        case row
    }

    private let style: Style

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        syncTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncTheme()
    }

    func syncTheme() {
        let chrome = SettingsWindowTheme.surfaceChrome(
            for: effectiveAppearance,
            style: {
                switch style {
                case .card:
                    return .card
                case .header:
                    return .header
                case .pill:
                    return .pill
                case .row:
                    return .row
                }
            }()
        )

        layer?.backgroundColor = chrome.background.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = chrome.border.cgColor
        layer?.shadowColor = chrome.shadowColor.cgColor
        layer?.shadowOpacity = chrome.shadowOpacity
        layer?.shadowRadius = chrome.shadowRadius
        layer?.shadowOffset = chrome.shadowOffset
        layer?.cornerRadius = chrome.cornerRadius
        layer?.masksToBounds = false
    }
}
