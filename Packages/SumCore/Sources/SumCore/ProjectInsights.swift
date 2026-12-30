import Foundation

/// Where focus time went by project and task over a period: the semantic side of tracking, built only from focus
/// entries (the timer's records), never from app activity, so it runs beside the usual analytics without
/// counting anything twice. Pure and synchronous; callers run it off the main thread.
public struct ProjectInsights: Sendable, Hashable {
    public enum Granularity: String, Sendable, Hashable, CaseIterable {
        case day
        case week
        case month

        var component: Calendar.Component {
            switch self {
            case .day: return .day
            case .week: return .weekOfYear
            case .month: return .month
            }
        }

        /// Days for up to a month, weeks for up to half a year, months beyond.
        public static func automatic(for interval: DateInterval) -> Granularity {
            switch interval.duration / 86_400 {
            case ...31.5: return .day
            case ...184: return .week
            default: return .month
            }
        }
    }

    public struct ProjectTotal: Identifiable, Sendable, Hashable {
        /// nil for time without a project.
        public var projectID: String?
        public var name: String
        public var colorHex: String
        public var duration: TimeInterval
        public var entries: Int
        /// Of all focus time in the period, 0...1.
        public var share: Double

        public var id: String { projectID ?? "" }
        public var averageEntry: TimeInterval { entries > 0 ? duration / Double(entries) : 0 }
    }

    public struct TaskTotal: Identifiable, Sendable, Hashable {
        /// nil for entries without a task.
        public var task: String?
        public var projectID: String?
        public var duration: TimeInterval
        public var entries: Int

        public var id: String { "\(task?.lowercased() ?? "")\u{1F}\(projectID ?? "")" }
        public var averageEntry: TimeInterval { entries > 0 ? duration / Double(entries) : 0 }
    }

    public struct Bucket: Identifiable, Sendable, Hashable {
        public var start: Date
        public var end: Date
        /// Time per project in this bucket; the nil key is time without a project.
        public var byProject: [String?: TimeInterval]

        public var id: Date { start }
        public var total: TimeInterval { byProject.values.reduce(0, +) }
    }

    public var interval: DateInterval
    public var granularity: Granularity
    public var total: TimeInterval
    public var entries: Int
    /// Most time first; time without a project last.
    public var projects: [ProjectTotal]
    /// Most time first.
    public var tasks: [TaskTotal]
    /// Every bucket of the period in order, empty ones included.
    public var buckets: [Bucket]

    public var averageEntry: TimeInterval { entries > 0 ? total / Double(entries) : 0 }
    public var isEmpty: Bool { entries == 0 }

    public static let unknownProjectName = "Unknown project"
    public static let noProjectName = "No project"
    public static let noProjectColorHex = "#A3A3A3"

    /// - Parameters:
    ///   - records: Any records; only focus entries (`FocusEntry.isEntry`) count, cut to `interval`.
    ///   - projects: For names and colours, archived ones included.
    ///   - deviceKinds, deviceIDs: Only these devices, when not empty.
    public static func compute(
        records: [ActivityRecord],
        projects: [ProjectDescriptor],
        interval: DateInterval,
        granularity: Granularity? = nil,
        deviceKinds: Set<DeviceKind> = [],
        deviceIDs: Set<String> = [],
        includeSampleData: Bool = true,
        calendar: Calendar = .current
    ) -> ProjectInsights {
        let granularity = granularity ?? .automatic(for: interval)
        var buckets = makeBuckets(interval: interval, granularity: granularity, calendar: calendar)

        var byProject: [String?: (duration: TimeInterval, entries: Int)] = [:]
        var byTask: [String: TaskTotal] = [:]
        var latestTaskName: [String: Date] = [:]
        var total: TimeInterval = 0
        var entries = 0

        for record in records where FocusEntry.isEntry(record) {
            if !includeSampleData && record.isSampleData { continue }
            if !deviceKinds.isEmpty && !deviceKinds.contains(record.deviceKind) { continue }
            if !deviceIDs.isEmpty && !deviceIDs.contains(record.deviceID) { continue }
            guard let clamped = record.clamped(to: interval), clamped.duration >= 1 else { continue }
            let duration = clamped.duration
            total += duration
            entries += 1
            byProject[record.projectID, default: (0, 0)].duration += duration
            byProject[record.projectID, default: (0, 0)].entries += 1

            let task = FocusEntry.displayTask(of: record)
            let key = "\(task?.lowercased() ?? "")\u{1F}\(record.projectID ?? "")"
            var taskTotal = byTask[key] ?? TaskTotal(task: task, projectID: record.projectID, duration: 0, entries: 0)
            taskTotal.duration += duration
            taskTotal.entries += 1
            if record.startDate > latestTaskName[key, default: .distantPast] {
                latestTaskName[key] = record.startDate
                taskTotal.task = task
            }
            byTask[key] = taskTotal

            spread(clamped, project: record.projectID, over: &buckets)
        }

        let projectByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })
        let projectTotals = byProject.map { id, value -> ProjectTotal in
            let project = id.flatMap { projectByID[$0] }
            return ProjectTotal(
                projectID: id,
                name: id == nil ? noProjectName : (project?.name ?? unknownProjectName),
                colorHex: id == nil ? noProjectColorHex : (project?.colorHex ?? noProjectColorHex),
                duration: value.duration,
                entries: value.entries,
                share: total > 0 ? value.duration / total : 0
            )
        }
        .sorted { a, b in
            if (a.projectID == nil) != (b.projectID == nil) { return b.projectID == nil }
            if a.duration != b.duration { return a.duration > b.duration }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        let taskTotals = byTask.values.sorted { a, b in
            if a.duration != b.duration { return a.duration > b.duration }
            return (a.task ?? "") < (b.task ?? "")
        }

        return ProjectInsights(
            interval: interval,
            granularity: granularity,
            total: total,
            entries: entries,
            projects: projectTotals,
            tasks: taskTotals,
            buckets: buckets
        )
    }

    /// Calendar days, weeks or months covering the interval, the first and last cut to it.
    static func makeBuckets(interval: DateInterval, granularity: Granularity, calendar: Calendar) -> [Bucket] {
        var buckets: [Bucket] = []
        var cursor = calendar.dateInterval(of: granularity.component, for: interval.start)?.start ?? interval.start
        while cursor < interval.end, buckets.count < 5_000 {
            guard let next = calendar.date(byAdding: granularity.component, value: 1, to: cursor), next > cursor else { break }
            let start = max(cursor, interval.start)
            let end = min(next, interval.end)
            if end > start { buckets.append(Bucket(start: start, end: end, byProject: [:])) }
            cursor = next
        }
        return buckets
    }

    /// Adds an entry's time to every bucket it runs through.
    private static func spread(_ record: ActivityRecord, project: String?, over buckets: inout [Bucket]) {
        // First bucket that ends after the entry starts (binary search).
        var low = 0
        var high = buckets.count
        while low < high {
            let mid = (low + high) / 2
            if buckets[mid].end <= record.startDate { low = mid + 1 } else { high = mid }
        }
        var index = low
        while index < buckets.count, buckets[index].start < record.endDate {
            let overlap = min(buckets[index].end, record.endDate).timeIntervalSince(max(buckets[index].start, record.startDate))
            if overlap > 0 { buckets[index].byProject[project, default: 0] += overlap }
            index += 1
        }
    }
}
