import Foundation

/// Focus entries: what the focus timer records, one record per stretch of one task (Toggl's time entries).
/// A session (one block of focus) holds one or more entries; switching task mid-session ends one entry and
/// starts the next at the same instant, so a session's entries never overlap and focus time never counts twice.
public enum FocusEntry {
    /// Every entry is a focus record with this bundle ID.
    public static let bundleID = "io.sum.focus"
    /// Shorter entries are dropped when a timer stops, and a task typed within this long relabels the entry.
    public static let minimumLength: TimeInterval = 15
    /// Longest continuous screen-off gap inside a normal (unconfirmed) focus entry that still counts as focus.
    /// Matches the 10-minute idle threshold so brief pauses bridge cleanly while forgotten timers count 0 focus.
    public static let unconfirmedSilenceLimit: TimeInterval = 10 * 60
    /// Legacy entries saved before off-screen tracking keep uncovered gaps up to 2 hours (real reading),
    /// while rejecting multi-hour / overnight dead silence.
    public static let legacySilenceLimit: TimeInterval = 2 * 3600

    public static func isEntry(_ record: ActivityRecord) -> Bool {
        record.isFocusSession && record.bundleID == bundleID
    }

    /// Whether a continuous uncovered (screen-off) slice of `duration` inside `entry` counts as focus time.
    public static func countsUncoveredGap(_ duration: TimeInterval, for entry: ActivityRecord) -> Bool {
        guard duration >= 1 else { return false }
        switch entry.offScreenConfirmed {
        case true?: return true
        case false?: return duration <= unconfirmedSilenceLimit
        case nil: return duration <= legacySilenceLimit
        }
    }

    /// Trimmed and single-spaced; nil when nothing is left.
    public static func cleanTask(_ text: String?) -> String? {
        guard let words = text?.split(whereSeparator: \.isWhitespace), !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }

    /// What to call an entry: its task, or for records from before tasks existed the name they were logged
    /// under, unless that is only the generic "Focus".
    public static func displayTask(of record: ActivityRecord) -> String? {
        if let task = cleanTask(record.taskName) { return task }
        let name = record.appName
        return name.isEmpty || name == "Focus" ? nil : name
    }

    /// Where an entry edited to `proposed` can sit without overlapping `others` (the device's other entries):
    /// its start moves past any entry it starts inside, and its end stops at the next entry's start.
    /// nil when less than `minimumLength` is left.
    public static func fit(
        _ proposed: DateInterval,
        avoiding others: [DateInterval],
        minimumLength: TimeInterval = 1
    ) -> DateInterval? {
        let start = max(proposed.start, others.filter { $0.start <= proposed.start }.map(\.end).max() ?? proposed.start)
        let end = min(proposed.end, others.filter { $0.start >= start }.map(\.start).min() ?? proposed.end)
        guard end.timeIntervalSince(start) >= minimumLength else { return nil }
        return DateInterval(start: start, end: end)
    }
}

/// The entry a running timer is on.
public struct RunningEntry: Codable, Sendable, Hashable {
    public var id: String
    public var start: Date
    public var taskName: String?
    public var projectID: String?
    /// The device the timer was started on. Every device saves the entry as that device's. nil from older versions.
    public var owner: Owner?
    /// The apps and sites it uses for learning, by name (`LearningApps`). nil for none, and from older versions.
    public var learning: [String]?
    /// Whether this entry is intentional off-screen work (reading a book, paper, whiteboard). nil/false = screen work.
    public var offScreen: Bool?

    public struct Owner: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var kind: DeviceKind

