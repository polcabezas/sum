import Foundation

/// A focus entry is a label on time, not time of its own. While the timer runs, the tracker goes on recording the
/// apps used (flagged as focus by work-block labelling), and those records carry the time, in their own categories
/// and apps. The entry counts only where no device has another record: the parts of it nobody was at a screen for
/// (reading on paper beside the Mac). Those parts count as the entry's category, on its device.
///
/// Any device, not just the entry's own: the timer is one for all of them, so one started on the iPhone and worked
/// through on the Mac is the Mac's time, and the numbers are the same whichever device an entry was saved under.
///
/// Every sum of time goes through this, so a block covered by apps counts once, not twice. What is about the
/// timer itself keeps the whole entries: focus sessions and the Focus timer metric, the entries list, and
/// project and task stats.
///
/// Where two entries overlap, the one that started first (then the lower ID) keeps the overlap.
public enum FocusEntryCoverage {
    /// An entry cut into parts gives them its ID followed by this and 1, 2, 3…
    public static let partMarker = "#part"

    /// The records with each focus entry replaced by the parts of it that no other record covers,
    /// in time order, where the entry stood. An entry nothing covers stays as it is; a covered one leaves parts
    /// with IDs of their own (see `partMarker`), or nothing. The other records are unchanged, in the same order.
    public static func apply(to records: [ActivityRecord]) -> [ActivityRecord] {
        var indices: [Int] = []
        for (index, record) in records.enumerated() where FocusEntry.isEntry(record) {
            indices.append(index)
        }
        guard !indices.isEmpty else { return records }
        let parts = cut(indices.map { records[$0] }, amid: records)

        var result: [ActivityRecord] = []
        result.reserveCapacity(records.count + parts.reduce(0) { $0 + max(0, $1.count - 1) })
        var next = 0
        for (index, record) in records.enumerated() {
            if next < indices.count && indices[next] == index {
                result += parts[next]
                next += 1
            } else {
                result.append(record)
            }
        }
        return result
    }

    /// A later part of a cut entry: not its first. Counts of sessions count an entry once, by its first part.
    public static func isLaterPart(_ record: ActivityRecord) -> Bool {
        guard FocusEntry.isEntry(record) else { return false }
        // Read from the end, byte by byte: this runs for every record of a breakdown.
        let id = record.id.utf8
        guard let hash = id.lastIndex(of: UInt8(ascii: "#")) else { return false }
        let number = id[id.index(after: hash)...]
        return number.starts(with: partWord) && !number.elementsEqual(firstPart)
    }

    /// The marker's word, and the first part's whole suffix, without the "#".
    private static let partWord = Array(partMarker.utf8.dropFirst())
    private static let firstPart = Array((partMarker + "1").utf8.dropFirst())

    /// Each of `entries` (focus entries, in any order) cut to what the other records leave of it,
    /// in the same order. `others` may hold anything: entries and records nowhere near an entry are passed over,
    /// as are those `counts` leaves out.
    static func cut(
        _ entries: [ActivityRecord],
        amid others: [ActivityRecord],
        counting counts: (ActivityRecord) -> Bool = { _ in true }
    ) -> [[ActivityRecord]] {
        guard !entries.isEmpty else { return [] }
        // Only records over some entry can cover one: look them up in the entries' spans, merged.
        let spans = IntervalMath.merged(entries.map(\.dateInterval))
        func overlapsAnEntry(_ start: Date, _ end: Date) -> Bool {
            var low = 0
            var high = spans.count
            while low < high {
                let mid = (low + high) / 2
                if spans[mid].end <= start { low = mid + 1 } else { high = mid }
            }
            return low < spans.count && spans[low].start < end
        }

        var cover: [DateInterval] = []
        for record in others where record.endDate > record.startDate && !FocusEntry.isEntry(record) {
            guard overlapsAnEntry(record.startDate, record.endDate), counts(record) else { continue }
            cover.append(DateInterval(start: record.startDate, end: record.endDate))
        }
        cover = IntervalMath.merged(cover)

        var parts = [[ActivityRecord]](repeating: [], count: entries.count)
        // Earlier entries all start at or before this one, so what they hold of it runs from its start to their
        // latest end.
        var earlierEnd = Date.distantPast
        for index in entries.indices.sorted(by: { precedes(entries[$0], entries[$1]) }) {
            parts[index] = uncovered(entries[index], after: earlierEnd, cover: cover)
            earlierEnd = max(earlierEnd, entries[index].endDate)
        }
        return parts
    }

