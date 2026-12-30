import SwiftUI
import SumCore

/// What the Timeline shows: what the devices tracked on their own, or what was logged with the timer.
enum TimelineSource: String, CaseIterable, Identifiable, Sendable {
    case activity, entries

    var id: Self { self }

    var title: String {
        switch self {
        case .activity: return "Activity"
        case .entries: return "Entries"
        }
    }

    var help: String {
        switch self {
        case .activity: return "Activity: the apps and sites your devices tracked on their own"
        case .entries: return "Entries: what you logged with the timer, by project"
        }
    }
}

// MARK: - Data

/// The timer's entries over a day, week or month: by project for a day, by day for a week or month, and
/// the entries list by day. Built off the main thread from the same sessions as Activity.
struct EntriesData: Sendable {
    static let noProject = "none"

    let span: TimelineSpan
    let interval: DateInterval
    /// Newest day first, repeats of a task and project folded together.
    let days: [FocusEntryDay]
    let total: TimeInterval
    let count: Int
    /// One day: a lane per project, most time first. A week or month: a lane per day.
    let lanes: [EntryLane]
    /// From the first entry to the last, on `axisDay`; nil when there are none.
    let activity: DateInterval?
    /// The day the hour axis spans: the day itself, or the reference day every lane of a week or month is drawn on.
    let axisDay: DateInterval

    var isMultiDay: Bool { span != .day }

    struct EntryLane: Sendable, Identifiable {
        let id: String
        /// A project lane's project; nil on "No project" and on day lanes.
        var projectID: String?
        /// The start of the day, on a day lane.
        var day: Date?
        var runs: [TimelineRun]
        var total: TimeInterval { runs.reduce(0) { $0 + $1.duration } }
    }

    init(records: [ActivityRecord], span: TimelineSpan, interval: DateInterval, calendar: Calendar = .current) {
        self.span = span
        self.interval = interval
        let entries = records.filter {
            FocusEntry.isEntry($0) && $0.duration >= 1 && $0.endDate > interval.start && $0.startDate < interval.end
        }
        days = FocusEntryList.days(entries.filter { interval.contains($0.startDate) }, calendar: calendar)
        total = entries.reduce(0) { $0 + min($1.endDate, interval.end).timeIntervalSince(max($1.startDate, interval.start)) }
        count = entries.count

        func label(_ record: ActivityRecord) -> String { FocusEntry.displayTask(of: record) ?? "" }
        func group(_ record: ActivityRecord) -> String { record.projectID ?? Self.noProject }

        if span == .day {
            axisDay = interval
            let sessions = entries.map { record in
                TimelineRuns.Session(
                    lane: group(record), group: group(record), label: label(record), device: record.deviceKind,
                    start: max(record.startDate, interval.start), end: min(record.endDate, interval.end)
                )
            }
            // Entries back to back on one project join; a gap of any length keeps them apart.
            let runs = Dictionary(grouping: TimelineRuns.merge(sessions, maxGap: 0, bridge: 0), by: \.lane)
            lanes = runs
                .map { EntryLane(id: $0.key, projectID: $0.key == Self.noProject ? nil : $0.key, runs: $0.value) }
                .sorted { ($0.total, $1.id) > ($1.total, $0.id) }
            if let first = sessions.map(\.start).min(), let last = sessions.map(\.end).max() {
                activity = DateInterval(start: first, end: max(first, last))
            } else {
                activity = nil
            }
        } else {
            let timelineDays = TimelineDays(covering: interval, calendar: calendar)
            axisDay = timelineDays.reference
            var sessions: [TimelineRuns.Session] = []
            var earliest: Date?
            var latest: Date?
            for record in entries {
                timelineDays.forEachPart(from: record.startDate, to: record.endDate) { day, start, end in
                    guard end > start else { return }
                    earliest = min(earliest ?? start, start)
                    latest = max(latest ?? end, end)
                    sessions.append(.init(lane: Self.dayLane(day), group: group(record), label: label(record),
                                          device: record.deviceKind, start: start, end: end))
                }
            }
            let runs = Dictionary(grouping: TimelineRuns.merge(sessions, maxGap: 0, bridge: 0), by: \.lane)
            lanes = (0..<timelineDays.count).map { day in
                EntryLane(id: Self.dayLane(day), day: timelineDays.starts[day], runs: runs[Self.dayLane(day)] ?? [])
            }
            activity = earliest.map { DateInterval(start: $0, end: max($0, latest ?? $0)) }
        }
    }

