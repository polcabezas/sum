import CryptoKit
import Foundation

// Google Calendar API v3, the parts sum. uses: the calendar list, events in a range, sum.'s own events changed since a
// time, and writing planned sessions as events. Requests are built and responses read here, with no network: the
// app hands `GoogleCalendarClient` a transport (URLSession in the app, a fake in tests).

// MARK: - Dates

/// RFC 3339, as Google writes it: "2026-12-14T16:45:00+01:00", "2026-12-10T09:12:44.123Z".
public enum RFC3339 {
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func date(_ string: String) -> Date? {
        plain.date(from: string) ?? fractional.date(from: string)
    }

    /// In UTC: "2026-12-14T15:45:00Z".
    public static func string(_ date: Date) -> String {
        plain.string(from: date)
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(string) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not RFC 3339: \(string)"))
            }
            return date
        }
        return decoder
    }
}

// MARK: - Models

/// One calendar of an account, from its calendar list.
public struct GoogleCalendarEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var summary: String?
    /// The name you gave a calendar someone shared with you.
    public var summaryOverride: String?
    public var backgroundColor: String?
    public var foregroundColor: String?
    public var primary: Bool?
    /// "owner", "writer", "reader" or "freeBusyReader".
    public var accessRole: String?
    public var selected: Bool?
    public var hidden: Bool?
    public var timeZone: String?
    public var description: String?

    public init(id: String, summary: String? = nil, backgroundColor: String? = nil, primary: Bool? = nil, accessRole: String? = "owner") {
        self.id = id
        self.summary = summary
        self.backgroundColor = backgroundColor
        self.primary = primary
        self.accessRole = accessRole
    }

    public var name: String { summaryOverride ?? summary ?? id }
    /// The calendar sum. made for itself in this account.
    public var isSumCalendar: Bool { description == SumCalendar.marker && isWritable }
    public var isPrimary: Bool { primary == true }
    /// sum. can write planned sessions here.
    public var isWritable: Bool { accessRole == "owner" || accessRole == "writer" }
    public var colorHex: String { backgroundColor ?? "#5484ED" }
}

/// A start or end: a time (`dateTime`), or a whole day (`date`, "2026-12-14", the end exclusive).
public struct GoogleEventTime: Codable, Sendable, Hashable {
    public var dateTime: Date?
    public var date: String?
    public var timeZone: String?

    public init(dateTime: Date? = nil, date: String? = nil, timeZone: String? = nil) {
        self.dateTime = dateTime
        self.date = date
        self.timeZone = timeZone
    }

