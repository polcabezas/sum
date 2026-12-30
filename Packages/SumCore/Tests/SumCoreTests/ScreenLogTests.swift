import Foundation
import Testing
@testable import SumCore

@Suite("Apple's screen log")
struct ScreenLogTests {
    private let base = Date(timeIntervalSinceReferenceDate: 819_000_000)
    private let instagram = "com.burbn.instagram", spotify = "com.spotify.client", youtube = "com.google.ios.youtube"

    private func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    /// Visits as the log has them: in front at one moment, gone at another.
    private func events(_ visits: [(String, Double, Double)]) -> [ScreenEvent] {
        visits.flatMap { [ScreenEvent(date: at($0.1), bundleID: $0.0, isInFront: true), ScreenEvent(date: at($0.2), bundleID: $0.0, isInFront: false)] }
    }

    private func log(_ visits: [(String, Double, Double)]) -> ScreenLog { ScreenLog(events: events(visits)) }

    private func estimate(_ app: String, _ start: Double, _ end: Double, hand: String? = nil) -> ActivityRecord {
        ActivityRecord(id: "e-\(app)-\(start)", deviceID: "pad", deviceName: "iPad", deviceKind: .iPad, bundleID: "shortcut.\(app.lowercased())", appName: app,
                       categoryID: hand ?? "x", startDate: at(start), endDate: at(end), source: .iosShortcut, labelledByHand: hand == nil ? nil : true)
    }

    private func update(_ log: ScreenLog, _ stored: [ActivityRecord] = [], older: Bool = false) -> ScreenLogUpdate {
        let names = [instagram: "Instagram", spotify: "Spotify", youtube: "YouTube"]
        return ScreenLogUpdate(log: log, deviceID: "pad", deviceName: "iPad", deviceKind: .iPad, stored: stored, older: older,
                               name: { names[$0] ?? $0 }, category: { _ in "auto" })
    }

    // MARK: File

    /// A SEGB file with the given entries: payload and state.
    private func file(_ entries: [([UInt8], Int32)]) -> Data {
        func le<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        var body: [UInt8] = [], table: [[UInt8]] = []
        for (payload, state) in entries {
            while body.count % 4 != 0 { body.append(0) }
            body += [UInt8](repeating: 9, count: 8) + payload
            table.append(le(Int32(body.count)) + le(state) + le(Double(0).bitPattern))
        }
        let header = Array("SEGB".utf8) + le(Int32(entries.count)) + [UInt8](repeating: 0, count: 24)
        return Data(header + body + [0, 0, 0, 0, 0] + table.reversed().flatMap { $0 })
    }