    static func dayLane(_ day: Int) -> String { "day-\(day)" }
}

// MARK: - View

/// The Entries side of the Timeline: the entries on the hours (a lane per project, or per day), then the
/// entries list for the same days. The running entry grows live, every 30 s, while it can be seen.
struct EntriesTimeline: View {
    let data: EntriesData
    /// The span shown holds the present moment.
    let showsNow: Bool
    let onOpenDay: (Date) -> Void
    let onLog: () -> Void

    @Environment(\.onScreen) private var onScreen
    private var isOnScreen: Bool { onScreen.isVisible }
    @State private var dayLimit = Self.dayPage

    private static let dayPage = 7
    private static let dayStep = 10

    var body: some View {
        let shownDays = data.days.prefix(dayLimit)
        let remaining = data.days.count - shownDays.count
        LazyVStack(alignment: .leading, spacing: 16) {
            SumCard {
                SwiftUI.TimelineView(.periodic(from: .now, by: isOnScreen && showsNow && FocusTimerController.shared.isRunning ? 30 : 3600)) { context in
                    EntriesChart(data: data, live: live(now: context.date), now: context.date, showsNow: showsNow, onOpenDay: onOpenDay)
                }
            }
            if data.days.isEmpty {
                SumCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(showsNow ? "No entries yet" : "No entries")
                            .font(SumType.headline)
                        Text("Type what you're working on in the bar below and press Enter. The timer's entries show here, by project, beside what your devices tracked.")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Log time by hand…", action: onLog)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            } else {
                SectionEyebrow("Entries", trailing: "\(data.count) · \(DurationFormatting.compact(data.total))")
                    .padding(.horizontal, 4)
                ForEach(shownDays) { day in
                    EntryDayCard(day: day)
                }
                if remaining > 0 {
                    Button {
                        dayLimit += Self.dayStep
                    } label: {
                        Text("Show more (\(remaining))")
                            .font(SumType.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .controlTray(radius: 14)
                    }
                    .buttonStyle(.sumPress)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
            }
        }
        .onChange(of: data.interval) { dayLimit = Self.dayPage }
    }

    /// The entry the timer is running, up to now, when the span shows the present.
    private func live(now: Date) -> TimelineRuns.Session? {
        let timer = FocusTimerController.shared
        guard showsNow, timer.isRunning, let start = timer.entryStart, now > start else { return nil }
        let group = timer.projectID ?? EntriesData.noProject
        return TimelineRuns.Session(
            lane: group, group: group, label: timer.taskName ?? "", device: DeviceIdentity.currentKind,
            start: max(start, data.interval.start), end: now
        )
    }
}

/// The entries on the hours: one day, a lane per project; a week or month, a lane per day. Hover to see a
/// block's project, tasks and time; everything else dims.
private struct EntriesChart: View {
    let data: EntriesData
    let live: TimelineRuns.Session?
    let now: Date
    let showsNow: Bool
    let onOpenDay: (Date) -> Void

    @State private var hoveredID: String?
    @State private var touch: CGPoint?
    private let axisHeight: CGFloat = 20
    private var store: FocusEntryStore { .shared }

    private var laneGap: CGFloat { data.span == .month ? 4 : 8 }

    private var barHeight: CGFloat {
        switch data.span {
        case .day: return 26
        case .week: return 22
        case .month: return 14
        }
    }

    private var radius: CGFloat { data.span == .month ? 4 : 5 }

    var body: some View {
        let lanes = lanes()
        let window = window(lanes)
        let lanesHeight = CGFloat(max(lanes.count, 1)) * (barHeight + laneGap) - laneGap
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                SectionEyebrow(data.isMultiDay ? "Entries by Day" : "Entries by Project", trailing: rangeText(window))
                SectionEyebrow(data.isMultiDay ? "Entries by Day" : "Entries by Project")
            }
            GeometryReader { geo in
                plot(lanes, layout: layout(window, width: geo.size.width), size: geo.size, lanesHeight: lanesHeight)
            }
            .frame(height: lanesHeight + axisHeight)
            legend(lanes)
        }
        .onChange(of: data.span) { hoveredID = nil }
    }

