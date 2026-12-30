import Foundation

// MARK: - Analytics Output Types

public struct FocusBlock: Sendable, Hashable, Identifiable {
    public var id: String { "\(startDate.timeIntervalSince1970)-\(endDate.timeIntervalSince1970)" }
    public var startDate: Date
    public var endDate: Date
    public var primaryCategoryID: String
    public var primaryAppName: String
    public var deviceKinds: [DeviceKind]

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public init(
        startDate: Date,
        endDate: Date,
        primaryCategoryID: String,
        primaryAppName: String,
        deviceKinds: [DeviceKind]
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.primaryCategoryID = primaryCategoryID
        self.primaryAppName = primaryAppName
        self.deviceKinds = deviceKinds
    }
}

public struct DeviceBreakdown: Sendable, Hashable, Identifiable {
    public var id: String { deviceID }
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: DeviceKind
    public var duration: TimeInterval
    public var share: Double
    public var focusDuration: TimeInterval
    public var distractionDuration: TimeInterval
    public var sessionCount: Int
    public var topAppName: String?
    public var lastSeen: Date

    public var focusRatio: Double {
        duration > 0 ? focusDuration / duration : 0
    }
}

public struct DeviceKindBreakdown: Sendable, Hashable, Identifiable {
    public var id: DeviceKind { kind }
    public var kind: DeviceKind
    public var duration: TimeInterval
    public var share: Double
    public var focusDuration: TimeInterval
    public var sessionCount: Int
    public var uniqueAppsCount: Int
    public var topAppName: String?
}

public struct CategoryBreakdown: Sendable, Hashable, Identifiable {
    public var id: String { category.id }
    public var category: CategoryDescriptor
    public var duration: TimeInterval
    public var share: Double
    public var sessionCount: Int
    public var byDeviceKind: [DeviceKind: TimeInterval]
}

public struct AppBreakdown: Sendable, Hashable, Identifiable {
    public var id: String { "\(isWebsite ? "web" : "app")|\(appName.lowercased())|\(bundleID.lowercased())" }
    public var appName: String
    public var bundleID: String
    public var domain: String?
    public var isWebsite: Bool
    public var category: CategoryDescriptor
    public var duration: TimeInterval
    public var share: Double
    public var sessionCount: Int
    public var averageSessionDuration: TimeInterval
    public var byDeviceKind: [DeviceKind: TimeInterval]
    public var totalPickups: Int
    public var totalNotifications: Int

    public var deviceKinds: [DeviceKind] {
        byDeviceKind
            .filter { $0.value > 0 }
            .keys
            .sorted { $0.sortOrder < $1.sortOrder }
    }
}

public struct DomainBreakdown: Sendable, Hashable, Identifiable {
    public var id: String { domain }
    public var domain: String
    public var category: CategoryDescriptor
    public var duration: TimeInterval
    public var share: Double
    public var sessionCount: Int
    public var byDeviceKind: [DeviceKind: TimeInterval]
}

public enum TimeGranularity: String, Sendable, Hashable {
    case hourly
    case daily
    case weekly
    case monthly
    case yearly
}

public struct TimeBucket: Sendable, Hashable, Identifiable {
    public var id: Date { startDate }
    public var startDate: Date
    public var endDate: Date
    public var label: String
    public var totalDuration: TimeInterval
    public var byCategoryKind: [CategoryKind: TimeInterval]
    public var byDeviceKind: [DeviceKind: TimeInterval]

    public var focusDuration: TimeInterval { (byCategoryKind[.work] ?? 0) + (byCategoryKind[.learning] ?? 0) }
    public var workDuration: TimeInterval { byCategoryKind[.work] ?? 0 }
    public var learningDuration: TimeInterval { byCategoryKind[.learning] ?? 0 }
    public var neutralDuration: TimeInterval { byCategoryKind[.neutral] ?? 0 }
    public var distractionDuration: TimeInterval { byCategoryKind[.distraction] ?? 0 }
    public var leisureDuration: TimeInterval { byCategoryKind[.leisure] ?? 0 }
}

public struct HeatmapCell: Sendable, Hashable, Identifiable {
    public var id: String { "\(weekday)-\(hour)" }
    /// 1 = Monday ... 7 = Sunday (ISO weekday ordering for clean visual layout)
    public var weekday: Int
    public var weekdayShort: String
    public var hour: Int
    public var totalDuration: TimeInterval
    public var focusDuration: TimeInterval

    public var focusRatio: Double {
        totalDuration > 0 ? focusDuration / totalDuration : 0
    }
}

public struct HourlyFocusPoint: Sendable, Hashable, Identifiable {
    public var id: Int { hour }
    public var hour: Int
    public var totalDuration: TimeInterval
    public var focusDuration: TimeInterval
    public var distractionDuration: TimeInterval

    public var focusRatio: Double {
        totalDuration > 0 ? focusDuration / totalDuration : 0
    }
}

public struct DurationHistogramBucket: Sendable, Hashable, Identifiable {
    public var id: Int { order }
    public var order: Int
    public var label: String
    public var sessionCount: Int
    public var totalDuration: TimeInterval
}

public enum InsightTone: String, Sendable, Hashable {
    case positive
    case neutral
    case warning
}

public struct ProductivityInsight: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var symbol: String
    public var tone: InsightTone
    public var metricHighlight: String?

    public init(
        id: String,
        title: String,
        detail: String,
        symbol: String,
        tone: InsightTone,
        metricHighlight: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
        self.metricHighlight = metricHighlight
    }
}