    /// The entry that keeps the time where two entries overlap.
    static func precedes(_ a: ActivityRecord, _ b: ActivityRecord) -> Bool {
        a.startDate != b.startDate ? a.startDate < b.startDate : a.id < b.id
    }

    /// What is left of `entry` from `earlier` on, outside `cover` (sorted, not overlapping): the entry itself when
    /// nothing is taken from it.
    static func uncovered(_ entry: ActivityRecord, after earlier: Date, cover: [DateInterval]) -> [ActivityRecord] {
        let start = entry.startDate
        let end = entry.endDate
        var cursor = max(start, earlier)
        guard cursor < end else { return [] }
        // The first span ending after the cursor.
        var index = 0
        var high = cover.count
        while index < high {
            let mid = (index + high) / 2
            if cover[mid].end <= cursor { index = mid + 1 } else { high = mid }
        }
        if cursor == start && (index == cover.count || cover[index].start >= end) {
            return FocusEntry.countsUncoveredGap(end.timeIntervalSince(start), for: entry) ? [entry] : []
        }

        var parts: [ActivityRecord] = []
        func appendPart(_ from: Date, _ to: Date) {
            guard FocusEntry.countsUncoveredGap(to.timeIntervalSince(from), for: entry) else { return }
            let number = parts.count
            var part = entry
            part.id = entry.id + (number < partSuffixes.count ? partSuffixes[number] : "\(partMarker)\(number + 1)")
            part.startDate = from
            part.endDate = to
            parts.append(part)
        }
        while index < cover.count, cover[index].start < end, cursor < end {
            if cover[index].start > cursor { appendPart(cursor, cover[index].start) }
            cursor = max(cursor, cover[index].end)
            index += 1
        }
        if cursor < end { appendPart(cursor, end) }
        return parts
    }

    private static let partSuffixes = (1...64).map { "\(partMarker)\($0)" }
}

// MARK: - Streaming

extension FocusEntryCoverage {
    /// `apply(to:)` for records handed over oldest first (by start), as `SumStore.forEachSession` reads them, with
    /// the output in start order too. An entry can only be cut once every record that might cover it has come, so
    /// from an entry's start until a record starts after its end, what comes is held back. Memory is the records
    /// of the longest entry still open, never the history.
    ///
    ///     if coverage.add(record) { count(record) }
    ///     while let held = coverage.next() { count(held) }
    ///     ...
    ///     coverage.finish()
    ///     while let held = coverage.next() { count(held) }
    public struct Stream: Sendable {
        private struct Span: Sendable {
            var start: Date
            var end: Date
            var id: String
        }

        private struct Cover: Sendable {
            /// The latest end of the other records so far. They all started at or before any entry still to come,
            /// so this is all such an entry needs of them: they cover it from its start to here.
            var latestEnd = -TimeInterval.infinity
            /// Entries pending, and meanwhile what the other records cover, merged, from the first one's start.
            var open = 0
            var cover: [DateInterval] = []
            /// Entries, kept while they can still hold time of a later one.
            var entries: [Span] = []
        }

        // Starts and ends sit beside the records, as seconds: reading them out of a record costs a copy of it.

