import Foundation
import Testing
@testable import SumCore

@Suite("Timeline runs")
struct TimelineRunsTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute, second: second))!
    }

    private func session(_ group: String, _ label: String, _ start: Date, _ seconds: TimeInterval, lane: String = "mac") -> TimelineRuns.Session {
        .init(lane: lane, group: group, label: label, device: .mac, start: start, end: start.addingTimeInterval(seconds))
    }

    @Test("Same-group sessions join across short gaps and split across long ones, per lane")
    func gaps() {
        let runs = TimelineRuns.merge([
            session("work", "Xcode", at(9), 600),
            session("work", "Terminal", at(9, 12), 300),   // 2 min gap: same run
            session("work", "Xcode", at(9, 25), 300),      // 8 min gap: new run
            session("work", "Notes", at(9, 5), 60, lane: "iphone"),
        ])
        let mac = runs.filter { $0.lane == "mac" }
        #expect(mac.map(\.start) == [at(9), at(9, 25)])
        #expect(mac.first?.end == at(9, 17))
        #expect(mac.first?.top(1).first?.label == "Xcode")
        #expect(runs.filter { $0.lane == "iphone" }.count == 1)
    }

    @Test("A blip under a minute of another kind does not break a run; a longer stretch does")
    func bridging() {
        let runs = TimelineRuns.merge([
            session("work", "cmux", at(10), 120),
            session("neutral", "Finder", at(10, 2), 20),
            session("learning", "Safari", at(10, 2, 20), 15),
            session("work", "cmux", at(10, 2, 35), 300),
            session("neutral", "Finder", at(10, 7, 35), 120),
            session("work", "cmux", at(10, 9, 35), 60),
        ])
        #expect(runs.map(\.group) == ["work", "neutral", "work"])
        #expect(runs[0].start == at(10) && runs[0].end == at(10, 7, 35))
        #expect(runs[0].parts["Finder"] == 20)
    }

    @Test("Overlapping sessions on one lane never overlap as runs")
    func overlaps() {
        let runs = TimelineRuns.merge([
            session("work", "Xcode", at(9), 3600),
            session("neutral", "Finder", at(9, 10), 60),     // covered: joins the Xcode run
            session("leisure", "Music", at(9, 50), 1200),    // starts under it: cut to 10:00
        ])
        #expect(runs.count == 2)
        #expect(runs[0].parts["Finder"] == 60)
        #expect(runs[1].start == at(10) && runs[1].end == at(10, 10))
    }

    @Test("The live session stretches its run to now, or starts its own")
    func live() {
        let runs = TimelineRuns.merge([session("work", "cmux", at(10), 300)])
        let saved = TimelineRuns.extend(runs, with: session("work", "cmux", at(10, 2), 1200))
        #expect(saved.count == 1 && saved[0].end == at(10, 22))
        let unsaved = TimelineRuns.extend(runs, with: session("neutral", "Finder", at(10, 6), 120))
        #expect(unsaved.map(\.group) == ["work", "neutral"] && unsaved[1].end == at(10, 8))
    }

    @Test("The axis zooms to the activity in whole hours, at least six long, inside the day")
    func axisWindow() {
        let day = DateInterval(start: at(0), end: at(0).addingTimeInterval(86_400))
        let wide = TimelineAxis.window(activity: DateInterval(start: at(8, 46), end: at(17, 50)), day: day, calendar: calendar)
        #expect(wide == DateInterval(start: at(8), end: at(19)))
        let short = TimelineAxis.window(activity: DateInterval(start: at(9, 20), end: at(10, 30)), day: day, calendar: calendar)
        #expect(short == DateInterval(start: at(7), end: at(13)))
        let late = TimelineAxis.window(activity: DateInterval(start: at(22), end: at(23, 30)), day: day, calendar: calendar)
        #expect(late == DateInterval(start: at(18), end: day.end))
    }

    @Test("A week's days share one hour axis; time past midnight goes to the next day's lane")
    func days() {
        let monday = at(0)
        let week = TimelineDays(covering: DateInterval(start: monday, end: monday.addingTimeInterval(7 * 86_400)), calendar: calendar)
        #expect(week.count == 7)
        #expect(week.reference.duration == 86_400)
        var parts: [(Int, TimeInterval, TimeInterval)] = []
        // Monday 22:00 to Tuesday 02:30.
        week.forEachPart(from: at(22), to: at(22).addingTimeInterval(4.5 * 3600)) { day, start, end in
            parts.append((day, start.timeIntervalSince(week.reference.start), end.timeIntervalSince(week.reference.start)))
        }
        #expect(parts.map(\.0) == [0, 1])
        #expect(parts[0].1 == 22 * 3600 && parts[0].2 == 86_400)
        #expect(parts[1].1 == 0 && parts[1].2 == 2.5 * 3600)

        // Before and after the week: nothing.
        var outside = 0
        week.forEachPart(from: monday.addingTimeInterval(-7200), to: monday) { _, _, _ in outside += 1 }
        week.forEachPart(from: monday.addingTimeInterval(7 * 86_400), to: monday.addingTimeInterval(8 * 86_400)) { _, _, _ in outside += 1 }
        #expect(outside == 0)
    }

    @Test("On a day the clocks change, blocks keep their clock time")
    func daysAcrossClockChange() {
        var madrid = Calendar(identifier: .gregorian)
        madrid.timeZone = TimeZone(identifier: "Europe/Madrid")!
        // Clocks go forward at 02:00 on Sunday 29 March 2026.
        let start = madrid.date(from: DateComponents(year: 2026, month: 3, day: 23))!
        let days = TimelineDays(covering: DateInterval(start: start, end: madrid.date(byAdding: .day, value: 7, to: start)!), calendar: madrid)
        let nine = madrid.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 9))!
        var mapped: [Date] = []
        days.forEachPart(from: nine, to: nine.addingTimeInterval(3600)) { day, from, to in
            #expect(day == 6)
            mapped = [from, to]
        }
        #expect(mapped.map { madrid.component(.hour, from: $0) } == [9, 10])
    }

    @Test("Axis ticks thin out so labels never crowd")
    func axisTicks() {
        let window = DateInterval(start: at(6), end: at(18))
        #expect(TimelineAxis.ticks(in: window, width: 600, calendar: calendar).count == 13)
        #expect(TimelineAxis.ticks(in: window, width: 300, calendar: calendar).map { calendar.component(.hour, from: $0) } == [6, 8, 10, 12, 14, 16, 18])
    }
}
