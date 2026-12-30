import Foundation

/// The apps and sites a focus entry uses for learning, picked with "@" ("@YouTube"). Inside that entry they are
/// Learning instead of Distraction, on every device.
public enum LearningApps {
    /// What an app or site goes by whichever device logged it: the YouTube app, youtube.com and m.youtube.com are all
    /// "youtube". nil when nothing is left of the name.
    public static func key(_ name: String) -> String? {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("."), !text.contains(where: \.isWhitespace), let site = DomainExtractor.normalizeDomain(text) { return siteKey(site) }
        guard let identity = IconIdentity(appName: text, bundleID: "", domain: nil, isWebsite: false) else { return nil }
        let letters = identity.appName.replacingOccurrences(of: "+", with: "plus").filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? nil : letters
    }

    /// "youtube" for m.youtube.com, "bbc" for bbc.co.uk.
    private static func siteKey(_ site: String) -> String? {
        var parts = site.lowercased().split(separator: ".").map(String.init)
        guard parts.count > 1 else { return parts.first }
        parts.removeLast()
        if parts.count > 1, ["co", "com", "org", "net", "ac", "gov"].contains(parts[parts.count - 1]) { parts.removeLast() }
        guard let name = parts.last else { return nil }
        if name == "youtu" { return "youtube" }
        return name == "twitter" ? "x" : name.filter { $0.isLetter || $0.isNumber }
    }

    /// What a session goes by: its site, or its app when it has none.
    public static func key(appName: String, windowTitle: String?, domain: String?) -> String? {
        if let site = domain ?? DomainExtractor.inferDomain(urlString: nil, windowTitle: windowTitle) { return siteKey(site) }
        return key(appName)
    }

    /// In the order picked, each app once; nil when there are none.
    public static func clean(_ names: [String]?) -> [String]? {
        var seen: Set<String> = []
        let kept = (names ?? []).filter { key($0).map { seen.insert($0).inserted } ?? false }
        return kept.isEmpty ? nil : kept
    }

    public static func keys(_ names: [String]?) -> Set<String> { Set((names ?? []).compactMap(key)) }

    /// Saved with an entry as one line each.
    public static func stored(_ names: [String]?) -> String? { clean(names)?.joined(separator: "\n") }
    public static func names(stored: String?) -> [String]? { clean(stored?.split(separator: "\n").map(String.init)) }
}

/// The apps offered after "@": those used for learning before, then the leisure apps and sites used most, then the
/// well-known ones.
public struct LearningAppIndex: Sendable, Hashable {
    public private(set) var names: [String]

    /// `used`: picked before, latest first. `leisure`: what was tracked as leisure or distraction, and for how long.
    public init(used: [String] = [], leisure: [(appName: String, windowTitle: String?, domain: String?, seconds: TimeInterval)] = []) {
        let known = DefaultCatalog.rules.filter { $0.categoryID == DefaultCatalog.entertainmentID && $0.field == .appName }.map(\.name)
            + DefaultCatalog.rules.filter { $0.categoryID == DefaultCatalog.entertainmentID && $0.field == .domain && $0.id != "rule-dom-instagram" && $0.id != "rule-dom-twitter" }.map(\.name)
        var display: [String: String] = [:]
        for name in known { if let key = LearningApps.key(name), display[key] == nil { display[key] = name } }
        // "Hacker News" is news.ycombinator.com, whose key its name doesn't give.
        display["hackernews"] = nil
        display["ycombinator"] = "news.ycombinator.com"

        var time: [String: TimeInterval] = [:]
        for item in leisure {
            guard let key = LearningApps.key(appName: item.appName, windowTitle: item.windowTitle, domain: item.domain) else { continue }
            time[key, default: 0] += item.seconds
            if display[key] == nil { display[key] = item.domain ?? item.appName }
        }
        let most = time.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.compactMap { display[$0.key] }
        let rest = known.filter { name in LearningApps.key(name).map { display[$0] == name } ?? false }
        names = LearningApps.clean(used + most + rest) ?? []
    }

    /// Those that match what's typed: the ones that start with it first.
    public func matches(_ query: String, excluding picked: [String] = [], limit: Int = 5) -> [String] {
        let taken = LearningApps.keys(picked)
        let free = names.filter { name in LearningApps.key(name).map { !taken.contains($0) } ?? false }
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(free.prefix(limit)) }
        let starts = free.filter { Self.begins($0, with: query) }
        let holds = free.filter { !starts.contains($0) && $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return Array((starts + holds).prefix(limit))
    }

    public static func begins(_ name: String, with query: String) -> Bool {
        name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
    }

    /// The rest of `name` after what's typed, to show in grey; nil when it doesn't start so or nothing is left.
    public static func completion(of name: String, typed query: String) -> String? {
        guard !query.isEmpty, let typed = name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]),
              typed.upperBound < name.endIndex else { return nil }
        return String(name[typed.upperBound...])
    }
}

/// A focus entry's time and what it uses for learning.
public struct EntrySpan: Sendable, Hashable {
    public var interval: DateInterval
    public var learning: Set<String>

    public init(_ interval: DateInterval, learning names: [String]? = nil) {
        self.interval = interval
        learning = LearningApps.keys(names)
    }
}
