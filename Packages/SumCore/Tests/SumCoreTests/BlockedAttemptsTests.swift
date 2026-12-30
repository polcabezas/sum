import Foundation
import Testing
import SumCore

@Suite("Blocked attempts")
struct BlockedAttemptsTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func daysBefore(_ offset: Int, _ date: Date) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: date)!
    }

    /// A Mac app session, inside a work block or not.
    private func mac(_ start: Date, minutes: Double, block: Bool) -> ActivityRecord {
        ActivityRecord(deviceID: "mac", deviceName: "Mac", deviceKind: .mac, bundleID: "com.example.app", appName: "App",
                       categoryID: DefaultCatalog.engineeringID, startDate: start, endDate: start.addingTimeInterval(minutes * 60),
                       source: .macAutomatic, isFocusSession: block)
    }

    @Test("Attempts count per day, hour, app and site, from the first day counted")
    func counting() throws {
        var log = BlockedAttemptsLog()
        #expect(log.isEmpty)
        log.record(.app("com.valvesoftware.steam"), at: date(2026, 12, 13, 9, 10), calendar: calendar)
        log.record(.site("youtube.com"), at: date(2026, 12, 13, 9, 50), calendar: calendar)
        log.record(.site("youtube.com"), at: date(2026, 12, 13, 14, 5), calendar: calendar)
        log.record(.site("x.com"), at: date(2026, 12, 14, 8), calendar: calendar)
        #expect(log.since == "2026-12-13")
        #expect(log.days.map(\.day) == ["2026-12-13", "2026-12-14"])
        let first = try #require(log.days.first)
        #expect(first.total == 3)
        #expect(first.hours[9] == 2)
        #expect(first.hours[14] == 1)
        #expect(first.apps == ["com.valvesoftware.steam": 1])
        #expect(first.sites == ["youtube.com": 2])
        // Before 09:30, half of the 09:00 hour counts.
        #expect(first.total(before: 9.5 * 3600) == 1)
        #expect(first.total(before: 24 * 3600) == 3)
        #expect(log.totals() == ["2026-12-13": 3, "2026-12-14": 1])

        // An earlier day recorded late (a report the extension held while offline) goes in order and moves the start.
        log.record(.site("reddit.com"), at: date(2026, 12, 10, 20), calendar: calendar)
        #expect(log.days.map(\.day) == ["2026-12-10", "2026-12-13", "2026-12-14"])
        #expect(log.since == "2026-12-10")

        let top = log.top(from: "2026-12-10", through: "2026-12-14")
        #expect(top.map(\.target) == [.site("youtube.com"), .app("com.valvesoftware.steam"), .site("reddit.com"), .site("x.com")])
        #expect(top.first?.count == 2)
        #expect(log.top(from: "2026-12-14", through: "2026-12-14").map(\.target) == [.site("x.com")])
    }

    @Test("The log stays bounded: 400 days, 40 apps and sites a day, the rest as other")
    func bounded() throws {
        var log = BlockedAttemptsLog()
        let start = date(2025, 1, 1, 12)
        for offset in 0..<450 {
            log.record(.app("app"), at: calendar.date(byAdding: .day, value: offset, to: start)!, calendar: calendar)
        }
        #expect(log.days.count == BlockedAttemptsLog.maxDays)
        #expect(log.days.first?.day == BlockedAttemptsLog.dayKey(calendar.date(byAdding: .day, value: 50, to: start)!, calendar: calendar))

        var busy = BlockedAttemptsLog()
        for index in 0..<60 { busy.record(.site("site\(index).com"), at: start, calendar: calendar) }
        busy.record(.site("site0.com"), at: start, calendar: calendar)
        let day = try #require(busy.days.first)
        #expect(day.sites.count == BlockedAttemptsLog.maxTargetsPerDay)
        #expect(day.sites["site0.com"] == 2)
        #expect(day.other == 20)
        #expect(day.total == 61)
    }

    @Test("Several Macs add up, counted from the earliest start")
    func combined() throws {
        var mini = BlockedAttemptsLog()
        mini.record(.site("youtube.com"), at: date(2026, 12, 12, 10), calendar: calendar)
        var laptop = BlockedAttemptsLog()
        laptop.begin(on: date(2026, 12, 1), calendar: calendar)
        laptop.record(.site("youtube.com"), at: date(2026, 12, 12, 10, 30), calendar: calendar)
        laptop.record(.app("Steam"), at: date(2026, 12, 13, 11), calendar: calendar)
        let both = BlockedAttemptsLog.combined([mini, laptop, BlockedAttemptsLog()])
        #expect(both.since == "2026-12-01")
        #expect(both.totals() == ["2026-12-12": 2, "2026-12-13": 1])
        #expect(both.days.first?.hours[10] == 2)
        #expect(both.days.first?.sites == ["youtube.com": 2])
        #expect(BlockedAttemptsLog.combined([mini]) == mini)
    }

    @Test("Sync: logs round-trip, tolerate missing and unknown fields, and old bundles without one still decode")
    func syncDecoding() throws {
        var log = BlockedAttemptsLog()
        log.record(.site("youtube.com"), at: date(2026, 12, 13, 9), calendar: calendar)
        log.record(.app("Steam"), at: date(2026, 12, 13, 21), calendar: calendar)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(BlockedAttemptsLog.self, from: encoder.encode(log)) == log)

        // A later version's extra fields, a day with fields missing, and a broken day (dropped, not the log).
        let loose = Data("""
        {"since": "2026-12-01", "version": 2,
         "days": [{"day": "2026-12-02", "sites": {"x.com": 1}, "colour": "red"},
                  {"hours": [1]},
                  {"day": "2026-12-03", "hours": [0, 2]}]}
        """.utf8)
        let decoded = try decoder.decode(BlockedAttemptsLog.self, from: loose)
        #expect(decoded.since == "2026-12-01")
        #expect(decoded.days.map(\.day) == ["2026-12-02", "2026-12-03"])
        #expect(decoded.days[0].hours == Array(repeating: 0, count: 24))
        #expect(decoded.days[0].sites == ["x.com": 1])
        #expect(decoded.days[1].total == 2)

        // A bundle field added as an optional, as `SyncBundle.blocked` is: missing in old bundles, nil.
        struct Bundle: Codable { var senderDeviceID: String; var blocked: BlockedAttemptsLog? }
        let old = try decoder.decode(Bundle.self, from: Data(#"{"senderDeviceID": "iphone", "sessions": []}"#.utf8))
        #expect(old.blocked == nil)
        let new = try decoder.decode(Bundle.self, from: encoder.encode(Bundle(senderDeviceID: "mac", blocked: log)))
        #expect(new.blocked == log)
    }

    @Test("The metric: block days only, from the first counted day, none without the Mac")
    func metric() throws {
        let now = date(2026, 12, 14, 18)
        var log = BlockedAttemptsLog()
        log.begin(on: daysBefore(3, now), calendar: calendar)
        log.record(.site("youtube.com"), at: daysBefore(2, now), calendar: calendar)
        log.record(.site("youtube.com"), at: daysBefore(2, now).addingTimeInterval(600), calendar: calendar)
        // Day -5: a block before counting began. Day -3: a block, nothing blocked. Day -2: a block, two attempts.
        // Day -1: no block. Today: a block.
        let records = [5, 3, 2].map { mac(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: daysBefore($0, now))!, minutes: 60, block: true) }
            + [mac(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: daysBefore(1, now))!, minutes: 60, block: false),
               mac(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!, minutes: 60, block: true)]
        let start = calendar.startOfDay(for: daysBefore(6, now))
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        func values(device: DeviceKind? = nil, devices: Set<DeviceKind> = []) -> [Double?] {
            var builder = DailyMetricsBuilder(days: DateInterval(start: start, end: end), deviceKind: device, deviceKinds: devices,
                                              categories: DefaultCatalog.categories, blocked: log, now: now, calendar: calendar)
            for record in records.sorted(by: { $0.startDate < $1.startDate }) { builder.add(record) }
            return builder.finish().series(DailyMetric.named(.blockedAttempts)).values
        }
        #expect(values() == [nil, nil, nil, 0, 2, nil, 0])
        #expect(values(device: .mac) == [nil, nil, nil, 0, 2, nil, 0])
        #expect(values(devices: [.iPhone]) == Array(repeating: nil, count: 7))

        let metric = DailyMetric.named(.blockedAttempts)
        #expect(metric.direction == .lowerIsBetter)
        #expect(metric.devices.single == .mac)
        #expect(metric.unit.format(2) == "2 attempts")
    }

    @Test("Today's attempts are held against earlier days' attempts by the same time of day")
    func todayByTimeOfDay() throws {
        let now = date(2026, 12, 14, 12)
        var log = BlockedAttemptsLog()
        var records: [ActivityRecord] = []
        // 20 earlier days: a block from 09:00 to 17:00, one attempt at 10:00 and three at 16:00.
        for offset in 1...20 {
            let day = daysBefore(offset, now)
            let at = { (hour: Int) in self.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)! }
            records.append(mac(at(9), minutes: 480, block: true))
            log.record(.site("youtube.com"), at: at(10), calendar: calendar)
            for _ in 0..<3 { log.record(.site("youtube.com"), at: at(16), calendar: calendar) }
        }
        // Today: a block since 09:00 and three attempts by noon.
        let today = { (hour: Int) in self.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now)! }
        records.append(mac(today(9), minutes: 180, block: true))
        for minute in [0, 20, 40] { log.record(.site("x.com"), at: today(10).addingTimeInterval(Double(minute) * 60), calendar: calendar) }

        var builder = BriefKPIs.Builder(period: .today, metrics: [.blockedAttempts], categories: DefaultCatalog.categories, blocked: log, now: now, calendar: calendar)
        for record in records.sorted(by: { $0.startDate < $1.startDate }) where record.endDate > builder.readInterval.start {
            builder.add(record)
        }
        let item = try #require(builder.finish()[.blockedAttempts])
        // By noon the usual day has 1 attempt (4 by its end): today's 3 are above normal, which is worse.
        #expect(item.value == 3)
        #expect(item.range == 1...1)
        #expect(item.status == .above)
        #expect(item.tone == .bad)
    }
}
