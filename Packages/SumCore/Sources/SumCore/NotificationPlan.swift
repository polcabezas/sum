import Foundation

/// User-customisable notification and Live Activity preferences.
/// Stored locally per device in `UserDefaults`, with sensible quiet-by-default timings.
public struct NotificationPreferences: Codable, Sendable, Equatable, Hashable {
    // Master switch
    public var isEnabled: Bool = true

    // Live Activity (iOS Lock Screen / Dynamic Island / StandBy)
    public var liveActivityEnabled: Bool = true

    // MARK: Timer & Off-Screen
    /// Nudge when a normal screen-work open-ended timer has prolonged silence or Mac is away.
    public var forgottenTimerEnabled: Bool = true
    /// Hours of silence before nudging about a forgotten normal timer.
    public var forgottenTimerHours: Double = 2.5

    /// Gentle check-in for open-ended explicit off-screen timers (e.g. reading a physical book).
    public var offScreenCheckInEnabled: Bool = true
    /// Hours between gentle off-screen check-ins.
    public var offScreenCheckInHours: Double = 3.0

    /// Pre-bedtime check if any open-ended timer is still running late at night.
    public var bedtimeCheckEnabled: Bool = true
    /// Minutes after midnight for the pre-bedtime check (default 23:00 = 1380).
    public var bedtimeMinute: Int = 23 * 60

    /// Alert when Mac is away >= 45m and mobile logs >= 20m of leisure while a normal timer runs.
    public var offTaskMobileAlertEnabled: Bool = true

    // MARK: Sessions & Schedule
    /// Countdown warning before a timed focus session or tracked commitment ends.
    public var sessionEndingSoonEnabled: Bool = true
    public var sessionEndingSoonMinutes: Int = 5

    /// Completion notification when a timed focus session finishes.
    public var sessionEndedEnabled: Bool = true

    /// Advance reminder before a planned Calendar session starts.
    public var plannedReminderEnabled: Bool = true
    public var plannedReminderMinutes: Int = 10

    /// Notification when a planned Calendar session starts automatically.
    public var plannedStartedEnabled: Bool = true

    /// Advance reminder before a scheduled focus block starts.
    public var scheduledBlockReminderEnabled: Bool = true
    public var scheduledBlockReminderMinutes: Int = 10

    /// Notification when committed blocking ends and apps/sites are open again.
    public var blockingLiftedEnabled: Bool = true

    // MARK: Daily & Review
    /// Celebration alert once per day when focus reaches the daily focus goal.
    public var focusGoalReachedEnabled: Bool = true

    /// Daily wrap-up / review prompt at a customisable clock time.
    public var endOfDayReviewEnabled: Bool = true
    /// Minutes after midnight for the end-of-day review (default 21:30 = 1290).
    public var endOfDayReviewMinute: Int = 21 * 60 + 30

    /// Reminder to categorize unreviewed apps/sites so the Focus Score stays accurate.
    public var needsReviewEnabled: Bool = true
    /// Minutes after midnight for the unreviewed apps check (default 20:00 = 1200).
    public var needsReviewMinute: Int = 20 * 60
    /// Minimum number of unreviewed apps/sites required before nudging.
    public var needsReviewMinApps: Int = 3

    public static let `default` = NotificationPreferences()

