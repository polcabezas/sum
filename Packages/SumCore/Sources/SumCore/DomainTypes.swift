import Foundation

// MARK: - Device & Category Enums

public enum DeviceKind: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case mac
    case iPhone
    case iPad

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .iPhone: return "iPhone"
        case .iPad: return "iPad"
        }
    }

    public var symbolName: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        }
    }

    public var colorHex: String {
        switch self {
        case .mac: return "#1A1A1A"
        case .iPhone: return "#6B6B6B"
        case .iPad: return "#A3A3A3"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .mac: return 0
        case .iPhone: return 1
        case .iPad: return 2
        }
    }
}

public enum CategoryKind: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    // Raw values "focus" and "breakTime" are kept so stored and synced data still decodes.
    case work = "focus"
    case learning
    case leisure = "breakTime"
    case distraction
    case neutral

    public var id: String { rawValue }

    /// Decodes current and legacy raw values ("meeting" folds into Work).
    public init(storedValue raw: String) {
        self = raw == "meeting" ? .work : (CategoryKind(rawValue: raw) ?? .neutral)
    }

    public init(from decoder: Decoder) throws {
        self.init(storedValue: try decoder.singleValueContainer().decode(String.self))
    }

    public var displayName: String {
        switch self {
        case .work: return "Work"
        case .learning: return "Learning"
        case .leisure: return "Leisure"
        case .distraction: return "Distraction"
        case .neutral: return "Neutral"
        }
    }

    /// What the category means, in one line.
    public var meaning: String {
        switch self {
        case .work: return "Moving your projects forward: building, writing, designing, planning, meetings."
        case .learning: return "Deliberately getting better: courses, tutorials, docs, talks, reading."
        case .leisure: return "Rest you chose: entertainment and social time on its own. A little costs almost nothing in the score; hours of it do."
        case .distraction: return "Leisure during a focus entry. At the same moment as work on a Mac it counts as this in the score too."
        case .neutral: return "System and utility time: Finder, Settings, messages. Never costs points, and short visits between work count as part of it."
        }
    }

    /// Work and Learning count as focus time.
    public var isProductive: Bool { self == .work || self == .learning }

    /// Good time in the score; only Distraction is bad and Neutral is not scored.
    public var isGood: Bool { self == .work || self == .learning || self == .leisure }

    public var symbolName: String {
        switch self {
        case .work: return "hammer.fill"
        case .learning: return "book.fill"
        case .leisure: return "sun.max.fill"
        case .distraction: return "exclamationmark.circle.fill"
        case .neutral: return "circle.dashed"
        }
    }

    /// Accent palette.
    public var defaultColorHex: String {
        switch self {
        case .work: return "#2E80E0"
        case .learning: return "#3FB8E8"
        case .leisure: return "#38C04A"
        case .distraction: return "#EC5A2A"
        case .neutral: return "#808080"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .work: return 0
        case .learning: return 1
        case .leisure: return 2
        case .distraction: return 3
        case .neutral: return 4
        }
    }
}

public enum SessionSource: String, Codable, CaseIterable, Sendable, Hashable {
    case macAutomatic
    case iosScreenTime
    case iosShortcut
    case focusTimer
    case manual
    case imported

    public var displayName: String {
        switch self {
        case .macAutomatic: return "Mac Automatic"
        case .iosScreenTime: return "Apple's screen log"
        case .iosShortcut: return "Shortcuts (live estimate)"
        case .focusTimer: return "Focus Session"
        case .manual: return "Manual Log"
        case .imported: return "Estimated from this Mac's usage log"
        }
    }
}

// MARK: - Core Value Models

public struct CategoryDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var symbol: String
    public var colorHex: String
    public var kind: CategoryKind
    public var sortOrder: Int
    public var isSystem: Bool

    public init(
        id: String,
        name: String,
        symbol: String,
        colorHex: String,
        kind: CategoryKind,
        sortOrder: Int = 0,
        isSystem: Bool = false
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.kind = kind
        self.sortOrder = sortOrder
        self.isSystem = isSystem
    }
}

public enum RuleMatchField: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case bundleID
    case appName
    case domain
    case windowTitle

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bundleID: return "Bundle ID"
        case .appName: return "App Name"
        case .domain: return "Web Domain"
        case .windowTitle: return "Window Title"
        }
    }
}

public enum RuleMatchType: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case exact
    case contains
    case prefix
    case suffix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .exact: return "Equals"
        case .contains: return "Contains"
        case .prefix: return "Starts with"
        case .suffix: return "Ends with"
        }
    }
}

public struct CategorizationRuleDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var field: RuleMatchField
    public var matchType: RuleMatchType
    public var pattern: String
    public var categoryID: String
    public var priority: Int
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        field: RuleMatchField,
        matchType: RuleMatchType,
        pattern: String,
        categoryID: String,
        priority: Int = 50,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.field = field
        self.matchType = matchType
        self.pattern = pattern
        self.categoryID = categoryID
        self.priority = priority
        self.isEnabled = isEnabled
    }
}

public struct ActivityRecord: Codable, Sendable, Hashable, Identifiable {
    /// A work block is a focus session that is not a break.
    public var isWorkBlock: Bool { isFocusSession && bundleID != "io.sum.break" }