    /// The instant: the time, or the day's local midnight.
    public func resolved(calendar: Calendar = .current) -> Date? {
        if let dateTime { return dateTime }
        guard let date else { return nil }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

public struct GoogleEventPerson: Codable, Sendable, Hashable {
    public var email: String?
    public var displayName: String?
    /// This account.
    public var isSelf: Bool?
    public var responseStatus: String?

    private enum CodingKeys: String, CodingKey {
        case email, displayName, responseStatus
        case isSelf = "self"
    }
}

public struct GoogleExtendedProperties: Codable, Sendable, Hashable {
    public var `private`: [String: String]?
    public var shared: [String: String]?

    public init(private: [String: String]? = nil, shared: [String: String]? = nil) {
        self.private = `private`
        self.shared = shared
    }
}

public struct GoogleEvent: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// "confirmed", "tentative" or "cancelled".
    public var status: String?
    public var summary: String?
    public var description: String?
    public var location: String?
    public var htmlLink: String?
    public var hangoutLink: String?
    public var colorId: String?
    public var start: GoogleEventTime?
    public var end: GoogleEventTime?
    public var recurringEventId: String?
    public var originalStartTime: GoogleEventTime?
    public var recurrence: [String]?
    public var extendedProperties: GoogleExtendedProperties?
    public var updated: Date?
    public var creator: GoogleEventPerson?
    public var organizer: GoogleEventPerson?
    public var attendees: [GoogleEventPerson]?
    /// "transparent" shows as free.
    public var transparency: String?
    public var visibility: String?
    /// "default", "focusTime", "outOfOffice", "workingLocation", "birthday", "fromGmail".
    public var eventType: String?

    public init(id: String, summary: String? = nil, start: GoogleEventTime? = nil, end: GoogleEventTime? = nil) {
        self.id = id
        self.summary = summary
        self.start = start
        self.end = end
    }

    public var isCancelled: Bool { status == "cancelled" }
    public var isAllDay: Bool { start?.date != nil && start?.dateTime == nil }

    public func interval(calendar: Calendar = .current) -> DateInterval? {
        guard let start = start?.resolved(calendar: calendar), let end = end?.resolved(calendar: calendar), end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// You said no to it.
    public var isDeclined: Bool {
        attendees?.contains { $0.isSelf == true && $0.responseStatus == "declined" } ?? false
    }

    public var marker: [String: String] { extendedProperties?.private ?? [:] }
}

// MARK: - sum.'s own calendar

/// Each account has one calendar sum. makes itself, named "sum.": every event in it is a planned session (or an
/// entry, if entries are written to Google), and sum. writes nowhere else.
public enum SumCalendar {
    public static let name = "sum."
    /// Its description, by which every device knows it (the name can be changed in Google).
    public static let marker = "Planned sessions and focus time from sum. Everything here is tracked by sum."
    /// Lets sum. make calendars and change their events, and nothing else.
    public static let scope = "https://www.googleapis.com/auth/calendar.app.created"

    /// The body that makes it.
    public static func body(timeZone: TimeZone = .current) -> [String: String] {
        ["summary": name, "description": marker, "timeZone": timeZone.identifier]
    }
}

/// What reaches Google, and how, chosen in Settings › Integrations.
public struct CalendarPreferences: Codable, Sendable, Hashable {
    public enum NewSessions: String, Codable, Sendable, CaseIterable { case sumCalendar, onlyInSum }
    public enum Reach: String, Codable, Sendable, CaseIterable { case planned, plannedAndEntries, nothing }
    public enum AfterRun: String, Codable, Sendable, CaseIterable { case markResult, rewrite }
    public enum Missed: String, Codable, Sendable, CaseIterable { case mark, leave, delete }

    public var newSessions: NewSessions = .sumCalendar
    public var reach: Reach = .planned
    public var afterRun: AfterRun = .markResult
    public var missed: Missed = .mark

    public init() {}
}

// MARK: - Marking sum.'s events

/// How sum. marks its events: private extended properties on the event, which only this calendar's copy carries.
public enum SumEventMarker {
    /// "1" on every event that is a sum. planned session; "0" once unlinked.
    public static let session = "sumSession"
    public static let plannedID = "sumPlannedID"
    public static let blocks = "sumBlocks"
    public static let projectID = "sumProjectID"
    /// On events that log a focus entry ("1"): shown as entries in sum., never planned sessions.
    public static let entry = "sumEntry"

    public static func isEntry(_ event: GoogleEvent) -> Bool { event.marker[entry] == "1" }

    /// The query that finds only sum.'s events: `privateExtendedProperty=sumSession=1`.
    public static let filter = "\(session)=1"

    public static func properties(for session: PlannedSession) -> [String: String] {
        var properties = [
            Self.session: "1",
            plannedID: session.id,
            blocks: session.blocksApps ? "1" : "0",
        ]
        properties[projectID] = session.projectID ?? ""
        return properties
    }

    /// What unlinking writes: the event stays, sum. lets go of it.
    public static let unlinked = [session: "0", plannedID: ""]

    /// The planned session an event belongs to, if it is a linked sum. event.
    public static func plannedID(of event: GoogleEvent) -> String? {
        let marker = event.marker
        guard marker[session] == "1", let id = marker[plannedID], !id.isEmpty else { return nil }
        return id
    }
}

/// Event IDs for sum.'s events. A session made in sum. gets an ID derived from its own (base32hex, as Google
/// allows client-chosen IDs to be), so two devices writing the same session never make two events.
public enum GoogleEventID {
    private static let alphabet = Array("0123456789abcdefghijklmnopqrstuv")

    public static func forPlanned(_ plannedID: String) -> String {
        "sum" + base32hex(Data(plannedID.utf8))
    }

    /// A focus entry's event ("e" can't start a planned one's, which all begin "sum").
    public static func forEntry(_ recordID: String) -> String {
        "e" + base32hex(Data(recordID.utf8)).prefix(1000)
    }

    /// The planned session a sum.-made event ID stands for.
    public static func plannedID(fromEventID eventID: String) -> String? {
        guard eventID.hasPrefix("sum") else { return nil }
        let body = eventID.dropFirst(3).split(separator: "_").first.map(String.init) ?? ""
        guard let data = decodeBase32hex(body) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The ID of one occurrence of a recurring event: "<id>_20261214T080000Z".
    public static func instance(of eventID: String, start: Date) -> String {
        "\(eventID)_\(utcBasic(start))"
    }

    static func utcBasic(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func base32hex(_ data: Data) -> String {
        var output = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
        }
        if bits > 0 { output.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return output
    }

    static func decodeBase32hex(_ string: String) -> Data? {
        var bytes: [UInt8] = []
        var buffer = 0
        var bits = 0
        for char in string {
            guard let value = alphabet.firstIndex(of: char) else { return nil }
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                bytes.append(UInt8((buffer >> (bits - 8)) & 0xFF))
                bits -= 8
            }
        }
        return Data(bytes)
    }
}

// MARK: - Writing events

/// The body sum. sends to insert or patch one of its events.
public struct GoogleEventWrite: Codable, Sendable, Hashable {
    public struct Time: Codable, Sendable, Hashable {
        public var dateTime: String
        public var timeZone: String
    }

    public var id: String?
    public var summary: String
    public var description: String?
    public var start: Time
    public var end: Time
    public var recurrence: [String]?
    public var extendedProperties: GoogleExtendedProperties
    /// "confirmed": brings back an event deleted before under the same ID.
    public var status: String?
    /// "transparent" shows as free (a missed session); "opaque" busy.
    public var transparency: String?

    /// What `session` should look like in Google, with `interval` as its times: the planned ones while upcoming,
    /// the entry's once it ran (a one-off), or the occurrence's (one day of a series, written to its instance).
    /// A linked event keeps its own description and never gains a recurrence.
    public static func make(
        for session: PlannedSession,
        interval: DateInterval? = nil,
        title: String,
        projectName: String? = nil,
        isInstance: Bool = false,
        timeZone: TimeZone = .current,
        calendar: Calendar = .current
    ) -> GoogleEventWrite {
        let times = interval ?? session.interval
        let made = session.origin == .sum
        var lines = ["Planned in sum."]
        if let projectName { lines.append("Project: \(projectName)") }
        lines.append(session.blocksApps ? "Blocks apps and sites while it runs." : "Tracks time only.")
        return GoogleEventWrite(
            id: nil,
            summary: title,
            description: made ? lines.joined(separator: "\n") : nil,
            start: Time(dateTime: RFC3339.string(times.start), timeZone: timeZone.identifier),
            end: Time(dateTime: RFC3339.string(times.end), timeZone: timeZone.identifier),
            recurrence: made && !isInstance && session.isRecurring ? GoogleRecurrence.rules(for: session, timeZone: timeZone, calendar: calendar) : nil,
            extendedProperties: GoogleExtendedProperties(private: SumEventMarker.properties(for: session)),
            status: nil,
            transparency: nil
        )
    }

    /// The plan, with its outcome in the title and what actually ran in the description; a missed one shows free.
    public func marked(_ outcome: PlannedOutcome, title: String, timeZone: TimeZone = .current) -> GoogleEventWrite {
        var write = self
        write.summary = outcome.googleTitle(title)
        var lines = [outcome.status.label + ": " + outcome.summary]
        if let actual = outcome.actual {
            let format = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
            lines.append("Ran \(actual.start.formatted(format)) to \(actual.end.formatted(format)).")
        }
        if let description { lines.append(""); lines.append(description) }
        write.description = lines.joined(separator: "\n")
        write.transparency = outcome.status == .missed ? "transparent" : "opaque"
        return write
    }

    /// A focus entry written to Google (when entries are chosen to reach it): its task, times and project.
    public static func entry(id recordID: String, title: String, interval: DateInterval, projectName: String?, timeZone: TimeZone = .current) -> GoogleEventWrite {
        GoogleEventWrite(
            id: nil,
            summary: title,
            description: (["Tracked in sum."] + (projectName.map { ["Project: \($0)"] } ?? [])).joined(separator: "\n"),
            start: Time(dateTime: RFC3339.string(interval.start), timeZone: timeZone.identifier),
            end: Time(dateTime: RFC3339.string(interval.end), timeZone: timeZone.identifier),
            recurrence: nil,
            extendedProperties: GoogleExtendedProperties(private: [SumEventMarker.entry: "1", "sumEntryID": recordID]),
            status: nil,
            transparency: nil
        )
    }

    /// A short, stable digest: when it matches what was last written, there is nothing to send.
    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// Repeats as RFC 5545 rules, both ways.
public enum GoogleRecurrence {
    public static func rules(for session: PlannedSession, timeZone: TimeZone, calendar: Calendar = .current) -> [String]? {
        var rule: String
        switch session.repeats {
        case .never: return nil
        case .daily: rule = "RRULE:FREQ=DAILY"
        case .weekdays: rule = "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        case .weekly: rule = "RRULE:FREQ=WEEKLY"
        }
        if let until = session.repeatUntil {
            let lastDay = calendar.startOfDay(for: until)
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: lastDay)?.addingTimeInterval(-1) ?? until
            rule += ";UNTIL=\(GoogleEventID.utcBasic(endOfDay))"
        }
        var rules = [rule]
        // Skipped occurrences, at their local start time in the event's zone.
        var zoned = calendar
        zoned.timeZone = timeZone
        let time = zoned.dateComponents([.hour, .minute, .second], from: session.start)
        for key in session.skipped.sorted() {
            rules.append(String(format: "EXDATE;TZID=%@:%@T%02d%02d%02d", timeZone.identifier, key, time.hour ?? 0, time.minute ?? 0, time.second ?? 0))
        }
        return rules
    }

    /// The repeat a Google rule stands for, when sum. can show it; nil leaves the session's own.
    public static func parse(_ rules: [String]?, start: Date, calendar: Calendar = .current) -> (repeats: PlannedRepeat, until: Date?)? {
        guard let rules else { return (.never, nil) }
        guard let rule = rules.first(where: { $0.hasPrefix("RRULE:") }) else { return (.never, nil) }
        var parts: [String: String] = [:]
        for pair in rule.dropFirst(6).split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { parts[String(kv[0])] = String(kv[1]) }
        }
        guard parts["INTERVAL"] == nil || parts["INTERVAL"] == "1", parts["COUNT"] == nil else { return nil }
        var until: Date?
        if let value = parts["UNTIL"] {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let digits = value.filter(\.isNumber)
            if digits.count >= 8, let y = Int(digits.prefix(4)), let m = Int(digits.dropFirst(4).prefix(2)), let d = Int(digits.dropFirst(6).prefix(2)) {
                let h = digits.count >= 14 ? Int(digits.dropFirst(8).prefix(2)) ?? 0 : 0
                let mi = digits.count >= 14 ? Int(digits.dropFirst(10).prefix(2)) ?? 0 : 0
                until = utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi)).map { calendar.startOfDay(for: $0) }
            }
        }
        switch (parts["FREQ"], parts["BYDAY"]) {
        case ("DAILY", nil): return (.daily, until)
        case ("WEEKLY", "MO,TU,WE,TH,FR"): return (.weekdays, until)
        case ("WEEKLY", nil): return (.weekly, until)
        case ("WEEKLY", let day?):
            let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
            return day == codes[calendar.component(.weekday, from: start) - 1] ? (.weekly, until) : nil
        default: return nil
        }
    }
}

