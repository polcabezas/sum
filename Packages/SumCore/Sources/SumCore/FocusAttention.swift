import Foundation

// What each moment counts as for the focus score, over every device at once. Screen time adds devices up; here
// each minute counts once, and what it counts as depends on everything going on in it:
//
// 1. Entertainment during an entry, or at the same moment as work on a Mac, is distraction. Otherwise it is leisure,
//    also beside Duolingo or work on an iPhone or iPad: those minutes are leisure, not focus.
// 2. Otherwise Work or Learning on any device is focus, so two Macs on one task count once.
// 3. Neutral apps (Finder, Settings, anything unknown) during an entry are focus for up to 5 minutes in a row.
//    Without an entry, up to 5 minutes of them between two pieces of focus are.
// 4. Messages and email are never focus, but a visit of up to 5 minutes doesn't break a stretch. Picking
//    music neither (`DefaultCatalog.breakID`); over 2 minutes of it is entertainment (`CategorizationEngine.settled`).
// 5. An entry's time with no screen in use (reading on paper) counts as the entry's category.
//
// Switching between work apps or devices costs nothing. A stretch breaks after 45 seconds of anything else; one of
// 20 minutes or more is deep work. Each day stands on its own: a stretch ends at midnight.

/// An unbroken run of focus.
struct FocusStretch: Sendable {
    var start: TimeInterval
    var end: TimeInterval
    /// The focus in it, without the gaps bridged.
    var focus: TimeInterval
    /// What counts towards being deep: everything but messages and music.
    var length: TimeInterval
    /// Its focus, piece by piece.
    var pieces: [(from: TimeInterval, to: TimeInterval)]

    var isDeep: Bool { length >= AnalyticsEngine.deepWorkMinimumDuration }
    var interval: DateInterval {
        DateInterval(start: Date(timeIntervalSinceReferenceDate: start), end: Date(timeIntervalSinceReferenceDate: end))
    }
}

/// Takes records oldest first (by start) and works out every day's `FocusDay`. Only what is going on at the moment
/// is kept, so memory stays flat over years.
struct FocusAttention: Sendable {
    /// The longest run of Neutral time that still belongs to the work around it, and of messages that doesn't break it.
    static let detourLimit: TimeInterval = 5 * 60

    private enum Role: Sendable { case work, macWork, entertainment, distraction, messages, neutral, music }

    private let kinds: [String: CategoryKind]
    private let interval: (start: TimeInterval, end: TimeInterval)
    private let edges: [Date]
    private let midnights: [TimeInterval]
    private(set) var days: [FocusDay]
    /// Stretches that ended, for whoever wants more than the days' sums. Empty it after reading.
    var stretches: [FocusStretch] = []

    // What is going on at `clock`.
    private var clock: TimeInterval
    private var day = 0
    private var active: [(end: TimeInterval, role: Role)] = []
    private var entries: [TimeInterval] = []
    private var pendingEntries: [(start: TimeInterval, end: TimeInterval)] = []
    private var pendingEntryHead = 0
    private var breaks: [TimeInterval] = []
    /// Entries whose own time counts here, and what other devices were doing (then it isn't the entry's time).
    private var paper: [(end: TimeInterval, isFocus: Bool)] = []
    private var covered: [TimeInterval] = []

    // The stretch under way and the gap since its last focus.
    private var stretch: FocusStretch?
    private var gapAway: TimeInterval = 0
    private var gapDetour: TimeInterval = 0
    private var gapNeutral: [(from: TimeInterval, to: TimeInterval)] = []
    /// Neutral time in a row during an entry.
    private var neutralRun: TimeInterval = 0
    /// Entertainment going on since it was last counted as an interruption.
    private var entertainmentSeen = -TimeInterval.infinity
    private var isInterrupted = false

    init(interval: DateInterval, categories: [CategoryDescriptor], calendar: Calendar) {
        self.interval = (interval.start.timeIntervalSinceReferenceDate, interval.end.timeIntervalSinceReferenceDate)
        var kinds: [String: CategoryKind] = [:]
        for category in categories where kinds[category.id] == nil { kinds[category.id] = category.kind }
        self.kinds = kinds
        edges = interval.duration > 0 ? DayBoundaries(covering: interval, calendar: calendar).starts : []
        midnights = edges.map(\.timeIntervalSinceReferenceDate)
        days = Array(repeating: FocusDay(), count: max(0, edges.count - 1))
        clock = self.interval.start
    }