public struct AnalyticsSnapshot: Sendable {
    public var filter: AnalyticsFilter
    /// The records counted, oldest first: clamped to the period, filtered, and with each focus entry cut to the
    /// parts its device's other records leave (`FocusEntryCoverage`).
    public var filteredRecords: [ActivityRecord]
    public var wallClockDuration: TimeInterval
    public var deviceSumDuration: TimeInterval
    public var overlapDuration: TimeInterval
    public var focusDuration: TimeInterval
    public var learningDuration: TimeInterval
    public var neutralDuration: TimeInterval
    public var distractionDuration: TimeInterval
    public var leisureDuration: TimeInterval
    public var focusPercentage: Double
    /// The period's focus score (`periodScore`), or 0 when it has none.
    public var focusScore: Int { score.map { Int($0.rounded()) } ?? 0 }
    /// The average of the period's scored days; nil when no day has a score.
    public var score: Double? { dayScores.periodScore }
    public var dayScores: [FocusDayScore]
    /// The period's time as the score counts it: each minute once over all devices.
    public var attention: FocusDay
    public var deepWorkBlocks: [FocusBlock]
    public var deepWorkDuration: TimeInterval
    public var longestFocusStreak: TimeInterval
    public var contextSwitches: Int
    public var contextSwitchesPerHour: Double
    public var averageSessionDuration: TimeInterval
    public var byDevice: [DeviceBreakdown]
    public var byDeviceKind: [DeviceKindBreakdown]
    public var byCategory: [CategoryBreakdown]
    public var byApp: [AppBreakdown]
    /// Combined Rize-style ranking where browser sessions with a known domain break out into first-class website rows with favicons alongside native apps.
    public var byAppAndSite: [AppBreakdown]
    public var byDomain: [DomainBreakdown]
    public var granularity: TimeGranularity
    public var timeSeries: [TimeBucket]
    public var heatmap: [HeatmapCell]
    public var hourlyProfile: [HourlyFocusPoint]
    public var sessionHistogram: [DurationHistogramBucket]
    public var insights: [ProductivityInsight]

    public var isEmpty: Bool { filteredRecords.isEmpty }
}

// MARK: - Analytics Engine

public enum AnalyticsEngine {
    /// Minimum contiguous focus duration to qualify as a Deep Work block (20 minutes, matching Rize's deep work model).
    public static let deepWorkMinimumDuration: TimeInterval = 20 * 60
    /// Micro-interruption bridge tolerance when stitching adjacent focus sessions (45 seconds).
    public static let focusBridgeTolerance: TimeInterval = 45