// MARK: - Which way things go

/// The rule between Google Calendar and sum.:
/// - Each account's "sum." calendar is sum.'s (`SumCalendar`): every planned session is written there, and every
///   timed event added there in Google becomes a planned session.
/// - Every other calendar is read-only context in its colour. It counts in no totals and starts no timer. "Plan a
///   session here" makes a session in "sum." that follows the event (`PlannedSession.source`); the event itself is
///   never changed.
public enum CalendarSyncRule {
    public enum Role: Equatable, Sendable {
        /// Shown, read-only. Nothing else.
        case context
        /// A sum. planned session written to Google (made in sum., or linked).
        case session(plannedID: String)
        /// In a tracked calendar: sum. links it on sight.
        case trackable
    }

    public static func role(of event: GoogleEvent, calendarTracked: Bool, now: Date, calendar: Calendar = .current) -> Role {
        if let id = SumEventMarker.plannedID(of: event) { return .session(plannedID: id) }
        guard calendarTracked, isLinkable(event, now: now, calendar: calendar) else { return .context }
        return .trackable
    }

    /// Timed, live, not declined, not a recurring master rule (only single events and expanded instances),
    /// not an out-of-office or working-location marker, and still to come.
    public static func isLinkable(_ event: GoogleEvent, now: Date, calendar: Calendar = .current) -> Bool {
        guard !event.isCancelled, !event.isAllDay, !event.isDeclined,
              event.recurrence == nil,
              event.marker[SumEventMarker.session] != "0",
              ["default", "focusTime", nil].contains(event.eventType),
              let interval = event.interval(calendar: calendar) else { return false }
        return interval.end > now && interval.duration >= PlannedRules.minimumLength
    }

