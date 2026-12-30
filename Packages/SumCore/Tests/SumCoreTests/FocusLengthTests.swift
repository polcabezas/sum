import Foundation
import Testing
@testable import SumCore

@Suite("Focus length")
struct FocusLengthTests {
    private let calendar = Calendar.current
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 16) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// 16 December 2026: "Until 13:00" from the morning, still set at 15:00, locked blocking until 13:00 the next day.
    @Test func anUntilTimeThatPassedIsOver() {
        var length = FocusLength(now: at(9))
        length.mode = .until
        length.setUntil(at(13), now: at(9))
        #expect(length.end(after: at(9)) == at(13))
        #expect(length.end(after: at(15)) == nil)
        #expect(length.isOpenEnded(now: at(15)))
        #expect(length.label(now: at(15)) == "No end")
        length.refresh(now: at(15))
        #expect(length.mode == .open)
        #expect(length.until == at(16))
    }

    @Test func pickingAnEarlierTimeMeansTomorrowAndSaysSo() {
        var length = FocusLength(now: at(23))
        length.mode = .until
        // The picker hands back its old day with the new time.
        length.setUntil(at(1), now: at(23))
        #expect(length.end(after: at(23)) == at(1, day: 17))
        #expect(length.label(now: at(23)).hasPrefix("Until tomorrow "))
        #expect(length.label(now: at(0, 30, day: 17)).contains("tomorrow") == false)
    }

    @Test func refreshLeavesWhatStillHolds() {
        var length = FocusLength(now: at(9))
        length.mode = .length
        length.minutes = 30
        length.refresh(now: at(15))
        #expect(length.mode == .length)
        #expect(length.end(after: at(15)) == at(15, 30))
        length.mode = .until
        length.setUntil(at(17, 30), now: at(15))
        let picked = length
        length.refresh(now: at(16))
        #expect(length == picked)
    }

    @Test func endsNameTheirDay() {
        #expect(!EndTime.text(at(17), now: at(9)).contains(" t"))
        #expect(EndTime.text(at(13, day: 17), now: at(15)).hasPrefix("tomorrow "))
        #expect(!EndTime.text(at(13, day: 18), now: at(15)).hasPrefix("tomorrow"))
        #expect(EndTime.text(at(13, day: 18), now: at(15)) != EndTime.text(at(13), now: at(15)))
    }
}