    public static let forgottenHourChoices: [Double] = [1.0, 1.5, 2.0, 2.5, 3.0, 4.0]
    public static let offScreenHourChoices: [Double] = [1.5, 2.0, 2.5, 3.0, 4.0, 5.0]
    public static let endingSoonMinuteChoices: [Int] = [2, 5, 10, 15, 20, 30]
    public static let leadTimeMinuteChoices: [Int] = [5, 10, 15, 30, 60]
    public static let needsReviewCountChoices: [Int] = [1, 2, 3, 5, 10]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationPreferences.default
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? d.isEnabled
        liveActivityEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveActivityEnabled) ?? d.liveActivityEnabled
        forgottenTimerEnabled = try c.decodeIfPresent(Bool.self, forKey: .forgottenTimerEnabled) ?? d.forgottenTimerEnabled
        forgottenTimerHours = try c.decodeIfPresent(Double.self, forKey: .forgottenTimerHours) ?? d.forgottenTimerHours
        offScreenCheckInEnabled = try c.decodeIfPresent(Bool.self, forKey: .offScreenCheckInEnabled) ?? d.offScreenCheckInEnabled
        offScreenCheckInHours = try c.decodeIfPresent(Double.self, forKey: .offScreenCheckInHours) ?? d.offScreenCheckInHours
        bedtimeCheckEnabled = try c.decodeIfPresent(Bool.self, forKey: .bedtimeCheckEnabled) ?? d.bedtimeCheckEnabled
        bedtimeMinute = try c.decodeIfPresent(Int.self, forKey: .bedtimeMinute) ?? d.bedtimeMinute
        offTaskMobileAlertEnabled = try c.decodeIfPresent(Bool.self, forKey: .offTaskMobileAlertEnabled) ?? d.offTaskMobileAlertEnabled
        sessionEndingSoonEnabled = try c.decodeIfPresent(Bool.self, forKey: .sessionEndingSoonEnabled) ?? d.sessionEndingSoonEnabled
        sessionEndingSoonMinutes = try c.decodeIfPresent(Int.self, forKey: .sessionEndingSoonMinutes) ?? d.sessionEndingSoonMinutes
        sessionEndedEnabled = try c.decodeIfPresent(Bool.self, forKey: .sessionEndedEnabled) ?? d.sessionEndedEnabled
        plannedReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .plannedReminderEnabled) ?? d.plannedReminderEnabled
        plannedReminderMinutes = try c.decodeIfPresent(Int.self, forKey: .plannedReminderMinutes) ?? d.plannedReminderMinutes
        plannedStartedEnabled = try c.decodeIfPresent(Bool.self, forKey: .plannedStartedEnabled) ?? d.plannedStartedEnabled
        scheduledBlockReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduledBlockReminderEnabled) ?? d.scheduledBlockReminderEnabled
        scheduledBlockReminderMinutes = try c.decodeIfPresent(Int.self, forKey: .scheduledBlockReminderMinutes) ?? d.scheduledBlockReminderMinutes
        blockingLiftedEnabled = try c.decodeIfPresent(Bool.self, forKey: .blockingLiftedEnabled) ?? d.blockingLiftedEnabled
        focusGoalReachedEnabled = try c.decodeIfPresent(Bool.self, forKey: .focusGoalReachedEnabled) ?? d.focusGoalReachedEnabled
        endOfDayReviewEnabled = try c.decodeIfPresent(Bool.self, forKey: .endOfDayReviewEnabled) ?? d.endOfDayReviewEnabled
        endOfDayReviewMinute = try c.decodeIfPresent(Int.self, forKey: .endOfDayReviewMinute) ?? d.endOfDayReviewMinute
        needsReviewEnabled = try c.decodeIfPresent(Bool.self, forKey: .needsReviewEnabled) ?? d.needsReviewEnabled
        needsReviewMinute = try c.decodeIfPresent(Int.self, forKey: .needsReviewMinute) ?? d.needsReviewMinute
        needsReviewMinApps = try c.decodeIfPresent(Int.self, forKey: .needsReviewMinApps) ?? d.needsReviewMinApps
    }

    public var forgottenTimerSeconds: TimeInterval { max(1800, forgottenTimerHours * 3600) }
    public var offScreenCheckInSeconds: TimeInterval { max(1800, offScreenCheckInHours * 3600) }
    public var sessionEndingSoonSeconds: TimeInterval { TimeInterval(max(1, sessionEndingSoonMinutes) * 60) }
    public var plannedReminderSeconds: TimeInterval { TimeInterval(max(1, plannedReminderMinutes) * 60) }
    public var scheduledBlockReminderSeconds: TimeInterval { TimeInterval(max(1, scheduledBlockReminderMinutes) * 60) }

    /// Converts minutes after midnight into a `DateComponents` (`hour`, `minute`).
    public static func clockComponents(minuteOfDay: Int) -> DateComponents {
        let clamped = max(0, min(1439, minuteOfDay))
        return DateComponents(hour: clamped / 60, minute: clamped % 60)
    }

    /// Next occurrence of `minuteOfDay` strictly after `now`.
    public static func nextClockDate(minuteOfDay: Int, after now: Date, calendar: Calendar = .current) -> Date {
        let comps = clockComponents(minuteOfDay: minuteOfDay)
        let today = calendar.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0, second: 0, of: now) ?? now
        if today > now { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400)
    }

    /// Formats minutes after midnight as a localized short time (e.g. "21:30" or "9:30 PM").
    public static func clockText(minuteOfDay: Int, calendar: Calendar = .current) -> String {
        let comps = clockComponents(minuteOfDay: minuteOfDay)
        let ref = calendar.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0, second: 0, of: Date()) ?? Date()
        return ref.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// Formats a fractional hour choice (e.g. 2.5 -> "2h 30m", 3.0 -> "3h").
    public static func hoursLabel(_ hours: Double) -> String {
        DurationFormatting.compact(hours * 3600)
    }
}

