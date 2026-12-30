import Foundation
import Testing
import SumCore

/// How long the screens' builds take over three years of samples, best of a few runs, one at a time. Meant for
/// Release (`swift test -c release -Xswiftc -enable-testing --filter ThreeYearTimingTests`); the limits only
/// catch something gone badly wrong in Debug.
@Suite("Three-year timings", .serialized)
struct ThreeYearTimingTests {
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Monday 14 December 2026, 15:30.
    private static let now = date(2026, 12, 14, 15, 30)

    /// Three years of sample history, sorted by start and labelled as the app stores it.
    private static let samples: [ActivityRecord] = CategorizationEngine()
        .contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        .sorted { $0.startDate < $1.startDate }

    private let categories = DefaultCatalog.categories
    private var calendar: Calendar { Self.calendar }

    private func best(_ runs: Int = 5, _ work: () -> Void) -> Duration {
        let clock = ContinuousClock()
        var timings: [Duration] = []
        for _ in 0..<runs { timings.append(clock.measure(work)) }
        return timings.min() ?? .zero
    }

    private func ms(_ duration: Duration) -> String {
        duration.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
    }

    @Test("Analytics, the Overview and the daily metrics over three years")
    func timings() {
        let records = Self.samples
        let threeYears = DateInterval(start: Self.date(2023, 12, 14), end: Self.now)
        var lines = ["\(records.count) records, \(records.filter(FocusEntry.isEntry).count) timer entries"]

        // Analytics tab: the period's insights over the last 1096 days, as the app streams them.
        var insights: AnalyticsInsights?
        let analytics = best {
            var builder = AnalyticsInsights.Builder(query: AnalyticsQuery(period: .last(1096), now: Self.now, calendar: calendar), categories: categories, calendar: calendar)
            for record in records { builder.add(record) }
            insights = builder.finish()
        }
        lines.append("analytics insights: \(ms(analytics))")

        // Analytics tab: every daily metric over the whole history.
        var series = 0
        let daily = best {
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Self.now))!
            var builder = DailyMetricsBuilder(days: DateInterval(start: calendar.startOfDay(for: records[0].startDate), end: end), schedules: [FocusSchedule()], categories: categories, now: Self.now, calendar: calendar)
            for record in records { builder.add(record) }
            series = builder.finish().allSeries().count
        }
        lines.append("daily metrics: \(ms(daily))")

        // Overview: the report over three years (the engine for it and the period before, and the chart's table).
        var report: BriefReport?
        let overview = best {
            report = BriefReport(records: records, categories: categories, period: .custom(from: threeYears.start, to: Self.now, now: Self.now, calendar: calendar), now: Self.now, calendar: calendar)
        }
        lines.append("overview report: \(ms(overview))")

        // Overview: the headline numbers for today.
        var kpis: BriefKPIs?
        let headline = best {
            var builder = BriefKPIs.Builder(period: .today, categories: categories, now: Self.now, calendar: calendar)
            for record in records where record.endDate > builder.readInterval.start && record.startDate < builder.readInterval.end {
                builder.add(record)
            }
            kpis = builder.finish()
        }
        lines.append("overview KPIs today: \(ms(headline))")

        // Entries cut to what their device's apps leave, in one go and streamed.
        var parts = 0
        let batch = best { parts = FocusEntryCoverage.apply(to: records).filter(FocusEntry.isEntry).count }
        var streamed = 0
        let stream = best {
            var coverage = FocusEntryCoverage.Stream()
            var count = 0
            for record in records { coverage.add(record) { _ in count += 1 } }
            coverage.finish { _ in count += 1 }
            streamed = count
        }
        lines.append("coverage: \(parts) entry parts, \(streamed) records out; batch \(ms(batch)), stream \(ms(stream))")

        // One work day of samples, through the Overview's engine.
        let friday = DateInterval(start: Self.date(2026, 12, 11), end: Self.date(2026, 12, 12))
        let day = AnalyticsEngine.compute(records: records, categories: categories, filter: AnalyticsFilter(dateInterval: friday), calendar: calendar)
        lines.append("Fri 11 Dec: focus \(DurationFormatting.compact(day.focusDuration)), screen time \(DurationFormatting.compact(day.deviceSumDuration)), wall clock \(DurationFormatting.compact(day.wallClockDuration)), Mac \(DurationFormatting.compact(day.byDeviceKind.first { $0.kind == .mac }?.duration ?? 0)), deep work \(DurationFormatting.compact(day.deepWorkDuration)), score \(day.focusScore)")

        print("[three-year timings] " + lines.joined(separator: " · "))
        #expect(insights?.apps.isEmpty == false)
        #expect(series == DailyMetric.all.count)
        #expect(report?.isEmpty == false)
        #expect(kpis?.items.isEmpty == false)
        #expect([analytics, daily, overview, headline].allSatisfy { $0 < .seconds(5) })
    }
}
