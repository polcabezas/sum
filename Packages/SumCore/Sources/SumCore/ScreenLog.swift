import Foundation

// Apple's own record of which app was on screen, as iPhones, iPads and Macs share it between one person's devices
// (the App.InFocus stream). It isn't documented, so anything unexpected reads as "unreadable", never as "nothing used".

/// An app coming to the front of a device's screen, or leaving it.
public struct ScreenEvent: Sendable, Hashable {
    public var date: Date
    public var bundleID: String
    public var isInFront: Bool

    public init(date: Date, bundleID: String, isInFront: Bool) {
        self.date = date
        self.bundleID = bundleID
        self.isInFront = isInFront
    }
}

/// Reads the files the log is kept in ("SEGB"): entries one after the other, and a table at the end saying where each
/// ends and whether it still counts.
public enum ScreenLogFile {
    public struct Unreadable: Error {}

    private static let headerSize = 32
    private static let live: Int32 = 1

    public static func events(in data: Data) throws -> [ScreenEvent] {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return [] }
        guard bytes.count >= headerSize, Array(bytes[0..<4]) == Array("SEGB".utf8) else { throw Unreadable() }
        let count = Int(int32(bytes, 4))
        let table = bytes.count - count * 16
        guard count >= 0, table >= headerSize else { throw Unreadable() }
        let entries = (0..<count)
            .map { (end: Int(int32(bytes, table + $0 * 16)), state: int32(bytes, table + $0 * 16 + 4)) }
            .sorted { $0.end < $1.end }

        var events: [ScreenEvent] = []
        var liveEntries = 0
        var start = 0
        for entry in entries {
            let from = headerSize + start + 8, to = headerSize + entry.end
            guard to <= table else { throw Unreadable() }
            start = (entry.end + 3) & ~3
            guard entry.state == live, from < to else { continue }
            liveEntries += 1
            if let event = event(bytes[from..<to]) { events.append(event) }
        }
        // Entries, but not one that makes sense: Apple changed what is in them.
        if liveEntries > 0, events.isEmpty { throw Unreadable() }
        return events
    }

    /// Field 3: in front (1) or leaving (0). 4: when. 6: the app.
    private static func event(_ bytes: ArraySlice<UInt8>) -> ScreenEvent? {
        var index = bytes.startIndex
        func varint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while index < bytes.endIndex, shift < 64 {
                let byte = bytes[index]
                index += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return value }
                shift += 7
            }
            return nil
        }
        var isInFront: Bool?, date: Date?, bundleID: String?
        while index < bytes.endIndex {
            guard let key = varint(), key >> 3 != 0 else { break }
            switch key & 7 {
            case 0:
                guard let value = varint() else { return nil }
                if key >> 3 == 3 { isInFront = value != 0 }
            case 1:
                guard bytes.endIndex - index >= 8 else { return nil }
                if key >> 3 == 4 {
                    let raw = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[index + $1]) << UInt64($1 * 8) }
                    date = Date(timeIntervalSinceReferenceDate: Double(bitPattern: raw))
                }
                index += 8
            case 2:
                guard let length = varint(), length <= UInt64(bytes.endIndex - index) else { return nil }
                let end = index + Int(length)
                if key >> 3 == 6 { bundleID = String(decoding: bytes[index..<end], as: UTF8.self) }
                index = end
            case 5:
                guard bytes.endIndex - index >= 4 else { return nil }
                index += 4
            default:
                return nil
            }
        }
        // 2020 to 2100: anything else isn't a time.
        guard let isInFront, let date, let bundleID, !bundleID.isEmpty,
              (600_000_000...3_200_000_000).contains(date.timeIntervalSinceReferenceDate) else { return nil }
        return ScreenEvent(date: date, bundleID: bundleID, isInFront: isInFront)
    }

    private static func int32(_ bytes: [UInt8], _ at: Int) -> Int32 {
        Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[at + $1]) << UInt32($1 * 8) })
    }
}

/// An app's unbroken time on screen.
public struct ScreenSpan: Sendable, Hashable {
    public var bundleID: String
    public var domain: String?
    public var start: Date
    public var end: Date