    /// sum. → Google: which sessions get written.
    public static func mirrors(_ session: PlannedSession) -> Bool {
        session.calendar != nil
    }

    /// The ID a linked event's session takes: the same on every device, so two that link it make one session.
    public static func plannedID(forLinkedEvent eventID: String) -> String {
        "gcal-\(eventID)"
    }

    /// "Track in sum.": the planned session that stands for `event`, keeping its Google event ID.
    public static func linkedSession(from event: GoogleEvent, in calendarRef: CalendarRef, blocksApps: Bool, now: Date, calendar: Calendar = .current) -> PlannedSession? {
        guard let interval = event.interval(calendar: calendar), !event.isAllDay, !event.isCancelled, event.recurrence == nil else { return nil }
        return PlannedSession(
            id: plannedID(forLinkedEvent: event.id),
            taskName: event.summary,
            start: interval.start,
            end: interval.end,
            blocksApps: blocksApps,
            calendar: calendarRef,
            googleEventID: event.id,
            origin: .googleEvent,
            updatedAt: event.updated ?? now
        )
    }

    /// What a change made in Google to one of sum.'s events does to its session.
    public enum Pulled: Equatable, Sendable {
        case nothing
        case update(PlannedSession)
        /// Deleted or unlinked in Google while still to come: the session goes too.
        case delete
        /// One occurrence of a series was deleted in Google.
        case skip(String)
    }