        /// Entries waiting for the stream to pass their end, in start order.
        private var pending: [ActivityRecord] = []
        private var pendingStarts: [TimeInterval] = []
        private var pendingEnds: [TimeInterval] = []
        private var pendingCounts: [Bool] = []
        /// The earliest end among them.
        private var nextEnd = TimeInterval.infinity
        private var state = Cover()
        /// Records and parts held back, in start order, from `head` on; each is moved out as it goes.
        private var held: [ActivityRecord?] = []
        private var heldStarts: [TimeInterval] = []
        private var heldCounts: [Bool] = []
        private var head = 0
        /// How many of `held` can go: none could be preceded by a part still to come.
        private var ready = 0
        /// The latest start handed over.
        private var position = -TimeInterval.infinity

        public init() {}

        /// Hands over the next record. True when it is to be counted now, as it is (the usual case); false when it
        /// is held back, to come out of `next()` (an entry, as its parts).
        public mutating func add(_ record: ActivityRecord) -> Bool {
            add(record, counts: true)
        }

        /// Hands over the next record along with whether its device is counted (`counts`). Uncounted non-entries still
        /// cover entries and still come out in start order via `nextItem()`, so `FocusAttention` sees every device.
        mutating func add(_ record: ActivityRecord, counts: Bool) -> Bool {
            let start = record.startDate
            let startSeconds = start.timeIntervalSinceReferenceDate
            if startSeconds > position { position = startSeconds }
            if nextEnd <= position { resolve(endingBy: position) }
            let end = record.endDate
            if FocusEntry.isEntry(record) {
                let endSeconds = end.timeIntervalSinceReferenceDate
                pending.append(record)
                pendingStarts.append(startSeconds)
                pendingEnds.append(endSeconds)
                pendingCounts.append(counts)
                nextEnd = min(nextEnd, endSeconds)
                if state.open == 0 {
                    state.cover.removeAll(keepingCapacity: true)
                    if state.latestEnd > startSeconds {
                        state.cover.append(DateInterval(start: start, end: Date(timeIntervalSinceReferenceDate: state.latestEnd)))
                    }
                }
                state.open += 1
                state.entries.append(Span(start: start, end: end, id: record.id))
                release()
                return false
            }
            if end > start {
                let endSeconds = end.timeIntervalSinceReferenceDate
                if endSeconds > state.latestEnd { state.latestEnd = endSeconds }
                if state.open > 0 { addCover(from: start, to: end) }
            }
            if pending.isEmpty && head == held.count { return true }
            held.append(record)
            heldStarts.append(startSeconds)
            heldCounts.append(counts)
            release()
            return false
        }

        /// Hands over a record that isn't to be counted itself (a device filtered out) but still covers entries.
        public mutating func cover(_ record: ActivityRecord) {
            guard !FocusEntry.isEntry(record), record.endDate > record.startDate else { return }
            position = max(position, record.startDate.timeIntervalSinceReferenceDate)
            if nextEnd <= position { resolve(endingBy: position) }
            state.latestEnd = max(state.latestEnd, record.endDate.timeIntervalSinceReferenceDate)
            if state.open > 0 { addCover(from: record.startDate, to: record.endDate) }
            release()
        }

        /// The next record to count, in start order, or nil until more are handed over (or `finish` is called).
        public mutating func next() -> ActivityRecord? {
            while let item = nextItem() {
                if item.counts { return item.record }
            }
            return nil
        }

        /// The next record (counted or uncounted) in start order.
        mutating func nextItem() -> (record: ActivityRecord, counts: Bool)? {
            guard head < ready else {
                if head > 0 && head == held.count {
                    held.removeAll(keepingCapacity: true)
                    heldStarts.removeAll(keepingCapacity: true)
                    heldCounts.removeAll(keepingCapacity: true)
                    head = 0
                    ready = 0
                } else if head >= 1_024 && head * 2 >= held.count {
                    // Entries back to back keep something open for a long while: drop what has gone out.
                    held.removeFirst(head)
                    heldStarts.removeFirst(head)
                    heldCounts.removeFirst(head)
                    ready -= head
                    head = 0
                }
                return nil
            }
            defer { head += 1 }
            guard let record = held[head].take() else { return nil }
            return (record, heldCounts[head])
        }