    // MARK: Data

    private func lanes() -> [EntriesData.EntryLane] {
        var lanes = data.lanes
        guard let live else { return lanes }
        if data.isMultiDay {
            let calendar = Calendar.current
            guard let index = lanes.firstIndex(where: { $0.day.map { calendar.isDate($0, inSameDayAs: now) } ?? false }),
                  let today = lanes[index].day else { return lanes }
            var session = live
            session.lane = lanes[index].id
            session.start = onAxis(max(live.start, today))
            session.end = onAxis(now)
            lanes[index].runs = TimelineRuns.extend(lanes[index].runs, with: session)
        } else if let index = lanes.firstIndex(where: { $0.id == live.lane }) {
            lanes[index].runs = TimelineRuns.extend(lanes[index].runs, with: live)
        } else {
            lanes.append(.init(id: live.lane, projectID: live.lane == EntriesData.noProject ? nil : live.lane,
                               runs: TimelineRuns.extend([], with: live)))
        }
        return lanes
    }

    private func onAxis(_ date: Date) -> Date {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        let seconds = Double((parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0))
        return data.axisDay.start.addingTimeInterval(min(seconds, data.axisDay.duration))
    }

    private func window(_ lanes: [EntriesData.EntryLane]) -> DateInterval {
        let bounds = data.axisDay
        var dates = lanes.flatMap { $0.runs.flatMap { [$0.start, $0.end] } }
        if let activity = data.activity { dates += [activity.start, activity.end] }
        if data.isMultiDay {
            if dates.isEmpty { dates.append(bounds.start.addingTimeInterval(9 * 3600)) }
        } else if showsNow || dates.isEmpty {
            dates.append(now)
        }
        let clamped = dates.map { min(max($0, bounds.start), bounds.end) }
        return TimelineAxis.window(
            activity: DateInterval(start: clamped.min() ?? bounds.start, end: clamped.max() ?? bounds.start),
            day: bounds
        )
    }

    private func layout(_ window: DateInterval, width: CGFloat) -> PlotLayout {
        let labelWidth: CGFloat = data.isMultiDay ? 50 : min(124, width * 0.3)
        return PlotLayout(window: window, plotX: labelWidth + 8, plotWidth: max(1, width - labelWidth - 8),
                          pitch: barHeight + laneGap, barHeight: barHeight)
    }

    private func color(_ group: String) -> Color {
        guard group != EntriesData.noProject, let hex = store.project(group)?.colorHex else { return ChartPalette.other }
        return Color(hex: hex)
    }

    private func name(_ group: String) -> String {
        group == EntriesData.noProject ? "No project" : store.project(group)?.name ?? "Project"
    }