// MARK: - Identifiers & Categories

public enum NotificationCategoryID {
    public static let forgottenTimer = "sum.category.timer.forgotten"
    public static let offScreenCheckIn = "sum.category.timer.offscreen"
    public static let sessionInfo = "sum.category.session.info"
    public static let plannedSession = "sum.category.planned"
    public static let blocking = "sum.category.blocking"
    public static let dailyReview = "sum.category.daily.review"
    public static let needsReview = "sum.category.needs.review"
}

public enum NotificationActionID {
    public static let endAtSuggested = "sum.action.timer.endSuggested"
    public static let keepOffScreen = "sum.action.timer.keepOffScreen"
    public static let openAdjust = "sum.action.timer.openAdjust"
    public static let stillGoing = "sum.action.offscreen.stillGoing"
    public static let stopNow = "sum.action.offscreen.stopNow"
}

public enum NotificationUserInfoKey {
    public static let kind = "sum.kind"
    public static let suggestedEnd = "sum.suggestedEnd"
    public static let entryID = "sum.entryID"
    public static let destination = "sum.destination"
}

// MARK: - Semantic Copy & Planned Payloads

/// A single local notification ready to be handed to `UNUserNotificationCenter`.
public struct ScheduledNotificationSpec: Sendable, Equatable, Hashable {
    public enum Trigger: Sendable, Equatable, Hashable {
        case immediate
        case at(Date)
        case daily(hour: Int, minute: Int)
    }

    public var id: String
    public var categoryID: String
    public var title: String
    public var body: String
    public var trigger: Trigger
    public var destination: String
    public var suggestedEnd: Date?
    public var entryID: String?

    public init(
        id: String,
        categoryID: String,
        title: String,
        body: String,
        trigger: Trigger,
        destination: String,
        suggestedEnd: Date? = nil,
        entryID: String? = nil
    ) {
        self.id = id
        self.categoryID = categoryID
        self.title = title
        self.body = body
        self.trigger = trigger
        self.destination = destination
        self.suggestedEnd = suggestedEnd
        self.entryID = entryID
    }
}

/// Pure notification planning and semantic emoji copy generation.
public enum NotificationPlanner {
    public static let timerPrefix = "sum.timer."
    public static let offTaskPrefix = "sum.timer.offtask."
    public static let timerEndedPrefix = "sum.timer.ended."
    public static let plannedPrefix = "sum.planned."
    public static let schedulePrefix = "sum.schedule."
    public static let blockingID = "sum.blocking.lifted"
    public static let dailyEODID = "sum.daily.eod"
    public static let dailyNeedsReviewID = "sum.daily.needsReview"
    public static let goalPrefix = "sum.daily.goal."

    private static let bedtimeDedupWindow: TimeInterval = 15 * 60

