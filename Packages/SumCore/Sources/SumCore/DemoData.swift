import Foundation

/// Complete synthetic dataset for Demo Mode: mock focus timer, planned sessions, Google Calendar events,
/// focus goals, and blocked attempts so every screen runs on 100% fake data with zero personal details.
public enum DemoData {
    public static let accountEmail = "alex@example.com"
    public static let accountName = "Alex Rivera"
    public static let accountSubject = "demo-google-subject"
    public static let hubURL = "https://demo-hub.example.ts.net:8443"

    public static let personalCalendarID = "demo-cal-personal"
    public static let teamCalendarID = "demo-cal-team"

    /// Clean default focus goals for Demo Mode (4h weekdays, all sample days scored).
    public static var goals: FocusGoals {
        var g = FocusGoals()
        g.scoresFrom = nil
        return g
    }

    /// Active mock timer state for Demo Mode: a running focus session with a committed block.
    public struct TimerSnapshot: Sendable, Hashable {
        public var sessionID: String
        public var startDate: Date
        public var endDate: Date
        public var entry: RunningEntry
        public var commitments: [FocusCommitment]
    }

    public static func runningTimer(referenceDate now: Date = .now) -> TimerSnapshot {
        let start = now.addingTimeInterval(-22 * 60).wholeSecond
        let end = now.addingTimeInterval(53 * 60).wholeSecond
        let projectID = SampleDataGenerator.projectIDPrefix + "sum"
        let task = "Design system typography audit"
        let entry = RunningEntry(
            id: "demo-running-entry",
            start: start,
            taskName: task,
            projectID: projectID,
            owner: RunningEntry.Owner(id: SampleDataGenerator.macDeviceID, name: "MacBook Pro", kind: .mac)
        )
        let commitment = FocusCommitment(
            id: "demo-commitment-locked",
            kind: .planned,
            start: start,
            end: end,
            blocksApps: true,
            taskName: task,
            projectID: projectID,
            occurrenceID: "demo-planned-morning@today",
            entryID: entry.id
        )
        return TimerSnapshot(
            sessionID: "demo-session-active",
            startDate: start,
            endDate: end,
            entry: entry,
            commitments: [commitment]
        )
    }

