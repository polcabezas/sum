import Foundation
import SwiftData
import SumCore

/// Recent days' sessions, kept in memory as records, so a page that reloads (new activity, coming back to a
/// tab, stepping to the week before) reads from the store only the days that changed since: usually just today.
///
/// Bounded: at most `limit` days, the least recently used going first, and all of it let go after a few
/// minutes unused, so a closed window costs nothing.
actor SessionDayCache {
    static let shared = SessionDayCache()

    /// Two months and a little: a month on the Timeline with the month before it, or the Overview's 30-day
    /// normal range with the week shown.
    static let limit = 70
    static let lifetime: Duration = .seconds(300)

    private struct Day {
        var records: [ActivityRecord]
        /// `SumStore.lastMutationAt` when the day was read: a change logged after it means the day is out of date.
        var stamp: Date
        var used: UInt64
    }

    private var days: [Date: Day] = [:]
    private var clock: UInt64 = 0
    private var expiry: Task<Void, Never>?

    /// Every session overlapping `interval`, each once, oldest first. Days not kept, or changed since they were
    /// read (as `log` tells), are read in one pass over the store.
    func records(
        in interval: DateInterval,
        container: ModelContainer,
        log: StoreChangeLog,
        stamp: Date,
        calendar: Calendar = .current
    ) throws -> [ActivityRecord] {
        let starts = Self.dayStarts(covering: interval, calendar: calendar)
        clock &+= 1
        var missing: [Date] = []
        for day in starts {
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            if let kept = days[day], !log.changed(since: kept.stamp, overlapping: DateInterval(start: day, end: next)) {
                days[day]?.used = clock
            } else {
                missing.append(day)
            }
        }
        if let first = missing.first, let last = missing.last {
            try read(from: first, through: last, only: Set(missing), container: container, stamp: stamp, calendar: calendar)
        }

        var seen: Set<String> = []
        var records: [ActivityRecord] = []
        for day in starts {
            for record in days[day]?.records ?? [] where record.endDate > interval.start && record.startDate < interval.end {
                if seen.insert(record.id).inserted { records.append(record) }
            }
        }
        records.sort { ($0.startDate, $0.id) < ($1.startDate, $1.id) }
        evict(keeping: Set(starts))
        scheduleExpiry()
        return records
    }

    /// Lets go of everything, e.g. when the store is replaced.
    func clear() {
        days = [:]
        expiry?.cancel()
        expiry = nil
    }

    // MARK: - Reading

    private func read(from first: Date, through last: Date, only wanted: Set<Date>, container: ModelContainer, stamp: Date, calendar: Calendar) throws {
        let start = first
        let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
        var fetched: [Date: [ActivityRecord]] = Dictionary(uniqueKeysWithValues: wanted.map { ($0, []) })
        let wantSample = DemoMode.isEnabled
        let predicate = #Predicate<ActivitySessionModel> { $0.startDate < end && $0.endDate > start && $0.isSampleData == wantSample }
        try SumStore.forEachSession(in: container, matching: predicate) { session in
            let record = session.toRecord()
            // Into every wanted day it touches: a session across midnight belongs to both.
            var day = max(calendar.startOfDay(for: record.startDate), start)
            let stop = min(max(record.endDate, record.startDate.addingTimeInterval(1)), end)
            while day < stop {
                fetched[day]?.append(record)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        try Task.checkCancellation()
        for (day, records) in fetched {
            days[day] = Day(records: records, stamp: stamp, used: clock)
        }
    }

    private func evict(keeping current: Set<Date>) {
        guard days.count > Self.limit else { return }
        let doomed = days
            .filter { !current.contains($0.key) }
            .sorted { $0.value.used < $1.value.used }
            .prefix(days.count - Self.limit)
        for (day, _) in doomed { days[day] = nil }
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: Self.lifetime)
            guard !Task.isCancelled else { return }
            await self?.clear()
        }
    }

    static func dayStarts(covering interval: DateInterval, calendar: Calendar) -> [Date] {
        var starts: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end || starts.isEmpty {
            starts.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        return starts
    }
}

extension SumStore {
    /// Sessions overlapping `interval`, from the day cache where it can, off the main thread.
    func cachedRecords(in interval: DateInterval) async throws -> [ActivityRecord] {
        let container = container
        let log = changeLog
        let stamp = lastMutationAt
        return try await SessionDayCache.shared.records(in: interval, container: container, log: log, stamp: stamp)
    }
}