    /// Builds all pending timer-related notifications for the currently running entry (if any).
    public static func timerSpecs(
        entry: RunningEntry?,
        endDate: Date?,
        entryDeadline: Date?,
        ownerState: SharedTimer.OwnerState?,
        ownerLastActiveAt: Date?,
        confirmedAt: Date?,
        preferences: NotificationPreferences,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ScheduledNotificationSpec] {
        guard preferences.isEnabled, let entry else { return [] }
        let task = taskLabel(entry.taskName)
        let isOffScreen = entry.offScreen == true
        var specs: [ScheduledNotificationSpec] = []

        // 1. Timed session / tracked commitment countdown & completion
        if let deadline = entryDeadline, deadline > now {
            if preferences.sessionEndingSoonEnabled {
                let warnAt = deadline.addingTimeInterval(-preferences.sessionEndingSoonSeconds)
                if warnAt > now.addingTimeInterval(5) {
                    let mins = preferences.sessionEndingSoonMinutes
                    specs.append(ScheduledNotificationSpec(
                        id: "\(timerPrefix)endingSoon.\(entry.id)",
                        categoryID: NotificationCategoryID.sessionInfo,
                        title: "⏳ \(mins)m left in focus",
                        body: "\(task) wraps up at \(shortTime(deadline, calendar: calendar)).",
                        trigger: .at(warnAt),
                        destination: "brief",
                        entryID: entry.id
                    ))
                }
            }
            // Only schedule automatic session-ended alert when the session itself has an endDate (hard timer end).
            if let hardEnd = endDate, hardEnd > now, preferences.sessionEndedEnabled {
                let totalDuration = max(60, hardEnd.timeIntervalSince(entry.start))
                specs.append(ScheduledNotificationSpec(
                    id: "\(timerEndedPrefix)\(entry.id)",
                    categoryID: NotificationCategoryID.sessionInfo,
                    title: "✅ Focus session complete",
                    body: "Logged \(DurationFormatting.compact(totalDuration)) on \(task).",
                    trigger: .at(hardEnd),
                    destination: "brief",
                    entryID: entry.id
                ))
            }
            return specs
        }

        // 2. Open-ended timer: off-screen check-in vs forgotten screen-work timer
        if isOffScreen {
            var checkInFireAt: Date?
            if preferences.offScreenCheckInEnabled {
                let anchor = max(entry.start, confirmedAt ?? entry.start)
                let fireAt = anchor.addingTimeInterval(preferences.offScreenCheckInSeconds)
                if fireAt > now.addingTimeInterval(5) {
                    checkInFireAt = fireAt
                    let elapsedAtFire = fireAt.timeIntervalSince(entry.start)
                    specs.append(ScheduledNotificationSpec(
                        id: "\(timerPrefix)offscreen.\(entry.id)",
                        categoryID: NotificationCategoryID.offScreenCheckIn,
                        title: "📖 Still working off-screen?",
                        body: "\(task) has been running off-screen for \(DurationFormatting.compact(elapsedAtFire)).",
                        trigger: .at(fireAt),
                        destination: "brief",
                        entryID: entry.id
                    ))
                }
            }
            if preferences.bedtimeCheckEnabled {
                let fireAt = NotificationPreferences.nextClockDate(minuteOfDay: preferences.bedtimeMinute, after: now, calendar: calendar)
                let duplicatesCheckIn = checkInFireAt.map { abs(fireAt.timeIntervalSince($0)) < bedtimeDedupWindow } ?? false
                // Only nudge at bedtime if the timer will have run at least 20 min by then and no check-in fires right beside it.
                if fireAt.timeIntervalSince(entry.start) >= 20 * 60 && !duplicatesCheckIn {
                    specs.append(ScheduledNotificationSpec(
                        id: "\(timerPrefix)bedtime.\(entry.id)",
                        categoryID: NotificationCategoryID.offScreenCheckIn,
                        title: "🌙 Still off-screen before bed?",
                        body: "\(task) has been running since \(relativeTimeText(entry.start, relativeTo: fireAt, calendar: calendar)).",
                        trigger: .at(fireAt),
                        destination: "brief",
                        entryID: entry.id
                    ))
                }
            }
        } else {
            let clampedOwnerActive = ownerLastActiveAt.map { min(now, max(entry.start, $0)) }
            let clampedConfirmed = confirmedAt.map { min(now, max(entry.start, $0)) }
            let lastActive = [clampedOwnerActive, clampedConfirmed, entry.start].compactMap { $0 }.max() ?? entry.start
            let suggested = min(now, max(entry.start, lastActive))

            var forgottenFireAt: Date?
            if preferences.forgottenTimerEnabled {
                let fireAt = lastActive.addingTimeInterval(preferences.forgottenTimerSeconds)
                if fireAt > now.addingTimeInterval(5) {
                    forgottenFireAt = fireAt
                    let silenceText = DurationFormatting.compact(preferences.forgottenTimerSeconds)
                    let body: String
                    if ownerState == .away, let awayAt = clampedOwnerActive, clampedConfirmed == nil || awayAt >= clampedConfirmed! {
                        body = "No work activity on \(task) since \(relativeTimeText(awayAt, relativeTo: fireAt, calendar: calendar)). End it there or keep running off-screen?"
                    } else {
                        body = "\(task) has been quiet for \(silenceText). Still working, or forgot to stop?"
                    }
                    specs.append(ScheduledNotificationSpec(
                        id: "\(timerPrefix)forgotten.\(entry.id)",
                        categoryID: NotificationCategoryID.forgottenTimer,
                        title: "⏱️ Timer still running?",
                        body: body,
                        trigger: .at(fireAt),
                        destination: "staleRecovery",
                        suggestedEnd: suggested,
                        entryID: entry.id
                    ))
                }
            }

            if preferences.bedtimeCheckEnabled {
                let fireAt = NotificationPreferences.nextClockDate(minuteOfDay: preferences.bedtimeMinute, after: now, calendar: calendar)
                let duplicatesForgotten = forgottenFireAt.map { abs(fireAt.timeIntervalSince($0)) < bedtimeDedupWindow } ?? false
                if fireAt.timeIntervalSince(entry.start) >= 20 * 60 && !duplicatesForgotten {
                    specs.append(ScheduledNotificationSpec(
                        id: "\(timerPrefix)bedtime.\(entry.id)",
                        categoryID: NotificationCategoryID.forgottenTimer,
                        title: "🌙 Still working late?",
                        body: "\(task) is still running since \(relativeTimeText(entry.start, relativeTo: fireAt, calendar: calendar)). Wrap it up before bed?",
                        trigger: .at(fireAt),
                        destination: "staleRecovery",
                        suggestedEnd: suggested,
                        entryID: entry.id
                    ))
                }
            }
        }

        return specs
    }

