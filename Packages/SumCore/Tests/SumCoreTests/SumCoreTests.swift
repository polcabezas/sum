import Foundation
import Testing
@testable import SumCore

@Suite("SumCore Engine Tests")
struct SumCoreTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("Interval merging computes accurate non-overlapping wall-clock union across devices")
    func intervalMergingUnionAndOverlap() {
        let mac = DateInterval(start: makeDate(2026, 12, 10, 9, 0), end: makeDate(2026, 12, 10, 10, 0)) // 60m
        let iphoneOverlap = DateInterval(start: makeDate(2026, 12, 10, 9, 30), end: makeDate(2026, 12, 10, 9, 45)) // 15m inside Mac
        let ipadAfter = DateInterval(start: makeDate(2026, 12, 10, 10, 15), end: makeDate(2026, 12, 10, 10, 45)) // 30m separate

        let union = IntervalMath.unionDuration([mac, iphoneOverlap, ipadAfter])
        let overlap = IntervalMath.overlapDuration([mac, iphoneOverlap, ipadAfter])

        #expect(union == 90 * 60)
        #expect(overlap == 15 * 60)
    }

    @Test("Hourly slicing accurately splits sessions crossing hour and midnight boundaries")
    func hourlyAndDailyBoundarySlicing() {
        let record = ActivityRecord(
            deviceID: "mac-1",
            deviceName: "Mac",
            deviceKind: .mac,
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            categoryID: DefaultCatalog.engineeringID,
            startDate: makeDate(2026, 12, 10, 23, 30),
            endDate: makeDate(2026, 12, 11, 1, 15),
            source: .macAutomatic
        )

        let hourly = IntervalMath.hourlySlices(for: record, calendar: utcCalendar)
        #expect(hourly.count == 3)
        #expect(hourly[0].duration == 30 * 60)
        #expect(hourly[1].duration == 60 * 60)
        #expect(hourly[2].duration == 15 * 60)

        let daily = IntervalMath.dailySlices(for: record, calendar: utcCalendar)
        #expect(daily.count == 2)
        #expect(daily[0].duration == 30 * 60)
        #expect(daily[1].duration == 75 * 60)
    }

    @Test("Context: YouTube is Leisure outside a work block, Distraction in one, Learning for tutorials")
    func contextAwareLabelling() {
        let engine = CategorizationEngine()
        let yt = { (inBlock: Bool, title: String) in
            engine.categorize(bundleID: "com.apple.Safari", appName: "Safari", windowTitle: title,
                              domain: "youtube.com", inWorkBlock: inBlock)
        }
        #expect(yt(false, "Funny cats - YouTube") == DefaultCatalog.entertainmentID)
        #expect(yt(true, "Funny cats - YouTube") == DefaultCatalog.distractionID)
        #expect(yt(true, "SwiftUI Tutorial - YouTube") == DefaultCatalog.researchID)
    }

    @Test("Categorization engine respects priority so browser domain beats generic browser app rule")
    func categorizationPriorityAndDomainInference() {
        let engine = CategorizationEngine(rules: DefaultCatalog.rules)

        // Safari on GitHub -> Engineering (priority 90 domain > priority 20 Safari app)
        let githubCat = engine.categorize(
            bundleID: "com.apple.Safari",
            appName: "Safari",
            windowTitle: "swiftlang/swift — GitHub",
            domain: nil
        )
        #expect(githubCat == DefaultCatalog.engineeringID)

        // Safari on YouTube -> Distraction (priority 92 domain > priority 20 Safari app)
        let youtubeCat = engine.categorize(
            bundleID: "com.apple.Safari",
            appName: "Safari",
            windowTitle: "Watch video - YouTube",
            domain: "www.youtube.com"
        )
        #expect(youtubeCat == DefaultCatalog.entertainmentID)

        // Safari on generic unmapped docs -> Research fallback via Safari app rule
        let genericSafari = engine.categorize(
            bundleID: "com.apple.Safari",
            appName: "Safari",
            windowTitle: "Some Blog Article",
            domain: "example.org"
        )
        #expect(genericSafari == DefaultCatalog.uncategorizedID)

        // Unknown app -> Uncategorized
        let unknown = engine.categorize(
            bundleID: "com.unknown.app",
            appName: "MysteryApp"
        )
        #expect(unknown == DefaultCatalog.uncategorizedID)
    }

    @Test("Analytics engine computes Focus Score, Deep Work blocks, multi-device breakdowns, and insights")
    func analyticsFullComputation() {
        let dayStart = makeDate(2026, 12, 10, 0, 0)
        let dayEnd = makeDate(2026, 12, 11, 0, 0)

        let records: [ActivityRecord] = [
            // 90m Deep Work on Mac (Engineering)
            ActivityRecord(
                deviceID: "mac-1", deviceName: "MacBook Pro", deviceKind: .mac,
                bundleID: "com.apple.dt.Xcode", appName: "Xcode",
                categoryID: DefaultCatalog.engineeringID,
                startDate: makeDate(2026, 12, 10, 9, 0),
                endDate: makeDate(2026, 12, 10, 10, 30),
                source: .macAutomatic, isFocusSession: true
            ),
            // 10m overlapping iPhone Messages check during Mac session
            ActivityRecord(
                deviceID: "iphone-1", deviceName: "iPhone", deviceKind: .iPhone,
                bundleID: "com.apple.MobileSMS", appName: "Messages",
                categoryID: DefaultCatalog.communicationID,
                startDate: makeDate(2026, 12, 10, 9, 40),
                endDate: makeDate(2026, 12, 10, 9, 50),
                source: .iosShortcut, pickups: 3
            ),
            // 30m iPad Books reading (Research -> Focus)
            ActivityRecord(
                deviceID: "ipad-1", deviceName: "iPad Pro", deviceKind: .iPad,
                bundleID: "com.apple.iBooks", appName: "Books",
                categoryID: DefaultCatalog.researchID,
                startDate: makeDate(2026, 12, 10, 11, 0),
                endDate: makeDate(2026, 12, 10, 11, 30),
                source: .iosScreenTime
            ),
            // 20m iPhone Instagram distraction
            ActivityRecord(
                deviceID: "iphone-1", deviceName: "iPhone", deviceKind: .iPhone,
                bundleID: "com.burbn.instagram", appName: "Instagram",
                categoryID: DefaultCatalog.distractionID,
                startDate: makeDate(2026, 12, 10, 19, 0),
                endDate: makeDate(2026, 12, 10, 19, 20),
                source: .iosScreenTime
            )
        ]

        let filter = AnalyticsFilter(dateInterval: DateInterval(start: dayStart, end: dayEnd))
        let snapshot = AnalyticsEngine.compute(
            records: records,
            categories: DefaultCatalog.categories,
            filter: filter,
            calendar: utcCalendar
        )

        #expect(snapshot.deviceSumDuration == 150 * 60)
        #expect(snapshot.wallClockDuration == 140 * 60)
        #expect(snapshot.overlapDuration == 10 * 60)
        #expect(snapshot.focusDuration == 120 * 60)
        #expect(snapshot.distractionDuration == 20 * 60)
        #expect(snapshot.deepWorkBlocks.count == 2)
        #expect(snapshot.longestFocusStreak == 90 * 60)
        // 2h of focus, all deep: 50 of 100. 20 minutes of distraction and one interruption cost 6.
        #expect(snapshot.focusScore == FocusScore(FocusDay(focus: 7200, deep: 7200, distraction: 1200, interruptions: 1)).value)
        #expect(snapshot.focusScore == 44)
        #expect(snapshot.byDeviceKind.count == 3)
        #expect(snapshot.granularity == .hourly)
        #expect(snapshot.timeSeries.count == 24)
        #expect(snapshot.heatmap.count == 7 * 24)
        #expect(!snapshot.insights.isEmpty)
    }

    @Test("Filter by device kind isolates only that device's time and apps")
    func deviceFiltering() {
        let ref = makeDate(2026, 12, 12, 16, 0)
        let samples = [
            record(.mac, "Xcode", DefaultCatalog.engineeringID, makeDate(2026, 12, 11, 9), minutes: 60),
            record(.iPhone, "Messages", DefaultCatalog.communicationID, makeDate(2026, 12, 11, 12), minutes: 15),
            record(.iPad, "Books", DefaultCatalog.researchID, makeDate(2026, 12, 12, 8), minutes: 30)
        ]
        let interval = DateRangePreset.last7Days.dateInterval(referenceDate: ref, calendar: utcCalendar)

        let iphoneOnly = AnalyticsEngine.compute(
            records: samples,
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: interval, deviceKinds: [.iPhone]),
            calendar: utcCalendar
        )

        #expect(!iphoneOnly.isEmpty)
        #expect(iphoneOnly.byDeviceKind.count == 1)
        #expect(iphoneOnly.byDeviceKind.first?.kind == .iPhone)
        #expect(iphoneOnly.filteredRecords.allSatisfy { $0.deviceKind == .iPhone })
    }

    @Test("CSV and JSON export roundtrip preserves records and escapes quotes cleanly")
    func csvAndJSONExport() throws {
        let record = ActivityRecord(
            id: "rec-1",
            deviceID: "mac-1",
            deviceName: "Alex's \"Pro\" Mac",
            deviceKind: .mac,
            bundleID: "com.apple.Safari",
            appName: "Safari",
            windowTitle: "Hello, World",
            domain: "github.com",
            categoryID: DefaultCatalog.engineeringID,
            startDate: makeDate(2026, 12, 10, 9, 0),
            endDate: makeDate(2026, 12, 10, 9, 45),
            source: .macAutomatic
        )

        let csv = DataExporter.csv(records: [record], categories: DefaultCatalog.categories)
        #expect(csv.contains("\"Alex's \"\"Pro\"\" Mac\""))
        #expect(csv.contains("\"Hello, World\""))
        #expect(csv.contains(",2700,"))

        let jsonData = try DataExporter.json(
            records: [record],
            categories: DefaultCatalog.categories,
            rules: DefaultCatalog.rules
        )
        let decoded = try DataExporter.decodeJSON(jsonData)
        #expect(decoded.sessions.count == 1)
        #expect(decoded.sessions.first?.id == "rec-1")
        #expect(decoded.sessions.first?.domain == "github.com")
    }

    @Test("Combined Apps+Sites breakdown splits Search browser websites while keeping native apps intact")
    func combinedAppsAndSitesSplitsBrowsers() {
        let dayStart = makeDate(2026, 12, 10, 0, 0)
        let dayEnd = makeDate(2026, 12, 11, 0, 0)
        let records: [ActivityRecord] = [
            ActivityRecord(
                deviceID: "mac-1", deviceName: "Mac", deviceKind: .mac,
                bundleID: "com.officecommun.search", appName: "Search",
                windowTitle: "Sum PR — GitHub", domain: "github.com",
                categoryID: DefaultCatalog.engineeringID,
                startDate: makeDate(2026, 12, 10, 9, 0),
                endDate: makeDate(2026, 12, 10, 9, 40),
                source: .macAutomatic
            ),
            ActivityRecord(
                deviceID: "mac-1", deviceName: "Mac", deviceKind: .mac,
                bundleID: "com.officecommun.search", appName: "Search",
                windowTitle: "Watch — YouTube", domain: "youtube.com",
                categoryID: DefaultCatalog.distractionID,
                startDate: makeDate(2026, 12, 10, 9, 40),
                endDate: makeDate(2026, 12, 10, 10, 0),
                source: .macAutomatic
            ),
            ActivityRecord(
                deviceID: "mac-1", deviceName: "Mac", deviceKind: .mac,
                bundleID: "com.spotify.client", appName: "Spotify",
                categoryID: DefaultCatalog.breakID,
                startDate: makeDate(2026, 12, 10, 10, 0),
                endDate: makeDate(2026, 12, 10, 10, 15),
                source: .macAutomatic
            )
        ]

        let snap = AnalyticsEngine.compute(
            records: records,
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: dayStart, end: dayEnd)),
            calendar: utcCalendar
        )

        // Apps-only collapses Search into 1 entry (60m) + Spotify (15m)
        #expect(snap.byApp.count == 2)
        // Combined splits github.com (40m, website) + youtube.com (20m, website) + Spotify (15m, app)
        #expect(snap.byAppAndSite.count == 3)
        #expect(snap.byAppAndSite[0].appName == "github.com")
        #expect(snap.byAppAndSite[0].isWebsite == true)
        #expect(snap.byAppAndSite[1].appName == "youtube.com")
        #expect(snap.byAppAndSite[1].isWebsite == true)
        #expect(snap.byAppAndSite[2].appName == "Spotify")
        #expect(snap.byAppAndSite[2].isWebsite == false)
    }

    @Test("Duration formatting produces compact tabular strings")
    func durationFormatting() {
        #expect(DurationFormatting.compact(0) == "0m")
        #expect(DurationFormatting.compact(42) == "42s")
        #expect(DurationFormatting.compact(1500) == "25m")
        #expect(DurationFormatting.compact(7200) == "2h")
        #expect(DurationFormatting.compact(8040) == "2h 14m")
        #expect(DurationFormatting.timer(3665) == "1:01:05")
        #expect(DurationFormatting.timer(65) == "01:05")
    }

    private func record(_ kind: DeviceKind, _ app: String, _ categoryID: String, _ start: Date, minutes: Double) -> ActivityRecord {
        ActivityRecord(
            deviceID: "\(kind.rawValue)-1", deviceName: kind.displayName, deviceKind: kind,
            bundleID: "test.\(app.lowercased())", appName: app,
            categoryID: categoryID,
            startDate: start,
            endDate: start.addingTimeInterval(minutes * 60),
            source: .manual
        )
    }

    @Test("Previous period has equal length and stops at the same elapsed point")
    func previousPeriodRange() {
        let now = makeDate(2026, 12, 14, 14, 0)
        let today = AnalyticsFilter.preset(.today, referenceDate: now, calendar: utcCalendar)
        let previous = today.previousPeriod(now: now)
        #expect(previous.dateInterval.start == makeDate(2026, 12, 13, 0, 0))
        #expect(previous.dateInterval.end == makeDate(2026, 12, 13, 14, 0))

        let past = AnalyticsFilter(dateInterval: DateInterval(start: makeDate(2026, 12, 1, 0), end: makeDate(2026, 12, 8, 0)), deviceKinds: [.mac])
        let pastPrevious = past.previousPeriod(now: now)
        #expect(pastPrevious.dateInterval.start == makeDate(2026, 11, 24, 0))
        #expect(pastPrevious.dateInterval.end == makeDate(2026, 12, 1, 0))
        #expect(pastPrevious.deviceKinds == [.mac])
    }

    @Test("Trends compare periods and know which direction is better")
    func trendsAndBrief() {
        let currentRecords = [
            record(.mac, "Xcode", DefaultCatalog.engineeringID, makeDate(2026, 12, 14, 9), minutes: 120),
            record(.iPhone, "Instagram", DefaultCatalog.distractionID, makeDate(2026, 12, 14, 12), minutes: 10)
        ]
        let previousRecords = [
            record(.mac, "Xcode", DefaultCatalog.engineeringID, makeDate(2026, 12, 13, 9), minutes: 60),
            record(.iPhone, "Instagram", DefaultCatalog.distractionID, makeDate(2026, 12, 13, 12), minutes: 40)
        ]
        let now = makeDate(2026, 12, 14, 23, 0)
        let filter = AnalyticsFilter.preset(.today, referenceDate: now, calendar: utcCalendar)
        let all = currentRecords + previousRecords
        let current = AnalyticsEngine.compute(records: all, categories: DefaultCatalog.categories, filter: filter, calendar: utcCalendar)
        let previous = AnalyticsEngine.compute(records: all, categories: DefaultCatalog.categories, filter: filter.previousPeriod(now: now), calendar: utcCalendar)

        let trends = AnalyticsEngine.trends(current: current, previous: previous)
        #expect(trends.map(\.title) == ["Focus score", "Focus time", "Deep work", "Distraction", "Context switches/hr", "Leisure"])

        let focus = trends.first { $0.title == "Focus time" }!
        #expect(focus.change == 1.0)
        #expect(focus.isImproving)
        #expect(focus.changeLabel == "↑ 100%")

        let distraction = trends.first { $0.title == "Distraction" }!
        #expect(distraction.change == -0.75)
        #expect(distraction.isImproving)

        let leisure = trends.first { $0.title == "Leisure" }!
        #expect(leisure.change == nil)
        #expect(leisure.isFlat)
        #expect(!leisure.isImproving)

        let worse = MetricTrend(title: "x", current: 50, previous: 100, higherIsBetter: true, unit: .score)
        #expect(!worse.isImproving)
        #expect(worse.changeLabel == "↓ 50%")

        let fresh = MetricTrend(title: "Focus time", current: 1800, previous: 0, higherIsBetter: true, unit: .duration)
        #expect(!fresh.hasComparison)
        #expect(!fresh.isImproving)
        #expect(fresh.changeLabel == "–")

        let brief = BriefWriter.markdown(current: current, previous: previous, periodLabel: "Today")
        #expect(brief.hasPrefix("# sum. brief: Today"))
        #expect(brief.contains("Focus time: 2h (↑ 100% vs 1h, better)"))
        #expect(brief.contains("1. Xcode: 2h (Work)"))
    }

    // MARK: - Sample data

    /// A Monday afternoon, so today is a partial work day.
    private var sampleNow: Date { makeDate(2026, 12, 14, 15, 30) }

    private func samples(_ now: Date? = nil) -> [ActivityRecord] {
        SampleDataGenerator.generate(referenceDate: now ?? sampleNow, calendar: utcCalendar)
    }

    @Test("Sample data is marked, labelled like the default rules, never in the future, on every device")
    func sampleDataCoversEveryDeviceAndIsMarked() {
        let now = sampleNow
        let samples = samples()
        let known = Set(DefaultCatalog.categories.map(\.id))
        #expect(!samples.isEmpty)
        #expect(samples.allSatisfy { $0.isSampleData && $0.id.hasPrefix("sample-") && $0.deviceID.hasPrefix("sample-device-") })
        #expect(Set(samples.map(\.id)).count == samples.count)
        #expect(samples.allSatisfy { known.contains($0.categoryID) })
        #expect(samples.allSatisfy { $0.startDate < $0.endDate && $0.endDate <= now })
        #expect(Set(samples.map(\.deviceKind)) == Set(DeviceKind.allCases))
        #expect(samples.contains { $0.bundleID == "io.sum.focus" && $0.isWorkBlock })
        #expect(samples.contains { $0.domain != nil })
        #expect(samples.contains { $0.deviceKind == .iPhone && $0.pickups > 0 && $0.notifications > 0 })

        // Re-applying the default rules keeps every label (leisure in a work block is Distraction);
        // focus-timer blocks keep the category picked for them.
        let engine = CategorizationEngine()
        var checked = Set<String>()
        var mismatches: [String] = []
        for r in samples where r.source != .focusTimer {
            let inBlock = r.categoryID == DefaultCatalog.distractionID
            let key = "\(r.bundleID)|\(r.appName)|\(r.windowTitle ?? "")|\(r.domain ?? "")|\(r.deviceKind)|\(inBlock)|\(r.categoryID)"
            guard checked.insert(key).inserted else { continue }
            let label = engine.categorize(bundleID: r.bundleID, appName: r.appName, windowTitle: r.windowTitle, domain: r.domain, inWorkBlock: inBlock)
            if label != r.categoryID { mismatches.append("\(key) -> \(label)") }
        }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(5))")

        // Once loaded (labelled by context), re-applying the rules as Rules › Re-apply does changes nothing.
        let labelled = engine.contextualized(samples)
        let blocks = WorkBlocks(records: labelled)
        var seen = Set<String>()
        let changed = labelled.filter { r in
            let key = "\(r.bundleID)|\(r.appName)|\(r.windowTitle ?? "")|\(r.domain ?? "")|\(r.deviceKind)|\(r.keepsItsLabel)|\(blocks.contains(r.midpoint))|\(r.categoryID)"
            return seen.insert(key).inserted && engine.categorize(r, in: blocks) != r.categoryID
        }
        #expect(changed.isEmpty, "\(changed.prefix(3))")
    }

    @Test("Sample data spans three years up to now, with work days, weekends, holidays and improving focus")
    func sampleDataSpansThreeYears() throws {
        let now = sampleNow
        let samples = samples()
        let first = try #require(samples.first?.startDate)
        let last = try #require(samples.last?.startDate)
        #expect(first >= makeDate(2023, 12, 14, 0) && first < makeDate(2023, 12, 16, 0))
        #expect(utcCalendar.isDate(last, inSameDayAs: now))
        #expect((30_000...60_000).contains(samples.count))

        // Work days are busy on the Mac, weekends light, Christmas and the August holiday nearly empty.
        let macDays = Dictionary(grouping: samples.filter { $0.deviceKind == .mac }) { utcCalendar.startOfDay(for: $0.startDate) }
        func averageMacSessions(_ days: [Date]) -> Double {
            Double(days.reduce(0) { $0 + (macDays[$1]?.count ?? 0) }) / Double(max(1, days.count))
        }
        let days = (0..<1000).compactMap { utcCalendar.date(byAdding: .day, value: -$0 - 1, to: utcCalendar.startOfDay(for: now)) }
        let weekdays = days.filter { !utcCalendar.isDateInWeekend($0) && utcCalendar.component(.month, from: $0) != 8 && utcCalendar.component(.month, from: $0) != 12 }
        let weekends = days.filter { utcCalendar.isDateInWeekend($0) }
        let christmases = [2023, 2024, 2025].map { makeDate($0, 12, 25, 0) }
        #expect(averageMacSessions(weekdays) > 20)
        #expect(averageMacSessions(weekdays) > 4 * averageMacSessions(weekends))
        #expect(averageMacSessions(christmases) < 2)
        #expect(Set(days.map { utcCalendar.component(.month, from: $0) }).allSatisfy { month in
            days.contains { utcCalendar.component(.month, from: $0) == month && macDays[$0] != nil }
        })

        // Focus improves from the first year to the last.
        let labelled = CategorizationEngine().contextualized(samples)
        func year(_ startYear: Int) -> AnalyticsSnapshot {
            AnalyticsEngine.compute(
                records: labelled,
                categories: DefaultCatalog.categories,
                filter: AnalyticsFilter(dateInterval: DateInterval(start: makeDate(startYear, 12, 1, 0), end: makeDate(startYear + 1, 12, 1, 0))),
                calendar: utcCalendar
            )
        }
        let firstYear = year(2023)
        let lastYear = year(2025)
        #expect(lastYear.focusScore > firstYear.focusScore)
        #expect(lastYear.focusPercentage > firstYear.focusPercentage)
        #expect(lastYear.distractionDuration < firstYear.distractionDuration)
    }

    @Test("Sample data is the same every time for the same moment")
    func sampleDataIsDeterministic() {
        #expect(samples() == samples())
        #expect(samples() != samples(sampleNow.addingTimeInterval(3600)))
    }

    @Test("Sample sessions never overlap on one device, nor timer entries each other")
    func sampleSessionsNeverOverlapOnOneDevice() {
        let samples = samples()
        let sessions = samples.filter { !FocusEntry.isEntry($0) }
        let entries = samples.filter(FocusEntry.isEntry)
        for (device, records) in Dictionary(grouping: sessions, by: \.deviceID).merging(["entries": entries], uniquingKeysWith: { a, _ in a }) {
            let sorted = records.sorted { $0.startDate < $1.startDate }
            let overlaps = zip(sorted, sorted.dropFirst()).filter { $0.endDate > $1.startDate }
            #expect(overlaps.isEmpty, "\(device): \(overlaps.count) overlaps")
        }
    }

    @Test("Every sample work block has one timer entry over it, with a task and a sample project")
    func sampleWorkBlocksHaveEntries() throws {
        let samples = samples()
        let entries = samples.filter(FocusEntry.isEntry)
        let projects = SampleDataGenerator.projects
        let projectIDs = Set(projects.map(\.id))

        // 5–7 projects, removable with the sample, in distinct palette colours.
        #expect((5...7).contains(projects.count))
        #expect(projects.allSatisfy { $0.id.hasPrefix(SampleDataGenerator.projectIDPrefix) && SampleDataGenerator.isSampleProject($0.id) })
        #expect(Set(projects.map(\.colorHex)).count == projects.count)
        #expect(projects.allSatisfy { ProjectDescriptor.palette.contains($0.colorHex) })
        #expect(!SampleDataGenerator.isSampleProject("sum") && !SampleDataGenerator.isSampleProject(nil))

        // Every entry is a labelled timer record on the Mac.
        #expect(entries.count > 1_000)
        #expect(entries.allSatisfy { $0.deviceKind == .mac && $0.source == .focusTimer && $0.appName == "Focus" })
        #expect(entries.allSatisfy { FocusEntry.cleanTask($0.taskName) != nil && $0.windowTitle == $0.taskName })
        #expect(entries.allSatisfy { projectIDs.contains($0.projectID ?? "") })
        #expect(Set(entries.compactMap(\.projectID)) == projectIDs)

        // Every app session flagged as a work block lies inside an entry, and every entry covers sessions or is
        // a block away from the screen.
        let spans = entries.map(\.dateInterval).sorted { $0.start < $1.start }
        func entry(containing record: ActivityRecord) -> DateInterval? {
            var low = 0
            var high = spans.count
            while low < high {
                let mid = (low + high) / 2
                if spans[mid].end < record.endDate { low = mid + 1 } else { high = mid }
            }
            return low < spans.count && spans[low].start <= record.startDate ? spans[low] : nil
        }
        let blockSessions = samples.filter { $0.isWorkBlock && !FocusEntry.isEntry($0) }
        #expect(blockSessions.count > 5_000)
        let outside = blockSessions.filter { entry(containing: $0) == nil }
        #expect(outside.isEmpty, "\(outside.count) work-block sessions outside an entry, e.g. \(outside.first.map { "\($0.appName) \($0.startDate)" } ?? "")")

        // Over the last 30 days the work blocks and the entries add up to the same time (Focus sessions and
        // Projects in Analytics agree).
        let month = DateInterval(start: sampleNow.addingTimeInterval(-30 * 86_400), end: sampleNow)
        let blockTime = IntervalMath.unionDuration(samples.filter(\.isWorkBlock).compactMap { $0.clamped(to: month)?.dateInterval })
        let entryTime = entries.compactMap { $0.clamped(to: month)?.duration }.reduce(0, +)
        #expect(entryTime > 20 * 3600)
        #expect(abs(blockTime - entryTime) < 0.03 * blockTime, "blocks \(blockTime / 3600)h, entries \(entryTime / 3600)h")

        // Tasks repeat within a month, and move on over the years.
        let recent = entries.filter { month.contains($0.startDate) }
        let counts = Dictionary(grouping: recent) { "\($0.taskName ?? "")|\($0.projectID ?? "")" }.mapValues(\.count)
        #expect(counts.values.max() ?? 0 >= 4)
        #expect((4...20).contains(counts.count), "\(counts.count) tasks in 30 days")
        let firstYear = Set(entries.filter { $0.startDate < makeDate(2024, 12, 1, 0) }.compactMap(\.taskName))
        let lastYear = Set(entries.filter { $0.startDate >= makeDate(2025, 12, 14, 0) }.compactMap(\.taskName))
        #expect(firstYear.contains("Prototype tracker") && !lastYear.contains("Prototype tracker"))
        #expect(lastYear.contains("Analytics tab") && !firstYear.contains("Analytics tab"))
        #expect(firstYear.subtracting(lastYear).count >= 5)

        // Analytics' project breakdown names every sample project.
        let insights = ProjectInsights.compute(records: samples, projects: projects, interval: DateInterval(start: makeDate(2023, 12, 14, 0), end: sampleNow), calendar: utcCalendar)
        #expect(insights.projects.allSatisfy { $0.name != ProjectInsights.unknownProjectName && $0.projectID != nil })
        #expect(insights.projects.count == projects.count)
    }

    @Test("Three years of samples generate quickly")
    func sampleGenerationIsQuick() {
        let clock = ContinuousClock()
        var count = 0
        let elapsed = clock.measure { count = samples().count }
        print("Generated \(count) sample records (\(samples().filter(FocusEntry.isEntry).count) timer entries) in \(elapsed.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        #expect(elapsed < .seconds(5))
    }

    @Test("The iPad joins about 18 months before now; Mac and iPhone go back to the start")
    func sampleIPadJoinsPartway() throws {
        let samples = samples()
        let joined = try #require(utcCalendar.date(byAdding: .month, value: -SampleDataGenerator.iPadMonths, to: utcCalendar.startOfDay(for: sampleNow)))
        let firstIPad = try #require(samples.first { $0.deviceKind == .iPad }?.startDate)
        #expect(firstIPad >= joined && firstIPad < joined.addingTimeInterval(7 * 86_400))
        for kind in [DeviceKind.mac, .iPhone] {
            let firstSession = try #require(samples.first { $0.deviceKind == kind }?.startDate)
            #expect(firstSession < makeDate(2023, 12, 20, 0))
        }
    }

    @Test("Indexed work blocks label sessions exactly like a scan of every block")
    func workBlocksIndexMatchesScan() {
        let records = samples().suffix(4000)
        let blocks = records.filter(\.isWorkBlock).map(\.dateInterval)
        let engine = CategorizationEngine()
        let indexed = WorkBlocks(blocks)
        #expect(records.allSatisfy { engine.categorize($0, in: indexed) == engine.categorize($0, workBlocks: blocks) })
        let contextual = engine.contextualized(Array(records))
        #expect(contextual.contains { $0.deviceKind == .iPhone && $0.categoryID == DefaultCatalog.distractionID })
        #expect(contextual.contains { $0.deviceKind == .iPad && $0.categoryID == DefaultCatalog.distractionID })
    }

    @Test("Deep work blocks over months hold focus, never overlap or cross midnight, and add up")
    func deepWorkBlocks() {
        let records = CategorizationEngine().contextualized(samples())
        let categories = Dictionary(uniqueKeysWithValues: DefaultCatalog.categories.map { ($0.id, $0) })
        let filter = AnalyticsFilter(dateInterval: DateInterval(start: makeDate(2026, 9, 1, 0), end: sampleNow))
        let snapshot = AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories, filter: filter, calendar: utcCalendar)

        let blocks = snapshot.deepWorkBlocks
        #expect(blocks.count > 50)
        #expect(zip(blocks, blocks.dropFirst()).allSatisfy { $0.endDate <= $1.startDate })
        #expect(blocks.allSatisfy { $0.duration >= AnalyticsEngine.deepWorkMinimumDuration })
        #expect(blocks.allSatisfy { utcCalendar.isDate($0.startDate, inSameDayAs: $0.endDate.addingTimeInterval(-1)) })
        #expect(blocks.allSatisfy { categories[$0.primaryCategoryID]?.kind.isProductive == true })
        #expect(snapshot.deepWorkDuration <= blocks.reduce(0) { $0 + $1.duration })
        #expect(snapshot.deepWorkDuration <= snapshot.attention.focus)
        #expect(snapshot.attention.focus <= snapshot.wallClockDuration + 1)
    }

    @Test("A multi-year range charts every week, and days split at midnight like the calendar does")
    func multiYearTimeSeriesCoversEveryWeek() {
        let records = samples()
        let range = DateInterval(start: makeDate(2023, 12, 14, 0), end: sampleNow)
        let snapshot = AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories, filter: AnalyticsFilter(dateInterval: range), calendar: utcCalendar)
        #expect(snapshot.granularity == .weekly)
        #expect(snapshot.timeSeries.count >= 156)
        #expect(snapshot.timeSeries.last.map { $0.startDate <= sampleNow && sampleNow < $0.endDate } == true)
        let charted = snapshot.timeSeries.reduce(0) { $0 + $1.totalDuration }
        #expect(abs(charted - snapshot.deviceSumDuration) < 1)

        let days = DayBoundaries(covering: range, calendar: utcCalendar)
        let crossing = ActivityRecord(deviceID: "m", deviceName: "Mac", deviceKind: .mac, bundleID: "b", appName: "A",
                                      startDate: makeDate(2025, 3, 1, 22), endDate: makeDate(2025, 3, 3, 1, 30), source: .manual)
        var sliced: [(Date, TimeInterval)] = []
        days.forEachSlice(from: crossing.startDate, to: crossing.endDate) { sliced.append((days.starts[$0], $1)) }
        let calendarSlices = IntervalMath.dailySlices(for: crossing, calendar: utcCalendar)
        #expect(sliced.map(\.0) == calendarSlices.map(\.dayStart))
        #expect(sliced.map(\.1) == calendarSlices.map(\.duration))
    }
}
