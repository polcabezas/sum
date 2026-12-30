import Foundation

extension MetricSeries {
    /// The metric over a period, read as the Overview's cards read it: one day against its normal range, or the
    /// daily average of the `measured` days against the average of their ranges.
    public func item(over measured: Range<Int>, average: Bool) -> BriefKPIs.Item {
        BriefKPIs.item(metric, values: values, baseline: baseline, active: active, measured: Array(measured), average: average)
    }
}

extension DailyMetric {
    /// Metrics that can't be judged before the day is over: when it ended, and how well it kept to its schedules.
    public var needsWholeDay: Bool { id == .dayEnd || id == .scheduleAdherence }
}