    /// Immediate nudge when `StaleTimer` detects sustained off-task mobile use while the Mac is away.
    public static func offTaskMobileSpec(
        entry: RunningEntry,
        assessment: StaleTimer.Assessment,
        preferences: NotificationPreferences,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ScheduledNotificationSpec? {
        guard preferences.isEnabled,
              preferences.offTaskMobileAlertEnabled,
              assessment.reason == .offTaskAfterMacAway else { return nil }
        let task = taskLabel(entry.taskName)
        return ScheduledNotificationSpec(
            id: "\(offTaskPrefix)\(entry.id)",
            categoryID: NotificationCategoryID.forgottenTimer,
            title: "📱 Still focused on \(task)?",
            body: "Your Mac went away at \(relativeTimeText(assessment.suggestedEnd, relativeTo: now, calendar: calendar)) and only leisure apps were tracked since.",
            trigger: .immediate,
            destination: "staleRecovery",
            suggestedEnd: assessment.suggestedEnd,
            entryID: entry.id
        )
    }

    /// Notification when committed blocking ends and apps/sites open again.
    public static func blockingLiftedSpec(
        lockedUntil: Date?,
        preferences: NotificationPreferences,
        now: Date = Date()
    ) -> ScheduledNotificationSpec? {
        guard preferences.isEnabled,
              preferences.blockingLiftedEnabled,
              let lockedUntil,
              lockedUntil > now.addingTimeInterval(5) else { return nil }
        return ScheduledNotificationSpec(
            id: blockingID,
            categoryID: NotificationCategoryID.blocking,
            title: "🔓 Blocking lifted",
            body: "Your committed focus block has ended. Apps and sites are open again.",
            trigger: .at(lockedUntil),
            destination: "brief"
        )
    }

    /// Upcoming planned session reminders and start alerts over the next `horizonDays` (capped to stay well under iOS's 64-notification limit).
    public static func plannedSpecs(
        sessions: [PlannedSession],
        preferences: NotificationPreferences,
        now: Date = Date(),
        horizonDays: Int = 7,
        maxOccurrences: Int = 14,
        calendar: Calendar = .current
    ) -> [ScheduledNotificationSpec] {
        guard preferences.isEnabled,
              preferences.plannedReminderEnabled || preferences.plannedStartedEnabled else { return [] }
        let end = calendar.date(byAdding: .day, value: horizonDays, to: now) ?? now.addingTimeInterval(TimeInterval(horizonDays) * 86400)
        let range = DateInterval(start: now, end: end)
        let upcoming = sessions
            .filter { !$0.isDeleted }
            .flatMap { $0.occurrences(in: range, calendar: calendar) }
            .filter { $0.start > now.addingTimeInterval(1) }
            .sorted { $0.start < $1.start }
            .prefix(maxOccurrences)

        var specs: [ScheduledNotificationSpec] = []
        for occ in upcoming {
            let task = taskLabel(occ.session.taskName)
            let rangeText = "\(shortTime(occ.start, calendar: calendar))–\(shortTime(occ.end, calendar: calendar))"
            let blockText = occ.session.blocksApps ? "🔒 Blocking on" : "Timer only"

            if preferences.plannedReminderEnabled {
                let fireAt = occ.start.addingTimeInterval(-preferences.plannedReminderSeconds)
                if fireAt > now.addingTimeInterval(5) {
                    specs.append(ScheduledNotificationSpec(
                        id: "\(plannedPrefix)rem.\(occ.id)",
                        categoryID: NotificationCategoryID.plannedSession,
                        title: "📅 Focus session in \(preferences.plannedReminderMinutes)m",
                        body: "\(task) · \(rangeText) · \(blockText)",
                        trigger: .at(fireAt),
                        destination: "calendar"
                    ))
                }
            }

            if preferences.plannedStartedEnabled {
                specs.append(ScheduledNotificationSpec(
                    id: "\(plannedPrefix)start.\(occ.id)",
                    categoryID: NotificationCategoryID.plannedSession,
                    title: occ.session.blocksApps ? "🚀 Focus session started" : "▶️ Focus session started",
                    body: "\(task) is running until \(shortTime(occ.end, calendar: calendar))\(occ.session.blocksApps ? " · 🔒 Blocking on" : "").",
                    trigger: .at(occ.start),
                    destination: "calendar"
                ))
            }
        }
        return specs
    }

    /// Upcoming scheduled focus block reminders over the next 7 days (capped to stay compact).
    public static func scheduledBlockSpecs(
        schedules: [FocusSchedule],
        preferences: NotificationPreferences,
        now: Date = Date(),
        maxBlocks: Int = 8,
        calendar: Calendar = .current
    ) -> [ScheduledNotificationSpec] {
        guard preferences.isEnabled, preferences.scheduledBlockReminderEnabled else { return [] }
        let today = calendar.startOfDay(for: now)
        var blocks: [DateInterval] = []
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            for schedule in schedules where schedule.enabled {
                if let interval = schedule.occurrence(startingOn: day, calendar: calendar), interval.start > now {
                    blocks.append(interval)
                }
            }
        }
        blocks.sort { $0.start < $1.start }

        var specs: [ScheduledNotificationSpec] = []
        var seenStarts: Set<Int> = []
        for block in blocks {
            let key = Int(block.start.timeIntervalSince1970)
            guard seenStarts.insert(key).inserted else { continue }
            let fireAt = block.start.addingTimeInterval(-preferences.scheduledBlockReminderSeconds)
            guard fireAt > now.addingTimeInterval(5) else { continue }
            specs.append(ScheduledNotificationSpec(
                id: "\(schedulePrefix)rem.\(key)",
                categoryID: NotificationCategoryID.blocking,
                title: "🛡️ Focus block in \(preferences.scheduledBlockReminderMinutes)m",
                body: "Distractions will be blocked from \(shortTime(block.start, calendar: calendar)) to \(shortTime(block.end, calendar: calendar)).",
                trigger: .at(fireAt),
                destination: "brief"
            ))
            if specs.count >= maxBlocks { break }
        }
        return specs
    }

