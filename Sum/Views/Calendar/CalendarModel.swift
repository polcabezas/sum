import Foundation
import SumCore
import SwiftUI

/// What one block on the calendar stands for.
struct CalendarItem: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A planned session still to come: it moves, resizes and edits.
        case planned(PlannedOccurrence)
        /// A planned session in progress: its plan stays fixed (and its blocking on) until its end; its entry is
        /// shown and edited like any.
        case running(PlannedOccurrence)
        /// A planned session that is over, with what became of it: its plan drawn as an outline behind the entries.
        case ended(PlannedOccurrence, PlannedOutcome)
        /// A focus entry: what happened. Edited afterwards like any entry.
        case entry(ActivityRecord)
        /// The timer running now, not from a plan.
        case live
        /// A Google event: context in its calendar's colour.
        case google(GoogleCalendarItem)
        /// A new planned session being made, not saved yet.
        case draft
    }

    var id: String
    var kind: Kind
    var interval: DateInterval
    var title: String
    var colorHex: String
    var isAllDay = false
    /// The project's name, for planned sessions and entries.
    var detail: String?
    /// An entry that came from a planned session.
    var fromPlan = false
    /// Drawn behind the other items across the whole column (an ended plan), not beside them.
    var isOutline = false

    /// What moves and resizes on the grid: future one-off planned sessions, drafts, and every entry, whichever
    /// device tracked it (the edit syncs back to it).
    var isMovable: Bool {
        switch kind {
        case .planned(let occurrence): !occurrence.session.isRecurring
        case .draft: true
        case .entry: true
        default: false
        }
    }
}

/// An item placed in a day column: its part of that day and its slot among the items it overlaps.
struct PlacedItem: Identifiable, Hashable {
    var item: CalendarItem
    var interval: DateInterval
    var slot: CalendarLayout.Slot

    var id: String { item.id }
}

/// The Calendar tab's state: which days show, what is on them (sum.'s planned sessions and entries, Google events,
/// scheduled blocks) and how it is laid out. Everything is worked out in `rebuild()`, when what it shows changes,
/// never while drawing.
@MainActor
@Observable
final class CalendarModel {
    enum Mode: String, CaseIterable, Identifiable {
        case day, week
        var id: String { rawValue }
        var label: String { self == .day ? "Day" : "Week" }
    }

    var anchor = Calendar.current.startOfDay(for: .now) {
        didSet {
            if !suppressDidMove && !Calendar.current.isDate(oldValue, inSameDayAs: anchor) {
                didMove(recenter: true)
            }
        }
    }
    var mode: Mode = .week {
        didSet {
            if oldValue != mode {
                rebuild()
                requestScroll(to: anchor, animated: false)
            }
        }
    }
    /// The month the mini month shows.
    var shownMonth = Calendar.current.startOfDay(for: .now)
    /// Which of sum.'s own layers show.
    var showsPlanned = true { didSet { rebuild() } }
    var showsEntries = true { didSet { rebuild() } }
    var showsSchedules = true { didSet { rebuild() } }

    /// The open editor's item, and a draft being made.
    var selection: String?
    private(set) var draft: PlannedSession?

    /// A one-shot request to scroll the horizontal grid to a specific day (Today, ‹ ›, MiniMonth, mode switch).
    struct ScrollRequest: Equatable {
        var id = UUID()
        var day: Date
        var animated: Bool
    }
    private(set) var scrollRequest: ScrollRequest?
    private var suppressDidMove = false

    /// Number of weeks kept laid out in the horizontal strip (odd, centered on `windowCenterWeek`).
    static let windowWeekCount = 5
    private static let halfWeeks = windowWeekCount / 2

