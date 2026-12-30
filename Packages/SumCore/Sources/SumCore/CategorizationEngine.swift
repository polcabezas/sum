import Foundation

public struct CategorizationEngine: Sendable {
    public let rules: [CategorizationRuleDescriptor]
    public let fallbackCategoryID: String
    public let distractionCategoryID: String
    private let kindByCategoryID: [String: CategoryKind]

    public init(
        rules: [CategorizationRuleDescriptor] = DefaultCatalog.rules,
        categories: [CategoryDescriptor] = DefaultCatalog.categories,
        fallbackCategoryID: String = DefaultCatalog.uncategorizedID,
        distractionCategoryID: String = DefaultCatalog.distractionID
    ) {
        self.kindByCategoryID = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        self.distractionCategoryID = distractionCategoryID
        self.rules = rules
            .filter(\.isEnabled)
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                return lhs.id < rhs.id
            }
        self.fallbackCategoryID = fallbackCategoryID
    }

    /// Labels an activity by its rules, then by context: inside a work block, Leisure becomes
    /// Distraction on every device.
    public func categorize(
        bundleID: String,
        appName: String,
        windowTitle: String? = nil,
        domain: String? = nil,
        inWorkBlock: Bool = false
    ) -> String {
        let resolvedDomain = domain ?? DomainExtractor.inferDomain(urlString: nil, windowTitle: windowTitle)
        var categoryID = fallbackCategoryID
        for rule in rules {
            if matches(rule: rule, bundleID: bundleID, appName: appName, windowTitle: windowTitle, domain: resolvedDomain) {
                categoryID = rule.categoryID
                break
            }
        }
        return contextual(categoryID, inWorkBlock: inWorkBlock)
    }

    /// The context step alone: Leisure inside a work block is Distraction, on any device. Rest isn't (music can play
    /// behind real work).
    public func contextual(_ categoryID: String, inWorkBlock: Bool) -> String {
        if inWorkBlock, categoryID != DefaultCatalog.breakID, kindByCategoryID[categoryID] == .leisure {
            return distractionCategoryID
        }
        return categoryID
    }

    /// Up to this long in front, a music app is picking a song: Rest, which costs nothing and breaks nothing. Longer is
    /// browsing it, entertainment like any other.
    public static let musicLimit: TimeInterval = 2 * 60

    /// The category once it's known how long the visit took, which music depends on.
    public func settled(_ categoryID: String, lasting duration: TimeInterval, inWorkBlock: Bool) -> String {
        guard categoryID == DefaultCatalog.breakID, duration > Self.musicLimit else { return categoryID }
        return contextual(DefaultCatalog.entertainmentID, inWorkBlock: inWorkBlock)
    }

    /// `workBlocks` are the intervals of focus sessions (any device); a record is inside one when its midpoint is.
    public func categorize(_ record: ActivityRecord, workBlocks: [DateInterval] = []) -> String {
        categorize(record, inWorkBlock: workBlocks.contains { $0.contains(record.midpoint) })
    }

    /// The same, with the blocks indexed for many records at once.
    public func categorize(_ record: ActivityRecord, in blocks: WorkBlocks) -> String {
        categorize(record, inWorkBlock: blocks.contains(record.midpoint))
    }

    /// The context step alone for a batch: Leisure whose midpoint falls in any work block among the records becomes
    /// Distraction, and long music entertainment.
    public func contextualized(_ records: [ActivityRecord]) -> [ActivityRecord] {
        let blocks = WorkBlocks(records: records)
        return records.map { record in
            guard !record.keepsItsLabel else { return record }
            var copy = record
            let inBlock = blocks.contains(record.midpoint)
            copy.categoryID = settled(contextual(record.categoryID, inWorkBlock: inBlock), lasting: record.duration, inWorkBlock: inBlock)
            return copy
        }
    }

    private static let shortcutPrefix = "shortcut."

    /// The ID an app timed by Shortcuts goes by, where only its name is known.
    public static func shortcutBundleID(_ appName: String) -> String {
        shortcutPrefix + ScreenAppNames.clean(appName).lowercased().replacingOccurrences(of: " ", with: ".")
    }

    private func categorize(_ record: ActivityRecord, inWorkBlock: Bool) -> String {
        guard !record.keepsItsLabel else { return record.categoryID }
        let categoryID = categorize(
            bundleID: record.bundleID,
            appName: record.appName,
            windowTitle: record.windowTitle,
            domain: record.domain,
            inWorkBlock: inWorkBlock
        )
        return settled(categoryID, lasting: record.duration, inWorkBlock: inWorkBlock)
    }

    public func matchingCount(
        for rule: CategorizationRuleDescriptor,
        in records: [ActivityRecord]
    ) -> Int {
        records.reduce(into: 0) { count, record in
            if matches(
                rule: rule,
                bundleID: record.bundleID,
                appName: record.appName,
                windowTitle: record.windowTitle,
                domain: record.domain
            ) {
                count += 1
            }
        }
    }

    public func matches(
        rule: CategorizationRuleDescriptor,
        bundleID: String,
        appName: String,
        windowTitle: String?,
        domain: String?
    ) -> Bool {
        let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !pattern.isEmpty else { return false }

        let targetRaw: String?
        switch rule.field {
        case .bundleID:
            // Rules made for an app timed by Shortcuts ("shortcut.yazio") know it by name: the same app in Apple's
            // log has its real ID.
            targetRaw = pattern.hasPrefix(Self.shortcutPrefix) ? Self.shortcutBundleID(appName) : bundleID
        case .appName:
            targetRaw = appName
        case .domain:
            targetRaw = domain
        case .windowTitle:
            targetRaw = windowTitle
        }

        guard let target = targetRaw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !target.isEmpty else {
            return false
        }

        switch rule.matchType {
        case .exact:
            return target == pattern
        case .contains:
            return target.contains(pattern)
        case .prefix:
            return target.hasPrefix(pattern)
        case .suffix:
            return target.hasSuffix(pattern)
        }
    }
}