    /// Daily end-of-day wrap-up notification spec (repeating at user's chosen time, with optional live today stats).
    public static func endOfDayReviewSpec(
        preferences: NotificationPreferences,
        todayFocus: TimeInterval? = nil,
        todayScore: Int? = nil
    ) -> ScheduledNotificationSpec? {
        guard preferences.isEnabled, preferences.endOfDayReviewEnabled else { return nil }
        let comps = NotificationPreferences.clockComponents(minuteOfDay: preferences.endOfDayReviewMinute)
        let body: String
        if let todayFocus, todayFocus >= 60 {
            let focusStr = DurationFormatting.compact(todayFocus)
            if let todayScore {
                body = "So far today: \(focusStr) focus · Score \(todayScore)/100. Wrap up your day in sum."
            } else {
                body = "So far today: \(focusStr) focus. Review your day and entries in sum."
            }
        } else {
            body = "Take a minute to review today’s focus, entries, and score in sum."
        }
        return ScheduledNotificationSpec(
            id: dailyEODID,
            categoryID: NotificationCategoryID.dailyReview,
            title: "🌅 End-of-day wrap-up",
            body: body,
            trigger: .daily(hour: comps.hour ?? 21, minute: comps.minute ?? 30),
            destination: "brief"
        )
    }

    /// Unreviewed / uncategorized apps reminder spec when unknown count meets the configured threshold.
    public static func needsReviewSpec(
        unknownAppNames: [String],
        preferences: NotificationPreferences
    ) -> ScheduledNotificationSpec? {
        let cleaned = unknownAppNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard preferences.isEnabled,
              preferences.needsReviewEnabled,
              cleaned.count >= preferences.needsReviewMinApps else { return nil }
        let comps = NotificationPreferences.clockComponents(minuteOfDay: preferences.needsReviewMinute)
        let preview = cleaned.prefix(3).joined(separator: ", ")
        let extra = cleaned.count > 3 ? " and \(cleaned.count - 3) more" : ""
        let noun = cleaned.count == 1 ? "app needs" : "apps need"
        return ScheduledNotificationSpec(
            id: dailyNeedsReviewID,
            categoryID: NotificationCategoryID.needsReview,
            title: "🗂️ \(cleaned.count) \(noun) review",
            body: "Categorize \(preview)\(extra) so your Focus Score stays accurate.",
            trigger: .daily(hour: comps.hour ?? 20, minute: comps.minute ?? 0),
            destination: "rules"
        )
    }

