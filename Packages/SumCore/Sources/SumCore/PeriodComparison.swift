import Foundation

// MARK: - Previous Period

public extension AnalyticsFilter {
    /// The same filter over the previous period of equal length.
    /// A period still in progress is compared up to the same elapsed point
    /// (today until 14:00 vs yesterday until 14:00), so partial periods stay fair.
    func previousPeriod(now: Date = .now) -> AnalyticsFilter {
        let interval = dateInterval
        let elapsedEnd = min(interval.end, max(interval.start, now))
        let start = interval.start.addingTimeInterval(-interval.duration)
        var copy = self
        copy.dateInterval = DateInterval(start: start, duration: elapsedEnd.timeIntervalSince(interval.start))
        return copy
    }
}

// MARK: - Metric Trends

public struct MetricTrend: Sendable, Hashable, Identifiable {
    public enum Unit: Sendable, Hashable {
        case duration
        case score
        case count
    }

    public var id: String { title }
    public var title: String
    public var current: Double
    public var previous: Double
    public var higherIsBetter: Bool
    public var unit: Unit

    public init(title: String, current: Double, previous: Double, higherIsBetter: Bool, unit: Unit) {
        self.title = title
        self.current = current
        self.previous = previous
        self.higherIsBetter = higherIsBetter
        self.unit = unit
    }

    /// Fractional change vs the previous period (0.12 = +12%); nil when there was nothing before.
    public var change: Double? {
        previous > 0 ? (current - previous) / previous : nil
    }

    /// False when the previous period had nothing, so there is nothing to compare against.
    public var hasComparison: Bool { change != nil }

    /// Within 2% (or both zero) counts as flat.
    public var isFlat: Bool {
        guard let change else { return current == 0 }
        return abs(change) < 0.02
    }

    public var isImproving: Bool {
        hasComparison && !isFlat && (higherIsBetter ? current > previous : current < previous)
    }

    public func format(_ value: Double) -> String {
        switch unit {
        case .duration: return DurationFormatting.compact(value)
        case .score: return "\(Int(value.rounded()))"
        case .count: return String(format: "%.1f", value)
        }
    }

    /// "↑ 12%", "↓ 8%", "→ 0%", or "–" when the previous period had nothing to compare.
    public var changeLabel: String {
        guard let change else { return current > 0 ? "–" : "→ 0%" }
        if isFlat { return "→ 0%" }
        return "\(change > 0 ? "↑" : "↓") \(Int((abs(change) * 100).rounded()))%"
    }
}

public extension AnalyticsEngine {
    static func trends(current: AnalyticsSnapshot, previous: AnalyticsSnapshot) -> [MetricTrend] {
        [
            MetricTrend(title: "Focus score", current: Double(current.focusScore), previous: Double(previous.focusScore), higherIsBetter: true, unit: .score),
            MetricTrend(title: "Focus time", current: current.attention.focus, previous: previous.attention.focus, higherIsBetter: true, unit: .duration),
            MetricTrend(title: "Deep work", current: current.deepWorkDuration, previous: previous.deepWorkDuration, higherIsBetter: true, unit: .duration),
            MetricTrend(title: "Distraction", current: current.attention.distraction, previous: previous.attention.distraction, higherIsBetter: false, unit: .duration),
            MetricTrend(title: "Context switches/hr", current: current.contextSwitchesPerHour, previous: previous.contextSwitchesPerHour, higherIsBetter: false, unit: .count),
            MetricTrend(title: "Leisure", current: current.attention.leisure, previous: previous.attention.leisure, higherIsBetter: false, unit: .duration)
        ]
    }
}

// MARK: - Markdown Brief

/// A one-page plain markdown brief, written for people and AI agents alike.
public enum BriefWriter {
    /// `comparison` names what changes are measured against, e.g. "yesterday by this time".
    public static func markdown(current: AnalyticsSnapshot, previous: AnalyticsSnapshot, periodLabel: String, comparison: String? = nil) -> String {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let range = current.filter.dateInterval
        let lastDay = range.end.addingTimeInterval(-1)
        let trends = AnalyticsEngine.trends(current: current, previous: previous)

        var lines: [String] = [
            "# sum. brief: \(periodLabel)",
            "",
            "Period: \(day.string(from: range.start)) to \(day.string(from: lastDay)). Changes compare with \(comparison ?? "the previous period of equal length").",
            ""
        ]

        if let score = trends.first {
            if current.score == nil {
                lines.append("**Focus score: none** (\(current.dayScores.contains { $0.isEarly && $0.day.isTracked } ? "from before tracking was complete" : "an inactive day or nothing tracked"))")
            } else {
                lines.append("**Focus score: \(score.format(score.current))/100** (\(score.changeLabel) vs \(score.format(score.previous)))")
            }
            if let parts = current.dayScores.first?.score, current.dayScores.count == 1 {
                lines.append("Focus +\(Int(parts.focusPoints.rounded())), leisure −\(Int(parts.leisureCost.rounded())), distraction −\(Int(parts.distractionCost.rounded())) (\(current.attention.interruptions) interruptions). Goal: \(DurationFormatting.compact(parts.goal)) of focus.")
            }
            lines.append("")
        }

        lines.append("## Trends")
        for trend in trends.dropFirst() {
            let direction = trend.isFlat ? "flat" : (trend.isImproving ? "better" : "worse")
            lines.append("- \(trend.title): \(trend.format(trend.current)) (\(trend.changeLabel) vs \(trend.format(trend.previous)), \(direction))")
        }

        lines.append("")
        lines.append("## Time by kind")
        for kind in CategoryKind.allCases {
            let duration = current.byCategory.filter { $0.category.kind == kind }.reduce(0) { $0 + $1.duration }
            lines.append("- \(kind.displayName): \(DurationFormatting.compact(duration))")
        }

        lines.append("")
        lines.append("## Time per device")
        if current.byDeviceKind.isEmpty { lines.append("- No activity") }
        for device in current.byDeviceKind {
            let before = previous.byDeviceKind.first { $0.kind == device.kind }?.duration ?? 0
            lines.append("- \(device.kind.displayName): \(DurationFormatting.compact(device.duration)) (\(DurationFormatting.percentage(device.share)), was \(DurationFormatting.compact(before)))")
        }

        lines.append("")
        lines.append("## Top apps and sites")
        if current.byAppAndSite.isEmpty { lines.append("- No activity") }
        for (index, app) in current.byAppAndSite.prefix(5).enumerated() {
            lines.append("\(index + 1). \(app.appName): \(DurationFormatting.compact(app.duration)) (\(app.category.kind.displayName))")
        }

        lines.append("")
        lines.append("## Insights")
        if current.insights.isEmpty { lines.append("- None yet") }
        for insight in current.insights.prefix(3) {
            lines.append("- \(insight.title): \(insight.detail)")
        }

        return lines.joined(separator: "\n") + "\n"
    }
}