    public static func compute(
        records: [ActivityRecord],
        categories: [CategoryDescriptor],
        filter: AnalyticsFilter,
        goals: FocusGoals = .standard,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> AnalyticsSnapshot {
        let categoryMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let fallbackCategory = categoryMap[DefaultCatalog.uncategorizedID]
            ?? CategoryDescriptor(
                id: DefaultCatalog.uncategorizedID,
                name: "Uncategorized",
                symbol: "questionmark.circle",
                colorHex: "#808080",
                kind: .neutral,
                sortOrder: 99,
                isSystem: true
            )

        func category(for id: String) -> CategoryDescriptor {
            categoryMap[id] ?? fallbackCategory
        }

        let trimmedQuery = filter.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // When the period is still running (e.g. Today), never count future-dated time past `now`.
        let effectiveEnd = (filter.dateInterval.start <= now && now < filter.dateInterval.end)
            ? min(filter.dateInterval.end, now)
            : filter.dateInterval.end
        let activeInterval = DateInterval(start: filter.dateInterval.start, end: max(filter.dateInterval.start, effectiveEnd))

        func clampNow(_ record: ActivityRecord) -> ActivityRecord? {
            guard effectiveEnd < filter.dateInterval.end else { return record }
            guard record.startDate < effectiveEnd else { return nil }
            if record.endDate <= effectiveEnd { return record }
            var copy = record
            copy.endDate = effectiveEnd
            return copy
        }

        // 1. Filter & clamp records to dateInterval. Focus entries count only where no device has another
        //    record (the apps under a block carry its time): they are cut to those parts first.
        func kept(_ record: ActivityRecord) -> ActivityRecord? {
            guard let clamped = record.clamped(to: activeInterval) else { return nil }
            guard clamped.duration >= 1 else { return nil }

            if !filter.deviceKinds.isEmpty && !filter.deviceKinds.contains(clamped.deviceKind) {
                return nil
            }
            if !filter.deviceIDs.isEmpty && !filter.deviceIDs.contains(clamped.deviceID) {
                return nil
            }
            if !filter.categoryIDs.isEmpty && !filter.categoryIDs.contains(clamped.categoryID) {
                return nil
            }
            let cat = category(for: clamped.categoryID)
            if !filter.categoryKinds.isEmpty && !filter.categoryKinds.contains(cat.kind) {
                return nil
            }
            if !trimmedQuery.isEmpty {
                let haystacks = [
                    clamped.appName.lowercased(),
                    clamped.bundleID.lowercased(),
                    clamped.domain?.lowercased() ?? "",
                    clamped.windowTitle?.lowercased() ?? "",
                    clamped.deviceName.lowercased(),
                    cat.name.lowercased()
                ]
                guard haystacks.contains(where: { $0.contains(trimmedQuery) }) else { return nil }
            }
            return clamped
        }
        var filtered: [ActivityRecord] = []
        var entries: [ActivityRecord] = []
        var cappedRecords: [ActivityRecord] = []
        cappedRecords.reserveCapacity(records.count)
        for raw in records where filter.includeSampleData || !raw.isSampleData {
            guard let record = clampNow(raw) else { continue }
            cappedRecords.append(record)
            if FocusEntry.isEntry(record) {
                if record.endDate > activeInterval.start && record.startDate < activeInterval.end { entries.append(record) }
            } else if let record = kept(record) {
                filtered.append(record)
            }
        }
        var entryParts: [ActivityRecord] = []
        if !entries.isEmpty {
            let parts = FocusEntryCoverage.cut(entries, amid: cappedRecords)
            for part in parts.joined() {
                entryParts.append(part)
                if let part = kept(part) { filtered.append(part) }
            }
        }
        // By ID where two start together, so every device counts them in the same order.
        filtered.sort { ($0.startDate, $0.id) < ($1.startDate, $1.id) }

        // 2. Wall-clock union vs device-sum totals
        let allIntervals = filtered.map(\.dateInterval)
        let wallClockDuration = IntervalMath.unionDuration(allIntervals)
        let deviceSumDuration = filtered.reduce(0) { $0 + $1.duration }
        let overlapDuration = max(0, deviceSumDuration - wallClockDuration)

        // 3. Kind totals (device-sum basis so category percentages sum cleanly to 100%)
        var focusDuration: TimeInterval = 0
        var learningDuration: TimeInterval = 0
        var neutralDuration: TimeInterval = 0
        var distractionDuration: TimeInterval = 0
        var leisureDuration: TimeInterval = 0

        for r in filtered {
            let cat = category(for: r.categoryID)
            switch cat.kind {
            case .work: focusDuration += r.duration
            case .learning: focusDuration += r.duration; learningDuration += r.duration
            case .neutral: neutralDuration += r.duration
            case .distraction: distractionDuration += r.duration
            case .leisure: leisureDuration += r.duration
            }
        }

        // Leisure is chosen rest, so it does not dilute the focus share.
        let workDenominator = max(1, deviceSumDuration - leisureDuration)
        let focusPercentage = deviceSumDuration > 0 ? min(100, (focusDuration / workDenominator) * 100) : 0

        // 4. The focus score's view of the time, its deep stretches and the longest
        var attentionPass = FocusAttention(interval: filter.dateInterval, categories: categories, calendar: calendar)
        for entry in entries.sorted(by: { ($0.startDate, $0.id) < ($1.startDate, $1.id) }) {
            attentionPass.addEntryContext(from: entry.startDate, to: entry.endDate)
        }
        let nonEntries = cappedRecords.filter { !FocusEntry.isEntry($0) && $0.startDate < activeInterval.end && $0.endDate > activeInterval.start }
        let inOrder = (nonEntries + entryParts.filter { $0.startDate < activeInterval.end && $0.endDate > activeInterval.start })
            .sorted { ($0.startDate, $0.id) < ($1.startDate, $1.id) }
        for record in inOrder {
            let counts = (filter.deviceKinds.isEmpty || filter.deviceKinds.contains(record.deviceKind))
                && (filter.deviceIDs.isEmpty || filter.deviceIDs.contains(record.deviceID))
            attentionPass.add(record, counts: counts)
        }
        attentionPass.finish()
        let dayScores = attentionPass.scores(goals: goals, now: now, calendar: calendar)
        let attention = attentionPass.days.reduce(FocusDay(), +)
        let deepWorkBlocks = focusBlocks(attentionPass.stretches.filter(\.isDeep), records: filtered, categoryLookup: category)
        let deepWorkDuration = attention.deep
        let longestFocusStreak = attention.longest

        // 5. Context Switches (transitions between distinct apps/domains within 10 minutes on same device)
        let contextSwitches = computeContextSwitches(records: filtered)
        let activeHours = max(0.25, wallClockDuration / 3600.0)
        let contextSwitchesPerHour = wallClockDuration > 0 ? Double(contextSwitches) / activeHours : 0
        let sessions = sessionCount(filtered)
        let averageSessionDuration = sessions == 0 ? 0 : deviceSumDuration / Double(sessions)

        // 6. Device Breakdowns (Individual & By Kind)
        let byDevice = computeDeviceBreakdowns(records: filtered, totalSum: deviceSumDuration, categoryLookup: category)
        let byDeviceKind = computeDeviceKindBreakdowns(records: filtered, totalSum: deviceSumDuration, categoryLookup: category)

        // 7. Category Breakdown
        let byCategory = computeCategoryBreakdowns(records: filtered, totalSum: deviceSumDuration, categoryLookup: category)

        // 8. App, Combined Apps+Sites, & Domain Breakdowns
        let byApp = computeAppBreakdowns(records: filtered, totalSum: deviceSumDuration, splitWebsites: false, categoryLookup: category)
        let byAppAndSite = computeAppBreakdowns(records: filtered, totalSum: deviceSumDuration, splitWebsites: true, categoryLookup: category)
        let byDomain = computeDomainBreakdowns(records: filtered, totalSum: deviceSumDuration, categoryLookup: category)

        // 9. Time Series (adaptive granularity)
        let spanDays = max(1, Int(ceil(filter.dateInterval.duration / 86_400)))
        let granularity: TimeGranularity
        if spanDays <= 1 {
            granularity = .hourly
        } else if spanDays <= 45 {
            granularity = .daily
        } else {
            granularity = .weekly
        }
        // Midnights across the period, worked out once for the time series and the heatmap.
        let days = DayBoundaries(covering: filter.dateInterval, calendar: calendar)
        let timeSeries = computeTimeSeries(
            records: filtered,
            interval: filter.dateInterval,
            days: days,
            granularity: granularity,
            categoryLookup: category,
            calendar: calendar
        )

        // 10. 7x24 Heatmap & Hourly Focus Profile
        let (heatmap, hourlyProfile) = computeHeatmapAndHourlyProfile(
            records: filtered,
            days: days,
            categoryLookup: category,
            calendar: calendar
        )

        // 11. Session Length Histogram
        let sessionHistogram = computeSessionHistogram(records: filtered)

        // 12. Insights
        let insights = generateInsights(
            records: filtered,
            wallClockDuration: wallClockDuration,
            deviceSumDuration: deviceSumDuration,
            overlapDuration: overlapDuration,
            focusDuration: focusDuration,
            distractionDuration: distractionDuration,
            attention: attention,
            deepWorkBlocks: deepWorkBlocks,
            longestFocusStreak: longestFocusStreak,
            switchesPerHour: contextSwitchesPerHour,
            byDeviceKind: byDeviceKind,
            byCategory: byCategory,
            byApp: byApp,
            hourlyProfile: hourlyProfile
        )

        return AnalyticsSnapshot(
            filter: filter,
            filteredRecords: filtered,
            wallClockDuration: wallClockDuration,
            deviceSumDuration: deviceSumDuration,
            overlapDuration: overlapDuration,
            focusDuration: focusDuration,
            learningDuration: learningDuration,
            neutralDuration: neutralDuration,
            distractionDuration: distractionDuration,
            leisureDuration: leisureDuration,
            focusPercentage: focusPercentage,
            dayScores: dayScores,
            attention: attention,
            deepWorkBlocks: deepWorkBlocks,
            deepWorkDuration: deepWorkDuration,
            longestFocusStreak: longestFocusStreak,
            contextSwitches: contextSwitches,
            contextSwitchesPerHour: contextSwitchesPerHour,
            averageSessionDuration: averageSessionDuration,
            byDevice: byDevice,
            byDeviceKind: byDeviceKind,
            byCategory: byCategory,
            byApp: byApp,
            byAppAndSite: byAppAndSite,
            byDomain: byDomain,
            granularity: granularity,
            timeSeries: timeSeries,
            heatmap: heatmap,
            hourlyProfile: hourlyProfile,
            sessionHistogram: sessionHistogram,
            insights: insights
        )
    }

    // MARK: - Sub-Computations

    /// Each deep stretch with the category and app it spent the most time in, and the devices used.
    private static func focusBlocks(
        _ stretches: [FocusStretch],
        records: [ActivityRecord],
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [FocusBlock] {
        guard !stretches.isEmpty else { return [] }
        var categories = [[String: TimeInterval]](repeating: [:], count: stretches.count)
        var apps = categories
        var devices = [Set<DeviceKind>](repeating: [], count: stretches.count)
        var first = 0
        // Both come in start order, so a record only meets the stretches from `first` on.
        for record in records where categoryLookup(record.categoryID).kind.isProductive {
            let start = record.startDate.timeIntervalSinceReferenceDate
            let end = record.endDate.timeIntervalSinceReferenceDate
            while first < stretches.count, stretches[first].end <= start { first += 1 }
            var index = first
            while index < stretches.count, stretches[index].start < end {
                let seconds = min(end, stretches[index].end) - max(start, stretches[index].start)
                if seconds > 0 {
                    categories[index][record.categoryID, default: 0] += seconds
                    apps[index][record.appName, default: 0] += seconds
                    devices[index].insert(record.deviceKind)
                }
                index += 1
            }
        }
        func top(_ totals: [String: TimeInterval]) -> String? {
            totals.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        return stretches.indices.map { index in
            FocusBlock(
                startDate: stretches[index].interval.start,
                endDate: stretches[index].interval.end,
                primaryCategoryID: top(categories[index]) ?? DefaultCatalog.uncategorizedID,
                primaryAppName: top(apps[index]) ?? "Focus",
                deviceKinds: devices[index].sorted { $0.sortOrder < $1.sortOrder }
            )
        }
    }

    /// Records counted as sessions: a focus entry cut into parts counts once.
    private static func sessionCount(_ records: [ActivityRecord]) -> Int {
        records.reduce(0) { $0 + (FocusEntryCoverage.isLaterPart($1) ? 0 : 1) }
    }

    private static func computeContextSwitches(records: [ActivityRecord]) -> Int {
        guard records.count >= 2 else { return 0 }
        // The records come sorted by start, so each device's last app is all a switch needs; names are lowercased
        // once each.
        var lowered: [String: String] = [:]
        func lower(_ text: String) -> String {
            if let cached = lowered[text] { return cached }
            let value = text.lowercased()
            lowered[text] = value
            return value
        }
        var previous: [String: (end: Date, bundle: String, name: String, domain: String)] = [:]
        var switches = 0
        // Changes of app or site: a focus entry's uncovered time is neither, so it neither switches nor splits.
        for current in records where !FocusEntry.isEntry(current) {
            let bundle = lower(current.bundleID)
            let name = lower(current.appName)
            let domain = current.domain ?? ""
            defer { previous[current.deviceID] = (current.endDate, bundle, name, domain) }
            guard let prev = previous[current.deviceID] else { continue }
            let gap = current.startDate.timeIntervalSince(prev.end)
            guard gap <= 600 else { continue } // Ignore switches across >10 min idle breaks
            if prev.bundle != bundle || prev.name != name || prev.domain != domain {
                switches += 1
            }
        }
        return switches
    }

    private static func computeDeviceBreakdowns(
        records: [ActivityRecord],
        totalSum: TimeInterval,
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [DeviceBreakdown] {
        struct Tally {
            let kind: DeviceKind
            var duration: TimeInterval = 0
            var focus: TimeInterval = 0
            var distraction: TimeInterval = 0
            var sessions = 0
            var apps: [String: TimeInterval] = [:]
            /// The latest end, and the name the device had in the first record ending then.
            var lastSeen: Date
            var name: String

            mutating func add(_ r: ActivityRecord, _ kind: CategoryKind) {
                duration += r.duration
                if kind.isProductive { focus += r.duration }
                if kind == .distraction { distraction += r.duration }
                if !FocusEntryCoverage.isLaterPart(r) { sessions += 1 }
                apps[r.appName, default: 0] += r.duration
                if r.endDate > lastSeen {
                    lastSeen = r.endDate
                    name = r.deviceName
                }
            }
        }
        // One pass, totals only.
        var tallies: [String: Tally] = [:]
        for r in records {
            let kind = categoryLookup(r.categoryID).kind
            tallies[r.deviceID, default: Tally(kind: r.deviceKind, lastSeen: r.endDate, name: r.deviceName)].add(r, kind)
        }
        return tallies.map { deviceID, tally in
            DeviceBreakdown(
                deviceID: deviceID,
                deviceName: tally.name,
                deviceKind: tally.kind,
                duration: tally.duration,
                share: totalSum > 0 ? tally.duration / totalSum : 0,
                focusDuration: tally.focus,
                distractionDuration: tally.distraction,
                sessionCount: tally.sessions,
                topAppName: tally.apps.max(by: { $0.value < $1.value })?.key,
                lastSeen: tally.lastSeen
            )
        }.sorted { $0.duration > $1.duration }
    }

    private static func computeDeviceKindBreakdowns(
        records: [ActivityRecord],
        totalSum: TimeInterval,
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [DeviceKindBreakdown] {
        struct Tally {
            var duration: TimeInterval = 0
            var focus: TimeInterval = 0
            var sessions = 0
            var apps: [String: TimeInterval] = [:]
        }
        // One pass, totals only.
        var tallies: [DeviceKind: Tally] = [:]
        for r in records {
            let productive = categoryLookup(r.categoryID).kind.isProductive
            tallies[r.deviceKind, default: Tally()].duration += r.duration
            if productive { tallies[r.deviceKind]?.focus += r.duration }
            if !FocusEntryCoverage.isLaterPart(r) { tallies[r.deviceKind]?.sessions += 1 }
            tallies[r.deviceKind]?.apps[r.appName, default: 0] += r.duration
        }
        return DeviceKind.allCases.compactMap { kind in
            guard let tally = tallies[kind] else { return nil }
            return DeviceKindBreakdown(
                kind: kind,
                duration: tally.duration,
                share: totalSum > 0 ? tally.duration / totalSum : 0,
                focusDuration: tally.focus,
                sessionCount: tally.sessions,
                uniqueAppsCount: tally.apps.count,
                topAppName: tally.apps.max(by: { $0.value < $1.value })?.key
            )
        }.sorted { $0.duration > $1.duration }
    }

    private static func computeCategoryBreakdowns(
        records: [ActivityRecord],
        totalSum: TimeInterval,
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [CategoryBreakdown] {
        let grouped = Dictionary(grouping: records) { categoryLookup($0.categoryID).id }
        return grouped.compactMap { catID, items in
            let cat = categoryLookup(catID)
            let dur = items.reduce(0) { $0 + $1.duration }
            var byDevice: [DeviceKind: TimeInterval] = [:]
            for r in items {
                byDevice[r.deviceKind, default: 0] += r.duration
            }
            return CategoryBreakdown(
                category: cat,
                duration: dur,
                share: totalSum > 0 ? dur / totalSum : 0,
                sessionCount: sessionCount(items),
                byDeviceKind: byDevice
            )
        }.sorted { $0.duration > $1.duration }
    }

    private static let browserBundleIDs: Set<String> = [
        "com.officecommun.search",
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.apple.mobilesafari",
        "company.thebrowser.browser",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "com.kagi.kagimacos",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "org.mozilla.firefox"
    ]

    private static func isBrowserRecord(_ r: ActivityRecord) -> Bool {
        isBrowserBundle(r.bundleID) || isBrowserName(r.appName)
    }

    fileprivate static func isBrowserBundle(_ bundleID: String) -> Bool {
        browserBundleIDs.contains(bundleID.lowercased())
    }

    fileprivate static func isBrowserName(_ appName: String) -> Bool {
        let lowerName = appName.lowercased()
        return lowerName == "search" || lowerName == "safari" || lowerName == "arc" || lowerName.contains("chrome") || lowerName.contains("brave") || lowerName.contains("firefox") || lowerName == "orion"
    }

    /// What joins an app's sessions, with a site open in a browser apart from it: "web:github.com", "app:xcode".
    static func appAndSiteKey(_ r: ActivityRecord) -> String {
        if isBrowserRecord(r),
           let dom = r.domain?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !dom.isEmpty {
            return "web:\(dom)"
        }
        return "app:\(r.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func computeAppBreakdowns(
        records: [ActivityRecord],
        totalSum: TimeInterval,
        splitWebsites: Bool,
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [AppBreakdown] {
        // When `splitWebsites` is true, browser sessions with a tracked domain appear as first-class website entries
        // (e.g., github.com, youtube.com, docs.google.com) right beside native apps (Xcode, Notion, Spotify, Instagram).
        // One pass, totals only, with each name's key worked out once.
        var keys = AppKeys()
        var tallies: [String: AppTally] = [:]
        for r in records {
            let key = splitWebsites ? keys.appAndSite(r) : keys.app(r.appName)
            tallies[key, default: AppTally(sample: r, isWebsite: key.hasPrefix("web:"))].add(r)
        }

        return tallies.map { key, tally in
            let sample = tally.sample
            let primaryCatID = tally.categories.max(by: { $0.value < $1.value })?.key ?? sample.categoryID
            let resolvedDomain: String? = tally.isWebsite
                ? String(key.dropFirst(4))
                : sample.domain
            let displayName: String = tally.isWebsite
                ? (resolvedDomain ?? sample.appName)
                : tally.latestName

            return AppBreakdown(
                appName: displayName,
                bundleID: sample.bundleID,
                domain: resolvedDomain,
                isWebsite: tally.isWebsite,
                category: categoryLookup(primaryCatID),
                duration: tally.duration,
                share: totalSum > 0 ? tally.duration / totalSum : 0,
                sessionCount: tally.sessions,
                averageSessionDuration: tally.sessions == 0 ? 0 : tally.duration / Double(tally.sessions),
                byDeviceKind: tally.byDevice,
                totalPickups: tally.pickups,
                totalNotifications: tally.notifications
            )
        }.sorted { $0.duration > $1.duration }
    }

    /// An app's or site's running totals.
    private struct AppTally {
        /// Its first record.
        let sample: ActivityRecord
        let isWebsite: Bool
        /// The latest end, and the app's name in the first record ending then.
        var latestEnd: Date
        var latestName: String
        var duration: TimeInterval = 0
        var sessions = 0
        var byDevice: [DeviceKind: TimeInterval] = [:]
        var categories: [String: TimeInterval] = [:]
        var pickups = 0
        var notifications = 0

        init(sample: ActivityRecord, isWebsite: Bool) {
            self.sample = sample
            self.isWebsite = isWebsite
            latestEnd = sample.endDate
            latestName = sample.appName
        }

        mutating func add(_ r: ActivityRecord) {
            duration += r.duration
            if !FocusEntryCoverage.isLaterPart(r) { sessions += 1 }
            byDevice[r.deviceKind, default: 0] += r.duration
            categories[r.categoryID, default: 0] += r.duration
            pickups += r.pickups
            notifications += r.notifications
            if r.endDate > latestEnd {
                latestEnd = r.endDate
                latestName = r.appName
            }
        }
    }

    /// `appAndSiteKey`, and an app's own key, remembered per bundle ID, name and domain.
    private struct AppKeys {
        private var apps: [String: String] = [:]
        private var sites: [String: String] = [:]
        private var browserBundles: [String: Bool] = [:]
        private var browserNames: [String: Bool] = [:]

        /// "app:xcode".
        mutating func app(_ name: String) -> String {
            if let cached = apps[name] { return cached }
            let key = "app:\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
            apps[name] = key
            return key
        }

        /// "web:github.com" for a site open in a browser, otherwise the app's key.
        mutating func appAndSite(_ r: ActivityRecord) -> String {
            if let domain = r.domain, isBrowser(r), let site = site(domain) { return site }
            return app(r.appName)
        }

        private mutating func site(_ domain: String) -> String? {
            if let cached = sites[domain] { return cached.isEmpty ? nil : cached }
            let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = trimmed.isEmpty ? "" : "web:\(trimmed)"
            sites[domain] = key
            return key.isEmpty ? nil : key
        }

        private mutating func isBrowser(_ r: ActivityRecord) -> Bool {
            let bundle: Bool
            if let cached = browserBundles[r.bundleID] {
                bundle = cached
            } else {
                bundle = AnalyticsEngine.isBrowserBundle(r.bundleID)
                browserBundles[r.bundleID] = bundle
            }
            if bundle { return true }
            if let cached = browserNames[r.appName] { return cached }
            let value = AnalyticsEngine.isBrowserName(r.appName)
            browserNames[r.appName] = value
            return value
        }
    }

    private static func computeDomainBreakdowns(
        records: [ActivityRecord],
        totalSum: TimeInterval,
        categoryLookup: (String) -> CategoryDescriptor
    ) -> [DomainBreakdown] {
        struct Tally {
            var duration: TimeInterval = 0
            var sessions = 0
            var byDevice: [DeviceKind: TimeInterval] = [:]
            var categories: [String: TimeInterval] = [:]
        }
        var normalized: [String: String] = [:]
        var tallies: [String: Tally] = [:]
        for r in records {
            guard let raw = r.domain else { continue }
            let domain: String
            if let cached = normalized[raw] {
                domain = cached
            } else {
                domain = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                normalized[raw] = domain
            }
            guard !domain.isEmpty else { continue }
            tallies[domain, default: Tally()].duration += r.duration
            if !FocusEntryCoverage.isLaterPart(r) { tallies[domain]?.sessions += 1 }
            tallies[domain]?.byDevice[r.deviceKind, default: 0] += r.duration
            tallies[domain]?.categories[r.categoryID, default: 0] += r.duration
        }
        return tallies.map { domain, tally in
            let primaryCatID = tally.categories.max(by: { $0.value < $1.value })?.key ?? DefaultCatalog.uncategorizedID
            return DomainBreakdown(
                domain: domain,
                category: categoryLookup(primaryCatID),
                duration: tally.duration,
                share: totalSum > 0 ? tally.duration / totalSum : 0,
                sessionCount: tally.sessions,
                byDeviceKind: tally.byDevice
            )
        }.sorted { $0.duration > $1.duration }
    }

    private static func computeTimeSeries(
        records: [ActivityRecord],
        interval: DateInterval,
        days: DayBoundaries,
        granularity: TimeGranularity,
        categoryLookup: (String) -> CategoryDescriptor,
        calendar: Calendar
    ) -> [TimeBucket] {
        let bounds = granularity.boundaries(covering: interval, calendar: calendar)
        let count = max(0, bounds.count - 1)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        switch granularity {
        case .hourly: formatter.dateFormat = "HH"
        case .daily: formatter.dateFormat = count <= 7 ? "EEE" : "MMM d"
        case .weekly: formatter.dateFormat = "MMM d"
        case .monthly: formatter.dateFormat = "MMM"
        case .yearly: formatter.dateFormat = "yyyy"
        }

        var kindBuckets = [[CategoryKind: TimeInterval]](repeating: [:], count: count)
        var deviceBuckets = [[DeviceKind: TimeInterval]](repeating: [:], count: count)

        if granularity == .hourly {
            let index = Dictionary(bounds.dropLast().enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            for r in records {
                let catKind = categoryLookup(r.categoryID).kind
                for slice in IntervalMath.hourlySlices(for: r, calendar: calendar) {
                    guard let bucket = index[slice.hourStart] else { continue }
                    kindBuckets[bucket][catKind, default: 0] += slice.duration
                    deviceBuckets[bucket][r.deviceKind, default: 0] += slice.duration
                }
            }
        } else if count > 0 {
            // Midnights and bucket starts are worked out once per day of the range, not per record.
            var bucketOfDay: [Int] = []
            bucketOfDay.reserveCapacity(days.starts.count)
            var bucket = 0
            for day in days.starts {
                while bucket < count - 1 && bounds[bucket + 1] <= day { bucket += 1 }
                bucketOfDay.append(bucket)
            }
            for r in records {
                let catKind = categoryLookup(r.categoryID).kind
                days.forEachSlice(from: r.startDate, to: r.endDate) { day, duration in
                    kindBuckets[bucketOfDay[day]][catKind, default: 0] += duration
                    deviceBuckets[bucketOfDay[day]][r.deviceKind, default: 0] += duration
                }
            }
        }

        return (0..<count).map { i in
            let byKind = kindBuckets[i]
            return TimeBucket(
                startDate: bounds[i],
                endDate: bounds[i + 1],
                label: formatter.string(from: bounds[i]),
                totalDuration: byKind.values.reduce(0, +),
                byCategoryKind: byKind,
                byDeviceKind: deviceBuckets[i]
            )
        }
    }

    private static func computeHeatmapAndHourlyProfile(
        records: [ActivityRecord],
        days: DayBoundaries,
        categoryLookup: (String) -> CategoryDescriptor,
        calendar: Calendar
    ) -> ([HeatmapCell], [HourlyFocusPoint]) {
        // ISO weekday: 1 = Mon ... 7 = Sun
        let shortNames = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        var cellTotal = [TimeInterval](repeating: 0, count: 8 * 24)
        var cellFocus = cellTotal
        var hourTotal = Array(repeating: TimeInterval(0), count: 24)
        var hourFocus = Array(repeating: TimeInterval(0), count: 24)
        var hourDistraction = Array(repeating: TimeInterval(0), count: 24)

        func add(weekday isoWeekday: Int, hour: Int, seconds: TimeInterval, kind: CategoryKind) {
            cellTotal[isoWeekday * 24 + hour] += seconds
            hourTotal[hour] += seconds
            if kind.isProductive {
                cellFocus[isoWeekday * 24 + hour] += seconds
                hourFocus[hour] += seconds
            } else if kind == .distraction {
                hourDistraction[hour] += seconds
            }
        }

        // A day of 24 plain hours from midnight is cut into hours by arithmetic; a day the clocks change asks the
        // calendar, hour by hour.
        let slots = AnalyticsSlots(edges: days.starts)
        var isoWeekdays: [Int] = []
        var regular: [Bool] = []
        isoWeekdays.reserveCapacity(slots.count)
        regular.reserveCapacity(slots.count)
        for day in 0..<slots.count {
            let start = days.starts[day]
            // Foundation weekday: 1=Sun, 2=Mon..7=Sat -> convert to 1=Mon..7=Sun
            let rawWeekday = calendar.component(.weekday, from: start)
            isoWeekdays.append(rawWeekday == 1 ? 7 : rawWeekday - 1)
            regular.append(days.starts[day + 1].timeIntervalSince(start) == 86_400 && calendar.component(.hour, from: start) == 0)
        }

        func addByCalendar(_ record: ActivityRecord, kind: CategoryKind) {
            for slice in IntervalMath.hourlySlices(for: record, calendar: calendar) {
                let comps = calendar.dateComponents([.weekday, .hour], from: slice.hourStart)
                guard let rawWeekday = comps.weekday, let hour = comps.hour, (0..<24).contains(hour) else { continue }
                add(weekday: rawWeekday == 1 ? 7 : rawWeekday - 1, hour: hour, seconds: slice.duration, kind: kind)
            }
        }

        for r in records {
            let kind = categoryLookup(r.categoryID).kind
            guard slots.count > 0, r.startDate >= slots.edges[0], r.endDate <= slots.edges[slots.count] else {
                addByCalendar(r, kind: kind)
                continue
            }
            slots.forEachSlice(from: r.startDate, to: r.endDate) { day, from, to in
                if regular[day] {
                    let midnight = days.starts[day]
                    var cursor = from
                    while cursor < to {
                        var hour = min(23, max(0, Int(cursor.timeIntervalSince(midnight) / 3600)))
                        while hour < 23 && midnight.addingTimeInterval(Double(hour + 1) * 3600) <= cursor { hour += 1 }
                        let sliceEnd = min(to, midnight.addingTimeInterval(Double(hour + 1) * 3600))
                        add(weekday: isoWeekdays[day], hour: hour, seconds: sliceEnd.timeIntervalSince(cursor), kind: kind)
                        cursor = sliceEnd
                    }
                } else {
                    var part = r
                    part.startDate = from
                    part.endDate = to
                    addByCalendar(part, kind: kind)
                }
            }
        }

        var cells: [HeatmapCell] = []
        cells.reserveCapacity(7 * 24)
        for day in 1...7 {
            for hour in 0..<24 {
                cells.append(
                    HeatmapCell(
                        weekday: day,
                        weekdayShort: shortNames[day],
                        hour: hour,
                        totalDuration: cellTotal[day * 24 + hour],
                        focusDuration: cellFocus[day * 24 + hour]
                    )
                )
            }
        }

        let profile = (0..<24).map { hour in
            HourlyFocusPoint(
                hour: hour,
                totalDuration: hourTotal[hour],
                focusDuration: hourFocus[hour],
                distractionDuration: hourDistraction[hour]
            )
        }

        return (cells, profile)
    }

    private static func computeSessionHistogram(records: [ActivityRecord]) -> [DurationHistogramBucket] {
        let specs: [(Int, String, TimeInterval, TimeInterval)] = [
            (0, "<1m", 0, 60),
            (1, "1–5m", 60, 300),
            (2, "5–15m", 300, 900),
            (3, "15–30m", 900, 1800),
            (4, "30–60m", 1800, 3600),
            (5, "60m+", 3600, .infinity)
        ]

        return specs.map { order, label, lo, hi in
            let matching = records.filter { $0.duration >= lo && $0.duration < hi }
            return DurationHistogramBucket(
                order: order,
                label: label,
                sessionCount: matching.count,
                totalDuration: matching.reduce(0) { $0 + $1.duration }
            )
        }
    }

    private static func generateInsights(
        records: [ActivityRecord],
        wallClockDuration: TimeInterval,
        deviceSumDuration: TimeInterval,
        overlapDuration: TimeInterval,
        focusDuration: TimeInterval,
        distractionDuration: TimeInterval,
        attention: FocusDay,
        deepWorkBlocks: [FocusBlock],
        longestFocusStreak: TimeInterval,
        switchesPerHour: Double,
        byDeviceKind: [DeviceKindBreakdown],
        byCategory: [CategoryBreakdown],
        byApp: [AppBreakdown],
        hourlyProfile: [HourlyFocusPoint]
    ) -> [ProductivityInsight] {
        guard !records.isEmpty, wallClockDuration >= 120 else { return [] }
        var insights: [ProductivityInsight] = []

        // 1. Peak Focus Window (best 3-hour rolling window with sufficient data)
        var bestWindowStart: Int?
        var bestWindowScore: Double = 0
        for startHour in 5...21 {
            let slice = hourlyProfile[startHour..<min(24, startHour + 3)]
            let total = slice.reduce(0) { $0 + $1.totalDuration }
            let focus = slice.reduce(0) { $0 + $1.focusDuration }
            guard total >= 1200 else { continue }
            let score = focus * (focus / max(1, total))
            if score > bestWindowScore {
                bestWindowScore = score
                bestWindowStart = startHour
            }
        }
        if let start = bestWindowStart {
            let slice = hourlyProfile[start..<min(24, start + 3)]
            let total = slice.reduce(0) { $0 + $1.totalDuration }
            let focus = slice.reduce(0) { $0 + $1.focusDuration }
            let pct = Int(((focus / max(1, total)) * 100).rounded())
            insights.append(
                ProductivityInsight(
                    id: "peak-focus-window",
                    title: "Peak Focus Window",
                    detail: "Your sharpest concentration occurs between \(String(format: "%02d:00", start)) and \(String(format: "%02d:00", min(24, start + 3))) (\(pct)% focus). Protect this block for deep work.",
                    symbol: "sun.max.fill",
                    tone: .positive,
                    metricHighlight: "\(String(format: "%02d:00", start))–\(String(format: "%02d:00", min(24, start + 3)))"
                )
            )
        }

        // 2. Cross-Device Balance & Overlap Insight
        if byDeviceKind.count >= 2, let top = byDeviceKind.first {
            let secondary = byDeviceKind.dropFirst().map {
                "\($0.kind.displayName) (\(Int(($0.share * 100).rounded()))%)"
            }.joined(separator: ", ")
            let overlapNote = overlapDuration >= 300
                ? " You overlapped devices for \(DurationFormatting.compact(overlapDuration)) (wall-clock active time is \(DurationFormatting.compact(wallClockDuration)))."
                : ""
            insights.append(
                ProductivityInsight(
                    id: "device-balance",
                    title: "Multi-Device Split",
                    detail: "\(top.kind.displayName) accounts for \(Int((top.share * 100).rounded()))% of tracked time, alongside \(secondary).\(overlapNote)",
                    symbol: "macbook.and.iphone",
                    tone: .neutral,
                    metricHighlight: "\(byDeviceKind.count) devices"
                )
            )
        }

        // 3. Context Switching & Fragmentation
        if switchesPerHour >= 18 {
            insights.append(
                ProductivityInsight(
                    id: "high-fragmentation",
                    title: "Elevated Context Switching",
                    detail: "You switched apps or sites ~\(Int(switchesPerHour.rounded())) times/hour. Switching between work apps doesn't cost points, but fixed windows for messages make long stretches easier.",
                    symbol: "arrow.triangle.swap",
                    tone: .warning,
                    metricHighlight: "\(Int(switchesPerHour.rounded()))/hr"
                )
            )
        } else if switchesPerHour <= 10 && deepWorkBlocks.count >= 1 {
            insights.append(
                ProductivityInsight(
                    id: "low-fragmentation",
                    title: "Sustained Flow State",
                    detail: "Low fragmentation at \(Int(switchesPerHour.rounded())) switches/hour with \(deepWorkBlocks.count) deep-work block\(deepWorkBlocks.count == 1 ? "" : "s") (longest stretch: \(DurationFormatting.compact(longestFocusStreak))).",
                    symbol: "bolt.shield.fill",
                    tone: .positive,
                    metricHighlight: DurationFormatting.compact(longestFocusStreak)
                )
            )
        }

        // 4. Top Distraction Drain (if significant)
        let distractionPct = deviceSumDuration > 0 ? (distractionDuration / deviceSumDuration) * 100 : 0
        if distractionPct >= 12, let topDistractionApp = byApp.first(where: { $0.category.kind == .distraction }) {
            let devicesText = topDistractionApp.deviceKinds.map(\.displayName).joined(separator: " & ")
            insights.append(
                ProductivityInsight(
                    id: "top-distraction",
                    title: "Primary Distraction Source",
                    detail: "\(topDistractionApp.appName) accounts for \(DurationFormatting.compact(topDistractionApp.duration)) across \(devicesText). Distractions total \(Int(distractionPct.rounded()))% of active time.",
                    symbol: "flame.fill",
                    tone: .warning,
                    metricHighlight: DurationFormatting.compact(topDistractionApp.duration)
                )
            )
        }

        // Entertainment beside work: what the score counts as distraction, wherever it was on
        if attention.interruptions >= 3 || attention.distraction >= 15 * 60 {
            insights.append(
                ProductivityInsight(
                    id: "interruptions",
                    title: "Distraction During Work",
                    detail: "\(DurationFormatting.compact(attention.distraction)) of entertainment during an entry or while working on a Mac, in \(attention.interruptions) interruption\(attention.interruptions == 1 ? "" : "s"). Each one also costs 2 minutes of refocusing in your score.",
                    symbol: "bell.badge.fill",
                    tone: .warning,
                    metricHighlight: DurationFormatting.compact(attention.distraction)
                )
            )
        }

        // 5. Burnout / Break Nudge (longest unbroken focus > 2h)
        if longestFocusStreak >= 2 * 3600 {
            insights.append(
                ProductivityInsight(
                    id: "break-rhythm",
                    title: "Long Unbroken Stretch",
                    detail: "Your longest uninterrupted focus block hit \(DurationFormatting.compact(longestFocusStreak)). Short 5–10m breaks every 90 minutes help sustain late-day cognitive output.",
                    symbol: "cup.and.saucer.fill",
                    tone: .neutral,
                    metricHighlight: DurationFormatting.compact(longestFocusStreak)
                )
            )
        }

        return Array(insights.prefix(4))
    }
}
