import Foundation

/// What became of one planned occurrence, the same on every device and in Google: from the entries that count for
/// it, against the plan.
///
/// The entries that count: the one the shared timer left for it (`PlannedLink`), entries attached by hand, and
/// entries with the same project or task that overlap the plan or touch it within five minutes (started a little
/// early, or carried on right after). Time is counted once however many entries cover it.
public struct PlannedOutcome: Hashable, Sendable {
    public enum Status: String, Hashable, Sendable {
        case upcoming, running, done, partial, endedEarly, missed

        public var label: String {
            switch self {
            case .upcoming: "Upcoming"
            case .running: "Running"
            case .done: "Done"
            case .partial: "Partial"
            case .endedEarly: "Ended early"
            case .missed: "Missed"
            }
        }
    }

    public var status: Status
    public var planned: DateInterval
    /// Time the entries cover inside the plan.
    public var covered: TimeInterval
    /// From the first counting entry's start to the last one's end (may reach outside the plan).
    public var actual: DateInterval?

    /// Share of the plan covered from which it counts as done, and under which it counts as missed.
    public static let doneShare = 0.8
    public static let missedShare = 0.1
    /// How close an entry with the same work must be to count.
    public static let nearby: TimeInterval = 5 * 60
    /// Starts and ends closer than this to the plan aren't remarked on.
    public static let slack: TimeInterval = 2 * 60

    public var share: Double { planned.duration > 0 ? covered / planned.duration : 0 }

    /// Positive: started late. Negative: early.
    public var startOffset: TimeInterval? { actual.map { $0.start.timeIntervalSince(planned.start) } }
    /// Positive: ran over. Negative: ended early.
    public var endOffset: TimeInterval? { actual.map { $0.end.timeIntervalSince(planned.end) } }

    /// The outcome of `planned` at `now`, from the intervals of the entries that count for it.
    /// `exitedEarly`: ended by Emergency Exit.
    public static func evaluate(planned: DateInterval, entries: [DateInterval], exitedEarly: Bool = false, now: Date) -> PlannedOutcome {
        let merged = IntervalSet(entries.filter { $0.duration > 0 })
        let covered = merged.covered(within: planned)
        let actual = merged.span
        let status: Status
        if now < planned.start && covered == 0 {
            status = .upcoming
        } else if now < planned.end {
            status = .running
        } else {
            let share = planned.duration > 0 ? covered / planned.duration : 0
            if share >= doneShare { status = .done }
            else if share < missedShare { status = .missed }
            else { status = exitedEarly ? .endedEarly : .partial }
        }
        return PlannedOutcome(status: status, planned: planned, covered: covered, actual: actual)
    }

    /// Whether an entry with the same work counts for `planned`: overlapping it, or within `nearby` of it.
    public static func isNearby(_ entry: DateInterval, to planned: DateInterval) -> Bool {
        entry.end >= planned.start.addingTimeInterval(-nearby) && entry.start <= planned.end.addingTimeInterval(nearby)
    }

    /// "1h 48m of 2h · started 12 min late · ran 5 min over".
    public var summary: String {
        var parts = ["\(Self.duration(covered)) of \(Self.duration(planned.duration))"]
        if let start = startOffset, abs(start) >= Self.slack {
            parts.append(start > 0 ? "started \(Self.duration(start)) late" : "started \(Self.duration(-start)) early")
        }
        if let end = endOffset, abs(end) >= Self.slack, status != .running {
            parts.append(end > 0 ? "ran \(Self.duration(end)) over" : "ended \(Self.duration(-end)) early")
        }
        return parts.joined(separator: " · ")
    }

    /// The event's title in Google once it is over: the outcome in front of the plan's title.
    public func googleTitle(_ title: String) -> String {
        switch status {
        case .upcoming, .running: title
        case .done: "✓ \(title)"
        case .partial, .endedEarly: "◐ \(title) · \(Self.duration(covered)) of \(Self.duration(planned.duration))"
        case .missed: "✗ \(title) (missed)"
        }
    }

    /// "1h 48m", "45m", "2h".
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}

/// Intervals merged where they overlap.
struct IntervalSet {
    private(set) var parts: [DateInterval] = []

    init(_ intervals: [DateInterval]) {
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = parts.last, interval.start <= last.end {
                parts[parts.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                parts.append(interval)
            }
        }
    }

    var span: DateInterval? {
        guard let first = parts.first, let last = parts.last else { return nil }
        return DateInterval(start: first.start, end: last.end)
    }

    func covered(within window: DateInterval) -> TimeInterval {
        parts.reduce(0) { total, part in
            let start = max(part.start, window.start), end = min(part.end, window.end)
            return total + max(0, end.timeIntervalSince(start))
        }
    }
}

public extension PlannedOutcome {
    /// The outcome of `occurrence` from the focus entries around it (`records`: entries of the days it touches).
    /// `exited`: occurrences ended by Emergency Exit.
    static func of(_ occurrence: PlannedOccurrence, records: [ActivityRecord], exited: Set<String> = [], now: Date) -> PlannedOutcome {
        let session = occurrence.session
        let attached = Set(session.attachedEntries(for: occurrence.key))
        let task = session.taskName?.lowercased()
        let intervals = records.compactMap { record -> DateInterval? in
            guard record.endDate > record.startDate else { return nil }
            let interval = DateInterval(start: record.startDate, end: record.endDate)
            if let link = PlannedLink.parse(record.id), link.plannedID == session.id, link.key == occurrence.key { return interval }
            if attached.contains(record.id) { return interval }
            // The same work close by: the same project, or the same task when the plan has no project.
            let sameWork = session.projectID.map { $0 == record.projectID }
                ?? task.map { $0 == FocusEntry.cleanTask(record.taskName)?.lowercased() }
                ?? false
            return sameWork && PlannedLink.parse(record.id) == nil && isNearby(interval, to: occurrence.interval) ? interval : nil
        }
        return evaluate(planned: occurrence.interval, entries: intervals, exitedEarly: exited.contains(occurrence.id), now: now)
    }
}
