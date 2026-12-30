import Foundation

public enum IntervalMath {
    /// Merges overlapping or adjacent date intervals into a minimal sorted non-overlapping list.
    public static func merged(_ intervals: [DateInterval], tolerance: TimeInterval = 0) -> [DateInterval] {
        let valid = intervals.filter { $0.duration > 0 }
        guard !valid.isEmpty else { return [] }

        let sorted = valid.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }

        var result: [DateInterval] = [sorted[0]]
        for interval in sorted.dropFirst() {
            guard let last = result.last else {
                result.append(interval)
                continue
            }
            if interval.start.timeIntervalSince(last.end) <= tolerance {
                let newEnd = max(last.end, interval.end)
                result[result.count - 1] = DateInterval(start: last.start, end: newEnd)
            } else {
                result.append(interval)
            }
        }
        return result
    }

    /// Total non-overlapping wall-clock duration covered by the given intervals.
    public static func unionDuration(_ intervals: [DateInterval]) -> TimeInterval {
        merged(intervals).reduce(0) { $0 + $1.duration }
    }

    /// Amount of time where multiple intervals overlapped (e.g., phone + Mac used concurrently).
    public static func overlapDuration(_ intervals: [DateInterval]) -> TimeInterval {
        let sum = intervals.reduce(0) { $0 + max(0, $1.duration) }
        return max(0, sum - unionDuration(intervals))
    }

    /// Splits a single record across calendar hour boundaries so hourly charts and heatmaps are exact.
    public static func hourlySlices(
        for record: ActivityRecord,
        calendar: Calendar = .current
    ) -> [(hourStart: Date, duration: TimeInterval)] {
        guard record.endDate > record.startDate else { return [] }
        var slices: [(Date, TimeInterval)] = []
        var cursor = record.startDate

        while cursor < record.endDate {
            let comps = calendar.dateComponents([.year, .month, .day, .hour], from: cursor)
            guard let hourStart = calendar.date(from: comps),
                  let nextHour = calendar.date(byAdding: .hour, value: 1, to: hourStart) else {
                slices.append((cursor, record.endDate.timeIntervalSince(cursor)))
                break
            }
            let sliceEnd = min(record.endDate, nextHour)
            let dur = sliceEnd.timeIntervalSince(cursor)
            if dur > 0 {
                slices.append((hourStart, dur))
            }
            if sliceEnd <= cursor { break }
            cursor = sliceEnd
        }

        return slices
    }

    /// Splits a single record across calendar day boundaries.
    public static func dailySlices(
        for record: ActivityRecord,
        calendar: Calendar = .current
    ) -> [(dayStart: Date, duration: TimeInterval)] {
        guard record.endDate > record.startDate else { return [] }
        var slices: [(Date, TimeInterval)] = []
        var cursor = record.startDate

        while cursor < record.endDate {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                slices.append((dayStart, record.endDate.timeIntervalSince(cursor)))
                break
            }
            let sliceEnd = min(record.endDate, nextDay)
            let dur = sliceEnd.timeIntervalSince(cursor)
            if dur > 0 {
                slices.append((dayStart, dur))
            }
            if sliceEnd <= cursor { break }
            cursor = sliceEnd
        }

        return slices
    }
}

/// The midnights across a range, worked out once, so placing many records into days is a binary search
/// rather than calendar arithmetic per record.
public struct DayBoundaries: Sendable {
    /// The start of each day, then the midnight that ends the last one.
    public let starts: [Date]

    public init(covering interval: DateInterval, calendar: Calendar = .current) {
        var day = calendar.startOfDay(for: interval.start)
        var starts = [day]
        while day < interval.end, let next = calendar.date(byAdding: .day, value: 1, to: day), next > day {
            starts.append(next)
            day = next
        }
        self.starts = starts
    }

    /// Calls `body` with the day index and duration of each part of `start..<end` that falls inside the range.
    public func forEachSlice(from start: Date, to end: Date, _ body: (Int, TimeInterval) -> Void) {
        guard starts.count > 1, end > start else { return }
        // The last day starting at or before `start`.
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= start { low = mid } else { high = mid - 1 }
        }
        var day = low
        var cursor = max(start, starts[0])
        while day < starts.count - 1 && cursor < end {
            let sliceEnd = min(end, starts[day + 1])
            if sliceEnd > cursor { body(day, sliceEnd.timeIntervalSince(cursor)) }
            cursor = sliceEnd
            day += 1
        }
    }
}
