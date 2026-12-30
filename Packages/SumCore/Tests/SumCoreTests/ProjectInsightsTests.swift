import Foundation
import Testing
@testable import SumCore

@Suite("Project insights")
struct ProjectInsightsTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Madrid")!
        cal.firstWeekday = 2
        return cal
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ task: String?, _ project: String?, _ start: Date, minutes: Double, device: DeviceKind = .mac, sample: Bool = false) -> ActivityRecord {
        var record = RunningEntry(start: start, taskName: task, projectID: project)
            .record(endingAt: start.addingTimeInterval(minutes * 60), deviceID: device.rawValue, deviceName: device.displayName, deviceKind: device, categoryID: "work")
        record.isSampleData = sample
        return record
    }

    private let projects = [
        ProjectDescriptor(id: "sum", name: "sum.", colorHex: "#2E80E0"),
        ProjectDescriptor(id: "job", name: "Job hunt", colorHex: "#EC5A2A", isArchived: true),
    ]

    private var week: DateInterval { DateInterval(start: at(12, 14, 0), end: at(12, 21, 0)) }

    @Test("Time per project and per task, entries and average, only from focus entries")
    func totals() {
        let records = [
            entry("Timers", "sum", at(12, 14, 9), minutes: 90),
            entry("timers", "sum", at(12, 15, 9), minutes: 30),
            entry("CV", "job", at(12, 15, 11), minutes: 60),
            entry(nil, nil, at(12, 16, 9), minutes: 20),
            ActivityRecord(deviceID: "mac", deviceName: "Mac", deviceKind: .mac, bundleID: "com.apple.dt.Xcode", appName: "Xcode",
                           startDate: at(12, 14, 9), endDate: at(12, 14, 12), source: .macAutomatic, isFocusSession: true),
        ]
        let insights = ProjectInsights.compute(records: records, projects: projects, interval: week, calendar: calendar)
        #expect(insights.total == 200 * 60)
        #expect(insights.entries == 4)
        #expect(insights.averageEntry == 50 * 60)
        #expect(insights.projects.map(\.name) == ["sum.", "Job hunt", "No project"])
        #expect(insights.projects[0].duration == 120 * 60 && insights.projects[0].entries == 2 && insights.projects[0].averageEntry == 60 * 60)
        #expect(insights.projects[0].share == 0.6)
        #expect(insights.projects[2].projectID == nil && insights.projects[2].colorHex == ProjectInsights.noProjectColorHex)
        #expect(insights.tasks.first?.task == "timers")
        #expect(insights.tasks.first?.duration == 120 * 60 && insights.tasks.first?.entries == 2)
    }

    @Test("Day buckets cover the whole period, and an entry past midnight is split between days")
    func dayBuckets() {
        let records = [entry("Late", "sum", at(12, 15, 23, 30), minutes: 60)]
        let insights = ProjectInsights.compute(records: records, projects: projects, interval: week, granularity: .day, calendar: calendar)
        #expect(insights.buckets.count == 7)
        #expect(insights.buckets[1].byProject["sum"] == 1800)
        #expect(insights.buckets[2].byProject["sum"] == 1800)
        #expect(insights.buckets.reduce(0) { $0 + $1.total } == insights.total)
    }

    @Test("Entries are cut to the period")
    func clamped() {
        let records = [entry("Before", "sum", at(12, 13, 23), minutes: 120)]
        let insights = ProjectInsights.compute(records: records, projects: projects, interval: week, calendar: calendar)
        #expect(insights.total == 60 * 60)
        #expect(insights.entries == 1)
    }

    @Test("Weeks and months: buckets follow the calendar, cut to the period")
    func coarserBuckets() {
        let quarter = DateInterval(start: at(10, 1, 0), end: at(12, 31, 0))
        let records = [entry("A", "sum", at(10, 5, 9), minutes: 60), entry("B", nil, at(11, 20, 9), minutes: 30)]
        let months = ProjectInsights.compute(records: records, projects: projects, interval: quarter, granularity: .month, calendar: calendar)
        #expect(months.buckets.count == 3)
        #expect(months.buckets[0].byProject["sum"] == 3600)
        #expect(months.buckets[1].byProject[nil] == 1800)
        let weeks = ProjectInsights.compute(records: records, projects: projects, interval: quarter, granularity: .week, calendar: calendar)
        #expect(weeks.buckets.first?.start == quarter.start)
        #expect(weeks.buckets.dropFirst().allSatisfy { calendar.component(.weekday, from: $0.start) == 2 })
        #expect(weeks.buckets.reduce(0) { $0 + $1.total } == 5400)
    }

    @Test("The bucket size follows the period's length")
    func automaticGranularity() {
        #expect(ProjectInsights.Granularity.automatic(for: week) == .day)
        #expect(ProjectInsights.Granularity.automatic(for: DateInterval(start: at(1, 1, 0), duration: 90 * 86_400)) == .week)
        #expect(ProjectInsights.Granularity.automatic(for: DateInterval(start: at(1, 1, 0), duration: 365 * 86_400)) == .month)
    }

    @Test("Device and sample filters; unknown projects are named as such")
    func filters() {
        let records = [
            entry("A", "sum", at(12, 14, 9), minutes: 60, device: .mac),
            entry("B", "gone", at(12, 14, 11), minutes: 30, device: .iPhone),
            entry("C", "sum", at(12, 14, 13), minutes: 10, sample: true),
        ]
        let phone = ProjectInsights.compute(records: records, projects: projects, interval: week, deviceKinds: [.iPhone], calendar: calendar)
        #expect(phone.total == 1800)
        #expect(phone.projects.first?.name == ProjectInsights.unknownProjectName)
        let real = ProjectInsights.compute(records: records, projects: projects, interval: week, includeSampleData: false, calendar: calendar)
        #expect(real.total == 5400)
        let none = ProjectInsights.compute(records: [], projects: projects, interval: week, calendar: calendar)
        #expect(none.isEmpty && none.averageEntry == 0 && none.buckets.count == 7)
    }
}