    public var id: String
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: DeviceKind
    public var bundleID: String
    public var appName: String
    public var windowTitle: String?
    public var domain: String?
    public var categoryID: String
    public var startDate: Date
    public var endDate: Date
    public var source: SessionSource
    public var isFocusSession: Bool
    public var isSampleData: Bool
    public var pickups: Int
    public var notifications: Int
    /// What a focus entry was for, as typed in the Focus tab (Toggl's description). nil for everything else.
    public var taskName: String?
    /// The project a focus entry belongs to (`ProjectDescriptor.id`). nil when it has none.
    public var projectID: String?
    /// The person picked its category: rules and context never change it again.
    public var labelledByHand: Bool?
    /// "I wasn't watching": entertainment left on that the focus score leaves out. Still screen time.
    public var notWatching: Bool?
    /// Focus entries only: the apps and sites it uses for learning, by name (`LearningApps`).
    public var learning: [String]?
    /// Learning because the entry it was used in says so, not by a rule: it follows that entry.
    public var learnedInEntry: Bool?
    /// Focus entries only: whether screen-off gaps inside the entry were declared/confirmed as off-screen work.
    /// `true`: declared off-screen, confirmed on prompt, or edited/logged by hand (uncovered gaps count).
    /// `false`: normal screen-work timer (continuous uncovered gaps > 10 min count as 0 focus).
    /// `nil`: legacy record from before off-screen tracking (continuous uncovered gaps > 2 h count as 0 focus).
    public var offScreenConfirmed: Bool?

    public init(
        id: String = UUID().uuidString,
        deviceID: String,
        deviceName: String,
        deviceKind: DeviceKind,
        bundleID: String,
        appName: String,
        windowTitle: String? = nil,
        domain: String? = nil,
        categoryID: String = DefaultCatalog.uncategorizedID,
        startDate: Date,
        endDate: Date,
        source: SessionSource,
        isFocusSession: Bool = false,
        isSampleData: Bool = false,
        pickups: Int = 0,
        notifications: Int = 0,
        taskName: String? = nil,
        projectID: String? = nil,
        labelledByHand: Bool? = nil,
        notWatching: Bool? = nil,
        learning: [String]? = nil,
        learnedInEntry: Bool? = nil,
        offScreenConfirmed: Bool? = nil
    ) {
        self.id = id
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.bundleID = bundleID
        self.appName = appName
        self.windowTitle = windowTitle
        self.domain = domain
        self.categoryID = categoryID
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.source = source
        self.isFocusSession = isFocusSession
        self.isSampleData = isSampleData
        self.pickups = pickups
        self.notifications = notifications
        self.taskName = taskName
        self.projectID = projectID
        self.labelledByHand = labelledByHand
        self.notWatching = notWatching
        self.learning = learning
        self.learnedInEntry = learnedInEntry
        self.offScreenConfirmed = offScreenConfirmed
    }

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public var dateInterval: DateInterval {
        DateInterval(start: startDate, end: max(startDate, endDate))
    }

    public func clamped(to range: DateInterval) -> ActivityRecord? {
        let clampedStart = max(startDate, range.start)
        let clampedEnd = min(endDate, range.end)
        guard clampedEnd > clampedStart else { return nil }
        var copy = self
        copy.startDate = clampedStart
        copy.endDate = clampedEnd
        return copy
    }
}

// MARK: - Filtering & Presets

public enum DateRangePreset: String, CaseIterable, Sendable, Hashable, Identifiable {
    case today
    case yesterday
    case last7Days
    case last30Days
    case thisWeek
    case thisMonth

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .last7Days: return "7D"
        case .last30Days: return "30D"
        case .thisWeek: return "This Week"
        case .thisMonth: return "This Month"
        }
    }

    public var fullTitle: String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .last7Days: return "Last 7 Days"
        case .last30Days: return "Last 30 Days"
        case .thisWeek: return "This Week"
        case .thisMonth: return "This Month"
        }
    }

    public func dateInterval(referenceDate: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? referenceDate

        switch self {
        case .today:
            return DateInterval(start: startOfToday, end: endOfToday)
        case .yesterday:
            let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
            return DateInterval(start: startOfYesterday, end: startOfToday)
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: endOfToday)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: endOfToday)
        case .thisWeek:
            let weekInterval = calendar.dateInterval(of: .weekOfYear, for: referenceDate)
            return weekInterval ?? DateInterval(start: startOfToday, end: endOfToday)
        case .thisMonth:
            let monthInterval = calendar.dateInterval(of: .month, for: referenceDate)
            return monthInterval ?? DateInterval(start: startOfToday, end: endOfToday)
        }
    }
}

public struct AnalyticsFilter: Sendable, Hashable {
    public var dateInterval: DateInterval
    public var deviceKinds: Set<DeviceKind>
    public var deviceIDs: Set<String>
    public var categoryIDs: Set<String>
    public var categoryKinds: Set<CategoryKind>
    public var searchQuery: String
    public var includeSampleData: Bool

    public init(
        dateInterval: DateInterval,
        deviceKinds: Set<DeviceKind> = [],
        deviceIDs: Set<String> = [],
        categoryIDs: Set<String> = [],
        categoryKinds: Set<CategoryKind> = [],
        searchQuery: String = "",
        includeSampleData: Bool = true
    ) {
        self.dateInterval = dateInterval
        self.deviceKinds = deviceKinds
        self.deviceIDs = deviceIDs
        self.categoryIDs = categoryIDs
        self.categoryKinds = categoryKinds
        self.searchQuery = searchQuery
        self.includeSampleData = includeSampleData
    }

    public static func preset(
        _ preset: DateRangePreset,
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> AnalyticsFilter {
        AnalyticsFilter(dateInterval: preset.dateInterval(referenceDate: referenceDate, calendar: calendar))
    }

    public var hasActiveRefinements: Bool {
        !deviceKinds.isEmpty ||
        !deviceIDs.isEmpty ||
        !categoryIDs.isEmpty ||
        !categoryKinds.isEmpty ||
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