    public init(bundleID: String, domain: String? = nil, start: Date, end: Date) {
        self.bundleID = bundleID
        self.domain = domain
        self.start = start
        self.end = end
    }

    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// One device's log, read whole: what was on screen, and until when that is settled.
public struct ScreenLog: Sendable {
    /// Back in the same app this soon (a look at Control Center, an ad that opened another app by mistake and was
    /// closed at once) is one visit.
    static let rejoin: TimeInterval = 15
    /// Shorter visits are passing through.
    static let shortest: TimeInterval = 3

    /// The first moment the log knows of.
    public let start: Date?
    /// Everything before this is final. Later visits may still grow, so they wait for the next batch.
    public let settledUntil: Date?
    public let spans: [ScreenSpan]
    private let eventDates: [Date]

    public init(events: [ScreenEvent]) {
        let events = events.sorted { ($0.date, $0.isInFront ? 1 : 0, $0.bundleID) < ($1.date, $1.isInFront ? 1 : 0, $1.bundleID) }
        eventDates = events.map(\.date)
        start = events.first?.date

        var open: (bundleID: String, start: Date)?
        var visits: [ScreenSpan] = []
        for event in events {
            if let current = open, event.isInFront ? current.bundleID != event.bundleID : current.bundleID == event.bundleID {
                // Without a "left" event of its own, an app ends when the next one starts.
                visits.append(ScreenSpan(bundleID: current.bundleID, start: current.start, end: event.date))
                open = nil
            }
            if event.isInFront, open == nil { open = (event.bundleID, event.date) }
        }
        var spans = Self.joined(visits.filter { !Self.isSystem($0.bundleID) })

        var settled = open.map(\.start) ?? events.last?.date
        // The last visit could still be the first half of one.
        if let last = spans.last, let until = settled, until.timeIntervalSince(last.end) <= Self.rejoin {
            spans.removeLast()
            settled = last.start
        }
        self.spans = spans
        settledUntil = settled
    }

    /// Whether the log knows of anything within `seconds` of a moment.
    func hasEvent(near date: Date, within seconds: TimeInterval) -> Bool {
        var low = 0, high = eventDates.count
        while low < high {
            let mid = (low + high) / 2
            if eventDates[mid] < date.addingTimeInterval(-seconds) { low = mid + 1 } else { high = mid }
        }
        return low < eventDates.count && eventDates[low] <= date.addingTimeInterval(seconds)
    }

    /// Cuts time in a browser by the site open: at any moment the page opened last, as pages left in other tabs stay in
    /// the log for hours.
    public static func split(_ visit: ScreenSpan, by sites: [ScreenSpan]) -> [ScreenSpan] {
        let pages = sites.filter { $0.bundleID == visit.bundleID && $0.start < visit.end && $0.end > visit.start }.sorted { $0.start < $1.start }
        guard !pages.isEmpty else { return [visit] }
        let cuts = Set([visit.start, visit.end] + pages.flatMap { [max($0.start, visit.start), min($0.end, visit.end)] }).sorted()
        var parts: [ScreenSpan] = []
        for (from, to) in zip(cuts, cuts.dropFirst()) {
            let site = pages.last { $0.start <= from && $0.end >= to }?.domain
            if let last = parts.last, last.domain == site {
                parts[parts.count - 1].end = to
            } else {
                parts.append(ScreenSpan(bundleID: visit.bundleID, domain: site, start: from, end: to))
            }
        }
        return parts
    }

    /// Visits in order, with passing ones gone and those broken off for a moment in one piece.
    public static func joined(_ visits: [ScreenSpan]) -> [ScreenSpan] {
        var spans: [ScreenSpan] = []
        for visit in visits where visit.end > visit.start {
            if let last = spans.last, last.bundleID == visit.bundleID, last.domain == visit.domain, visit.start.timeIntervalSince(last.end) <= rejoin {
                spans[spans.count - 1].end = max(last.end, visit.end)
            } else {
                if let last = spans.last, last.end.timeIntervalSince(last.start) < shortest {
                    spans.removeLast()
                    // What was before the passing visit goes on.
                    if let before = spans.last, before.bundleID == visit.bundleID, before.domain == visit.domain, visit.start.timeIntervalSince(before.end) <= rejoin {
                        spans[spans.count - 1].end = visit.end
                        continue
                    }
                }
                spans.append(visit)
            }
        }
        if let last = spans.last, last.end.timeIntervalSince(last.start) < shortest { spans.removeLast() }
        return spans
    }