    /// Each day with its goal and score, once `finish` was called.
    func scores(goals: FocusGoals, now: Date, calendar: Calendar) -> [FocusDayScore] {
        let within = DateInterval(start: Date(timeIntervalSinceReferenceDate: interval.start), end: Date(timeIntervalSinceReferenceDate: interval.end))
        return days.indices.map {
            FocusDayScore(start: edges[$0], end: edges[$0 + 1], day: days[$0], goals: goals, within: within, now: now, calendar: calendar)
        }
    }

    // MARK: Records

    /// Registers an entry's full span for work-block context (`inEntry`), even where its uncovered time was dropped
    /// as dead silence or covered by apps. Records arrive oldest-first.
    mutating func addEntryContext(from startDate: Date, to endDate: Date) {
        let start = max(startDate.timeIntervalSinceReferenceDate, interval.start)
        let end = min(endDate.timeIntervalSinceReferenceDate, interval.end)
        guard end - start >= 1, !days.isEmpty else { return }
        if start <= clock {
            if end > clock { entries.append(end) }
        } else {
            pendingEntries.append((start, end))
        }
    }

    /// Hands over the next record. One of a device filtered out (`counts` false) is no time of its own, but the
    /// timer is the same on every device, so its entry is still an entry.
    mutating func add(_ record: ActivityRecord, counts: Bool = true) {
        let start = max(record.startDate.timeIntervalSinceReferenceDate, interval.start)
        let end = min(record.endDate.timeIntervalSinceReferenceDate, interval.end)
        guard end - start >= 1, !days.isEmpty else { return }
        advance(to: start)

        let isEntry = FocusEntry.isEntry(record)
        if record.isFocusSession {
            if record.isWorkBlock { entries.append(end) } else { breaks.append(end) }
        }
        guard counts else {
            if !isEntry { covered.append(end) }
            return
        }
        var tracked = day
        while tracked < days.count, midnights[tracked] < end {
            days[tracked].isTracked = true
            tracked += 1
        }
        let kind = kinds[record.categoryID] ?? kinds[DefaultCatalog.uncategorizedID] ?? .neutral
        if isEntry {
            paper.append((end, kind.isProductive))
        } else if record.notWatching == true, kind == .leisure || kind == .distraction {
            // "I wasn't watching": on, but nobody's attention was on it, so it's as if it weren't there.
            return
        } else if record.isWorkBlock || !record.isFocusSession {
            active.append((end, role(of: record, kind)))
        }
    }

    private func role(of record: ActivityRecord, _ kind: CategoryKind) -> Role {
        if record.categoryID == DefaultCatalog.breakID { return .music }
        switch kind {
        case .work, .learning: return record.deviceKind == .mac ? .macWork : .work
        case .leisure: return .entertainment
        case .distraction: return .distraction
        case .neutral: return record.categoryID == DefaultCatalog.communicationID ? .messages : .neutral
        }
    }

    /// No more records.
    mutating func finish() {
        advance(to: interval.end)
        closeStretch()
    }

    // MARK: Moments

    private mutating func advance(to time: TimeInterval) {
        while clock < time {
            while pendingEntryHead < pendingEntries.count && pendingEntries[pendingEntryHead].start <= clock {
                let span = pendingEntries[pendingEntryHead]
                pendingEntryHead += 1
                if span.end > clock { entries.append(span.end) }
            }
            var next = time
            if pendingEntryHead < pendingEntries.count { next = min(next, pendingEntries[pendingEntryHead].start) }
            if day + 1 < midnights.count { next = min(next, midnights[day + 1]) }
            for item in active { next = min(next, item.end) }
            for item in paper { next = min(next, item.end) }
            for end in entries { next = min(next, end) }
            for end in breaks { next = min(next, end) }
            for end in covered { next = min(next, end) }
            if next > clock { count(from: clock, to: next) }
            clock = next
            active.removeAll { $0.end <= next }
            paper.removeAll { $0.end <= next }
            entries.removeAll { $0 <= next }
            breaks.removeAll { $0 <= next }
            covered.removeAll { $0 <= next }
            if day + 1 < days.count, next >= midnights[day + 1] {
                closeStretch()
                neutralRun = 0
                isInterrupted = false
                day += 1
            }
        }
        if pendingEntryHead >= 128 && pendingEntryHead * 2 >= pendingEntries.count {
            pendingEntries.removeFirst(pendingEntryHead)
            pendingEntryHead = 0
        }
    }

