import Foundation

/// Which app or site an icon belongs to, the same whichever device logged it: an iPhone shortcut logs "Telegram" as
/// `shortcut.telegram`, a Mac as `ru.keepcoder.Telegram`, and both are the app called Telegram.
public struct IconIdentity: Hashable, Sendable {
    /// The icon's name in the shared library: "app-telegram", "web-github.com".
    public let key: String
    /// The app's name, lower case, with the name it goes by on another platform resolved. Empty for a site.
    public let appName: String
    /// The site, when the icon is a website's.
    public let site: String?

    /// nil when there is nothing to look up: a focus entry (shown with its category's symbol) or no name at all.
    public init?(appName: String, bundleID: String, domain: String?, isWebsite: Bool) {
        if isWebsite, let domain, let site = DomainExtractor.normalizeDomain(domain) ?? Self.clean(domain) {
            self.site = site
            self.appName = ""
            key = "web-\(site)"
            return
        }
        guard bundleID != "io.sum.focus", let name = Self.clean(appName) ?? Self.clean(bundleID) else { return nil }
        site = nil
        self.appName = Self.aliases[name] ?? name
        key = "app-\(self.appName)"
    }

    /// Lower case, one space between words, without the invisible marks some names carry ("\u{200E}WhatsApp").
    private static func clean(_ name: String) -> String? {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        let words = visible.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : words
    }

    /// One app, two names.
    private static let aliases: [String: String] = [
        "chrome": "google chrome",
        "gemini": "google gemini",
        "vs code": "visual studio code",
        "code": "visual studio code",
        "zoom.us": "zoom",
        "teams": "microsoft teams",
        "twitter": "x",
        "apple music": "music",
        "apple books": "books",
        "apple tv": "tv",
        "settings": "system settings",
        "system preferences": "system settings",
        "reader": "readwise reader",
    ]

    /// The names its app may have on a Mac, for finding it there when another device logged it.
    public var macNames: [String] {
        [appName] + Self.aliases.filter { $0.value == appName }.map(\.key).sorted()
    }

    /// Of App Store results, in order, the one that is this app; nil when none clearly is.
    public func storeMatch(in names: [String]) -> Int? {
        let found = names.map { Self.clean($0) ?? "" }
        if let exact = found.firstIndex(of: appName) { return exact }
        // "Bevel: AI Health Coach", "Gmail - Email by Google"
        let separators = [":", " - ", " – ", " — ", " | ", " ("]
        if let titled = found.firstIndex(where: { name in separators.contains { name.hasPrefix(appName + $0) } }) { return titled }
        // "Intervals Companion" is "Intervals.icu Companion", but only as the first result.
        let wanted = Self.words(appName)
        guard wanted.count > 1, let first = found.first, Set(wanted).isSubset(of: Self.words(first)) else { return nil }
        return 0
    }

    private static func words(_ name: String) -> [String] {
        name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// Where an icon came from. The better source stands: once a Mac that has the app shares its icon, it replaces a
/// picture found online on every device.
public enum IconSource: Int, Codable, Sendable {
    case online = 1
    case installedApp = 2
}