    /// The system's own surfaces: Home Screen, Control Center, lock screens, permission sheets. Not apps in use.
    public static func isSystem(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        if systemIDs.contains(id) || id.hasPrefix("com.apple.springboard") { return true }
        // Sheets apps borrow from the system, all but the phone.
        return id.hasPrefix("com.apple.") && id != "com.apple.incallservice" && id != "com.apple.passbookuiservice"
            && (id.hasSuffix("service") || id.hasSuffix("ui") || id.hasSuffix("agent"))
    }

    private static let systemIDs: Set<String> = [
        "com.apple.control-center", "com.apple.sleeplockscreen", "com.apple.carplaysplashscreen", "com.apple.posterboard",
        "com.apple.loginwindow", "com.apple.screensaver.engine", "com.apple.dock", "sbspotlightalert", "com.apple.windowmanager"
    ]
}

// MARK: - Names

/// The name an app goes by, from its bundle ID.
public struct ScreenAppNames: Sendable {
    /// Names the person gave in Shortcuts, which start at the same moments as the log's visits.
    private var learned: [String: String] = [:]
    /// Names from Shortcuts that no app was matched to yet.
    private var spare: [String] = []

    /// Learns from a device's live sessions: each began as the log says some app came to the front. `stored` are its
    /// sessions from the log, whose names stay as they are.
    public init(log: ScreenLog, estimates: [ActivityRecord], stored: [ActivityRecord] = []) {
        var votes: [String: [String: Int]] = [:]
        var index = 0
        for estimate in estimates.sorted(by: { $0.startDate < $1.startDate }) {
            while index < log.spans.count, log.spans[index].start < estimate.startDate.addingTimeInterval(-ScreenLogUpdate.sameMoment) { index += 1 }
            let near = log.spans[index...].prefix { $0.start <= estimate.startDate.addingTimeInterval(ScreenLogUpdate.sameMoment) }
            guard near.count == 1, let span = near.first else { continue }
            votes[span.bundleID, default: [:]][Self.clean(estimate.appName), default: 0] += 1
        }
        // A name belongs to one app, the one it fits most often.
        var owners: [String: (bundleID: String, count: Int)] = [:]
        for (bundleID, names) in votes {
            let total = names.values.reduce(0, +)
            guard let best = names.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.value * 2 > total else { continue }
            if let owner = owners[best.key], (owner.count, bundleID) > (best.value, owner.bundleID) { continue }
            owners[best.key] = (bundleID, best.value)
        }
        for (name, owner) in owners { learned[owner.bundleID] = name }
        for record in stored where record.source == .iosScreenTime { learned[record.bundleID] = record.appName }
        let taken = Set(learned.values).union(Self.apple.values)
        spare = Set(estimates.map { Self.clean($0.appName) }).subtracting(taken).filter { $0.count >= 4 }.sorted()
    }

    /// The name for an app with this App Store title (nil when it has none). A name used in Shortcuts that begins or
    /// ends the title, and is in the ID too, is the same app: "Hevy" for "Hevy Rutinas Gym", com.hevyapp.hevy.
    public func name(_ bundleID: String, title: String?) -> String {
        if let known = known(bundleID) { return known }
        guard let title = title.map(Self.short) else { return Self.guess(bundleID) }
        let padded = " \(title.lowercased()) ", id = bundleID.lowercased()
        return spare.first {
            let name = $0.lowercased()
            return (padded.hasPrefix(" \(name) ") || padded.hasSuffix(" \(name) ")) && id.contains(name.replacingOccurrences(of: " ", with: ""))
        } ?? title
    }

    /// nil when only a lookup can tell.
    public func known(_ bundleID: String) -> String? { learned[bundleID] ?? Self.apple[bundleID.lowercased()] }