    /// Google's edit wins when it is newer than sum.'s and the session may still change (not running, not over).
    /// Over or running, sum. is the truth and writes its own times back.
    public static func pulled(_ event: GoogleEvent, into session: PlannedSession, now: Date, calendar: Calendar = .current) -> Pulled {
        guard !session.isDeleted, let updated = event.updated, updated > session.updatedAt,
              PlannedRules.canEdit(session, at: now, calendar: calendar) else { return .nothing }
        if session.isRecurring && event.recurringEventId != nil {
            // An instance of a sum.-created recurring series: follow its deletion by skipping that day.
            guard event.isCancelled, let original = event.originalStartTime?.resolved(calendar: calendar) else { return .nothing }
            return .skip(PlannedSession.dayKey(original, calendar: calendar))
        }
        // Only an explicit cancellation or unlink marker ("sumSession"="0") deletes the session.
        // Live events edited in Google Calendar or Notion Calendar may not carry extendedProperties.
        if event.isCancelled || event.marker[SumEventMarker.session] == "0" { return .delete }
        guard let interval = event.interval(calendar: calendar), !event.isAllDay else { return .nothing }
        var changed = session
        changed.start = interval.start
        changed.end = interval.end
        if let summary = FocusEntry.cleanTask(event.summary), summary != session.title() { changed.taskName = summary }
        if session.origin == .sum, let parsed = GoogleRecurrence.parse(event.recurrence, start: interval.start, calendar: calendar) {
            changed.repeats = parsed.repeats
            changed.repeatUntil = parsed.until
        }
        // sum.'s own writes come back newer than the session: only a real difference counts.
        guard changed != session else { return .nothing }
        changed.updatedAt = updated
        return .update(changed)
    }
}