    /// Realistic blocked attempts over the last 30 days (0 today so today's Focus Score stays clean).
    public static func blockedAttempts(referenceDate now: Date = .now, calendar: Calendar = .current) -> BlockedAttemptsLog {
        let today = calendar.startOfDay(for: now)
        var log = BlockedAttemptsLog()
        if let start = calendar.date(byAdding: .day, value: -30, to: today) {
            log.begin(on: start, calendar: calendar)
        }
        let targets: [BlockedTarget] = [
            .site("youtube.com"),
            .site("x.com"),
            .site("reddit.com"),
            .site("news.ycombinator.com"),
            .app("Discord")
        ]
        for offset in stride(from: -28, to: 0, by: 3) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let count = (abs(offset) % 3) + 1
            for i in 0..<count {
                let hour = 10 + ((abs(offset) + i * 3) % 7)
                if let at = calendar.date(bySettingHour: hour, minute: 15, second: 0, of: day) {
                    log.record(targets[(abs(offset) + i) % targets.count], at: at, calendar: calendar)
                }
            }
        }
        return log
    }

    /// Deterministic planned focus sessions across the current week and surrounding weeks.
    public static func plannedSessions(referenceDate now: Date = .now, calendar: Calendar = .current) -> [PlannedSession] {
        let weekDays = CalendarLayout.week(containing: now, calendar: calendar)
        let monday = weekDays.first ?? calendar.startOfDay(for: now)
        let anchorMonday = calendar.date(byAdding: .weekOfYear, value: -2, to: monday) ?? monday
        let sumProject = SampleDataGenerator.projectIDPrefix + "sum"
        let clientProject = SampleDataGenerator.projectIDPrefix + "client"
        let writingProject = SampleDataGenerator.projectIDPrefix + "writing"

        func slot(_ day: Date, _ sh: Int, _ sm: Int, _ eh: Int, _ em: Int) -> (Date, Date)? {
            guard let s = calendar.date(bySettingHour: sh, minute: sm, second: 0, of: day),
                  let e = calendar.date(bySettingHour: eh, minute: em, second: 0, of: day) else { return nil }
            return (s, e)
        }

        var sessions: [PlannedSession] = []
        if let (s, e) = slot(anchorMonday, 9, 0, 11, 30) {
            sessions.append(PlannedSession(
                id: "demo-planned-morning",
                taskName: "Deep work",
                projectID: sumProject,
                start: s,
                end: e,
                blocksApps: true,
                repeats: .weekdays
            ))
        }
        if let (s, e) = slot(anchorMonday, 14, 0, 16, 30) {
            sessions.append(PlannedSession(
                id: "demo-planned-afternoon",
                taskName: "Product engineering",
                projectID: clientProject,
                start: s,
                end: e,
                blocksApps: true,
                repeats: .weekdays
            ))
        }
        if let friday = calendar.date(byAdding: .day, value: 4, to: anchorMonday),
           let (s, e) = slot(friday, 16, 45, 17, 45) {
            sessions.append(PlannedSession(
                id: "demo-planned-review",
                taskName: "Weekly review & notes",
                projectID: writingProject,
                start: s,
                end: e,
                blocksApps: false,
                repeats: .weekly
            ))
        }
        return sessions
    }

    /// Mock read-only Google calendars (no real account, no real avatar).
    public static var googleCalendars: [GoogleCalendarEntry] {
        [
            GoogleCalendarEntry(id: personalCalendarID, summary: "Personal", backgroundColor: "#4A90E2", primary: true, accessRole: "owner"),
            GoogleCalendarEntry(id: teamCalendarID, summary: "Team", backgroundColor: "#7B61FF", primary: false, accessRole: "reader")
        ]
    }

    /// Mock read-only Google Calendar events overlapping `range`.
    public static func googleEvents(
        in range: DateInterval,
        calendar: Calendar = .current
    ) -> [(calendarID: String, colorHex: String, event: GoogleEvent)] {
        var results: [(String, String, GoogleEvent)] = []
        var day = calendar.startOfDay(for: range.start)
        let end = range.end

        func add(_ calID: String, _ color: String, _ idSuffix: String, _ title: String, _ sh: Int, _ sm: Int, _ eh: Int, _ em: Int) {
            guard let s = calendar.date(bySettingHour: sh, minute: sm, second: 0, of: day),
                  let e = calendar.date(bySettingHour: eh, minute: em, second: 0, of: day),
                  e > range.start, s < range.end else { return }
            let dayKey = BlockedAttemptsLog.dayKey(day, calendar: calendar)
            let event = GoogleEvent(
                id: "demo-gcal-\(dayKey)-\(idSuffix)",
                summary: title,
                start: GoogleEventTime(dateTime: s),
                end: GoogleEventTime(dateTime: e)
            )
            results.append((calID, color, event))
        }

        while day < end {
            let weekday = calendar.component(.weekday, from: day) // 1 Sun ... 7 Sat
            let isWeekday = (2...6).contains(weekday)
            if isWeekday {
                add(teamCalendarID, "#7B61FF", "standup", "Team standup", 11, 45, 12, 15)
                add(personalCalendarID, "#4A90E2", "lunch", "Lunch", 12, 45, 13, 45)
                if weekday == 2 {
                    add(teamCalendarID, "#7B61FF", "planning", "Sprint planning", 16, 45, 17, 30)
                } else if weekday == 3 {
                    add(teamCalendarID, "#7B61FF", "critique", "Design critique", 16, 45, 17, 30)
                } else if weekday == 4 {
                    add(teamCalendarID, "#7B61FF", "one-on-one", "1:1 with Maya", 16, 45, 17, 15)
                } else if weekday == 5 {
                    add(personalCalendarID, "#4A90E2", "gym", "Strength training", 18, 0, 19, 0)
                }
                add(personalCalendarID, "#4A90E2", "reading", "Evening reading", 20, 45, 21, 30)
            } else if weekday == 7 {
                add(personalCalendarID, "#4A90E2", "run", "Morning run", 9, 30, 10, 45)
                add(personalCalendarID, "#4A90E2", "coffee", "Coffee with friends", 11, 30, 13, 0)
            } else {
                add(personalCalendarID, "#4A90E2", "reset", "Sunday reset", 17, 0, 18, 0)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        return results
    }
}
