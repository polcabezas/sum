import Foundation
import Testing
@testable import SumCore

@Suite("Focus score")
struct FocusScoreTests {
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()
    private var calendar: Calendar { Self.calendar }
    /// Monday 14 December 2026.
    private let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))!
    private let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20))!

    private func score(_ focus: Double, deep: Double = 1, leisure: Double = 0, distraction: Double = 0, interruptions: Int? = nil) -> Int {
        FocusScore(FocusDay(focus: focus * 3600, deep: focus * deep * 3600, leisure: leisure * 3600, distraction: distraction * 3600,
                            interruptions: interruptions ?? (distraction > 0 ? 1 : 0))).value
    }

    // MARK: Formula

    @Test("Focus and leisure")
    func leisure() {
        let hours = [0, 0.5, 1, 2, 3, 4, 5]
        #expect(hours.map { score(0, leisure: $0) } == [0, 0, 0, 0, 0, 0, 0])
        #expect(hours.map { score(1, leisure: $0) } == [25, 24, 22, 11, 0, 0, 0])
        #expect(hours.map { score(2, leisure: $0) } == [50, 49, 47, 36, 19, 0, 0])
        #expect(hours.map { score(4, leisure: $0) } == [100, 99, 97, 86, 69, 44, 13])
        #expect(score(1.0 / 3) == 8)
    }

    @Test("Distraction costs from the first minute, and more with every hour and interruption")
    func distraction() {
        #expect([0.25, 0.5, 1, 2, 3].map { score(4, distraction: $0) } == [95, 91, 79, 49, 8])
        #expect(score(3, distraction: 1) == 54)
        #expect(score(4, distraction: 1.0 / 6, interruptions: 1) == 97)
        #expect(score(4, distraction: 1.0 / 6, interruptions: 10) == 91)
    }

    @Test("Depth sets up to 40 points, and only deep work beyond the goal cancels leisure")
    func depth() {
        #expect([1, 0.5, 0].map { score(4, deep: $0) } == [100, 80, 60])
        #expect([1, 0.75, 0.5, 0.25, 0].map { score(8, deep: $0) } == [100, 90, 80, 70, 60])
        #expect([1, 0.75, 0.5, 0.25, 0].map { score(8, deep: $0, leisure: 3) } == [97, 76, 49, 39, 29])
        #expect([4, 5, 6, 8].map { score($0, leisure: 3) } == [69, 78, 86, 97])
        // It never cancels distraction.
        #expect(score(8, distraction: 1) == score(4, distraction: 1))
        #expect(score(8, deep: 0.25, leisure: 3, distraction: 0.5, interruptions: 10) == 23)
    }

    // MARK: What each moment counts as

    private func record(_ category: String, _ from: Double, _ to: Double, on kind: DeviceKind = .mac, device: String? = nil, app: String? = nil, flagged: Bool = false) -> ActivityRecord {
        ActivityRecord(deviceID: device ?? kind.rawValue, deviceName: kind.displayName, deviceKind: kind, bundleID: app ?? category, appName: app ?? category,
                       categoryID: category, startDate: monday.addingTimeInterval(9 * 3600 + from * 60), endDate: monday.addingTimeInterval(9 * 3600 + to * 60),
                       source: .macAutomatic, isFocusSession: flagged)
    }

    private func entry(_ from: Double, _ to: Double, on kind: DeviceKind = .iPhone) -> ActivityRecord {
        var entry = record(DefaultCatalog.engineeringID, from, to, on: kind, app: FocusEntry.bundleID, flagged: true)
        entry.source = .focusTimer
        return entry
    }

    private func snapshot(_ records: [ActivityRecord], devices: Set<DeviceKind> = []) -> AnalyticsSnapshot {
        AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories,
                                filter: AnalyticsFilter(dateInterval: DateInterval(start: monday, duration: 86_400), deviceKinds: devices),
                                now: evening, calendar: calendar)
    }

    /// Minutes of focus, deep, leisure and distraction, and interruptions.
    private func minutes(_ records: [ActivityRecord], devices: Set<DeviceKind> = []) -> [Int] {
        let day = snapshot(records, devices: devices).attention
        let times: [TimeInterval] = [day.focus, day.deep, day.leisure, day.distraction]
        var result = times.map { Int(($0 / 60).rounded()) }
        result.append(day.interruptions)
        return result
    }

    private let work = DefaultCatalog.engineeringID, fun = DefaultCatalog.entertainmentID
    private let finder = DefaultCatalog.utilitiesID, chat = DefaultCatalog.communicationID

    @Test("Switching between work apps, or working on two Macs, is one stretch of focus")
    func workSwitching() {
        let hopping = (0..<40).map { (minute: Int) -> ActivityRecord in
            let category = minute % 2 == 0 ? work : DefaultCatalog.designID
            return record(category, Double(minute), Double(minute + 1))
        }
        #expect(minutes(hopping) == [40, 40, 0, 0, 0])
        #expect(minutes([record(work, 0, 60), record(work, 0, 60, device: "macbook")]) == [60, 60, 0, 0, 0])
        #expect(minutes([record(work, 0, 12), record(work, 12, 24, device: "macbook")]) == [24, 24, 0, 0, 0])
    }

    @Test("Entertainment on another device makes work distraction, with or without an entry, iPad included")
    func besideWork() {
        for kind in DeviceKind.allCases {
            #expect(minutes([record(work, 0, 120), record(fun, 60, 120, on: kind, device: "other")]) == [60, 60, 0, 60, 1])
        }
        #expect(minutes([entry(0, 120), record(work, 0, 120), record(fun, 60, 120, on: .iPad)]) == [60, 60, 0, 60, 1])
        // On its own it is leisure, before or after.
        #expect(minutes([record(work, 0, 60), record(fun, 60, 120, on: .iPad)]) == [60, 60, 60, 0, 0])
    }

    @Test("Beside work or learning on an iPhone or iPad it is leisure, and those minutes aren't focus")
    func besideMobile() {
        let learning = DefaultCatalog.researchID
        // Duolingo, then YouTube.
        #expect(minutes([record(learning, 0, 5, on: .iPhone), record(fun, 5, 35, on: .iPhone)]) == [5, 0, 30, 0, 0])
        // Duolingo on the iPhone during Netflix on the iPad.
        #expect(minutes([record(fun, 0, 60, on: .iPad), record(learning, 20, 25, on: .iPhone)]) == [0, 0, 60, 0, 0])
        #expect(minutes([record(learning, 0, 30, on: .iPad)]) == [30, 30, 0, 0, 0])
        // An entry makes it distraction whatever the device, and so does a Mac at work as well.
        #expect(minutes([entry(0, 60), record(learning, 0, 30, on: .iPhone), record(fun, 30, 60, on: .iPad)]) == [30, 30, 0, 30, 1])
        #expect(minutes([record(learning, 0, 10, on: .iPhone), record(work, 0, 10), record(fun, 0, 10, on: .iPad)]) == [0, 0, 0, 10, 1])
    }

    @Test("Entertainment during an entry is distraction, never deep work")
    func duringEntry() {
        #expect(minutes([entry(0, 60), record(work, 0, 30, flagged: true), record(fun, 30, 60, flagged: true)]) == [30, 30, 0, 30, 1])
    }

    @Test("Music never counts against work, and 'I wasn't watching' takes entertainment out")
    func ignored() {
        #expect(minutes([record(work, 0, 60), record(DefaultCatalog.breakID, 0, 60, on: .iPhone, app: "Spotify")]) == [60, 60, 0, 0, 0])
        var netflix = record(fun, 0, 60, on: .iPad)
        netflix.notWatching = true
        #expect(minutes([record(work, 0, 60), netflix]) == [60, 60, 0, 0, 0])
        #expect(snapshot([record(work, 0, 60), netflix]).deviceSumDuration == 7200)
    }

    @Test("Each separate check is an interruption; one long one is a single one")
    func interruptions() {
        var checks = [entry(0, 100)]
        for i in 0..<5 {
            checks.append(record(work, Double(i) * 20, Double(i) * 20 + 19))
            checks.append(record(fun, Double(i) * 20 + 19, Double(i) * 20 + 20, on: .iPhone))
        }
        // 19-minute pieces are too short to be deep.
        #expect(minutes(checks) == [95, 0, 0, 5, 5])
        // Work coming and going under the same film is one interruption.
        let film = [record(fun, 0, 60, on: .iPad), record(work, 5, 10), record(work, 20, 30)]
        #expect(minutes(film) == [0, 0, 45, 15, 1])
    }

    @Test("Short Neutral time between work is part of it; long Neutral time is nothing")
    func neutral() {
        #expect(minutes([record(work, 0, 15), record(finder, 15, 19), record(work, 19, 30)]) == [30, 30, 0, 0, 0])
        #expect(minutes([record(work, 0, 15), record(finder, 15, 25), record(work, 25, 40)]) == [30, 0, 0, 0, 0])
        #expect(minutes([record(work, 0, 30), record(finder, 30, 33)]) == [30, 30, 0, 0, 0])
        // During an entry: the first 5 minutes in a row, on any device.
        #expect(minutes([entry(0, 60), record(work, 0, 20), record(finder, 20, 40), record(work, 40, 60)]) == [45, 45, 0, 0, 0])
        #expect(minutes([entry(0, 30), record(finder, 0, 4, on: .iPhone), record(work, 4, 30)]) == [30, 30, 0, 0, 0])
    }

    @Test("A short message doesn't break a stretch and isn't focus; a long chat breaks it")
    func messages() {
        #expect(minutes([record(work, 0, 15), record(chat, 15, 18), record(work, 18, 33)]) == [30, 30, 0, 0, 0])
        #expect(minutes([record(work, 0, 15), record(chat, 15, 22), record(work, 22, 37)]) == [30, 0, 0, 0, 0])
        #expect(minutes([entry(0, 33), record(work, 0, 15), record(chat, 15, 18), record(work, 18, 33)]) == [30, 30, 0, 0, 0])
    }

    @Test("Gaps over 45 seconds break a stretch")
    func gaps() {
        #expect(minutes([record(work, 0, 15), record(work, 15.7, 30)]) == [29, 29, 0, 0, 0])
        #expect(minutes([record(work, 0, 15), record(work, 16, 30)]) == [29, 0, 0, 0, 0])
    }

    @Test("An entry with no screen in use counts as its category; with one device picked, others' entries still give context")
    func paper() {
        #expect(minutes([entry(0, 60)]) == [60, 60, 0, 0, 0])
        #expect(minutes([entry(0, 60), record(fun, 0, 30, on: .iPad)], devices: [.iPad]) == [0, 0, 0, 30, 1])
    }

    @Test("A break from the timer is leisure, not distraction")
    func breaks() {
        var pause = record(DefaultCatalog.breakID, 30, 40, app: "io.sum.break", flagged: true)
        pause.source = .focusTimer
        #expect(minutes([entry(0, 60), record(work, 0, 30), pause, record(fun, 30, 40, on: .iPhone), record(work, 40, 60)]) == [50, 50, 10, 0, 0])
    }

    // MARK: Periods and goals

    @Test("A period averages its whole working days; days off show a score but don't count")
    func periods() {
        func day(_ offset: Int, _ hours: Double) -> ActivityRecord {
            var r = record(work, 0, hours * 60)
            r.startDate += Double(offset) * 86_400
            r.endDate += Double(offset) * 86_400
            return r
        }
        func week(_ records: [ActivityRecord], now: Date) -> AnalyticsSnapshot {
            AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories,
                                    filter: AnalyticsFilter(dateInterval: DateInterval(start: monday, duration: 7 * 86_400)), now: now, calendar: calendar)
        }
        let later = monday.addingTimeInterval(8 * 86_400)
        #expect(week([day(0, 4), day(1, 2), day(5, 1)], now: later).focusScore == 75)
        // The day under way waits until it's over.
        #expect(week([day(0, 4), day(1, 2)], now: monday.addingTimeInterval(86_400 + 12 * 3600)).focusScore == 100)
        #expect(week([day(0, 2)], now: monday.addingTimeInterval(12 * 3600)).focusScore == 50)
        let saturday = week([day(5, 1)], now: later)
        #expect(saturday.dayScores[5].score?.value == 25)
        #expect(!saturday.dayScores[5].isWorkday)
        #expect(week([day(5, 0.01)], now: later).score == nil || week([], now: later).score == nil)

        // A day off with only leisure has no score; a working day has 0.
        var film = day(5, 4); film.categoryID = fun
        #expect(week([film], now: later).score == nil)
        film = day(1, 4); film.categoryID = fun
        #expect(week([film], now: later).score == 0)
    }

    @Test("Past days keep the goal they had")
    func goalHistory() throws {
        var goals = FocusGoals()
        #expect(goals.goal(on: monday, calendar: calendar) == (4 * 3600, true))
        let wednesday = monday.addingTimeInterval(2 * 86_400)
        goals.set(hours: 6, weekdays: [2, 3, 4, 5, 6, 7], on: wednesday, calendar: calendar)
        goals.set(hours: 5, weekdays: [2, 3, 4, 5, 6, 7], on: wednesday, calendar: calendar)
        #expect(goals.history.count == 2)
        #expect(goals.goal(on: monday, calendar: calendar) == (4 * 3600, true))
        #expect(goals.goal(on: wednesday, calendar: calendar) == (5 * 3600, true))
        #expect(goals.goal(on: monday.addingTimeInterval(-2 * 86_400), calendar: calendar).isWorkday == false)
        #expect(goals.goal(on: monday.addingTimeInterval(5 * 86_400), calendar: calendar).isWorkday)
        #expect(try JSONDecoder().decode(FocusGoals.self, from: JSONEncoder().encode(goals)) == goals)
    }

    @Test("Backpropagating goal hours updates the chosen range while preserving weekdays and computes score impact")
    func goalBackfillAndImpact() {
        var goals = FocusGoals()
        let day0 = monday // Dec 14
        let day10 = monday.addingTimeInterval(10 * 86_400) // Dec 24
        // Change weekdays on Dec 18, keep 4h.
        let day4 = monday.addingTimeInterval(4 * 86_400)
        goals.set(hours: 4, weekdays: [2, 3, 4, 5, 6, 7], on: day4, calendar: calendar)

        // Backpropagate 5h over last 7 days (from Dec 18 through Dec 24).
        let back7 = goals.applyingHours(5, scope: .days7, now: day10, calendar: calendar)
        #expect(back7.goal(on: day0, calendar: calendar) == (4 * 3600, true))
        #expect(back7.goal(on: day4, calendar: calendar) == (5 * 3600, true))
        #expect(back7.goal(on: day10, calendar: calendar) == (5 * 3600, true))
        // Saturday after Dec 18 still preserves the weekday schedule change!
        let sat = monday.addingTimeInterval(5 * 86_400)
        #expect(back7.goal(on: sat, calendar: calendar) == (5 * 3600, true))

        // Backpropagate 6h over all data.
        let backAll = goals.applyingHours(6, scope: .allData, now: day10, calendar: calendar)
        #expect(backAll.goal(on: day0, calendar: calendar) == (6 * 3600, true))
        #expect(backAll.goal(on: sat, calendar: calendar) == (6 * 3600, true))

        // Impact preview computes exact before/after delta.
        let tallies: [DayTally] = [day0, day4, day10].map { start in
            var t = DayTally(start: start)
            t.measures.attention = FocusDay(focus: 4 * 3600, deep: 4 * 3600)
            t.measures.attention.isTracked = true
            return t
        }
        let impact = FocusGoalImpact.compute(days: tallies, before: goals, after: back7, scope: .days7, now: day10, calendar: calendar)
        #expect(impact.days.count == 2) // day4 and day10 (day0 is outside 7-day scope)
        #expect(impact.decreasedCount == 2)
        #expect(impact.averageBefore == 100)
        #expect(impact.averageAfter == 80)
        #expect(impact.averageDelta == -20)
    }

    @Test("After three weeks the goal follows the typical working day, only as a suggestion")
    func suggestion() {
        func days(_ count: Int, hours: Double) -> [DayTally] {
            (0..<count).map { index in
                var day = DayTally(start: evening.addingTimeInterval(Double(index - count) * 86_400))
                day.measures.work = hours * 3600
                day.measures.attention.focus = hours * 3600
                return day
            }
        }
        let goals = FocusGoals()
        #expect(goals.suggestion(from: days(15, hours: 6), now: evening, calendar: calendar) == nil)
        #expect(goals.suggestion(from: days(30, hours: 5.6), now: evening, calendar: calendar) == 5.5)
        #expect(goals.suggestion(from: days(30, hours: 4.1), now: evening, calendar: calendar) == nil)
        var changed = goals
        changed.set(hours: 3, weekdays: [2, 3, 4, 5, 6], on: evening.addingTimeInterval(-5 * 86_400), calendar: calendar)
        #expect(changed.suggestion(from: days(30, hours: 5.6), now: evening, calendar: calendar) == nil)
    }

    // MARK: Labels

    @Test("Labels: the iPad is no exception, music is, unknown sites wait, and a hand-picked category stays")
    func labels() {
        let engine = CategorizationEngine()
        #expect(engine.categorize(bundleID: "n", appName: "Netflix", inWorkBlock: true) == DefaultCatalog.distractionID)
        #expect(engine.categorize(bundleID: "s", appName: "Spotify", inWorkBlock: true) == DefaultCatalog.breakID)
        #expect(engine.categorize(bundleID: "com.apple.Safari", appName: "Safari", domain: "shop.example") == DefaultCatalog.uncategorizedID)
        #expect(engine.categorize(bundleID: "com.apple.Safari", appName: "Safari", domain: "github.com") == DefaultCatalog.engineeringID)
        let block = WorkBlocks([DateInterval(start: monday, duration: 86_400)])
        var netflix = record(work, 0, 10, on: .iPad, app: "Netflix")
        #expect(engine.categorize(netflix, in: block) == DefaultCatalog.distractionID)
        netflix.labelledByHand = true
        #expect(engine.categorize(netflix, in: block) == work)
    }

    @Test("Leisure and Distraction follow the entries' real times, cut where one begins or ends")
    func entryLabels() throws {
        let off = DefaultCatalog.distractionID
        let hour = WorkBlocks([DateInterval(start: monday.addingTimeInterval(9 * 3600), duration: 3600)])
        let labels = EntryLabels(engine: CategorizationEngine(), categories: DefaultCatalog.categories, entries: hour)
        func check(_ record: ActivityRecord) -> [String]? {
            labels.change(for: record)?.map { piece in
                let minute = { (date: Date) in Int(date.timeIntervalSince(monday.addingTimeInterval(9 * 3600)) / 60) }
                return "\(minute(piece.start))-\(minute(piece.end)) \(piece.categoryID)"
            }
        }
        #expect(check(record(fun, 10, 20, on: .iPad, app: "YouTube")) == ["10-20 \(off)"])
        #expect(check(record(off, 70, 75, on: .iPhone, app: "YouTube")) == ["70-75 \(fun)"])
        #expect(check(record(off, 10, 20, app: "YouTube")) == nil)
        #expect(check(record(fun, 70, 75, app: "YouTube")) == nil)
        #expect(check(record(fun, 70, 75, app: "YouTube", flagged: true)) == ["70-75 \(fun)"])
        #expect(check(record(fun, -10, 90, on: .iPad, app: "Instagram")) == ["-10-0 \(fun)", "0-60 \(off)", "60-90 \(fun)"])
        // Not for a few seconds, and never what was picked by hand, work or a short look at Spotify.
        #expect(check(record(off, 10, 60.2, app: "YouTube")) == nil)
        var picked = record(off, 70, 75, app: "YouTube")
        picked.labelledByHand = true
        #expect(check(picked) == nil)
        #expect(check(record(work, 10, 90)) == nil)
        #expect(check(record(DefaultCatalog.breakID, 10, 11, app: "Spotify")) == nil)
        // Each piece is right as it is.
        let visit = record(fun, -10, 90, on: .iPad, app: "Instagram")
        for piece in try #require(labels.change(for: visit)) {
            var part = visit
            (part.startDate, part.endDate, part.categoryID) = (piece.start, piece.end, piece.categoryID)
            #expect(labels.change(for: part) == nil)
        }
    }

    @Test("Past labels the old rules gave follow the new ones; hand-picked ones stay")
    func labelUpdate() {
        func session(_ category: String, app: String, domain: String? = nil, on kind: DeviceKind = .mac, at minute: Double = 10) -> ActivityRecord {
            var r = record(category, minute, minute + 5, on: kind, app: app)
            r.domain = domain
            return r
        }
        let block = WorkBlocks([DateInterval(start: monday.addingTimeInterval(9 * 3600), duration: 3600)])
        let update = LabelUpdate(rules: DefaultCatalog.rules, categories: DefaultCatalog.categories, blocks: block)
        let unknown = DefaultCatalog.uncategorizedID
        #expect(update.change(for: session(DefaultCatalog.researchID, app: "Safari", domain: "shop.example")) == .relabel(unknown))
        #expect(update.change(for: session(DefaultCatalog.distractionID, app: "Spotify")) == nil) // over two minutes of it
        #expect(update.change(for: session(fun, app: "Netflix", on: .iPad)) == .relabel(DefaultCatalog.distractionID))
        #expect(update.change(for: session(fun, app: "Netflix", on: .iPad, at: 90)) == nil)
        #expect(update.change(for: session(unknown, app: "UserNotificationCenter")) == .relabel(DefaultCatalog.utilitiesID))
        // Filed as Design by hand: no rule ever said so.
        #expect(update.change(for: session(DefaultCatalog.designID, app: "Safari", domain: "shop.example")) == .byHand)
        // Running it again changes nothing.
        #expect(update.change(for: session(unknown, app: "Safari", domain: "shop.example")) == nil)
        #expect(update.change(for: entry(0, 60)) == nil)
    }
}