    private(set) var days: [Date] = []
    /// All consecutive days currently laid out in the horizontal scrollable grid.
    private(set) var windowDays: [Date] = []
    /// Week intervals covering `windowDays` (each matches Google's per-week cache key).
    private(set) var windowWeeks: [DateInterval] = []
    /// Full date interval covering `windowDays`.
    private(set) var windowRange = DateInterval(start: .now, duration: 7 * 86_400)
    /// The 3 weeks to keep pre-fetched from Google (previous, current, next).
    var prefetchWeeks: [DateInterval] {
        let prev = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start) ?? week.start.addingTimeInterval(-7 * 86_400)
        let next = calendar.date(byAdding: .weekOfYear, value: 1, to: week.start) ?? week.start.addingTimeInterval(7 * 86_400)
        return [weekInterval(startingAt: prev), week, weekInterval(startingAt: next)]
    }
    private(set) var timed: [Date: [PlacedItem]] = [:]
    private(set) var allDay: [Date: [CalendarItem]] = [:]
    private(set) var schedules: [Date: [DateInterval]] = [:]
    private(set) var itemsByID: [String: CalendarItem] = [:]
    /// The focal week (matches `anchor`'s week).
    private(set) var week = DateInterval(start: .now, duration: 7 * 86_400)
    /// Entries across `windowRange`, from every device.
    private(set) var entries: [ActivityRecord] = []
    private(set) var entriesLoaded = false
    private(set) var hasRebuilt = false

    init() {
        let weekDays = CalendarLayout.week(containing: anchor)
        let start = weekDays.first ?? anchor
        self.days = weekDays
        self.week = weekInterval(startingAt: start)
        setWindow(centeredOn: start)
    }

    private func weekInterval(startingAt start: Date) -> DateInterval {
        DateInterval(
            start: start,
            end: calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        )
    }

    private func setWindow(centeredOn weekStart: Date) {
        let firstStart = calendar.date(byAdding: .weekOfYear, value: -Self.halfWeeks, to: weekStart)
            ?? weekStart.addingTimeInterval(TimeInterval(-Self.halfWeeks * 7 * 86_400))
        let totalDays = Self.windowWeekCount * 7
        windowDays = (0..<totalDays).compactMap { calendar.date(byAdding: .day, value: $0, to: firstStart) }
        windowWeeks = (0..<Self.windowWeekCount).compactMap { offset in
            calendar.date(byAdding: .weekOfYear, value: offset, to: firstStart).map(weekInterval(startingAt:))
        }
        if let first = windowDays.first, let last = windowDays.last {
            windowRange = DateInterval(
                start: first,
                end: calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
            )
        }
    }

    private var calendar: Calendar { .current }

    // MARK: Moving around

    func requestScroll(to day: Date, animated: Bool = true) {
        scrollRequest = ScrollRequest(day: calendar.startOfDay(for: day), animated: animated)
    }

    func goToToday(animated: Bool = true) {
        let today = calendar.startOfDay(for: .now)
        anchor = today
        shownMonth = today
        requestScroll(to: today, animated: animated)
    }

    /// Navigates explicitly to a day (from MiniMonth or a day header).
    func selectDay(_ day: Date, animated: Bool = true) {
        let target = calendar.startOfDay(for: day)
        anchor = target
        shownMonth = target
        requestScroll(to: target, animated: animated)
    }

    /// One page back or on: a week, or a day.
    func step(_ direction: Int) {
        let unit: Calendar.Component = mode == .week ? .weekOfYear : .day
        let target = calendar.date(byAdding: unit, value: direction, to: anchor) ?? anchor
        anchor = target
        shownMonth = target
        requestScroll(to: target, animated: true)
    }

    func stepMonth(_ direction: Int) {
        shownMonth = calendar.date(byAdding: .month, value: direction, to: shownMonth) ?? shownMonth
    }

    /// Called live when the center visible day changes during horizontal scrolling.
    /// Does NOT call `rebuild()` because `windowDays` is already laid out — zero CPU churn at 120 fps.
    func updateVisibleDay(_ day: Date) {
        let target = calendar.startOfDay(for: day)
        guard !calendar.isDate(target, inSameDayAs: anchor) else { return }
        suppressDidMove = true
        anchor = target
        suppressDidMove = false
        let weekStart = CalendarLayout.week(containing: target).first ?? target
        let newWeek = weekInterval(startingAt: weekStart)
        if newWeek != week {
            week = newWeek
        }
        if !calendar.isDate(target, equalTo: shownMonth, toGranularity: .month) {
            shownMonth = target
        }
    }

    /// When scrolling settles near either edge of the 5-week strip, recenters `windowDays` around `day`
    /// and returns how many days forward the window shifted (so the grid can adjust scroll X with zero jump).
    func recenterWindowIfNeeded(around day: Date) -> Int {
        guard let first = windowDays.first else { return 0 }
        let daysFromStart = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: day)).day ?? 0
        // Keep at least 7 days of scroll buffer on both sides before shifting.
        let minBuffer = 7
        let maxBuffer = windowDays.count - 7 - (mode == .week ? 7 : 1)
        guard daysFromStart < minBuffer || daysFromStart > maxBuffer else { return 0 }
        let newCenterWeek = CalendarLayout.week(containing: day).first ?? calendar.startOfDay(for: day)
        setWindow(centeredOn: newCenterWeek)
        guard let newFirst = windowDays.first else { return 0 }
        let shift = calendar.dateComponents([.day], from: first, to: newFirst).day ?? 0
        if shift != 0 {
            entriesLoaded = false
            rebuild()
        }
        return shift
    }

    private func didMove(recenter: Bool) {
        let weekDays = CalendarLayout.week(containing: anchor)
        let start = weekDays.first ?? anchor
        let range = weekInterval(startingAt: start)
        if range != week {
            week = range
        }
        if recenter {
            // If explicitly jumping outside the middle weeks, recenter the window immediately.
            let isInsideComfortZone: Bool = {
                guard let first = windowDays.first else { return false }
                let offset = calendar.dateComponents([.day], from: first, to: start).day ?? 0
                return offset >= 7 && offset <= (Self.windowWeekCount - 2) * 7
            }()
            if !isInsideComfortZone {
                setWindow(centeredOn: start)
                entriesLoaded = false
            }
        }
        rebuild()
    }

    var title: String { anchor.formatted(.dateTime.month(.wide).year()) }
    var weekNumber: Int { CalendarLayout.weekNumber(of: anchor) }

    // MARK: Loading

    /// Reads entries for the entire scrollable window off the main thread.
    func loadEntries() async {
        let range = windowRange
        let records = await FocusEntryStore.shared.loadEntries(in: range)
        guard range == windowRange else { return }
        entries = records.filter { FocusEntry.isEntry($0) && $0.duration >= 1 }
        entriesLoaded = true
        rebuild()
    }

    // MARK: Drafts

    /// A new planned session over `interval`, in the default calendar, with the last Block choice. Its editor opens.
    func startDraft(_ interval: DateInterval) {
        draft = PlannedSession(
            id: "draft-\(UUID().uuidString)",
            start: interval.start,
            end: interval.end,
            blocksApps: FocusTimerController.rememberedBlocksApps,
            calendar: GoogleCalendarService.shared.calendarForNewSessions
        )
        rebuild()
        selection = CalendarModel.draftID
    }

    func updateDraft(_ session: PlannedSession) {
        draft = session
        rebuild()
    }

    func discardDraft() {
        guard draft != nil else { return }
        draft = nil
        if selection == Self.draftID { selection = nil }
        rebuild()
    }

    static let draftID = "draft"

    // MARK: Building

    /// Works out every item of the shown days and lays them out. Called when what the calendar shows changes:
    /// planned sessions, entries, Google events, the running timer, the days, a draft.
    func rebuild(now: Date = .now) {
        hasRebuilt = true
        days = mode == .week ? CalendarLayout.week(containing: anchor) : [anchor]
        var items: [CalendarItem] = []
        let projects = FocusEntryStore.shared
        let google = GoogleCalendarService.shared
        let focus = FocusTimerController.shared

        // Entries first: a planned occurrence that left one here shows as its entry.
        var entryIDs: Set<String> = []
        if showsEntries {
            for record in entries {
                let link = PlannedLink.parse(record.id)
                if let link { entryIDs.insert("\(link.plannedID)@\(link.key)") }
                let project = projects.project(record.projectID)
                items.append(CalendarItem(
                    id: "entry|\(record.id)",
                    kind: .entry(record),
                    interval: DateInterval(start: record.startDate, end: record.endDate),
                    title: FocusEntry.displayTask(of: record) ?? project?.name ?? "No description",
                    colorHex: project?.colorHex ?? Self.inkHex,
                    detail: project?.name,
                    fromPlan: link != nil
                ))
            }
        }

        if showsPlanned {
            let exited = Set(SharedTimerSync.shared.exitedOccurrences)
            for occurrence in PlannedSessionStore.shared.occurrences(in: windowRange) {
                let session = occurrence.session
                // In progress: its plan as a fixed outline behind its entry (the live timer, or what ran); over: the
                // outline with what became of it.
                let kind: CalendarItem.Kind = switch occurrence.phase(at: now) {
                case .upcoming: .planned(occurrence)
                case .running: .running(occurrence)
                case .ended: .ended(occurrence, PlannedOutcome.of(occurrence, records: entries, exited: exited, now: now))
                }
                let project = projects.project(session.projectID)
                var item = CalendarItem(
                    id: "planned|\(occurrence.id)",
                    kind: kind,
                    interval: occurrence.interval,
                    title: session.title(projectNames: projects.projectNames),
                    colorHex: project?.colorHex ?? google.colorHex(session.calendar) ?? Self.planHex,
                    detail: project?.name
                )
                switch kind {
                case .ended, .running: item.isOutline = true
                default: break
                }
                items.append(item)
            }
        }

        // The timer running now, a planned session's entry included (its plan is the outline behind it).
        if focus.isRunning, let start = focus.entryStart, showsEntries {
            let project = projects.project(focus.projectID)
            items.append(CalendarItem(
                id: "live",
                kind: .live,
                interval: DateInterval(start: start, end: max(now, start.addingTimeInterval(60))),
                title: focus.taskName ?? project?.name ?? "Timer running",
                colorHex: project?.colorHex ?? Self.inkHex,
                detail: project?.name
            ))
        }

        // Google events across all weeks in the scrollable window, deduplicated by event ID.
        // Leaves out sum.'s own (they show as sessions) and events linked to a session here.
        let linkedEventIDs = Set(PlannedSessionStore.shared.sessions.flatMap { [$0.googleEventID, $0.source?.eventID].compactMap { $0 } })
        var seenGoogleIDs: Set<String> = []
        for weekInterval in windowWeeks {
            for event in google.items(in: weekInterval) {
                guard seenGoogleIDs.insert(event.id).inserted else { continue }
                if SumEventMarker.plannedID(of: event.event) != nil { continue }
                if linkedEventIDs.contains(event.event.recurringEventId ?? event.event.id) || linkedEventIDs.contains(event.event.id) { continue }
                guard let interval = event.event.interval() else { continue }
                items.append(CalendarItem(
                    id: "google|\(event.id)",
                    kind: .google(event),
                    interval: interval,
                    title: event.event.summary ?? "(No title)",
                    colorHex: event.colorHex,
                    isAllDay: event.event.isAllDay
                ))
            }
        }

        if let draft {
            items.append(CalendarItem(
                id: Self.draftID,
                kind: .draft,
                interval: draft.interval,
                title: draft.title(projectNames: projects.projectNames),
                colorHex: projects.project(draft.projectID)?.colorHex ?? google.colorHex(draft.calendar) ?? Self.planHex
            ))
        }

        // Lay out every day in the scrollable window.
        var timed: [Date: [PlacedItem]] = [:]
        var allDay: [Date: [CalendarItem]] = [:]
        var schedules: [Date: [DateInterval]] = [:]
        let scheduleList = FocusSync.schedules
        for day in windowDays {
            let dayItems = items.filter { !$0.isAllDay }.compactMap { item -> (CalendarItem, DateInterval)? in
                CalendarLayout.clip(item.interval, to: day).map { (item, $0) }
            }
            // Outlines span the column behind the rest, so they come first and take no slot.
            let slots = CalendarLayout.slots(for: dayItems.filter { !$0.0.isOutline }.map { (id: $0.0.id, interval: $0.1) })
            timed[day] = dayItems
                .sorted { $0.0.isOutline && !$1.0.isOutline }
                .map { PlacedItem(item: $0.0, interval: $0.1, slot: slots[$0.0.id] ?? .init(column: 0, columns: 1)) }
            allDay[day] = items.filter { $0.isAllDay && $0.interval.start < (calendar.date(byAdding: .day, value: 1, to: day) ?? day) && $0.interval.end > day }
            if showsSchedules {
                let previous = calendar.date(byAdding: .day, value: -1, to: day) ?? day
                schedules[day] = scheduleList.flatMap { [$0.occurrence(startingOn: previous), $0.occurrence(startingOn: day)] }
                    .compactMap { $0.flatMap { CalendarLayout.clip($0, to: day) } }
            }
        }
        self.timed = timed
        self.allDay = allDay
        self.schedules = schedules
        itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let selection, itemsByID[selection] == nil { self.selection = nil }
    }

    /// Ink for entries with no project; sum.'s blue for plans with neither project nor calendar.
    static let inkHex = "#64748B"
    static let planHex = "#2E80E0"
}
