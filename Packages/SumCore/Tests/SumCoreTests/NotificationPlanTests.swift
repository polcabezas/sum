import Foundation
import Testing
@testable import SumCore

@Suite("Notifications planning and preferences")
struct NotificationPlanTests {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("Normal open-ended timer schedules forgotten nudge and bedtime check with semantic emojis")
    func normalOpenEndedTimer() {
        var prefs = NotificationPreferences.default
        prefs.forgottenTimerHours = 2.5
        prefs.bedtimeMinute = 23 * 60

        let start = Self.date(2026, 12, 24, 18, 0)
        let now = Self.date(2026, 12, 24, 18, 5)
        let entry = RunningEntry(id: "e1", start: start, taskName: "Write spec")

        let specs = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: start.addingTimeInterval(300),
            confirmedAt: nil,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )

        #expect(specs.count == 2)
        let forgotten = specs.first { $0.id.contains("forgotten") }
        let bedtime = specs.first { $0.id.contains("bedtime") }
        #expect(forgotten?.title.contains("⏱️") == true)
        #expect(forgotten?.categoryID == NotificationCategoryID.forgottenTimer)
        #expect(bedtime?.title.contains("🌙") == true)
        #expect(bedtime?.trigger == .at(Self.date(2026, 12, 24, 23, 0)))
    }

    @Test("Off-screen open-ended timer uses gentle off-screen check-in category")
    func offScreenTimer() {
        var prefs = NotificationPreferences.default
        prefs.offScreenCheckInHours = 3.0
        prefs.bedtimeCheckEnabled = false

        let start = Self.date(2026, 12, 24, 14, 0)
        let now = Self.date(2026, 12, 24, 14, 5)
        let entry = RunningEntry(id: "e2", start: start, taskName: "Reading", offScreen: true)

        let specs = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: start,
            confirmedAt: nil,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )

        #expect(specs.count == 1)
        #expect(specs[0].categoryID == NotificationCategoryID.offScreenCheckIn)
        #expect(specs[0].title.contains("📖"))
        #expect(specs[0].trigger == .at(start.addingTimeInterval(3 * 3600)))
    }

    @Test("Timed session schedules ending-soon and completion alerts, not forgotten nudges")
    func timedSession() {
        var prefs = NotificationPreferences.default
        prefs.sessionEndingSoonMinutes = 10

        let start = Self.date(2026, 12, 24, 10, 0)
        let end = Self.date(2026, 12, 24, 11, 0)
        let now = Self.date(2026, 12, 24, 10, 1)
        let entry = RunningEntry(id: "e3", start: start, taskName: "Deep work")

        let specs = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: end,
            entryDeadline: end,
            ownerState: .active,
            ownerLastActiveAt: now,
            confirmedAt: nil,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )

        #expect(specs.count == 2)
        #expect(specs.contains { $0.title.contains("⏳ 10m left") && $0.trigger == .at(Self.date(2026, 12, 24, 10, 50)) })
        #expect(specs.contains { $0.title.contains("✅") && $0.trigger == .at(end) })
    }

    @Test("Planned session schedules reminder at custom lead time and start alert")
    func plannedSessionReminders() {
        var prefs = NotificationPreferences.default
        prefs.plannedReminderMinutes = 15

        let now = Self.date(2026, 12, 24, 9, 0)
        let session = PlannedSession(
            id: "p1",
            taskName: "Architecture",
            start: Self.date(2026, 12, 24, 10, 0),
            end: Self.date(2026, 12, 24, 11, 30),
            blocksApps: true
        )

        let specs = NotificationPlanner.plannedSpecs(
            sessions: [session],
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )

        #expect(specs.count == 2)
        #expect(specs[0].title.contains("📅") && specs[0].title.contains("15m"))
        #expect(specs[0].trigger == .at(Self.date(2026, 12, 24, 9, 45)))
        #expect(specs[1].title.contains("🚀"))
        #expect(specs[1].trigger == .at(Self.date(2026, 12, 24, 10, 0)))
    }

    @Test("Master switch disables all generated notifications")
    func masterSwitchOff() {
        var prefs = NotificationPreferences.default
        prefs.isEnabled = false
        let now = Self.date(2026, 12, 24, 10, 0)
        let entry = RunningEntry(id: "e4", start: now, taskName: "Coding")

        #expect(NotificationPlanner.timerSpecs(entry: entry, endDate: nil, entryDeadline: nil, ownerState: .away, ownerLastActiveAt: now, confirmedAt: nil, preferences: prefs, now: now, calendar: Self.calendar).isEmpty)
        #expect(NotificationPlanner.endOfDayReviewSpec(preferences: prefs) == nil)
        #expect(NotificationPlanner.needsReviewSpec(unknownAppNames: ["Foo", "Bar", "Baz"], preferences: prefs) == nil)
        #expect(NotificationPlanner.focusGoalReachedSpec(dayKey: "2026-12-24", goalHours: 4, focusSeconds: 5 * 3600, preferences: prefs) == nil)
    }

    @Test("End-of-day review and needs-review respect custom times and thresholds")
    func dailyAndReviewSpecs() {
        var prefs = NotificationPreferences.default
        prefs.endOfDayReviewMinute = 22 * 60 + 15
        prefs.needsReviewMinute = 19 * 60 + 45
        prefs.needsReviewMinApps = 2

        let eod = NotificationPlanner.endOfDayReviewSpec(preferences: prefs, todayFocus: 4.5 * 3600, todayScore: 88)
        #expect(eod?.trigger == .daily(hour: 22, minute: 15))
        #expect(eod?.title.contains("🌅") == true)
        #expect(eod?.body.contains("88/100") == true)

        #expect(NotificationPlanner.needsReviewSpec(unknownAppNames: ["OnlyOne"], preferences: prefs) == nil)
        let review = NotificationPlanner.needsReviewSpec(unknownAppNames: ["AppA", "AppB", "AppC"], preferences: prefs)
        #expect(review?.trigger == .daily(hour: 19, minute: 45))
        #expect(review?.title.contains("🗂️ 3 apps need review") == true)
    }

    @Test("confirmedAt reschedules forgotten and off-screen nudges and advances suggestedEnd")
    func confirmedAtReschedulesBothModes() {
        var prefs = NotificationPreferences.default
        prefs.forgottenTimerHours = 2.0
        prefs.offScreenCheckInHours = 3.0
        prefs.bedtimeCheckEnabled = false

        let start = Self.date(2026, 12, 24, 10, 0)
        let awayAt = Self.date(2026, 12, 24, 10, 30)
        let confirmedAt = Self.date(2026, 12, 24, 12, 0)
        let now = Self.date(2026, 12, 24, 12, 5)

        // Normal timer confirmed at 12:00 pushes forgotten check to 14:00 and updates suggestedEnd to 12:00
        let normalEntry = RunningEntry(id: "c1", start: start, taskName: "Spec")
        let normalSpecs = NotificationPlanner.timerSpecs(
            entry: normalEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: awayAt,
            confirmedAt: confirmedAt,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        #expect(normalSpecs.count == 1)
        #expect(normalSpecs[0].trigger == .at(confirmedAt.addingTimeInterval(2 * 3600)))
        #expect(normalSpecs[0].suggestedEnd == confirmedAt)
        #expect(!normalSpecs[0].body.contains("10:30"))

        // Off-screen timer confirmed at 12:00 pushes check-in to 15:00
        let offScreenEntry = RunningEntry(id: "c2", start: start, taskName: "Book", offScreen: true)
        let offScreenSpecs = NotificationPlanner.timerSpecs(
            entry: offScreenEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: awayAt,
            confirmedAt: confirmedAt,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        #expect(offScreenSpecs.count == 1)
        #expect(offScreenSpecs[0].trigger == .at(confirmedAt.addingTimeInterval(3 * 3600)))
        #expect(offScreenSpecs[0].body.contains("5h"))
    }

    @Test("Pre-bedtime check skips short late starts and formats Yesterday after bedtime")
    func bedtimeCutoffAndRelativeTime() {
        var prefs = NotificationPreferences.default
        prefs.forgottenTimerEnabled = false
        prefs.offScreenCheckInEnabled = false
        prefs.bedtimeMinute = 23 * 60

        // Started 10m before bedtime -> skipped tonight
        let lateStart = Self.date(2026, 12, 24, 22, 50)
        let lateNow = Self.date(2026, 12, 24, 22, 51)
        let lateEntry = RunningEntry(id: "b1", start: lateStart, taskName: "Quick note")
        let skipped = NotificationPlanner.timerSpecs(
            entry: lateEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .active,
            ownerLastActiveAt: lateNow,
            confirmedAt: nil,
            preferences: prefs,
            now: lateNow,
            calendar: Self.calendar
        )
        #expect(skipped.isEmpty)

        // Started 15m AFTER bedtime -> schedules for next day at 23:00 with "Yesterday" in copy
        let afterBedStart = Self.date(2026, 12, 24, 23, 15)
        let afterBedNow = Self.date(2026, 12, 24, 23, 16)
        let afterBedEntry = RunningEntry(id: "b2", start: afterBedStart, taskName: "Midnight refactor")
        let tomorrowSpecs = NotificationPlanner.timerSpecs(
            entry: afterBedEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .active,
            ownerLastActiveAt: afterBedNow,
            confirmedAt: nil,
            preferences: prefs,
            now: afterBedNow,
            calendar: Self.calendar
        )
        #expect(tomorrowSpecs.count == 1)
        #expect(tomorrowSpecs[0].trigger == .at(Self.date(2026, 12, 25, 23, 0)))
        #expect(tomorrowSpecs[0].body.contains("Yesterday"))

        // Off-screen timer started after bedtime also says "Yesterday"
        let offScreenAfterBed = RunningEntry(id: "b3", start: afterBedStart, taskName: "Late reading", offScreen: true)
        let offScreenSpecs = NotificationPlanner.timerSpecs(
            entry: offScreenAfterBed,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: afterBedStart,
            confirmedAt: nil,
            preferences: prefs,
            now: afterBedNow,
            calendar: Self.calendar
        )
        #expect(offScreenSpecs.count == 1)
        #expect(offScreenSpecs[0].body.contains("Yesterday"))
    }

    @Test("Bedtime check is suppressed when forgotten or off-screen check-in fires within 15 minutes")
    func bedtimeDeduplication() {
        var prefs = NotificationPreferences.default
        prefs.forgottenTimerHours = 2.5
        prefs.offScreenCheckInHours = 3.0
        prefs.bedtimeMinute = 23 * 60

        // Normal: start 20:30 -> forgotten at 23:00 (same minute as bedtime) -> only 1 alert
        let startNormal = Self.date(2026, 12, 24, 20, 30)
        let normalEntry = RunningEntry(id: "d1", start: startNormal, taskName: "Coding")
        let normalSpecs = NotificationPlanner.timerSpecs(
            entry: normalEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .active,
            ownerLastActiveAt: startNormal,
            confirmedAt: nil,
            preferences: prefs,
            now: startNormal.addingTimeInterval(60),
            calendar: Self.calendar
        )
        #expect(normalSpecs.count == 1)
        #expect(normalSpecs[0].id.contains("forgotten"))

        // Off-screen: start 19:55 -> check-in at 22:55 (5m before bedtime) -> only 1 alert
        let startOff = Self.date(2026, 12, 24, 19, 55)
        let offEntry = RunningEntry(id: "d2", start: startOff, taskName: "Paper", offScreen: true)
        let offSpecs = NotificationPlanner.timerSpecs(
            entry: offEntry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: startOff,
            confirmedAt: nil,
            preferences: prefs,
            now: startOff.addingTimeInterval(60),
            calendar: Self.calendar
        )
        #expect(offSpecs.count == 1)
        #expect(offSpecs[0].id.contains("offscreen"))
    }

    @Test("Off-task mobile alert only fires for offTaskAfterMacAway and uses distinct offTaskPrefix")
    func offTaskMobileSpec() {
        let prefs = NotificationPreferences.default
        let entry = RunningEntry(id: "ot1", start: Self.date(2026, 12, 24, 10, 0), taskName: "API docs")
        let yesterday = Self.date(2026, 12, 23, 22, 10)
        let now = Self.date(2026, 12, 24, 0, 15)

        let offTaskAssessment = StaleTimer.Assessment(
            reason: .offTaskAfterMacAway,
            suggestedEnd: yesterday,
            lastWorkLabel: nil,
            headline: "Still working on this?",
            detail: "Away"
        )
        let spec = NotificationPlanner.offTaskMobileSpec(
            entry: entry,
            assessment: offTaskAssessment,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        #expect(spec?.id == "\(NotificationPlanner.offTaskPrefix)ot1")
        #expect(spec?.trigger == .immediate)
        #expect(spec?.suggestedEnd == yesterday)
        #expect(spec?.title.contains("📱") == true)
        #expect(spec?.body.contains("Yesterday") == true)

        let otherAssessment = StaleTimer.Assessment(
            reason: .longSilence,
            suggestedEnd: yesterday,
            lastWorkLabel: nil,
            headline: "Timer still running",
            detail: "Quiet"
        )
        #expect(NotificationPlanner.offTaskMobileSpec(entry: entry, assessment: otherAssessment, preferences: prefs, now: now, calendar: Self.calendar) == nil)

        var disabled = prefs
        disabled.offTaskMobileAlertEnabled = false
        #expect(NotificationPlanner.offTaskMobileSpec(entry: entry, assessment: offTaskAssessment, preferences: disabled, now: now, calendar: Self.calendar) == nil)
    }

    @Test("Planned commitment deadline without hard endDate only schedules ending-soon")
    func plannedCommitmentDeadline() {
        var prefs = NotificationPreferences.default
        prefs.sessionEndingSoonMinutes = 5
        let start = Self.date(2026, 12, 24, 10, 0)
        let deadline = Self.date(2026, 12, 24, 11, 0)
        let now = Self.date(2026, 12, 24, 10, 10)
        let entry = RunningEntry(id: "pc1", start: start, taskName: "Sprint review")

        let specs = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: nil,
            entryDeadline: deadline,
            ownerState: .active,
            ownerLastActiveAt: now,
            confirmedAt: nil,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        #expect(specs.count == 1)
        #expect(specs[0].id.contains("endingSoon"))
        #expect(specs[0].trigger == .at(Self.date(2026, 12, 24, 10, 55)))
    }

    @Test("Short timed session shorter than warning lead time skips ending-soon")
    func shortTimedSessionSkipsWarning() {
        var prefs = NotificationPreferences.default
        prefs.sessionEndingSoonMinutes = 10
        let start = Self.date(2026, 12, 24, 10, 0)
        let end = Self.date(2026, 12, 24, 10, 5)
        let entry = RunningEntry(id: "st1", start: start, taskName: "Quick task")

        let specs = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: end,
            entryDeadline: end,
            ownerState: .active,
            ownerLastActiveAt: start,
            confirmedAt: nil,
            preferences: prefs,
            now: start,
            calendar: Self.calendar
        )
        #expect(specs.count == 1)
        #expect(specs[0].id.hasPrefix(NotificationPlanner.timerEndedPrefix))
    }

    @Test("Blocking lifted spec respects future window and toggle")
    func blockingLifted() {
        var prefs = NotificationPreferences.default
        let now = Self.date(2026, 12, 24, 10, 0)

        #expect(NotificationPlanner.blockingLiftedSpec(lockedUntil: nil, preferences: prefs, now: now) == nil)
        #expect(NotificationPlanner.blockingLiftedSpec(lockedUntil: now.addingTimeInterval(3), preferences: prefs, now: now) == nil)

        let spec = NotificationPlanner.blockingLiftedSpec(lockedUntil: now.addingTimeInterval(1800), preferences: prefs, now: now)
        #expect(spec?.id == NotificationPlanner.blockingID)
        #expect(spec?.title.contains("🔓") == true)

        prefs.blockingLiftedEnabled = false
        #expect(NotificationPlanner.blockingLiftedSpec(lockedUntil: now.addingTimeInterval(1800), preferences: prefs, now: now) == nil)
    }

    @Test("Planned and scheduled specs filter deleted/disabled, deduplicate, and stay well under 64 limit")
    func budgetAndFiltering() {
        let prefs = NotificationPreferences.default
        let now = Self.date(2026, 12, 24, 8, 0)

        // 25 recurring planned sessions + 1 deleted + 1 starting within 1s
        var sessions: [PlannedSession] = []
        for idx in 0..<25 {
            let start = now.addingTimeInterval(Double(idx + 1) * 3600)
            let end = start.addingTimeInterval(1800)
            sessions.append(PlannedSession(
                id: "s\(idx)",
                taskName: "Block \(idx)",
                start: start,
                end: end,
                blocksApps: idx % 2 == 0
            ))
        }
        sessions.append(PlannedSession(
            id: "deleted",
            taskName: "Gone",
            start: now.addingTimeInterval(1800),
            end: now.addingTimeInterval(3600),
            blocksApps: true,
            isDeleted: true
        ))
        sessions.append(PlannedSession(
            id: "tooSoon",
            taskName: "Now",
            start: now.addingTimeInterval(0.5),
            end: now.addingTimeInterval(1800),
            blocksApps: false
        ))

        let planned = NotificationPlanner.plannedSpecs(sessions: sessions, preferences: prefs, now: now, calendar: Self.calendar)
        #expect(planned.count == 28) // 14 occurrences * 2
        #expect(!planned.contains { $0.id.contains("deleted") })
        #expect(!planned.contains { $0.id.contains("tooSoon") })

        // Duplicate identical schedules + 1 disabled schedule across every weekday
        let schedules = [
            FocusSchedule(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, enabled: true),
            FocusSchedule(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, enabled: true),
            FocusSchedule(weekdays: Set(1...7), startMinute: 14 * 60, endMinute: 17 * 60, enabled: true),
            FocusSchedule(weekdays: Set(1...7), startMinute: 18 * 60, endMinute: 20 * 60, enabled: false)
        ]
        let blocks = NotificationPlanner.scheduledBlockSpecs(schedules: schedules, preferences: prefs, now: now, calendar: Self.calendar)
        #expect(blocks.count == 8)

        let entry = RunningEntry(id: "budget", start: now, taskName: "Deep work")
        let timer = NotificationPlanner.timerSpecs(
            entry: entry,
            endDate: nil,
            entryDeadline: nil,
            ownerState: .away,
            ownerLastActiveAt: now,
            confirmedAt: nil,
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        let offTask = NotificationPlanner.offTaskMobileSpec(
            entry: entry,
            assessment: .init(reason: .offTaskAfterMacAway, suggestedEnd: now, lastWorkLabel: nil, headline: "", detail: ""),
            preferences: prefs,
            now: now,
            calendar: Self.calendar
        )
        let blocking = NotificationPlanner.blockingLiftedSpec(lockedUntil: now.addingTimeInterval(3600), preferences: prefs, now: now)
        let eod = NotificationPlanner.endOfDayReviewSpec(preferences: prefs, todayFocus: 7200, todayScore: 80)
        let review = NotificationPlanner.needsReviewSpec(unknownAppNames: ["A", "B", "C", "D", "E"], preferences: prefs)
        let goal = NotificationPlanner.focusGoalReachedSpec(dayKey: "2026-12-24", goalHours: 4, focusSeconds: 5 * 3600, preferences: prefs)

        var total = timer.count + planned.count + blocks.count
        if offTask != nil { total += 1 }
        if blocking != nil { total += 1 }
        if eod != nil { total += 1 }
        if review != nil { total += 1 }
        if goal != nil { total += 1 }
        #expect(total <= 45) // comfortable headroom under iOS 64 pending notification limit
    }

    @Test("Needs review grammar, whitespace filtering, truncation, and focus goal edge cases")
    func reviewAndGoalEdgeCases() {
        var prefs = NotificationPreferences.default
        prefs.needsReviewMinApps = 1

        let single = NotificationPlanner.needsReviewSpec(unknownAppNames: ["  ", "Notion", ""], preferences: prefs)
        #expect(single?.title == "🗂️ 1 app needs review")
        #expect(single?.body.contains("Categorize Notion so your Focus Score") == true)

        let many = NotificationPlanner.needsReviewSpec(unknownAppNames: ["A", "B", "C", "D", "E"], preferences: prefs)
        #expect(many?.title == "🗂️ 5 apps need review")
        #expect(many?.body.contains("A, B, C and 2 more") == true)

        // Focus without score vs no focus
        let focusNoScore = NotificationPlanner.endOfDayReviewSpec(preferences: prefs, todayFocus: 3600, todayScore: nil)
        #expect(focusNoScore?.body.contains("1h focus") == true)
        #expect(focusNoScore?.body.contains("Score") == false)

        let noFocus = NotificationPlanner.endOfDayReviewSpec(preferences: prefs, todayFocus: 30, todayScore: nil)
        #expect(noFocus?.body.contains("Take a minute") == true)

        // Goal checks
        #expect(NotificationPlanner.focusGoalReachedSpec(dayKey: "2026-12-24", goalHours: 4, focusSeconds: 3.9 * 3600, preferences: prefs) == nil)
        #expect(NotificationPlanner.focusGoalReachedSpec(dayKey: "2026-12-24", goalHours: 0, focusSeconds: 3600, preferences: prefs) == nil)
        let reached = NotificationPlanner.focusGoalReachedSpec(dayKey: "2026-12-24", goalHours: 4, focusSeconds: 4 * 3600, preferences: prefs)
        #expect(reached?.title.contains("🎯") == true)
        #expect(reached?.body.contains("4h") == true)
    }

    @Test("NotificationPreferences decodes partial JSON without resetting defaults and clamps clock values")
    func preferencesResilientDecodingAndClock() throws {
        let partial = #"{"forgottenTimerHours": 1.5, "needsReviewMinApps": 5}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NotificationPreferences.self, from: partial)
        #expect(decoded.forgottenTimerHours == 1.5)
        #expect(decoded.needsReviewMinApps == 5)
        #expect(decoded.isEnabled == NotificationPreferences.default.isEnabled)
        #expect(decoded.bedtimeMinute == NotificationPreferences.default.bedtimeMinute)
        #expect(decoded.endOfDayReviewMinute == NotificationPreferences.default.endOfDayReviewMinute)

        let low = NotificationPreferences.clockComponents(minuteOfDay: -30)
        #expect(low.hour == 0 && low.minute == 0)
        let high = NotificationPreferences.clockComponents(minuteOfDay: 2000)
        #expect(high.hour == 23 && high.minute == 59)

        let ref = Self.date(2026, 12, 24, 21, 30)
        let next = NotificationPreferences.nextClockDate(minuteOfDay: 21 * 60 + 30, after: ref, calendar: Self.calendar)
        #expect(next == Self.date(2026, 12, 25, 21, 30))
    }
}