// MARK: - Requests

public enum GoogleCalendarRequests {
    public static let base = URL(string: "https://www.googleapis.com/calendar/v3")!

    public static func calendarList(pageToken: String? = nil) -> URLRequest {
        get("/users/me/calendarList", [
            ("minAccessRole", "reader"),
            ("maxResults", "250"),
            ("pageToken", pageToken),
        ])
    }

    /// Events overlapping `range`, recurring ones expanded, in start order. `etag` asks for 304 when nothing changed.
    public static func events(calendarID: String, in range: DateInterval, pageToken: String? = nil, etag: String? = nil) -> URLRequest {
        var request = get("/calendars/\(encode(calendarID))/events", [
            ("timeMin", RFC3339.string(range.start)),
            ("timeMax", RFC3339.string(range.end)),
            ("singleEvents", "true"),
            ("orderBy", "startTime"),
            ("maxResults", "250"),
            ("pageToken", pageToken),
        ])
        if let etag, pageToken == nil { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    /// Events changed since `updatedMin`, deletions included (they carry no properties, so this doesn't filter on
    /// sum.'s marker unless asked), not expanded: the incremental pull.
    public static func changes(calendarID: String, updatedMin: Date, from timeMin: Date, onlySum: Bool = false, pageToken: String? = nil) -> URLRequest {
        get("/calendars/\(encode(calendarID))/events", [
            ("privateExtendedProperty", onlySum ? SumEventMarker.filter : nil),
            ("updatedMin", RFC3339.string(updatedMin)),
            ("timeMin", RFC3339.string(timeMin)),
            ("showDeleted", "true"),
            ("maxResults", "250"),
            ("pageToken", pageToken),
        ])
    }

    /// Makes sum.'s own calendar (`calendar.app.created`).
    public static func createCalendar(timeZone: TimeZone = .current) -> URLRequest {
        body("POST", "/calendars", SumCalendar.body(timeZone: timeZone))
    }

    public static func insert(calendarID: String, event: GoogleEventWrite) -> URLRequest {
        body("POST", "/calendars/\(encode(calendarID))/events", event)
    }

    public static func event(calendarID: String, eventID: String) -> URLRequest {
        get("/calendars/\(encode(calendarID))/events/\(encode(eventID))", [])
    }

    public static func patch(calendarID: String, eventID: String, event: GoogleEventWrite) -> URLRequest {
        body("PATCH", "/calendars/\(encode(calendarID))/events/\(encode(eventID))", event)
    }

    /// Writes only the marker, for unlinking.
    public static func patchMarker(calendarID: String, eventID: String, properties: [String: String]) -> URLRequest {
        struct Body: Encodable { var extendedProperties: GoogleExtendedProperties }
        return body("PATCH", "/calendars/\(encode(calendarID))/events/\(encode(eventID))", Body(extendedProperties: .init(private: properties)))
    }

    public static func delete(calendarID: String, eventID: String) -> URLRequest {
        var request = URLRequest(url: url("/calendars/\(encode(calendarID))/events/\(encode(eventID))", []), timeoutInterval: 30)
        request.httpMethod = "DELETE"
        return request
    }

    // Calendar IDs are emails and may hold "#" ("en.spain#holiday@group.v.calendar.google.com").
    static func encode(_ component: String) -> String {
        var allowed = GoogleOAuth.unreserved
        allowed.insert("@")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    private static func url(_ path: String, _ query: [(String, String?)]) -> URL {
        var components = URLComponents()
        components.scheme = base.scheme
        components.host = base.host
        components.percentEncodedPath = base.path + path
        let items = query.compactMap { name, value in value.map { (name, $0) } }
        if !items.isEmpty {
            // "+" in times and "=" in the marker filter must be encoded, which URLQueryItem leaves alone.
            components.percentEncodedQuery = items.map { "\($0.0)=\(GoogleOAuth.formEncode($0.1))" }.joined(separator: "&")
        }
        return components.url!
    }

    private static func get(_ path: String, _ query: [(String, String?)]) -> URLRequest {
        URLRequest(url: url(path, query), timeoutInterval: 30)
    }

    private static func body<T: Encodable>(_ method: String, _ path: String, _ value: T) -> URLRequest {
        var request = URLRequest(url: url(path, []), timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        request.httpBody = try? encoder.encode(value)
        return request
    }
}

// MARK: - Client

/// Sends a request and hands back the body and status. URLSession in the app; fixtures in tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

public enum GoogleAPIError: Error, Equatable, Sendable {
    case unauthorized
    case forbidden(String)
    case notFound
    /// Deleted for good.
    case gone
    /// An event with that ID exists already.
    case conflict
    case rateLimited
    case http(Int, String)
    case decoding(String)
}

public struct GoogleCalendarClient: Sendable {
    /// An access token; `true` asks for a refreshed one (after a 401).
    public typealias TokenSource = @Sendable (_ forceRefresh: Bool) async throws -> String

    public enum EventsResult: Sendable, Equatable {
        case notModified
        case events([GoogleEvent], etag: String?)
    }

    private let transport: any HTTPTransport
    private let token: TokenSource

    public init(transport: any HTTPTransport, token: @escaping TokenSource) {
        self.transport = transport
        self.token = token
    }

    public func calendars() async throws -> [GoogleCalendarEntry] {
        struct Page: Decodable { var items: [GoogleCalendarEntry]?; var nextPageToken: String? }
        var all: [GoogleCalendarEntry] = []
        var pageToken: String?
        repeat {
            let page: Page = try decode(try await send(GoogleCalendarRequests.calendarList(pageToken: pageToken)).data)
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return all
    }

    public func events(calendarID: String, in range: DateInterval, etag: String? = nil) async throws -> EventsResult {
        var all: [GoogleEvent] = []
        var pageToken: String?
        var firstEtag: String?
        repeat {
            let (data, status) = try await send(GoogleCalendarRequests.events(calendarID: calendarID, in: range, pageToken: pageToken, etag: etag))
            if status == 304 { return .notModified }
            let page: EventsPage = try decode(data)
            if pageToken == nil { firstEtag = page.etag }
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil && all.count < 2_000
        return .events(all, etag: firstEtag)
    }

    public func changes(calendarID: String, updatedSince: Date, from timeMin: Date) async throws -> [GoogleEvent] {
        var all: [GoogleEvent] = []
        var pageToken: String?
        repeat {
            let page: EventsPage = try decode(try await send(GoogleCalendarRequests.changes(calendarID: calendarID, updatedMin: updatedSince, from: timeMin, pageToken: pageToken)).data)
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil && all.count < 2_000
        return all
    }

    /// Makes sum.'s own calendar; returns its ID.
    public func createSumCalendar(timeZone: TimeZone = .current) async throws -> String {
        struct Made: Decodable { var id: String }
        let made: Made = try decode(try await send(GoogleCalendarRequests.createCalendar(timeZone: timeZone)).data)
        return made.id
    }

    @discardableResult
    public func insert(calendarID: String, event: GoogleEventWrite) async throws -> GoogleEvent {
        try decode(try await send(GoogleCalendarRequests.insert(calendarID: calendarID, event: event)).data)
    }

    public func event(calendarID: String, eventID: String) async throws -> GoogleEvent {
        try decode(try await send(GoogleCalendarRequests.event(calendarID: calendarID, eventID: eventID)).data)
    }

    @discardableResult
    public func patch(calendarID: String, eventID: String, event: GoogleEventWrite) async throws -> GoogleEvent {
        try decode(try await send(GoogleCalendarRequests.patch(calendarID: calendarID, eventID: eventID, event: event)).data)
    }

    public func patchMarker(calendarID: String, eventID: String, properties: [String: String]) async throws {
        _ = try await send(GoogleCalendarRequests.patchMarker(calendarID: calendarID, eventID: eventID, properties: properties))
    }

    /// Deleting what is already gone counts as done.
    public func delete(calendarID: String, eventID: String) async throws {
        do {
            _ = try await send(GoogleCalendarRequests.delete(calendarID: calendarID, eventID: eventID))
        } catch GoogleAPIError.gone, GoogleAPIError.notFound {
            return
        }
    }

    private struct EventsPage: Decodable {
        var items: [GoogleEvent]?
        var nextPageToken: String?
        var etag: String?
    }

    /// With the account's token; a 401 refreshes it and tries once more.
    private func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        var authorized = request
        authorized.setValue("Bearer \(try await token(false))", forHTTPHeaderField: "Authorization")
        var (data, response) = try await transport.send(authorized)
        if response.statusCode == 401 {
            authorized.setValue("Bearer \(try await token(true))", forHTTPHeaderField: "Authorization")
            (data, response) = try await transport.send(authorized)
        }
        try Self.check(response.statusCode, data)
        return (data, response.statusCode)
    }

    static func check(_ status: Int, _ data: Data) throws {
        switch status {
        case 200..<300, 304: return
        case 401: throw GoogleAPIError.unauthorized
        case 403:
            let message = errorMessage(data)
            throw message.localizedCaseInsensitiveContains("rate") ? GoogleAPIError.rateLimited : GoogleAPIError.forbidden(message)
        case 404: throw GoogleAPIError.notFound
        case 409: throw GoogleAPIError.conflict
        case 410: throw GoogleAPIError.gone
        case 429: throw GoogleAPIError.rateLimited
        default: throw GoogleAPIError.http(status, errorMessage(data))
        }
    }

    static func errorMessage(_ data: Data) -> String {
        struct Body: Decodable { struct E: Decodable { var message: String? }; var error: E? }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error?.message ?? ""
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try RFC3339.decoder().decode(T.self, from: data)
        } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }
}

/// Google's eleven event colours (`colorId` "1"…"11"), as its colors endpoint lists them.
public enum GoogleEventColors {
    public static let hex: [String: String] = [
        "1": "#7986CB", "2": "#33B679", "3": "#8E24AA", "4": "#E67C73", "5": "#F6BF26", "6": "#F4511E",
        "7": "#039BE5", "8": "#616161", "9": "#3F51B5", "10": "#0B8043", "11": "#D50000",
    ]
}