/// Work blocks merged and sorted, so "is this moment inside one?" is a binary search, not a scan of every block.
public struct WorkBlocks: Sendable, Hashable {
    private let intervals: [DateInterval]
    /// The entries that use an app for learning: few, so a look along them will do.
    private let learning: [EntrySpan]

    public init(_ intervals: [DateInterval]) {
        self.intervals = IntervalMath.merged(intervals)
        learning = []
    }

    public init(entries: [EntrySpan]) {
        intervals = IntervalMath.merged(entries.map(\.interval))
        learning = entries.filter { !$0.learning.isEmpty && $0.interval.duration > 0 }.sorted { $0.interval.start < $1.interval.start }
    }

    /// Whether an entry running at `date` uses the app or site with this key for learning (see `LearningApps`).
    public func isLearning(_ key: String, at date: Date) -> Bool {
        learning.contains { $0.interval.start <= date && date <= $0.interval.end && $0.learning.contains(key) }
    }

    /// The blocks of the work-block records (focus sessions that are not breaks, on any device).
    public init(records: [ActivityRecord]) {
        self.init(records.filter(\.isWorkBlock).map(\.dateInterval))
    }

    public func contains(_ date: Date) -> Bool {
        var low = 0
        var high = intervals.count
        while low < high {
            let mid = (low + high) / 2
            if intervals[mid].end < date { low = mid + 1 } else { high = mid }
        }
        return low < intervals.count && intervals[low].start <= date
    }

    /// Where blocks begin or end strictly between two moments, in order, to the second as sessions are kept.
    func edges(from start: Date, to end: Date) -> [Date] {
        Set((intervals + learning.map(\.interval)).filter { $0.end > start && $0.start < end }
            .flatMap { [$0.start.wholeSecond, $0.end.wholeSecond] }
            .filter { $0 > start && $0 < end })
            .sorted()
    }
}

extension ActivityRecord {
    var midpoint: Date { startDate.addingTimeInterval(endDate.timeIntervalSince(startDate) / 2) }

    /// The focus timer's own records (breaks too) and anything the person labelled or logged keep the category they
    /// were given. Apps used during an entry don't: new rules reach them too.
    public var keepsItsLabel: Bool {
        labelledByHand == true || source == .focusTimer || source == .manual || FocusEntry.isEntry(self) || (isFocusSession && !isWorkBlock)
    }
}
