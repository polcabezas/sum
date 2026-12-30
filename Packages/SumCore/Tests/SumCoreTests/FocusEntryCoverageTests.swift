import Foundation
import Testing
import SumCore

@Suite("Focus entries count only where no device has anything else")
struct FocusEntryCoverageTests {
    /// UTC, weeks from Monday.
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }()

    /// Monday 14 December 2026, at the given time.
    private func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute, second: second))!
    }

    /// Monday 14 December 2026, 15:30.
    private var now: Date { at(15, 30) }

    private func minutes(_ count: Int) -> TimeInterval { TimeInterval(count * 60) }

    private func entry(
        _ id: String,
        _ start: Date,
        _ end: Date,
        device: DeviceKind = .mac,
        task: String? = "Write",
        project: String? = "p1"
    ) -> ActivityRecord {
        RunningEntry(id: id, start: start, taskName: task, projectID: project)
            .record(endingAt: end, deviceID: "device-\(device.rawValue)", deviceName: device.displayName, deviceKind: device,
                    categoryID: DefaultCatalog.engineeringID)
    }

    /// An app used during a block: labelled focus, as work-block labelling leaves it.
    private func app(
        _ name: String,
        _ start: Date,
        _ end: Date,
        device: DeviceKind = .mac,
        category: String = DefaultCatalog.engineeringID,
        focus: Bool = true
    ) -> ActivityRecord {
        ActivityRecord(
            id: "\(name)-\(device.rawValue)-\(start.timeIntervalSinceReferenceDate)",
            deviceID: "device-\(device.rawValue)",
            deviceName: device.displayName,
            deviceKind: device,
            bundleID: "com.example.\(name.lowercased())",
            appName: name,
            categoryID: category,
            startDate: start,
            endDate: end,
            source: .manual,
            isFocusSession: focus
        )
    }

    private func sorted(_ records: [ActivityRecord]) -> [ActivityRecord] {
        records.sorted { ($0.startDate, $0.id) < ($1.startDate, $1.id) }
    }

    private func streamed(_ records: [ActivityRecord]) -> [ActivityRecord] {
        var stream = FocusEntryCoverage.Stream()
        var out: [ActivityRecord] = []
        for record in sorted(records) { stream.add(record) { out.append($0) } }
        stream.finish { out.append($0) }
        return out
    }

    private func entryParts(_ records: [ActivityRecord]) -> [ActivityRecord] {
        FocusEntryCoverage.apply(to: sorted(records)).filter(FocusEntry.isEntry)
    }

    private func spans(_ records: [ActivityRecord]) -> [DateInterval] {
        records.map(\.dateInterval)
    }

    // MARK: - Cutting

    @Test("An entry nothing else on its device overlaps stays whole, with its own ID")
    func noOverlap() {
        let block = entry("a", at(9), at(10))
        let records = [app("Xcode", at(8), at(9)), block, app("Xcode", at(10), at(11))]
        #expect(entryParts(records) == [block])
        #expect(FocusEntryCoverage.apply(to: sorted(records)) == sorted(records))
        #expect(streamed(records) == sorted(records))
    }

    @Test("An entry its device's apps cover end to end leaves nothing")
    func fullOverlap() {
        let records = [entry("a", at(9), at(10)), app("Xcode", at(8, 50), at(9, 35)), app("Pages", at(9, 35), at(10, 5))]
        #expect(entryParts(records).isEmpty)
        #expect(streamed(records).filter(FocusEntry.isEntry).isEmpty)
    }

    @Test("A partly covered entry leaves the gaps, as parts with IDs of their own and the entry's labels")
    func partialOverlap() {
        let records = [entry("a", at(9), at(10)), app("Xcode", at(9, 10), at(9, 30)), app("Pages", at(9, 40), at(9, 50))]
        let parts = entryParts(records)
        #expect(spans(parts) == [
            DateInterval(start: at(9), end: at(9, 10)),
            DateInterval(start: at(9, 30), end: at(9, 40)),
            DateInterval(start: at(9, 50), end: at(10))
        ])
        #expect(parts.map(\.id) == ["focus-a#part1", "focus-a#part2", "focus-a#part3"])
        #expect(parts.allSatisfy { $0.taskName == "Write" && $0.projectID == "p1" && $0.categoryID == DefaultCatalog.engineeringID })
        #expect(parts.allSatisfy { $0.isFocusSession && $0.bundleID == FocusEntry.bundleID && $0.deviceKind == .mac })
        #expect(parts.map(FocusEntryCoverage.isLaterPart) == [false, true, true])
        #expect(streamed(records).filter(FocusEntry.isEntry) == parts)
    }

    @Test("Any device covers an entry, whichever device it was saved under")
    func severalDevices() {
        let apps = [app("Xcode", at(9), at(9, 45)), app("Safari", at(9, 50), at(10, 30), device: .iPad)]
        for owner in [DeviceKind.mac, .iPhone, .iPad] {
            let records = [entry("block", at(9), at(10), device: owner)] + apps
            let parts = entryParts(records)
            #expect(spans(parts) == [DateInterval(start: at(9, 45), end: at(9, 50))])
            #expect(parts.allSatisfy { $0.deviceKind == owner })
            #expect(Set(streamed(records)) == Set(FocusEntryCoverage.apply(to: sorted(records))))
        }
    }

    @Test("Where a device's entries overlap, the one started first keeps the time, then the lower ID")
    func overlappingEntries() {
        // B starts inside A: it keeps only what A and the app leave.
        let records = [entry("a", at(9), at(10)), entry("b", at(9, 30), at(10, 30)), app("Xcode", at(9, 45), at(10, 15))]
        let parts = entryParts(records)
        #expect(parts.map(\.id) == ["focus-a#part1", "focus-b#part1"])
        #expect(spans(parts) == [DateInterval(start: at(9), end: at(9, 45)), DateInterval(start: at(10, 15), end: at(10, 30))])

        // Same start: the lower ID first. One inside an earlier one leaves nothing.
        let tied = [entry("b", at(9), at(10)), entry("a", at(9), at(9, 30)), entry("c", at(9, 10), at(9, 20))]
        let tiedParts = entryParts(tied)
        #expect(tiedParts.map(\.id) == ["focus-a", "focus-b#part1"])
        #expect(spans(tiedParts) == [DateInterval(start: at(9), end: at(9, 30)), DateInterval(start: at(9, 30), end: at(10))])

        // Entries of different devices share the time too: there is one timer.
        let apart = [entry("m", at(9), at(10)), entry("p", at(9, 30), at(10, 30), device: .iPhone)]
        #expect(spans(entryParts(apart)) == [DateInterval(start: at(9), end: at(10)), DateInterval(start: at(10), end: at(10, 30))])
        #expect(streamed(tied) == FocusEntryCoverage.apply(to: sorted(tied)))
    }

    @Test("A running entry, saved up to now, is cut by the apps tracked so far, the live one included")
    func runningEntry() {
        var running = RunningEntry(id: "live", start: at(14), taskName: "Review")
        _ = running.switchTo(task: "Review PR", projectID: nil, at: at(14, 0, 5))
        let saved = running.record(endingAt: now, deviceID: "device-mac", deviceName: "Mac", deviceKind: .mac, categoryID: DefaultCatalog.engineeringID)
        // The Mac session still open runs past now.
        let records = [saved, app("Xcode", at(14, 5), at(14, 50)), app("Safari", at(15, 10), now.addingTimeInterval(60))]
        let parts = entryParts(records)
        #expect(spans(parts) == [DateInterval(start: at(14), end: at(14, 5)), DateInterval(start: at(14, 50), end: at(15, 10))])
        #expect(parts.allSatisfy { $0.taskName == "Review PR" })
        #expect(streamed(records).filter(FocusEntry.isEntry) == parts)
    }

    @Test("Only later parts are later parts")
    func laterParts() {
        let block = entry("x", at(9), at(10))
        func named(_ id: String, _ record: ActivityRecord = ActivityRecord(deviceID: "m", deviceName: "M", deviceKind: .mac, bundleID: FocusEntry.bundleID, appName: "Focus", startDate: Date(), endDate: Date(), source: .focusTimer, isFocusSession: true)) -> Bool {
            var record = record
            record.id = id
            return FocusEntryCoverage.isLaterPart(record)
        }
        #expect(!FocusEntryCoverage.isLaterPart(block))
        #expect(!named("focus-x#part1") && named("focus-x#part2") && named("focus-x#part12") && named("focus-x#part10"))
        #expect(!named("focus-#x"))
        #expect(!named("Xcode#part2", app("Xcode", at(9), at(10))))
    }

    @Test("The stream counts records straight away, holds them only while an entry is open, and lets go at its end")
    func streamHoldsOnlyWhileOpen() {
        var stream = FocusEntryCoverage.Stream()
        let before = stream.add(app("Xcode", at(8), at(8, 30)))
        let nothingHeld = stream.next() == nil
        #expect(before && nothingHeld)

        let opened = stream.add(entry("a", at(9), at(10)))
        let inside = stream.add(app("Xcode", at(9, 10), at(9, 20)))
        let otherDevice = stream.add(app("Safari", at(9, 40), at(10), device: .iPhone))
        let stillHeld = stream.next() == nil
        #expect(!opened && !inside && !otherDevice && stillHeld)

        // The first record after the entry's end cuts it; it comes out behind the entry's parts.
        let after = stream.add(app("Pages", at(10, 5), at(10, 30)))
        #expect(!after)
        var out: [ActivityRecord] = []
        while let next = stream.next() { out.append(next) }
        #expect(out.map(\.appName) == ["Focus", "Xcode", "Focus", "Safari", "Pages"])
        #expect(spans(out.filter(FocusEntry.isEntry)) == [DateInterval(start: at(9), end: at(9, 10)), DateInterval(start: at(9, 20), end: at(9, 40))])
        let later = stream.add(app("Pages", at(11), at(11, 30)))
        #expect(later)
    }

    @Test("Random histories: the stream and the batch agree, parts never overlap a record, and the union stays")
    func randomHistories() {
        var generator = SplitMix(seed: 0x5EED)
        let kinds: [DeviceKind] = [.mac, .iPhone, .iPad]
        for trial in 0..<150 {
            var records: [ActivityRecord] = []
            var starts: [Date] = []
            for index in 0..<Int.random(in: 20...140, using: &generator) {
                let device = kinds[Int.random(in: 0..<(trial % 3 + 1), using: &generator)]
                // Now and then two records start together, to try the tie-breaks.
                let start = !starts.isEmpty && Int.random(in: 0..<6, using: &generator) == 0
                    ? starts.randomElement(using: &generator)!
                    : at(8).addingTimeInterval(Double(Int.random(in: 0..<(8 * 3600), using: &generator)))
                starts.append(start)
                let end = start.addingTimeInterval(Double(Int.random(in: 0...(90 * 60), using: &generator)) * (Int.random(in: 0..<10, using: &generator) == 0 ? 0 : 1))
                if Int.random(in: 0..<5, using: &generator) == 0 {
                    records.append(entry("e\(index)", start, end, device: device))
                } else {
                    records.append(app("App\(index % 7)", start, end, device: device, focus: Bool.random(using: &generator)))
                }
            }
            let input = sorted(records)
            let batch = FocusEntryCoverage.apply(to: input)
            let stream = streamed(input)

            // Same records, and the stream's in start order.
            #expect(stream.sorted { ($0.startDate, $0.id) < ($1.startDate, $1.id) } == batch.sorted { ($0.startDate, $0.id) < ($1.startDate, $1.id) }, "trial \(trial)")
            #expect(zip(stream, stream.dropFirst()).allSatisfy { $0.startDate <= $1.startDate }, "trial \(trial)")
            // The others are untouched.
            #expect(batch.filter { !FocusEntry.isEntry($0) } == input.filter { !FocusEntry.isEntry($0) }, "trial \(trial)")

            let byID = Dictionary(input.filter(FocusEntry.isEntry).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            do {
                let others = input.filter { !FocusEntry.isEntry($0) && $0.duration > 0 }
                let parts = batch.filter { FocusEntry.isEntry($0) }
                for part in parts {
                    #expect(part.duration > 0)
                    #expect(!others.contains { $0.startDate < part.endDate && part.startDate < $0.endDate }, "trial \(trial): \(part.id) overlaps an app")
                    let whole = byID[String(part.id.split(separator: "#").first!)]
                    #expect(whole.map { $0.startDate <= part.startDate && part.endDate <= $0.endDate } == true, "trial \(trial): \(part.id)")
                }
                let ordered = parts.sorted { $0.startDate < $1.startDate }
                #expect(zip(ordered, ordered.dropFirst()).allSatisfy { $0.endDate <= $1.startDate }, "trial \(trial): parts overlap")
                let before = IntervalMath.merged(input.filter { $0.duration > 0 }.map(\.dateInterval))
                let after = IntervalMath.merged(batch.filter { $0.duration > 0 }.map(\.dateInterval))
                #expect(before == after, "trial \(trial): the union changed")
            }
        }
    }

    // MARK: - Totals

    /// 9:00–10:00 on the Mac with a timer running, and apps in Work categories end to end.
    private var coveredBlock: [ActivityRecord] {
        [entry("block", at(9), at(10)),
         app("Xcode", at(9), at(9, 35)),
         app("Pages", at(9, 35), at(10), category: DefaultCatalog.writingID)]
    }

    private func engine(_ records: [ActivityRecord]) -> AnalyticsSnapshot {
        AnalyticsEngine.compute(records: sorted(records), categories: DefaultCatalog.categories,
                                filter: AnalyticsFilter(dateInterval: DateInterval(start: at(0), end: now)), calendar: calendar)
    }

    private func insights(_ records: [ActivityRecord]) -> AnalyticsInsights {
        var builder = AnalyticsInsights.Builder(query: AnalyticsQuery(period: .today, now: now, calendar: calendar),
                                                categories: DefaultCatalog.categories, calendar: calendar)
        for record in sorted(records) { builder.add(record) }
        return builder.finish()
    }

    private func daily(_ records: [ActivityRecord]) -> DailyMetrics {
        var builder = DailyMetricsBuilder(days: DateInterval(start: at(0), end: at(0).addingTimeInterval(86_400)), schedules: [],
                                          categories: DefaultCatalog.categories, now: now, calendar: calendar)
        for record in sorted(records) { builder.add(record) }
        return builder.finish()
    }

    private func value(_ metric: DailyMetric.ID, _ metrics: DailyMetrics) -> Double? {
        metrics.days.first.flatMap { DailyMetric.named(metric).value(on: $0) }
    }

    @Test("A block its apps cover counts its length once: focus time and screen time are an hour, not two")
    func coveredBlockCountsOnce() {
        let records = coveredBlock

        let snapshot = engine(records)
        #expect(snapshot.deviceSumDuration == 3600)
        #expect(snapshot.focusDuration == 3600)
        #expect(snapshot.wallClockDuration == 3600)
        #expect(snapshot.byDeviceKind.first { $0.kind == .mac }?.duration == 3600)
        #expect(snapshot.byCategory.reduce(0) { $0 + $1.duration } == 3600)
        #expect(!snapshot.byApp.contains { $0.bundleID == FocusEntry.bundleID })
        #expect(snapshot.filteredRecords.allSatisfy { !FocusEntry.isEntry($0) })

        let analytics = insights(records)
        #expect(analytics.current.tracked == 3600)
        #expect(analytics.current.focus == 3600)
        #expect(analytics.current.wallClock == 3600)
        #expect(analytics.devices.first?.duration == 3600)
        #expect(!analytics.apps.contains { $0.bundleID == FocusEntry.bundleID })

        let metrics = daily(records)
        #expect(value(.screenTime, metrics) == 3600)
        #expect(value(.focusTime, metrics) == 3600)

        var kpis = BriefKPIs.Builder(period: .today, metrics: [.focusTime, .offTask], categories: DefaultCatalog.categories, now: now, calendar: calendar)
        for record in sorted(records) { kpis.add(record) }
        #expect(kpis.finish()[.focusTime]?.value == 3600)
    }

    @Test("The timer itself keeps the whole entry: the session, the Focus timer metric and the project's time")
    func timerKeepsWholeEntry() {
        let records = coveredBlock
        let analytics = insights(records)
        #expect(analytics.sessions.count == 1)
        #expect(analytics.sessions.total == 3600)
        #expect(value(.focusTimer, daily(records)) == 3600)

        let project = ProjectDescriptor(id: "p1", name: "Sum", colorHex: "#2E80E0")
        let projects = ProjectInsights.compute(records: records, projects: [project], interval: DateInterval(start: at(0), end: now), calendar: calendar)
        #expect(projects.projects.first { $0.projectID == "p1" }?.duration == 3600)
        #expect(projects.tasks.first { $0.task == "Write" }?.duration == 3600)
    }

    @Test("Apps keep their own categories; the entry counts, as its own, the parts nothing covers")
    func partlyCoveredBlock() {
        // 40 minutes of Xcode, 10 of Slack (Neutral), 10 with nothing tracked.
        let records = [entry("block", at(9), at(10)),
                       app("Xcode", at(9), at(9, 40)),
                       app("Slack", at(9, 50), at(10), category: DefaultCatalog.communicationID)]
        let snapshot = engine(records)
        #expect(snapshot.deviceSumDuration == 3600)
        #expect(snapshot.focusDuration == minutes(50))
        #expect(snapshot.neutralDuration == minutes(10))
        let focusApp = snapshot.byApp.first { $0.bundleID == FocusEntry.bundleID }
        #expect(focusApp?.duration == minutes(10))
        #expect(focusApp?.sessionCount == 1)

        let analytics = insights(records)
        #expect(analytics.current.tracked == 3600)
        #expect(analytics.current.focus == minutes(50))
        #expect(analytics.sessions.total == 3600)

        let metrics = daily(records)
        #expect(value(.screenTime, metrics) == 3600)
        #expect(value(.focusTime, metrics) == minutes(50))
        #expect(value(.focusTimer, metrics) == 3600)
    }

    @Test("The same day gives the same numbers whichever device saved the timer's entry")
    func sameNumbersForEveryOwner() {
        // The timer runs 9:00–10:00: 40 minutes of it in Xcode on the Mac, the rest on paper.
        func day(_ owner: DeviceKind) -> [ActivityRecord] {
            [entry("block", at(9), at(10), device: owner), app("Xcode", at(9), at(9, 40)), app("Mail", at(11), at(11, 10), category: DefaultCatalog.communicationID, focus: false)]
        }
        for owner in [DeviceKind.mac, .iPhone, .iPad] {
            let snapshot = engine(day(owner))
            #expect(snapshot.deviceSumDuration == minutes(70))
            #expect(snapshot.focusScore == engine(day(.mac)).focusScore)
            #expect(insights(day(owner)).current.tracked == minutes(70))
            #expect(value(.screenTime, daily(day(owner))) == minutes(70))
            #expect(value(.focusTime, daily(day(owner))) == minutes(60))
            #expect(value(.focusScore, daily(day(owner))) == value(.focusScore, daily(day(.mac))))
            #expect(value(.focusTimer, daily(day(owner))) == 3600)
        }
    }

    @Test("Looking at one device, its timer still counts only what no other device tracked")
    func filteredToOneDevice() {
        let records = sorted([entry("phone", at(9), at(10), device: .iPhone), app("Xcode", at(9), at(9, 40))])
        var builder = DailyMetricsBuilder(days: DateInterval(start: at(0), end: at(0).addingTimeInterval(86_400)), deviceKind: .iPhone,
                                          categories: DefaultCatalog.categories, now: now, calendar: calendar)
        for record in records { builder.add(record) }
        #expect(value(.screenTime, builder.finish()) == minutes(20))
    }

    @Test("An entry is saved as its owner's on every device, across switches and old copies")
    func ownerStays() throws {
        let owner = RunningEntry.Owner(id: "mini", name: "Mini", kind: .mac)
        var running = RunningEntry(id: "a", start: at(9), taskName: "Write", owner: owner)
        running.switchTo(task: "Read", projectID: nil, at: at(10))
        let copy = try JSONDecoder().decode(RunningEntry.self, from: JSONEncoder().encode(running))
        let saved = copy.record(endingAt: at(11), deviceID: "phone", deviceName: "Phone", deviceKind: .iPhone, categoryID: DefaultCatalog.engineeringID)
        #expect(saved.deviceID == "mini" && saved.deviceKind == .mac && saved.deviceName == "Mini")
        let old = try JSONDecoder().decode(RunningEntry.self, from: Data(#"{"id":"b","start":0}"#.utf8))
        #expect(old.owner == nil)
    }
}

/// A seeded generator, so random histories are the same on every run.
private struct SplitMix: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
