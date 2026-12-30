import Foundation

/// A stretch of one timeline lane: back-to-back sessions of one group (a kind, an app) joined,
/// so a morning of quick app switches reads as a few solid blocks instead of a barcode.
public struct TimelineRun: Sendable, Hashable, Identifiable {
    public let lane: String
    public let group: String
    public var start: Date
    public var end: Date
    /// Seconds of each label inside the run (apps in a kind run, categories in an app run).
    public private(set) var parts: [String: TimeInterval] = [:]
    public private(set) var devices: Set<DeviceKind> = []

    public var id: String { "\(lane)|\(start.timeIntervalSinceReferenceDate)" }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// The labels with the most time, largest first.
    public func top(_ count: Int) -> [(label: String, seconds: TimeInterval)] {
        parts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(count).map { ($0.key, $0.value) }
    }

    /// The label with the most time.
    public var main: String? { top(1).first?.label }

    init(_ session: TimelineRuns.Session, start: Date) {
        lane = session.lane
        group = session.group
        self.start = start
        end = session.end
        add(session)
    }

    mutating func add(_ session: TimelineRuns.Session) {
        parts[session.label, default: 0] += session.end.timeIntervalSince(session.start)
        devices.insert(session.device)
        end = max(end, session.end)
    }

    mutating func absorb(_ run: TimelineRun) {
        parts.merge(run.parts, uniquingKeysWith: +)
        devices.formUnion(run.devices)
        end = max(end, run.end)
    }
}

public enum TimelineRuns {
    public struct Session: Sendable {
        public var lane: String
        public var group: String
        public var label: String
        public var device: DeviceKind
        public var start: Date
        public var end: Date

        public init(lane: String, group: String, label: String, device: DeviceKind, start: Date, end: Date) {
            self.lane = lane
            self.group = group
            self.label = label
            self.device = device
            self.start = start
            self.end = max(start, end)
        }
    }

    /// Joins each lane's sessions into runs, sorted by lane then time. A run goes on while the next
    /// session of its group starts within `maxGap` of it; other groups filling less than `bridge`
    /// between two runs of one group don't break it. Runs on a lane never overlap: a session starting
    /// under an earlier run is cut to begin where that run ends, and one it covers whole joins it.
    public static func merge(_ sessions: [Session], maxGap: TimeInterval = 180, bridge: TimeInterval = 60) -> [TimelineRun] {
        Dictionary(grouping: sessions, by: \.lane)
            .sorted { $0.key < $1.key }
            .flatMap { mergeLane($0.value, maxGap: maxGap, bridge: bridge) }
    }

    /// One lane's runs plus a session still going: it stretches the run it already belongs to, or
    /// the last run if that is of its group and close enough, or else starts a run of its own.
    public static func extend(_ runs: [TimelineRun], with live: Session, maxGap: TimeInterval = 180) -> [TimelineRun] {
        var runs = runs
        let joins: (Int) -> Bool = { i in
            (runs[i].start...runs[i].end).contains(live.start)
                || (i == runs.count - 1 && runs[i].group == live.group && live.start.timeIntervalSince(runs[i].end) <= maxGap)
        }
        if let i = runs.indices.last(where: joins) {
            runs[i].end = max(runs[i].end, live.end)
        } else if live.end > live.start {
            runs.append(TimelineRun(live, start: max(live.start, runs.last?.end ?? live.start)))
        }
        return runs
    }

    private static func mergeLane(_ sessions: [Session], maxGap: TimeInterval, bridge: TimeInterval) -> [TimelineRun] {
        var runs: [TimelineRun] = []
        for session in sessions.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            let start = max(session.start, runs.last?.end ?? session.start)
            guard session.end > start || runs.isEmpty else {
                runs[runs.count - 1].add(session)
                continue
            }
            let run = TimelineRun(session, start: start)
            if let i = runs.lastIndex(where: { $0.group == session.group }),
               start.timeIntervalSince(runs[i].end) <= maxGap,
               i == runs.count - 1 || runs[runs.count - 1].end.timeIntervalSince(runs[i + 1].start) < bridge {
                for between in runs[(i + 1)...] { runs[i].absorb(between) }
                runs.removeSubrange((i + 1)...)
                runs[i].absorb(run)
            } else {
                runs.append(run)
            }
        }
        return runs
    }
}