    /// `from..<to` has the same things going on all through.
    private mutating func count(from: TimeInterval, to: TimeInterval) {
        let seconds = to - from
        var work = false, macWork = false, entertainment = false, distraction = false, messages = false, neutral = false, music = false
        for item in active {
            switch item.role {
            case .work: work = true
            case .macWork: work = true; macWork = true
            case .entertainment: entertainment = true
            case .distraction: distraction = true
            case .messages: messages = true
            case .neutral: neutral = true
            case .music: music = true
            }
        }
        let inEntry = !entries.isEmpty && breaks.isEmpty
        if !inEntry { neutralRun = 0 }

        if entertainment || distraction {
            if from - entertainmentSeen > AnalyticsEngine.focusBridgeTolerance { isInterrupted = false }
            entertainmentSeen = to
            if distraction || macWork || inEntry {
                days[day].distraction += seconds
                if !isInterrupted {
                    days[day].interruptions += 1
                    isInterrupted = true
                }
            } else {
                days[day].leisure += seconds
            }
            away(seconds)
        } else if work {
            neutralRun = 0
            focus(from, to)
        } else if messages || (music && !neutral) {
            detour(seconds)
        } else if neutral {
            guard inEntry else {
                gapNeutral.append((from, to))
                return detour(seconds)
            }
            let left = max(0, Self.detourLimit - neutralRun)
            neutralRun += seconds
            if left > 0 { focus(from, min(to, from + left)) }
            if seconds > left { closeStretch() }
        } else if covered.isEmpty, let entry = paper.first {
            if entry.isFocus { neutralRun = 0; focus(from, to) } else { detour(seconds) }
        } else {
            away(seconds)
        }
    }

    // MARK: Stretches

    private mutating func focus(_ from: TimeInterval, _ to: TimeInterval) {
        if var current = stretch {
            // Neutral time the focus came back from within the limit was part of it.
            for gap in gapNeutral { extend(&current, gap.from, gap.to) }
            current.length += gapAway
            extend(&current, from, to)
            stretch = current
        } else {
            var new = FocusStretch(start: from, end: from, focus: 0, length: 0, pieces: [])
            extend(&new, from, to)
            stretch = new
        }
        clearGap()
    }

    private mutating func extend(_ stretch: inout FocusStretch, _ from: TimeInterval, _ to: TimeInterval) {
        days[day].focus += to - from
        stretch.focus += to - from
        stretch.length += to - from
        stretch.end = to
        if let last = stretch.pieces.last, last.to == from {
            stretch.pieces[stretch.pieces.count - 1].to = to
        } else {
            stretch.pieces.append((from, to))
        }
    }

    /// Time off the task: entertainment, or no device in use.
    private mutating func away(_ seconds: TimeInterval) {
        guard stretch != nil else { return clearGap() }
        gapAway += seconds
        if gapAway > AnalyticsEngine.focusBridgeTolerance { closeStretch() }
    }

    /// Time that neither is focus nor breaks it, while it's short.
    private mutating func detour(_ seconds: TimeInterval) {
        guard stretch != nil else { return clearGap() }
        gapDetour += seconds
        if gapDetour > Self.detourLimit { closeStretch() }
    }

    private mutating func clearGap() {
        gapAway = 0
        gapDetour = 0
        if !gapNeutral.isEmpty { gapNeutral.removeAll(keepingCapacity: true) }
    }

    private mutating func closeStretch() {
        clearGap()
        guard let ended = stretch else { return }
        stretch = nil
        days[day].longest = max(days[day].longest, ended.length)
        if ended.isDeep { days[day].deep += ended.focus }
        stretches.append(ended)
    }
}