        public init(id: String, name: String, kind: DeviceKind) {
            self.id = id
            self.name = name
            self.kind = kind
        }
    }

    public init(id: String = UUID().uuidString, start: Date, taskName: String? = nil, projectID: String? = nil, owner: Owner? = nil, learning: [String]? = nil, offScreen: Bool? = nil) {
        self.learning = LearningApps.clean(learning)
        self.offScreen = offScreen == true ? true : nil
        self.owner = owner
        self.id = id
        self.start = start
        self.taskName = FocusEntry.cleanTask(taskName)
        self.projectID = projectID
    }

    /// Whether it has a task or a project yet.
    public var isLabelled: Bool { taskName != nil || projectID != nil }

    /// What `switchTo` did.
    public enum Switch: Hashable, Sendable {
        /// Same task and project: nothing to do.
        case unchanged
        /// The running entry took the new task and project, from its own start.
        case relabelled
        /// The running entry ended at the switch (the associated entry, with its end) and a new one began there.
        case split(finished: RunningEntry, end: Date)
    }

    /// Moves on to `task` in `projectID` at `date`, without ending the session. An entry with no label yet
    /// (a scheduled block, or a timer started blank) or one shorter than `FocusEntry.minimumLength` is relabelled
    /// rather than split, so naming a running block or fixing a typo never leaves a sliver behind.
    /// `learning` is what the work uses for learning; nil keeps it for the same work and drops it for other work.
    @discardableResult
    public mutating func switchTo(
        task: String?,
        projectID: String?,
        learning: [String]? = nil,
        offScreen: Bool? = nil,
        at date: Date,
        newID: String = UUID().uuidString
    ) -> Switch {
        let task = FocusEntry.cleanTask(task)
        let apps = learning.map { LearningApps.clean($0) }
        let normalizedOff = offScreen.map { $0 ? true : nil }
        let offChanged = offScreen != nil && (offScreen == true) != (self.offScreen == true)
        if task == taskName && projectID == self.projectID && (apps == nil || apps! == self.learning) && !offChanged { return .unchanged }
        let sameWork = task?.lowercased() == taskName?.lowercased() && projectID == self.projectID
        if sameWork || !isLabelled || date.timeIntervalSince(start) < FocusEntry.minimumLength {
            taskName = task
            self.projectID = projectID
            if let apps { self.learning = apps }
            if let normalizedOff { self.offScreen = normalizedOff }
            return .relabelled
        }
        let finished = self
        self = RunningEntry(id: newID, start: max(date, start), taskName: task, projectID: projectID, owner: owner, learning: learning, offScreen: offScreen)
        return .split(finished: finished, end: max(date, finished.start))
    }

    /// The record this entry leaves when it ends at `end`: its owner's, or the given device's when it has none.
    public func record(
        endingAt end: Date,
        deviceID: String,
        deviceName: String,
        deviceKind: DeviceKind,
        categoryID: String,
        appName: String = "Focus",
        offScreenConfirmed: Bool? = nil
    ) -> ActivityRecord {
        let confirmed = offScreenConfirmed ?? (offScreen == true ? true : nil)
        return ActivityRecord(
            id: "focus-\(id)",
            deviceID: owner?.id ?? deviceID,
            deviceName: owner?.name ?? deviceName,
            deviceKind: owner?.kind ?? deviceKind,
            bundleID: FocusEntry.bundleID,
            appName: appName,
            windowTitle: taskName ?? "Focus Session",
            categoryID: categoryID,
            startDate: start,
            endDate: end,
            source: .focusTimer,
            isFocusSession: true,
            taskName: taskName,
            projectID: projectID,
            learning: learning,
            offScreenConfirmed: confirmed
        )
    }
}

// MARK: - The entries list

/// Entries of one day with the same task and project, shown as one row with a count (as Toggl does).
public struct FocusEntryGroup: Identifiable, Sendable, Hashable {
    public var id: String
    public var task: String?
    public var projectID: String?
    /// Newest first.
    public var entries: [ActivityRecord]
    public var duration: TimeInterval

    public var count: Int { entries.count }
    public var latestStart: Date { entries.first?.startDate ?? .distantPast }
}

public struct FocusEntryDay: Identifiable, Sendable, Hashable {
    public var day: Date
    public var duration: TimeInterval
    /// Most recently worked on first.
    public var groups: [FocusEntryGroup]

    public var id: Date { day }
}

public enum FocusEntryList {
    /// Entries by the day they started, newest day first, with repeats of a task and project folded together.
    /// Records that aren't entries, or are under a second long (deleted ones), are left out.
    public static func days(_ records: [ActivityRecord], calendar: Calendar = .current) -> [FocusEntryDay] {
        let entries = records
            .filter { FocusEntry.isEntry($0) && $0.duration >= 1 }
            .sorted { $0.startDate > $1.startDate }
        var dayOrder: [Date] = []
        var byDay: [Date: [ActivityRecord]] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: entry.startDate)
            if byDay[day] == nil { dayOrder.append(day) }
            byDay[day, default: []].append(entry)
        }
        return dayOrder.map { day in
            let dayEntries = byDay[day] ?? []
            var groupOrder: [String] = []
            var groups: [String: FocusEntryGroup] = [:]
            for entry in dayEntries {
                let task = FocusEntry.displayTask(of: entry)
                let key = "\(task?.lowercased() ?? "")\u{1F}\(entry.projectID ?? "")"
                if groups[key] == nil {
                    groupOrder.append(key)
                    groups[key] = FocusEntryGroup(
                        id: "\(Int(day.timeIntervalSince1970))-\(key)",
                        task: task,
                        projectID: entry.projectID,
                        entries: [],
                        duration: 0
                    )
                }
                groups[key]?.entries.append(entry)
                groups[key]?.duration += entry.duration
            }
            let ordered = groupOrder.compactMap { groups[$0] }
            return FocusEntryDay(day: day, duration: ordered.reduce(0) { $0 + $1.duration }, groups: ordered)
        }
    }
}
