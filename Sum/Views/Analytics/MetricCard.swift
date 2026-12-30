import SwiftUI
import SumCore

// MARK: - Card

/// One metric over the chosen period: its value, how that sits against the normal range, and a sparkline.
struct MetricCard: View {
    let series: MetricSeries
    let item: BriefKPIs.Item
    let lens: TrendsLens
    let action: (ZoomOrigin) -> Void

    private var metric: DailyMetric { series.metric }

    /// Before the day is over, a metric that needs the whole day has nothing to say yet.
    private var waitsForDayEnd: Bool { lens.isToday && metric.needsWholeDay }

    private var statusLabel: String? {
        if waitsForDayEnd { return "After the day ends" }
        if item.status == .noData, lens.isToday { return "Nothing yet today" }
        return nil
    }

    var body: some View {
        let points = series.points(in: lens.chart, unit: lens.unit, today: lens.todayIndex)
        let tone = waitsForDayEnd ? MetricTone.neutral : item.tone
        ZoomButton(action: action) {
            SumCard(padding: 15, interactive: true) {
                VStack(alignment: .leading, spacing: 10) {
                    // Header: metric identity on the left, quiet period context + chevron on the right.
                    HStack(spacing: 6) {
                        Image(systemName: metric.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 14)
                        Text(metric.name)
                            .font(SumType.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(lens.cardLabel)
                            .font(SumType.micro)
                            .foregroundStyle(SumTheme.faint)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(SumTheme.faint)
                    }
                    .foregroundStyle(.secondary)

                    // Hero row: large tabular value on the left, full-width sparkline on the right.
                    HStack(alignment: .bottom, spacing: 12) {
                        valueView
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        sparkline(points, tone: tone)
                            .frame(width: 104, height: 36)
                    }

                    // Footer: full-width status line so it never truncates against the sparkline.
                    StatusLine(status: waitsForDayEnd ? .noData : item.status, tone: tone, label: statusLabel)
                        .padding(.top, 1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(metric.name), \(waitsForDayEnd ? "after the day ends" : item.value.map { metric.unit.format($0) } ?? "no data"), \(statusLabel ?? item.status.title)")
        .accessibilityHint("Opens its history")
    }

    private var valueView: some View {
        let suffix = metric.unit.suffix
        let gap: CGFloat = suffix == "%" ? 1 : 3
        return HStack(alignment: .firstTextBaseline, spacing: gap) {
            if let value = item.value, !waitsForDayEnd {
                Text(metric.unit.number(value))
                    .font(Font.custom("Helvetica Neue", size: 25, relativeTo: .title2).weight(.bold).monospacedDigit())
                    .tracking(-0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let suffix {
                    Text(suffix)
                        .font(SumType.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("–")
                    .font(Font.custom("Helvetica Neue", size: 25, relativeTo: .title2).weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sparkline(_ points: [MetricPoint], tone: MetricTone) -> some View {
        let values = points.map(\.value)
        // The last point's own standing: the period's last day, week or month. Today isn't over, so it reads as the
        // card does (against earlier days by this time), or plain in a longer period.
        let last = points.last { $0.value != nil }
        let lastTone = last.map { $0.isSoFar ? (lens.isToday ? tone : .neutral) : $0.status.tone(for: metric.direction) } ?? .neutral
        return Sparkline(
            values: values,
            low: points.map(\.low),
            high: points.map(\.high),
            dotColor: lastTone.markColor
        )
    }
}

/// "● Normal range", tinted good, bad or grey. `label` replaces the status's own words.
struct StatusLine: View {
    let status: MetricStatus
    let tone: MetricTone
    var range: String?
    var label: String?

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tone.markColor)
                .frame(width: 6, height: 6)
            Text(label ?? range.map { "\(status.title) · \($0)" } ?? status.title)
                .font(SumType.caption.weight(.medium))
                .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
                #if os(iOS)
                // Two columns on iPhone are narrow: a second line beats "Building your range ·…".
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                #else
                .lineLimit(1)
                #endif
                .contentTransition(.opacity)
        }
    }
}
