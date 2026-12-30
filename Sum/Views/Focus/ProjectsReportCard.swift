import Charts
import SwiftUI
import SumCore

/// Focus time by project over a period, for the Analytics tab: a stacked bar per day, week or month in each
/// project's colour, the projects with their share, entries and average entry, and the top tasks.
///
/// Self-contained: give it the period (and, optionally, devices). It reads only the focus entries in that period,
/// off the main thread, and reads again only when entries or projects change while it is on screen.
struct ProjectsReportCard: View {
    let interval: DateInterval
    var deviceKinds: Set<DeviceKind> = []
    var includeSampleData = true
    /// nil picks days, weeks or months from the period's length.
    var granularity: ProjectInsights.Granularity?

    @State private var insights: ProjectInsights?
    @State private var loadedKey: LoadKey?
    @State private var selected: Date?
    @Environment(\.onScreen) private var onScreen
    private var isOnScreen: Bool { onScreen.isVisible }

    private struct LoadKey: Equatable {
        var interval: DateInterval
        var deviceKinds: Set<DeviceKind>
        var includeSampleData: Bool
        var granularity: ProjectInsights.Granularity?
        var entries: Int
        var projects: Int
    }

    var body: some View {
        let store = FocusEntryStore.shared
        let key = LoadKey(
            interval: interval,
            deviceKinds: deviceKinds,
            includeSampleData: includeSampleData,
            granularity: granularity,
            entries: store.version,
            projects: store.projectsVersion
        )
        SumCard {
            VStack(alignment: .leading, spacing: 16) {
                SectionEyebrow("Projects", trailing: insights.flatMap(summary))
                ZStack(alignment: .topLeading) {
                    if let insights {
                        if insights.isEmpty {
                            Text("No focus entries in this period. Start a timer with a project to see where the time goes.")
                                .font(SumType.body)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        } else {
                            VStack(alignment: .leading, spacing: 14) {
                                chart(insights)
                                projectList(insights)
                                taskList(insights)
                            }
                            .transition(.opacity)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            SkeletonBlock(height: 140, radius: 10)
                            SkeletonBlock(width: 180)
                            SkeletonBlock(width: 140)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(SumMotion.skeletonFade, value: insights == nil)
            }
        }
        .task(id: isOnScreen ? key : nil) {
            guard isOnScreen, key != loadedKey else { return }
            let records = await store.loadEntries(in: key.interval)
            let projects = store.projects
            let computed = await Task.detached(priority: .userInitiated) {
                ProjectInsights.compute(
                    records: records,
                    projects: projects,
                    interval: key.interval,
                    granularity: key.granularity,
                    deviceKinds: key.deviceKinds,
                    includeSampleData: key.includeSampleData
                )
            }.value
            guard !Task.isCancelled else { return }
            insights = computed
            loadedKey = key
        }
    }

    private func summary(_ insights: ProjectInsights) -> String? {
        guard !insights.isEmpty else { return nil }
        return "\(DurationFormatting.compact(insights.total)) · \(insights.entries) \(insights.entries == 1 ? "entry" : "entries")"
    }

    // MARK: - Chart

    private func chart(_ insights: ProjectInsights) -> some View {
        ProjectBars(insights: insights, selected: $selected)
    }

    // MARK: - Lists

    private func projectList(_ insights: ProjectInsights) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(insights.projects.prefix(8)) { project in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        ProjectDot(colorHex: project.colorHex)
                        Text(project.name)
                            .font(SumType.body)
                            .foregroundStyle(project.projectID == nil ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(DurationFormatting.percentage(project.share))
                            .font(SumType.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(DurationFormatting.compact(project.duration))
                            .font(SumType.numeric)
                            .frame(minWidth: 58, alignment: .trailing)
                    }
                    GeometryReader { geo in
                        Capsule(style: .continuous)
                            .fill(SumTheme.subtleFill)
                            .overlay(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(Color(hex: project.colorHex))
                                    .frame(width: max(3, geo.size.width * project.share))
                            }
                    }
                    .frame(height: 4)
                }
                .contentShape(Rectangle())
                .hoverTip {
                    VStack(alignment: .leading, spacing: 4) {
                        TooltipRow(color: Color(hex: project.colorHex), label: project.name, value: DurationFormatting.compact(project.duration))
                        TooltipRow(label: "Entries", value: "\(project.entries)")
                        TooltipRow(label: "Average entry", value: DurationFormatting.compact(project.averageEntry))
                    }
                    .frame(minWidth: 180)
                }
            }
        }
    }

    @ViewBuilder
    private func taskList(_ insights: ProjectInsights) -> some View {
        let tasks = insights.tasks.prefix(5)
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Top tasks")
                    .font(SumType.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(tasks) { task in
                    let project = insights.projects.first { $0.projectID == task.projectID }
                    HStack(spacing: 8) {
                        ProjectDot(colorHex: project?.colorHex, size: 6)
                        Text(task.task ?? "No description")
                            .font(SumType.body)
                            .foregroundStyle(task.task == nil ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(task.entries)×")
                            .font(SumType.caption.monospacedDigit())
                            .foregroundStyle(SumTheme.faint)
                        Text(DurationFormatting.compact(task.duration))
                            .font(SumType.numeric)
                            .frame(minWidth: 58, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .hoverTip {
                        VStack(alignment: .leading, spacing: 4) {
                            TooltipRow(color: project.map { Color(hex: $0.colorHex) }, label: project?.name ?? ProjectInsights.noProjectName, value: DurationFormatting.compact(task.duration))
                            TooltipRow(label: "Entries", value: "\(task.entries)")
                            TooltipRow(label: "Average entry", value: DurationFormatting.compact(task.averageEntry))
                        }
                        .frame(minWidth: 180)
                    }
                }
            }
        }
    }
}

// MARK: - Bars

/// Focus time per day, week or month, stacked by project in each project's colour: one bar per slot, rounded
/// only at its foot and top, as every stacked chart in the app. Hovering (or touching) a slot dims the others and
/// shows its projects beside the pointer.
struct ProjectBars: View {
    let insights: ProjectInsights
    @Binding var selected: Date?

    private struct Segment: Identifiable {
        let date: Date
        let project: ProjectInsights.ProjectTotal
        let start: Double
        let end: Double
        var id: String { "\(date.timeIntervalSinceReferenceDate)|\(project.id)" }
    }

    /// Each slot's projects stacked bottom-up in the list's order, the biggest project at the foot.
    private var segments: [Segment] {
        var result: [Segment] = []
        result.reserveCapacity(insights.buckets.count * min(4, insights.projects.count))
        for bucket in insights.buckets {
            var base = 0.0
            for project in insights.projects {
                guard let time = bucket.byProject[project.projectID], time > 0 else { continue }
                result.append(Segment(date: bucket.start, project: project, start: base, end: base + time))
                base += time
            }
        }
        return result
    }

    private var unit: Calendar.Component {
        switch insights.granularity {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        }
    }

    var body: some View {
        let buckets = insights.buckets
        let unit = unit
        let step = StackedBars.step(for: buckets.map(\.total).max() ?? 0)
        let style = StackedBars.style(count: buckets.count)
        let highlighted = buckets.contains { $0.start == selected } ? selected : nil
        let bucket = buckets.first { $0.start == highlighted }
        return Chart {
            ForEach(segments) { segment in
                BarMark(
                    x: .value("Time", segment.date, unit: unit),
                    yStart: .value("From", segment.start),
                    yEnd: .value("To", segment.end),
                    width: .ratio(style.width)
                )
                .foregroundStyle(Color(hex: segment.project.colorHex))
                .opacity(highlighted == nil || highlighted == segment.date ? 1 : 0.35)
                .accessibilityLabel("\(segment.project.name), \(segment.date.formatted(date: .abbreviated, time: .omitted))")
                .accessibilityValue(DurationFormatting.compact(segment.end - segment.start))
            }
            // One rounded bar per slot cuts the bands: only the ends of a stack are round.
            .mask {
                ForEach(buckets.filter { $0.total > 0 }) { bucket in
                    BarMark(
                        x: .value("Time", bucket.start, unit: unit),
                        yStart: .value("From", 0.0),
                        yEnd: .value("To", bucket.total),
                        width: .ratio(style.width)
                    )
                    .cornerRadius(style.radius, style: .continuous)
                }
            }
        }
        // The whole period, quiet days included.
        .chartXScale(domain: insights.interval.start...max(insights.interval.start.addingTimeInterval(1), insights.interval.end))
        .chartYScale(domain: 0...(step * 2))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisValueLabel(format: xFormat, centered: true)
                    .font(SumType.micro)
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartYAxis {
            // Three faint lines: the baseline, half way and the top, labelled "30m", "1h".
            AxisMarks(values: [0, step, step * 2]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(SumTheme.hairline)
                AxisValueLabel {
                    if let seconds = value.as(Double.self), seconds > 0 {
                        Text(DurationFormatting.compact(seconds))
                    }
                }
                .font(SumType.micro)
                .foregroundStyle(Color.secondary)
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
                Rectangle()
                    .fill(.clear)
                    .pointerSelection(isShown: bucket != nil, onMove: { point in
                        guard let point, let date: Date = proxy.value(atX: point.x - plot.minX) else { selected = nil; return }
                        let hit = buckets.first { $0.start <= date && date < $0.end }?.start
                        if hit != selected { selected = hit }
                    }) {
                        if let bucket { tip(bucket) }
                    }
            }
        }
        .frame(height: 160)
    }

    private var xFormat: Date.FormatStyle {
        switch insights.granularity {
        case .day, .week: return .dateTime.day().month(.abbreviated)
        case .month: return .dateTime.month(.abbreviated)
        }
    }

    private func title(_ bucket: ProjectInsights.Bucket) -> String {
        switch insights.granularity {
        case .day:
            return bucket.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        case .week, .month:
            let last = bucket.end.addingTimeInterval(-1)
            return "\(bucket.start.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
        }
    }

    private func tip(_ bucket: ProjectInsights.Bucket) -> some View {
        TooltipCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(title(bucket)).font(SumType.caption.weight(.semibold))
                if bucket.total > 0 {
                    ForEach(insights.projects.filter { (bucket.byProject[$0.projectID] ?? 0) > 0 }) { project in
                        let time = bucket.byProject[project.projectID] ?? 0
                        TooltipRow(
                            color: Color(hex: project.colorHex),
                            label: "\(project.name) · \(DurationFormatting.percentage(time / bucket.total))",
                            value: DurationFormatting.compact(time)
                        )
                    }
                    Divider().padding(.vertical, 2)
                    TooltipRow(label: "Total", value: DurationFormatting.compact(bucket.total))
                } else {
                    Text("No focus entries").foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 190, alignment: .leading)
        }
    }
}