/// The days of a week or month stacked as lanes over one day's hours: each day's part of a stretch of time is
/// moved onto a reference day at the same clock time, so every lane shares one hour axis.
public struct TimelineDays: Sendable {
    /// The start of each day, then the end of the last one.
    public let starts: [Date]
    /// The day every lane is drawn on: 3 January 2001, which has no clock change.
    public let reference: DateInterval
    private let days: DayBoundaries
    private let calendar: Calendar

    public init(covering interval: DateInterval, calendar: Calendar = .current) {
        days = DayBoundaries(covering: interval, calendar: calendar)
        starts = days.starts
        self.calendar = calendar
        let anchor = Date(timeIntervalSinceReferenceDate: 2 * 86_400 + 43_200)
        reference = calendar.dateInterval(of: .day, for: anchor) ?? DateInterval(start: anchor, duration: 86_400)
    }

    /// How many days, so lanes.
    public var count: Int { max(0, starts.count - 1) }

    /// `date`, a moment of day `day`, at the same clock time on the reference day. The end of the day stays the end.
    public func onReferenceDay(_ date: Date, day: Int) -> Date {
        let start = starts[day]
        let end = starts[day + 1]
        if date >= end { return reference.end }
        if date <= start { return reference.start }
        if end.timeIntervalSince(start) == reference.duration {
            return reference.start.addingTimeInterval(date.timeIntervalSince(start))
        }
        // A day with a clock change: go by the clock, not by the time since midnight.
        let parts = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let seconds = Double((parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)) + Double(parts.nanosecond ?? 0) / 1e9
        return reference.start.addingTimeInterval(min(seconds, reference.duration))
    }

    /// Calls `body` with each day's part of `start..<end` that falls inside the days, moved onto the reference day.
    public func forEachPart(from start: Date, to end: Date, _ body: (_ day: Int, _ start: Date, _ end: Date) -> Void) {
        days.forEachSlice(from: start, to: end) { day, _ in
            let from = max(start, starts[day])
            let to = min(end, starts[day + 1])
            body(day, onReferenceDay(from, day: day), onReferenceDay(to, day: day))
        }
    }
}

/// The hours a day timeline shows.
public enum TimelineAxis {
    /// The activity padded and rounded out to whole hours, at least `minimumSpan` long and inside `day`.
    public static func window(
        activity: DateInterval,
        day: DateInterval,
        padding: TimeInterval = 15 * 60,
        minimumSpan: TimeInterval = 6 * 3600,
        calendar: Calendar = .current
    ) -> DateInterval {
        func floorHour(_ date: Date) -> Date { calendar.dateInterval(of: .hour, for: date)?.start ?? date }
        func ceilHour(_ date: Date) -> Date {
            let floor = floorHour(date)
            return floor == date ? date : floor.addingTimeInterval(3600)
        }
        var start = max(day.start, floorHour(activity.start.addingTimeInterval(-padding)))
        var end = min(day.end, ceilHour(activity.end.addingTimeInterval(padding)))
        let missing = Int(((minimumSpan - end.timeIntervalSince(start)) / 3600).rounded(.up))
        if missing > 0 {
            // Grow both ways, then slide back inside the day.
            start.addTimeInterval(-Double(missing / 2) * 3600)
            end.addTimeInterval(Double(missing - missing / 2) * 3600)
            if start < day.start { end.addTimeInterval(day.start.timeIntervalSince(start)); start = day.start }
            if end > day.end { start = max(day.start, start.addingTimeInterval(-end.timeIntervalSince(day.end))); end = day.end }
        }
        return DateInterval(start: start, end: max(start, end))
    }

    /// Whole hours on the axis, spaced so labels sit at least `spacing` points apart across `width`.
    public static func ticks(in window: DateInterval, width: Double, spacing: Double = 34, calendar: Calendar = .current) -> [Date] {
        let hours = window.duration / 3600
        let step = [1, 2, 3, 6].first { width / hours * Double($0) >= spacing } ?? 12
        var ticks: [Date] = []
        var hour = calendar.dateInterval(of: .hour, for: window.start)?.start ?? window.start
        if hour < window.start { hour.addTimeInterval(3600) }
        while hour <= window.end {
            if calendar.component(.hour, from: hour) % step == 0 { ticks.append(hour) }
            hour.addTimeInterval(3600)
        }
        return ticks
    }
}