    private func payload(_ bundle: String, _ front: UInt8, _ date: Date) -> [UInt8] {
        let bits = date.timeIntervalSinceReferenceDate.bitPattern
        return [0x18, front, 0x21] + (0..<8).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) } + [0x32, UInt8(bundle.utf8.count)] + Array(bundle.utf8) + [0x68, 1]
    }

    @Test("Reads live entries and skips expired ones")
    func readsFile() throws {
        let data = file([(payload(youtube, 1, at(1)), 3), (payload(instagram, 1, at(10)), 1), (payload(instagram, 0, at(70.5)), 1)])
        #expect(try ScreenLogFile.events(in: data) == [
            ScreenEvent(date: at(10), bundleID: instagram, isInFront: true), ScreenEvent(date: at(70.5), bundleID: instagram, isInFront: false)
        ])
        #expect(try ScreenLogFile.events(in: Data()).isEmpty)
    }

    @Test("A format it doesn't know is an error, not an empty day")
    func refusesUnknownFormats() {
        #expect(throws: ScreenLogFile.Unreadable.self) { try ScreenLogFile.events(in: Data(repeating: 7, count: 400)) }
        #expect(throws: ScreenLogFile.Unreadable.self) { try ScreenLogFile.events(in: file([([0x0A, 2, 1, 2], 1)])) }
        // Cut short: the table points outside the file.
        #expect(throws: ScreenLogFile.Unreadable.self) { try ScreenLogFile.events(in: file([(payload(instagram, 1, at(1)), 1)]).prefix(50)) }
    }

    // MARK: Spans

    @Test("The afternoon of 16 December: a look at Spotify doesn't take over from Instagram")
    func instagramStaysInstagram() {
        let day = log([(youtube, 0, 420), (instagram, 420, 3_800), (spotify, 3_800, 3_825), (instagram, 3_825, 10_000), (youtube, 11_000, 11_100), ("com.apple.control-center", 12_000, 12_001)])
        #expect(day.spans.map(\.bundleID) == [youtube, instagram, spotify, instagram, youtube])
        #expect(day.spans[2].interval.duration == 25)
        #expect(day.settledUntil == at(12_001))
    }

    @Test("Control Center, passing visits and an app left for a moment don't cut a visit")
    func joinsVisits() {
        let day = log([(instagram, 0, 100), ("com.apple.control-center", 100, 104), (instagram, 104, 200), (youtube, 200, 202), (instagram, 202, 300), (instagram, 400, 500), (youtube, 600, 700), ("com.apple.springboard.today-view", 800, 801)])
        #expect(day.spans.map { [$0.start, $0.end] } == [[at(0), at(300)], [at(400), at(500)], [at(600), at(700)]])
    }

    @Test("An app without its own end stops when the next begins")
    func missingEnd() {
        let day = ScreenLog(events: [ScreenEvent(date: at(0), bundleID: instagram, isInFront: true)] + events([(youtube, 60, 120), ("com.apple.control-center", 200, 201)]))
        #expect(day.spans.map { $0.interval.duration } == [60, 60])
    }

    @Test("What could still grow waits, so a session never changes once it's in")
    func waitsForTheEnd() {
        let visits = [(youtube, 0.0, 100.0), (instagram, 200.0, 300.0), (instagram, 310.0, 400.0), (youtube, 500.0, 600.0), (spotify, 700.0, 710.0), (instagram, 900.0, 950.0), (youtube, 1_000.0, 1_100.0)]
        let all = events(visits)
        var seen: [String: ScreenSpan] = [:]
        for count in 1...all.count {
            for span in ScreenLog(events: Array(all.prefix(count))).spans {
                let id = ScreenLogUpdate.id(deviceID: "pad", span: span)
                #expect(seen[id] == nil || seen[id] == span)
                seen[id] = span
            }
        }
        #expect(seen.count == 5)
        #expect(ScreenLog(events: Array(all.prefix(5))).settledUntil == at(310) || ScreenLog(events: Array(all.prefix(5))).settledUntil == at(200))
        // Still open: settled only until it began.
        #expect(ScreenLog(events: Array(all.prefix(7))).settledUntil == at(500))
    }

    @Test("Time in a browser goes to the page opened last")
    func splitsBySite() {
        func page(_ site: String, _ start: Double, _ end: Double) -> ScreenSpan { ScreenSpan(bundleID: "safari", domain: site, start: at(start), end: at(end)) }
        let visit = ScreenSpan(bundleID: "safari", start: at(100), end: at(400))
        let parts = ScreenLog.split(visit, by: [page("old.com", 0, 50_000), page("a.com", 150, 200), page("b.com", 200, 300)])
        #expect(parts.map(\.domain) == ["old.com", "a.com", "b.com", "old.com"])
        #expect(parts.map { $0.interval.duration } == [50, 50, 100, 100])
        #expect(ScreenLog.split(visit, by: []) == [visit])
    }

    @Test("System sheets aren't apps; the phone is")
    func systemSurfaces() {
        for id in ["com.apple.springboard.home-screen-open-folder", "com.apple.ScreenshotServicesService", "com.apple.control-center", "com.apple.AuthenticationServicesUI", "com.apple.loginwindow"] {
            #expect(ScreenLog.isSystem(id), "\(id)")
        }
        for id in ["com.apple.InCallService", "com.apple.camera", "com.burbn.instagram", "com.acme.service"] { #expect(!ScreenLog.isSystem(id), "\(id)") }
    }

    // MARK: Reconciling

    @Test("The log's visits replace the live estimates, up to where it is settled")
    func replacesEstimates() {
        let day = log([(instagram, 0, 1_000), (spotify, 1_000, 1_025), (instagram, 1_025, 3_000), (youtube, 4_000, 4_100)])
        // Settled until YouTube, whose end may still move.
        #expect(day.settledUntil == at(4_000))
        let change = update(day, [estimate("Instagram", 0, 1_000), estimate("Spotify", 1_000, 8_800), estimate("YouTube", 9_000, 9_500)])
        #expect(change.added.map(\.appName) == ["Instagram", "Spotify", "Instagram"])
        #expect(change.added.allSatisfy { $0.source == .iosScreenTime && $0.categoryID == "auto" })
        #expect(change.estimates == [.init(id: "e-Instagram-0.0", start: at(1_000)), .init(id: "e-Spotify-1000.0", start: at(4_000))])
    }

    @Test("Reading again changes nothing; a deleted session stays deleted; forgotten days stay")
    func isRepeatable() {
        let first = update(log([(youtube, 0, 100), (instagram, 200, 300), (spotify, 400, 500), (youtube, 900, 950)]))
        var stored = first.added
        #expect(stored.count == 3)
        stored[1].endDate = stored[1].startDate // deleted by hand
        #expect(update(log([(youtube, 0, 100), (instagram, 200, 300), (spotify, 400, 500), (youtube, 900, 950)]), stored).isEmpty)
        // The oldest are gone from the log.
        #expect(update(log([(spotify, 400, 500), (youtube, 900, 950)]), Array(stored.suffix(1)), older: true).isEmpty)
    }

    @Test("The rest of a visit whose beginning was forgotten isn't a new one")
    func ignoresTheTail() {
        let whole = update(log([(instagram, 0, 100), (instagram, 110, 300), (youtube, 500, 600), (youtube, 900, 950)]))
        let later = log([(instagram, 110, 300), (youtube, 500, 600), (youtube, 900, 950)])
        #expect(update(later, whole.added).isEmpty)
        #expect(update(later, Array(whole.added.dropFirst()), older: true).isEmpty)
    }

    @Test("A visit another Mac has the end of isn't added on top of it")
    func addsNoOverlaps() {
        let rest = update(log([(instagram, 110, 300), (youtube, 500, 600), (youtube, 900, 950)])).added
        let whole = log([(spotify, -90, -50), (instagram, 0, 100), (instagram, 110, 300), (youtube, 500, 600), (youtube, 900, 950)])
        #expect(update(whole, rest).added.map(\.appName) == ["Spotify"])
    }

    @Test("Picked by hand carries over, also to visits already in")
    func keepsHandPicks() {
        let day = log([(instagram, 0, 1_000), (youtube, 1_000, 1_100), (youtube, 2_000, 2_100)])
        let picked = estimate("\u{200E}instagram", 1, 1_500, hand: "design")
        let change = update(day, [picked])
        #expect(change.added.map(\.categoryID) == ["design", "auto"])
        #expect(change.added[0].labelledByHand == true)
        let plain = update(day).added
        #expect(update(day, plain + [picked]).labels == [.init(id: plain[0].id, categoryID: "design", notWatching: false)])
    }

    @Test("An estimate the log knows nothing about stays, and so does usage typed in")
    func keepsHoles() {
        let day = log([(instagram, 0, 100), (instagram, 9_000, 9_100), (youtube, 9_500, 9_600)])
        var typed = estimate("Reading", 10, 90)
        typed.bundleID = "logged.reading"
        #expect(update(day, [estimate("YouTube", 4_000, 4_500), typed]).estimates.isEmpty)
        // Right after something in the log, with nothing in front: it never ran on.
        #expect(update(day, [estimate("YouTube", 101, 4_500)]).estimates.count == 1)
    }

    @Test("Finds whose log it is by when live sessions began")
    func findsTheDevice() {
        let day = log((0..<20).map { (instagram, Double($0) * 1_000, Double($0) * 1_000 + 300) })
        let dates = (2..<12).map { at(Double($0) * 1_000 + 1) }
        #expect(ScreenLogUpdate.device(of: day, among: ["pad": dates, "phone": dates.map { $0.addingTimeInterval(137) }]) == "pad")
        #expect(ScreenLogUpdate.device(of: day, among: ["phone": dates.map { $0.addingTimeInterval(137) }]) == nil)
        #expect(ScreenLogUpdate.device(of: day, among: ["pad": Array(dates.prefix(3))]) == nil)
    }

    @Test("Names come from Shortcuts, then the App Store title without its tagline, then the ID")
    func names() {
        let day = log([("net.whatsapp.WhatsApp", 0, 100), ("net.whatsapp.WhatsApp", 200, 300), (youtube, 500, 600)])
        let names = ScreenAppNames(log: day, estimates: [estimate("\u{200E}WhatsApp ", 1, 100), estimate("\u{200E}WhatsApp", 201, 300)])
        #expect(names.known("net.whatsapp.WhatsApp") == "WhatsApp")
        #expect(names.known("com.apple.mobileslideshow") == "Photos")
        #expect(names.known(youtube) == nil)
        #expect(ScreenAppNames.short("Revolut: Send, spend and save") == "Revolut")
        #expect(ScreenAppNames.guess("com.acme.photo-editor.ios") == "Photo Editor")
    }

    @Test("A name goes to the app it fits most, and covers an App Store title that begins with it")
    func namesAreUnique() {
        let day = log([(instagram, 0, 100), (instagram, 200, 300), (spotify, 500, 600), (youtube, 900, 950)])
        // One session began in Spotify but was renamed.
        let used = [estimate("Instagram", 0, 100), estimate("Instagram", 200, 300), estimate("Instagram", 500, 600), estimate("Hevy", 5_000, 5_100)]
        let names = ScreenAppNames(log: day, estimates: used)
        #expect(names.known(instagram) == "Instagram")
        #expect(names.name(spotify, title: "Spotify: Music and Podcasts") == "Spotify")
        #expect(names.name("com.hevyapp.hevy", title: "Hevy Rutinas Gym") == "Hevy")
        #expect(names.name("com.other", title: "Hevy Metal") == "Hevy Metal")
        #expect(names.name("com.anthropic.claude", title: "Claude by Anthropic") == "Claude")
        // Once stored, a name stays.
        var stored = update(day).added[0]
        stored.appName = "Insta"
        #expect(ScreenAppNames(log: day, estimates: used, stored: [stored]).known(instagram) == "Insta")
    }

    // MARK: Categories

    @Test("Two minutes of music are Rest; more is entertainment, a distraction in a work block")
    func music() {
        let engine = CategorizationEngine()
        func category(_ seconds: Double, _ blocks: [DateInterval] = []) -> String {
            engine.categorize(ActivityRecord(deviceID: "d", deviceName: "d", deviceKind: .mac, bundleID: spotify, appName: "Spotify", startDate: at(0), endDate: at(seconds), source: .macAutomatic), workBlocks: blocks)
        }
        let block = [DateInterval(start: at(-600), duration: 3_600)]
        #expect(category(120) == DefaultCatalog.breakID)
        #expect(category(120, block) == DefaultCatalog.breakID)
        #expect(category(121) == DefaultCatalog.entertainmentID)
        #expect(category(121, block) == DefaultCatalog.distractionID)
        // The same in the charts: Rest isn't leisure.
        #expect(DefaultCatalog.categories.first { $0.id == DefaultCatalog.breakID }?.kind == .neutral)
    }

    @Test("A rule made for an app timed by Shortcuts covers it in Apple's log too")
    func shortcutRules() {
        let rule = CategorizationRuleDescriptor(id: "r", name: "Always Yazio", field: .bundleID, matchType: .exact, pattern: "shortcut.yazio", categoryID: DefaultCatalog.designID, priority: 82)
        let engine = CategorizationEngine(rules: [rule])
        #expect(engine.categorize(bundleID: "com.yazio.ios.YAZIO", appName: "YAZIO") == DefaultCatalog.designID)
        #expect(engine.categorize(bundleID: "com.other", appName: "Other") == DefaultCatalog.uncategorizedID)
    }

    // MARK: Days before live tracking

    @Test("Days before live tracking have no score and stay out of averages and comparisons")
    func earlyDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Madrid"))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        let records = (-3..<2).map { offset -> ActivityRecord in
            let start = calendar.date(byAdding: .day, value: offset, to: monday)!.addingTimeInterval(9 * 3600)
            return ActivityRecord(id: "\(offset)", deviceID: "d", deviceName: "d", deviceKind: .mac, bundleID: "x", appName: "Xcode", categoryID: DefaultCatalog.engineeringID, startDate: start, endDate: start.addingTimeInterval(4 * 3600), source: .macAutomatic)
        }
        var goals = FocusGoals()
        goals.scoresFrom = "2026-12-14"
        let days = DateInterval(start: calendar.date(byAdding: .day, value: -3, to: monday)!, end: calendar.date(byAdding: .day, value: 2, to: monday)!)
        var builder = DailyMetricsBuilder(days: days, categories: DefaultCatalog.categories, goals: goals, now: days.end, calendar: calendar)
        records.forEach { builder.add($0) }
        let tallies = builder.finish().days
        #expect(tallies.map { DailyMetric.named(.focusScore).value(on: $0) != nil } == [false, false, false, true, true])
        #expect(tallies.map { DailyMetric.named(.focusTime).value(on: $0) != nil } == [false, false, false, true, true])
        // The time itself is there to look at.
        #expect(tallies[0].measures.tracked == 4 * 3600)
        // Never saved or shared with the goal.
        #expect(try JSONDecoder().decode(FocusGoals.self, from: JSONEncoder().encode(goals)).scoresFrom == nil)
        #expect(goals.countedFrom(calendar: calendar) == monday)
        // The first three days tracked live had gaps; someone who starts later is scored from their first day.
        #expect(FocusGoals.scoresFrom(firstLiveDay: "2026-12-12") == "2026-12-15")
        #expect(FocusGoals.scoresFrom(firstLiveDay: "2027-01-04") == "2027-01-04")
    }
}