    private func rangeText(_ window: DateInterval) -> String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        return "\(window.start.formatted(style)) – \(window.end.formatted(style))"
    }

    private func isToday(_ lane: EntriesData.EntryLane) -> Bool {
        lane.day.map { Calendar.current.isDateInToday($0) } ?? false
    }

    // MARK: Drawing

    private func plot(_ lanes: [EntriesData.EntryLane], layout: PlotLayout, size: CGSize, lanesHeight: CGFloat) -> some View {
        let ticks = TimelineAxis.ticks(in: layout.window, width: layout.plotWidth)
        let hovered = hovered(in: lanes)
        return ZStack(alignment: .topLeading) {
            Path { path in
                for tick in ticks {
                    path.move(to: CGPoint(x: layout.x(tick), y: -4))
                    path.addLine(to: CGPoint(x: layout.x(tick), y: lanesHeight + 4))
                }
            }
            .stroke(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                laneRow(lane, index: index, layout: layout)
            }
            if showsNow {
                nowLine(lanes, layout: layout, lanesHeight: lanesHeight)
            }
            ForEach(ticks, id: \.self) { tick in
                Text(tick, format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 32)
                    .offset(x: min(layout.x(tick) - 16, size.width - 24), y: lanesHeight + 6)
            }
            if lanes.allSatisfy(\.runs.isEmpty) {
                Text("No entries")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: layout.plotWidth, height: lanesHeight)
                    .offset(x: layout.plotX)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .pointerTip(isShown: hovered != nil, touch: touch, onMove: { location in
            hover(location.flatMap { run(at: $0, in: lanes, layout: layout) })
        }) {
            if let hovered {
                tooltip(hovered.run, lane: lanes[hovered.index])
            }
        }
        #if os(iOS)
        .onTapGesture { location in
            let hit = run(at: location, in: lanes, layout: layout)
            touch = hit?.id == hoveredID ? nil : location
            hover(hit?.id == hoveredID ? nil : hit)
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Entries, \(rangeText(layout.window))")
        .accessibilityChildren {
            ForEach(lanes) { lane in Text(summary(lane)) }
        }
    }

    private func laneRow(_ lane: EntriesData.EntryLane, index: Int, layout: PlotLayout) -> some View {
        let y = layout.y(index)
        return ZStack(alignment: .topLeading) {
            laneLabel(lane)
                .frame(width: layout.plotX - 8, height: barHeight, alignment: .leading)
                .offset(y: y)
            RoundedRectangle.sum(radius)
                .fill(Color.primary.opacity(0.04))
                .frame(width: layout.plotWidth, height: barHeight)
                .offset(x: layout.plotX, y: y)
            ForEach(lane.runs) { run in
                let frame = layout.frame(run, lane: index)
                RoundedRectangle.sum(radius)
                    .fill(color(run.group))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(hoveredID == nil || hoveredID == run.id ? 1 : 0.28)
            }
        }
    }

    @ViewBuilder
    private func laneLabel(_ lane: EntriesData.EntryLane) -> some View {
        if let day = lane.day {
            let today = isToday(lane)
            Button {
                onOpenDay(day)
            } label: {
                Text(day, format: .dateTime.weekday(.abbreviated).day())
                    .font(SumType.caption.weight(today ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(today ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sumPress)
            .help("Show \(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
        } else {
            HStack(spacing: 6) {
                Circle().fill(color(lane.id)).frame(width: 8, height: 8)
                Text(name(lane.id)).lineLimit(1)
            }
            .font(SumType.caption.weight(.medium))
        }
    }

    @ViewBuilder
    private func nowLine(_ lanes: [EntriesData.EntryLane], layout: PlotLayout, lanesHeight: CGFloat) -> some View {
        let stroke = StrokeStyle(lineWidth: 1, dash: [3, 3])
        if !data.isMultiDay, layout.window.contains(now) {
            let x = layout.x(now)
            Path { path in
                path.move(to: CGPoint(x: x, y: -6))
                path.addLine(to: CGPoint(x: x, y: lanesHeight + 4))
            }
            .stroke(SumTheme.positive.opacity(0.8), style: stroke)
        } else if data.isMultiDay, let index = lanes.firstIndex(where: isToday), layout.window.contains(onAxis(now)) {
            let x = layout.x(onAxis(now))
            let y = layout.y(index)
            Path { path in
                path.move(to: CGPoint(x: x, y: y - 3))
                path.addLine(to: CGPoint(x: x, y: y + barHeight + 3))
            }
            .stroke(SumTheme.positive.opacity(0.8), style: stroke)
        }
    }

    /// The projects on screen, most time first.
    private func legend(_ lanes: [EntriesData.EntryLane]) -> some View {
        var totals: [String: TimeInterval] = [:]
        for lane in lanes { for run in lane.runs { totals[run.group, default: 0] += run.duration } }
        let groups = totals.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        return FlowLayout(spacing: 12, lineSpacing: 6) {
            ForEach(groups, id: \.self) { group in
                HStack(spacing: 5) {
                    Circle().fill(color(group)).frame(width: 7, height: 7)
                    Text(name(group))
                    Text(DurationFormatting.compact(totals[group] ?? 0))
                        .foregroundStyle(SumTheme.faint)
                        .monospacedDigit()
                }
            }
        }
        .font(SumType.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func tooltip(_ run: TimelineRun, lane: EntriesData.EntryLane) -> some View {
        let style = Date.FormatStyle(date: .omitted, time: .shortened)
        let isLive = live != nil && (data.isMultiDay ? isToday(lane) && run.end >= onAxis(now) : run.end >= now)
        return TooltipCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RoundedRectangle.sum(5)
                        .fill(color(run.group))
                        .frame(width: 14, height: 14)
                    Text(name(run.group))
                        .font(SumType.caption.weight(.semibold))
                        .lineLimit(1)
                }
                Divider()
                if let day = lane.day {
                    TooltipRow(label: "Day", value: day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                }
                TooltipRow(label: "Time", value: "\(run.start.formatted(style)) – \(isLive ? "now" : run.end.formatted(style))")
                TooltipRow(label: "Duration", value: DurationFormatting.compact(run.duration))
                let tasks = run.top(3)
                if !tasks.isEmpty {
                    Divider()
                    ForEach(tasks, id: \.label) { task in
                        HStack(spacing: 6) {
                            Text(task.label.isEmpty ? "No description" : task.label)
                                .lineLimit(1)
                                .frame(maxWidth: 180, alignment: .leading)
                            Spacer(minLength: 12)
                            Text(DurationFormatting.compact(task.seconds))
                                .font(SumType.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .frame(minWidth: 200)
        }
    }

    private func summary(_ lane: EntriesData.EntryLane) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened)
        let blocks = lane.runs.map { "\(name($0.group)), \($0.start.formatted(style)) to \($0.end.formatted(style))" }
        let title = lane.day?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? name(lane.id)
        return "\(title): \(blocks.isEmpty ? "nothing" : blocks.joined(separator: "; "))"
    }

    // MARK: Hover

    private func hover(_ run: TimelineRun?) {
        guard run?.id != hoveredID else { return }
        hoveredID = run?.id
    }

    private func hovered(in lanes: [EntriesData.EntryLane]) -> (index: Int, run: TimelineRun)? {
        guard let hoveredID else { return nil }
        for (index, lane) in lanes.enumerated() {
            if let run = lane.runs.first(where: { $0.id == hoveredID }) { return (index, run) }
        }
        return nil
    }

    private func run(at location: CGPoint, in lanes: [EntriesData.EntryLane], layout: PlotLayout) -> TimelineRun? {
        let index = Int(((location.y + laneGap / 2) / layout.pitch).rounded(.down))
        guard location.x >= layout.plotX - 6, lanes.indices.contains(index) else { return nil }
        func distance(_ run: TimelineRun) -> CGFloat {
            let frame = layout.frame(run, lane: index)
            return location.x < frame.minX ? frame.minX - location.x : max(0, location.x - frame.maxX)
        }
        return lanes[index].runs
            .filter { distance($0) <= 6 }
            .min { (distance($0), $0.duration) < (distance($1), $1.duration) }
    }
}
