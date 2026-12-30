import SwiftUI
import SumCore

/// The Overview's headline numbers, each against the person's own normal range for it, in the manner of Bevel:
/// the value, a status in the metric's good direction (green better, orange worse, grey normal), and a small
/// gauge with the normal band. Each card opens the metric's history in Analytics.
struct BriefKPICards: View {
    let kpis: BriefKPIs
    /// Number of columns chosen by the parent layout (2 on iPhone, 3 on medium, 5 on wide Mac/iPad).
    var columnCount: Int = 2
    let open: (DailyMetric.ID, ZoomOrigin) -> Void

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, columnCount))
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(kpis.items.filter { BriefKPIs.overview.contains($0.id) }) { item in
                BriefKPICard(item: item, basis: kpis.basis, excluded: nil) { open(item.id, $0) }
            }
        }
    }
}

/// One headline number.
struct BriefKPICard: View {
    let item: BriefKPIs.Item
    let basis: BriefKPIs.Basis
    /// The device the metric is about, when the device toggles leave it out.
    let excluded: DeviceKind?
    let action: (ZoomOrigin) -> Void

    private var metric: DailyMetric { item.metric }

    var body: some View {
        ZoomButton(action: action) {
            SumCard(padding: 14, interactive: true) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(BriefKPICard.title(metric.id))
                            .font(SumType.caption)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SumTheme.faint)
                    }
                    .foregroundStyle(.secondary)

                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if let value = item.value {
                            Text(metric.unit.number(value))
                                .font(SumType.title.monospacedDigit())
                            if let suffix = metric.unit.suffix {
                                Text(suffix)
                                    .font(SumType.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("–").font(SumType.title)
                        }
                    }

                    StatusLine(status: item.status, tone: item.tone, label: statusLabel)

                    RangeGauge(value: item.value, range: item.range, tone: item.tone)
                        .frame(height: 8)

                    Text(caption)
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.faint)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                }
            }
        }
        .hoverTip { tip }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(BriefKPICard.title(metric.id)), \(item.value.map { metric.unit.format($0) } ?? "no data"), \(statusLabel ?? item.status.title)")
        .accessibilityHint("Opens its history")
    }

    // MARK: - Words

    /// Short names for the cards; the tooltip and Analytics use the metric's full name.
    static func title(_ id: DailyMetric.ID) -> String {
        switch id {
        case .offTask: return "Off-task"
        case .contextSwitches: return "Switches/hr"
        default: return DailyMetric.named(id).name
        }
    }

    /// Replaces the status where it would mislead: a Mac metric with the Mac toggled off, or nothing yet today.
    private var statusLabel: String? {
        if let excluded { return "\(excluded.displayName) only" }
        let today: Bool = if case .todaySoFar = basis { true } else { false }
        if item.status == .noData, metric.id == .blockedAttempts { return today ? "None today" : "None" }
        if item.status == .noData, today { return "Nothing yet today" }
        return nil
    }

    private var caption: String { item.caption(basis: basis) }

    private var timeOfDay: String {
        guard case .todaySoFar(let now) = basis else { return "" }
        return now.formatted(date: .omitted, time: .shortened)
    }

    /// "2h – 3h 10m", "41–55%", "8.4–10.2/hr", "3–5" (the card names what is counted); one value when the range is a point.
    nonisolated static func rangeText(_ range: ClosedRange<Double>, unit: MetricUnit) -> String {
        let low = unit.number(range.lowerBound)
        let high = unit.number(range.upperBound)
        switch unit {
        case .duration, .timeOfDay, .score:
            return low == high ? low : "\(low) – \(high)"
        case .count:
            return low == high ? low : "\(low)–\(high)"
        case .percent, .perHour:
            return (low == high ? low : "\(low)–\(high)") + (unit.suffix ?? "")
        }
    }

    // MARK: - Tooltip

    private var tip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(metric.name).font(SumType.caption.weight(.semibold))
            TooltipRow(color: item.tone.markColor, label: valueLabel, value: item.value.map { metric.unit.format($0) } ?? "No data")
            if let range = item.range {
                TooltipRow(label: "Normal range", value: BriefKPICard.rangeText(range, unit: metric.unit))
            } else if case .building(let left) = item.status {
                TooltipRow(label: "Normal range", value: "\(left) more \(left == 1 ? "day" : "days")")
            }
            Text(explanation)
                .foregroundStyle(.secondary)
                .frame(width: 220, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var valueLabel: String {
        switch basis {
        case .todaySoFar: return "Today so far"
        case .day(let day): return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        case .dailyAverage: return "Daily average"
        }
    }

    private var explanation: String {
        switch basis {
        case .todaySoFar:
            return "Against your last 30 days up to \(timeOfDay): the middle half of those days is your normal range."
        case .day:
            return "Against the 30 days before it: the middle half of those days is your normal range."
        case .dailyAverage(let days):
            return "The average of \(days) full \(days == 1 ? "day" : "days") (today is left out until it is over), against those days' normal ranges."
        }
    }
}

/// A thin track with the normal range as a band and the value as a dot in its status colour. Empty while
/// there is no range to show.
private struct RangeGauge: View {
    let value: Double?
    let range: ClosedRange<Double>?
    let tone: MetricTone

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(SumTheme.subtleFill)
                    .frame(height: 4)
                if let range, let scale = scale {
                    let x0 = position(range.lowerBound, scale, width)
                    let x1 = position(range.upperBound, scale, width)
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.16))
                        .frame(width: max(4, x1 - x0), height: 4)
                        .offset(x: min(x0, width - 4))
                    if let value {
                        Circle()
                            .fill(tone.markColor)
                            .overlay(Circle().strokeBorder(SumTheme.cardBackground, lineWidth: 1.5))
                            .frame(width: 9, height: 9)
                            .offset(x: position(value, scale, width) - 4.5)
                    }
                }
            }
            .frame(height: geo.size.height)
        }
        .opacity(range == nil ? 0.6 : 1)
        .accessibilityHidden(true)
    }

    /// The values the track spans: the range and the value, with room either side, never below zero.
    private var scale: ClosedRange<Double>? {
        guard let range else { return nil }
        let low = min(range.lowerBound, value ?? range.lowerBound)
        let high = max(range.upperBound, value ?? range.upperBound)
        let pad = max(high - low, range.upperBound * 0.5, 1e-6) * 0.35
        let start = max(0, low - pad)
        return start...max(start + 1e-6, high + pad)
    }

    private func position(_ value: Double, _ scale: ClosedRange<Double>, _ width: CGFloat) -> CGFloat {
        let fraction = (value - scale.lowerBound) / (scale.upperBound - scale.lowerBound)
        return CGFloat(max(0, min(1, fraction))) * width
    }
}

extension BriefKPIs.Item {
    /// What the value is, and the normal range it is held against: "Usually 2h – 3h 10m by 14:32".
    func caption(basis: BriefKPIs.Basis) -> String {
        let range = range.map { BriefKPICard.rangeText($0, unit: metric.unit) }
        switch basis {
        case .todaySoFar(let now):
            let time = now.formatted(date: .omitted, time: .shortened)
            return range.map { "Usually \($0) by \(time)" } ?? "So far today"
        case .day:
            return range.map { "Usually \($0)" } ?? "This day"
        case .dailyAverage(let days):
            let average = days == 1 ? "1 full day" : "Daily average, \(days) full days"
            return range.map { "Daily average · usually \($0)" } ?? average
        }
    }
}