    /// One-shot celebration notification when today's focus crosses the daily goal.
    public static func focusGoalReachedSpec(
        dayKey: String,
        goalHours: Double,
        focusSeconds: TimeInterval,
        preferences: NotificationPreferences
    ) -> ScheduledNotificationSpec? {
        guard preferences.isEnabled,
              preferences.focusGoalReachedEnabled,
              goalHours > 0,
              focusSeconds >= goalHours * 3600 else { return nil }
        let goalText = DurationFormatting.compact(goalHours * 3600)
        return ScheduledNotificationSpec(
            id: "\(goalPrefix)\(dayKey)",
            categoryID: NotificationCategoryID.dailyReview,
            title: "🎯 Daily focus goal reached!",
            body: "You hit \(goalText) of focus today. Great momentum.",
            trigger: .immediate,
            destination: "brief"
        )
    }

    /// Sample test notification for Settings verification.
    public static func testSpec() -> ScheduledNotificationSpec {
        ScheduledNotificationSpec(
            id: "sum.test.\(Int(Date().timeIntervalSince1970))",
            categoryID: NotificationCategoryID.sessionInfo,
            title: "🔔 sum. notifications are active",
            body: "Timers, planned sessions, and daily wrap-ups will arrive here on time.",
            trigger: .immediate,
            destination: "settings"
        )
    }

    // MARK: - Formatting helpers

    private static func taskLabel(_ raw: String?) -> String {
        if let clean = FocusEntry.cleanTask(raw) { return "“\(clean)”" }
        return "your focus entry"
    }

    private static func shortTime(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }

    private static func relativeTimeText(_ date: Date, relativeTo reference: Date, calendar: Calendar) -> String {
        let time = shortTime(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: reference) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: reference), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return "\(date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())) \(time)"
    }
}