    /// Without the invisible marks some App Store names begin with, or spaces around.
    public static func clean(_ name: String) -> String {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An App Store title without its tagline: "Revolut: Send, spend and save" is "Revolut".
    public static func short(_ title: String) -> String {
        let title = clean(title)
        let cut = [": ", " - ", " – ", " — ", " | ", " by "].compactMap { title.range(of: $0)?.lowerBound }.min() ?? title.endIndex
        let name = String(title[..<cut]).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? title : name
    }

    /// The last resort: "com.acme.photo-editor" is "Photo Editor".
    public static func guess(_ bundleID: String) -> String {
        let generic: Set<String> = ["app", "ios", "iphone", "ipad", "mobile", "client", "prod", "release"]
        let parts = bundleID.split(separator: ".").map(String.init)
        let part = parts.dropFirst().last { !generic.contains($0.lowercased()) } ?? parts.last ?? bundleID
        return part.split(whereSeparator: { "-_".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private static let apple: [String: String] = [
        "com.apple.incallservice": "Phone", "com.apple.mobilephone": "Phone", "com.apple.facetime": "FaceTime",
        "com.apple.mobileslideshow": "Photos", "com.apple.camera": "Camera", "com.apple.mobilesafari": "Safari",
        "com.apple.calculator": "Calculator", "com.apple.passbookuiservice": "Wallet", "com.apple.passbook": "Wallet",
        "com.apple.health": "Health", "com.apple.fitness": "Fitness", "com.apple.preferences": "Settings",
        "com.apple.webapp": "Web App", "com.apple.mobilenotes": "Notes", "com.apple.shortcuts": "Shortcuts",
        "com.apple.weather": "Weather", "com.apple.preview": "Preview", "com.apple.documentsapp": "Files",
        "com.apple.reminders": "Reminders", "com.apple.appstore": "App Store", "com.apple.bridge": "Watch",
        "com.apple.store.jolly": "Apple Store", "com.apple.testflight": "TestFlight", "com.apple.music": "Music",
        "com.apple.passwords": "Passwords", "com.apple.mobilesms": "Messages", "com.apple.mobiletimer": "Clock",
        "com.apple.maps": "Maps", "com.apple.translate": "Translate", "com.apple.mobilemail": "Mail",
        "com.apple.mobilecal": "Calendar", "com.apple.tv": "TV", "com.apple.podcasts": "Podcasts",
        "com.apple.ibooks": "Books", "com.apple.news": "News", "com.apple.findmy": "Find My", "com.apple.home": "Home",
        "com.apple.voicememos": "Voice Memos", "com.apple.stocks": "Stocks", "com.apple.compass": "Compass",
        "com.apple.tips": "Tips", "com.apple.freeform": "Freeform", "com.apple.journal": "Journal",
        "com.apple.finder": "Finder", "com.apple.safari": "Safari", "com.apple.systempreferences": "System Settings",
        "com.apple.terminal": "Terminal", "com.apple.activitymonitor": "Activity Monitor", "com.apple.mail": "Mail",
        "com.apple.ical": "Calendar", "com.apple.notes": "Notes"
    ]
}

// MARK: - Reconciling

/// What a device's log changes in its sessions: the log's visits come in, and the live estimates they replace go.
///
/// The log is read whole every time, so nothing depends on where the last read stopped, and these rules keep it safe:
/// - A session from the log is only ever added, under an ID made of device, app and start. Once there it is never
///   changed or added again, so both Macs agree and anything the person edits or deletes stays that way.
/// - What the log doesn't know is kept: it forgets after four weeks.
/// - An estimate is replaced only up to where the log is settled, and its hand-picked category moves over.
public struct ScreenLogUpdate: Sendable {
    /// A live session and the log's visit it stands for begin this close together.
    static let sameMoment: TimeInterval = 3

    public struct Estimate: Sendable, Hashable {
        public var id: String
        /// Where it starts now; its end when nothing is left of it.
        public var start: Date
    }

    public struct Labels: Sendable, Hashable {
        public var id: String
        public var categoryID: String?
        public var notWatching: Bool
    }

    public private(set) var added: [ActivityRecord] = []
    public private(set) var estimates: [Estimate] = []
    /// Labels picked by hand on an estimate whose visits were in already.
    public private(set) var labels: [Labels] = []

    public var isEmpty: Bool { added.isEmpty && estimates.isEmpty && labels.isEmpty }

    /// `stored` are the device's sessions from the log's start on, emptied ones too, and `older` whether it has any
    /// from the log before that. `name` and `category` give new sessions theirs.
    public init(
        log: ScreenLog, deviceID: String, deviceName: String, deviceKind: DeviceKind,
        stored: [ActivityRecord], older: Bool,
        name: (String) -> String, category: (ActivityRecord) -> String
    ) {
        guard let start = log.start, let settled = log.settledUntil else { return }
        let fromLog = stored.filter { $0.source == .iosScreenTime }
        let known = Set(fromLog.map(\.id))
        let live = stored.filter { Self.isEstimate($0) && $0.endDate > $0.startDate && $0.startDate >= start.addingTimeInterval(-Self.sameMoment) }

        var spans = log.spans
        // The oldest visit may be what is left of one that was in already.
        if older || fromLog.contains(where: { $0.startDate < start.wholeSecond }) { spans.removeFirst(min(1, spans.count)) }

        for estimate in live where estimate.startDate < settled {
            let overlapping = spans.filter { $0.start < estimate.endDate && $0.end > estimate.startDate }
            // A hole in the log: nothing from around then, so the estimate is all there is.
            if overlapping.isEmpty, !log.hasEvent(near: estimate.startDate, within: 60) { continue }
            // To the second, as sessions are kept: what starts with the first visit still open is left as it is.
            let cut = min(estimate.endDate, settled.wholeSecond)
            if cut > estimate.startDate { estimates.append(Estimate(id: estimate.id, start: cut)) }
        }

        let picked = live.filter { $0.labelledByHand == true || $0.notWatching == true }
        for span in spans {
            let id = Self.id(deviceID: deviceID, span: span)
            var record = ActivityRecord(
                id: id, deviceID: deviceID, deviceName: deviceName, deviceKind: deviceKind,
                bundleID: span.bundleID, appName: name(span.bundleID),
                startDate: span.start.wholeSecond, endDate: span.end.wholeSecond, source: .iosScreenTime
            )
            let hand = picked.first {
                $0.startDate < span.end && $0.endDate > span.start
                    && ScreenAppNames.clean($0.appName).caseInsensitiveCompare(record.appName) == .orderedSame
            }
            if known.contains(id) {
                if let hand, let match = fromLog.first(where: { $0.id == id }), match.endDate > match.startDate,
                   hand.labelledByHand == true && match.labelledByHand != true || hand.notWatching == true && match.notWatching != true {
                    labels.append(Labels(id: id, categoryID: hand.labelledByHand == true ? hand.categoryID : nil, notWatching: hand.notWatching == true))
                }
                continue
            }
            // Another Mac's log began in the middle of this visit, and the rest of it is in already.
            if fromLog.contains(where: { $0.startDate < record.endDate && $0.endDate > record.startDate }) { continue }
            record.notWatching = hand?.notWatching
            if let hand, hand.labelledByHand == true {
                record.labelledByHand = true
                record.categoryID = hand.categoryID
            } else {
                record.categoryID = category(record)
            }
            added.append(record)
        }
    }

    public static func id(deviceID: String, span: ScreenSpan) -> String {
        "log-\(deviceID)-\(span.bundleID)-\(Int(span.start.timeIntervalSinceReferenceDate.rounded(.down)))"
    }

    /// Timed live by Shortcuts. A usage the person typed in ("logged.…") is theirs, and stays.
    public static func isEstimate(_ record: ActivityRecord) -> Bool {
        record.source == .iosShortcut && !record.bundleID.hasPrefix("logged.")
    }

    /// Which device a log belongs to: the one whose live sessions began when the log says an app came up. Emptied
    /// ones count too, they keep their start. nil while there is too little to be sure.
    public static func device(of log: ScreenLog, among estimates: [String: [Date]]) -> String? {
        guard let start = log.start, let settled = log.settledUntil else { return nil }
        let shares = estimates.compactMap { device, dates -> (device: String, share: Double)? in
            let inside = dates.filter { $0 >= start && $0 < settled }
            guard inside.count >= 5 else { return nil }
            let matches = inside.filter { log.hasEvent(near: $0, within: sameMoment) }.count
            return (device, Double(matches) / Double(inside.count))
        }.sorted { $0.share > $1.share }
        guard let best = shares.first, best.share >= 0.6, shares.count < 2 || shares[1].share < best.share - 0.3 else { return nil }
        return best.device
    }
}