        /// No more records: every entry still open is cut, and everything held back can come out of `next()`.
        public mutating func finish() {
            resolve(endingBy: .infinity)
            release()
            state = Cover()
            position = -.infinity
        }

        /// Hands over `record` and passes `body` whatever can be counted now, in start order.
        public mutating func add(_ record: ActivityRecord, _ body: (ActivityRecord) throws -> Void) rethrows {
            if add(record) { try body(record) }
            while let next = next() { try body(next) }
        }

        /// Ends the stream, passing `body` everything still held back.
        public mutating func finish(_ body: (ActivityRecord) throws -> Void) rethrows {
            finish()
            while let next = next() { try body(next) }
        }

        // MARK: Internals

        /// Nothing ending before this can cover an entry still open or still to come: the earliest start of a
        /// pending entry (the first, as they come in start order), or the position.
        private var horizon: TimeInterval {
            min(position, pendingStarts.first ?? position)
        }

        private mutating func addCover(from start: Date, to end: Date) {
            let count = state.cover.count
            if count > 0, start <= state.cover[count - 1].end {
                if end > state.cover[count - 1].end { state.cover[count - 1].end = end }
                return
            }
            // Entries overlapping one another for long: now and then, forget what ended before anything still
            // open or to come began.
            if count >= 64 {
                let limit = Date(timeIntervalSinceReferenceDate: horizon)
                state.cover.removeAll { $0.end <= limit }
            }
            state.cover.append(DateInterval(start: start, end: end))
        }

        /// Cuts every pending entry that ends by `limit`: every record that could cover it has come.
        private mutating func resolve(endingBy limit: TimeInterval) {
            var index = 0
            var cut = false
            nextEnd = .infinity
            while index < pending.count {
                guard pendingEnds[index] <= limit else {
                    nextEnd = min(nextEnd, pendingEnds[index])
                    index += 1
                    continue
                }
                let entry = pending.remove(at: index)
                pendingStarts.remove(at: index)
                pendingEnds.remove(at: index)
                let entryCounts = pendingCounts.remove(at: index)
                cut = true
                let start = entry.startDate
                let earlier = state.entries.reduce(Date.distantPast) { latest, span in
                    let before = span.start != start ? span.start < start : span.id < entry.id
                    return before ? max(latest, span.end) : latest
                }
                insert(FocusEntryCoverage.uncovered(entry, after: earlier, cover: state.cover), counts: entryCounts)
                state.open -= 1
                if state.open == 0 { state.cover.removeAll(keepingCapacity: true) }
            }
            guard cut else { return }
            // Spans of entries no longer open stop mattering once nothing still open or to come starts before
            // they end.
            let horizon = Date(timeIntervalSinceReferenceDate: horizon)
            state.entries.removeAll { $0.end <= horizon }
        }

        /// Puts an entry's parts (in start order) among the held records, each after any that start at or before it.
        private mutating func insert(_ parts: [ActivityRecord], counts: Bool) {
            var low = head
            for part in parts {
                let start = part.startDate.timeIntervalSinceReferenceDate
                var high = held.count
                while low < high {
                    let mid = (low + high) / 2
                    if heldStarts[mid] <= start { low = mid + 1 } else { high = mid }
                }
                held.insert(part, at: low)
                heldStarts.insert(start, at: low)
                heldCounts.insert(counts, at: low)
                // The next part starts after this one ends.
                low += 1
            }
        }

        /// Lets out the held records nothing still to come can precede: parts of a pending entry start at or after
        /// the entry, and later records at or after the position.
        private mutating func release() {
            guard !pending.isEmpty else {
                ready = held.count
                return
            }
            let limit = horizon
            var end = max(ready, head)
            while end < heldStarts.count && heldStarts[end] <= limit { end += 1 }
            ready = end
        }
    }
}
