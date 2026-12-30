import Foundation

/// Something the Blocker stopped during a block: an app (as on the block list: a bundle ID or an app name) or a
/// website (the block list's domain).
public enum BlockedTarget: Hashable, Sendable {
    case app(String)
    case site(String)

    public var name: String {
        switch self {
        case .app(let name), .site(let name): return name
        }
    }

    public var isSite: Bool {
        if case .site = self { return true }
        return false
    }
}

/// One day's blocked attempts on a Mac: by hour (for "by this time of day"), and by app and by site.
public struct BlockedDay: Codable, Sendable, Hashable {
    /// The Mac's local day, "2026-12-14".
    public var day: String
    /// Attempts per hour of the day, 0–23.
    public var hours: [Int]
    public var apps: [String: Int]
    public var sites: [String: Int]
    /// Attempts at apps and sites past the day's first `BlockedAttemptsLog.maxTargetsPerDay`.
    public var other: Int

    public init(day: String, hours: [Int] = Array(repeating: 0, count: 24), apps: [String: Int] = [:], sites: [String: Int] = [:], other: Int = 0) {
        self.day = day
        self.hours = hours.count == 24 ? hours : Array((hours + Array(repeating: 0, count: 24)).prefix(24))
        self.apps = apps
        self.sites = sites
        self.other = other
    }

    public var total: Int { hours.reduce(0, +) }

    /// Attempts before `clock` seconds after midnight; the hour it falls in counts in proportion.
    public func total(before clock: TimeInterval) -> Double {
        let hour = max(0, min(24, Int(clock / 3600)))
        let whole = hours[..<hour].reduce(0, +)
        guard hour < 24 else { return Double(whole) }
        return Double(whole) + Double(hours[hour]) * (clock - Double(hour) * 3600) / 3600
    }

    // Every field but the day may be missing, so later versions can add and drop fields.
    private enum CodingKeys: String, CodingKey { case day, hours, apps, sites, other }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            day: try container.decode(String.self, forKey: .day),
            hours: (try? container.decodeIfPresent([Int].self, forKey: .hours)) ?? [],
            apps: (try? container.decodeIfPresent([String: Int].self, forKey: .apps)) ?? [:],
            sites: (try? container.decodeIfPresent([String: Int].self, forKey: .sites)) ?? [:],
            other: (try? container.decodeIfPresent(Int.self, forKey: .other)) ?? 0
        )
    }
}

/// Every time the Blocker stopped something during a block on a Mac (an app quit, a site redirected or closed, a
/// browser quit, a site the browser extension blocked), counted per day. Kept on the Mac and sent with its sync
/// bundle. Bounded: the last `maxDays` days, and the first `maxTargetsPerDay` apps and sites each day.
public struct BlockedAttemptsLog: Codable, Sendable, Hashable {
    /// The first day counted. Days before it are unknown, not days without attempts.
    public var since: String?
    /// Oldest first.
    public private(set) var days: [BlockedDay]

    public static let maxDays = 400
    public static let maxTargetsPerDay = 40

    public init(since: String? = nil, days: [BlockedDay] = []) {
        self.since = since
        self.days = Array(days.sorted { $0.day < $1.day }.suffix(Self.maxDays))
    }

    public var isEmpty: Bool { since == nil && days.isEmpty }

    /// "2026-12-14" in `calendar`.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Counting has begun: from this day on a day without attempts has none. Returns whether it changed.
    @discardableResult
    public mutating func begin(on date: Date, calendar: Calendar = .current) -> Bool {
        let key = Self.dayKey(date, calendar: calendar)
        guard since.map({ key < $0 }) ?? true else { return false }
        since = key
        return true
    }

    public mutating func record(_ target: BlockedTarget, at date: Date, calendar: Calendar = .current) {
        let key = Self.dayKey(date, calendar: calendar)
        begin(on: date, calendar: calendar)
        let index: Int
        if let found = days.lastIndex(where: { $0.day == key }) {
            index = found
        } else {
            let at = days.firstIndex { $0.day > key } ?? days.endIndex
            days.insert(BlockedDay(day: key), at: at)
            index = at
        }
        let hour = calendar.component(.hour, from: date)
        days[index].hours[max(0, min(23, hour))] += 1
        let known = days[index].apps.count + days[index].sites.count
        switch target {
        case .app(let name) where days[index].apps[name] != nil || known < Self.maxTargetsPerDay:
            days[index].apps[name, default: 0] += 1
        case .site(let name) where days[index].sites[name] != nil || known < Self.maxTargetsPerDay:
            days[index].sites[name, default: 0] += 1
        default:
            days[index].other += 1
        }
        if days.count > Self.maxDays { days.removeFirst(days.count - Self.maxDays) }
    }

    /// Each counted day's attempts by day key; with `clock` (seconds after midnight), only those before that
    /// time of day. Days from `since` on without any attempts are 0.
    public func totals(before clock: TimeInterval? = nil) -> [String: Double] {
        var totals: [String: Double] = [:]
        for day in days {
            totals[day.day] = clock.map { day.total(before: $0) } ?? Double(day.total)
        }
        return totals
    }

    /// Several Macs' logs as one: attempts added up per day, counted from the earliest start.
    public static func combined(_ logs: [BlockedAttemptsLog]) -> BlockedAttemptsLog {
        let logs = logs.filter { !$0.isEmpty }
        guard logs.count > 1 else { return logs.first ?? BlockedAttemptsLog() }
        var byDay: [String: BlockedDay] = [:]
        for log in logs {
            for day in log.days {
                var merged = byDay[day.day] ?? BlockedDay(day: day.day)
                for hour in 0..<24 { merged.hours[hour] += day.hours[hour] }
                merged.apps.merge(day.apps, uniquingKeysWith: +)
                merged.sites.merge(day.sites, uniquingKeysWith: +)
                merged.other += day.other
                byDay[day.day] = merged
            }
        }
        let since = logs.compactMap(\.since).min()
        return BlockedAttemptsLog(since: since, days: Array(byDay.values))
    }

    /// The most blocked apps and sites from `start` through `end` (day keys), most first.
    public func top(from start: String, through end: String, limit: Int = 5) -> [(target: BlockedTarget, count: Int)] {
        var counts: [BlockedTarget: Int] = [:]
        for day in days where start <= day.day && day.day <= end {
            for (name, count) in day.apps { counts[.app(name), default: 0] += count }
            for (name, count) in day.sites { counts[.site(name), default: 0] += count }
        }
        return counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.name < $1.key.name }
            .prefix(limit)
            .map { (target: $0.key, count: $0.value) }
    }

    private enum CodingKeys: String, CodingKey { case since, days }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A day that doesn't decode is dropped rather than the whole log.
        let days = (try? container.decodeIfPresent([Lenient<BlockedDay>].self, forKey: .days))?.compactMap(\.value) ?? []
        self.init(since: try? container.decodeIfPresent(String.self, forKey: .since), days: days)
    }
}

/// A value that decodes to nil instead of failing.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
