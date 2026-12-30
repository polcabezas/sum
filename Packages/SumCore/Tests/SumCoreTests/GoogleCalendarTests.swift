import Foundation
import Testing
@testable import SumCore

// No real Google calls: requests are checked as built, responses read from fixtures, and the client runs over a fake
// transport.

struct GoogleOAuthTests {
    private let config = GoogleOAuthConfig(clientID: "1234567890-abcdefg.apps.googleusercontent.com")

    @Test func reversedClientIDIsTheRedirectScheme() {
        #expect(config.isConfigured)
        #expect(config.reversedClientID == "com.googleusercontent.apps.1234567890-abcdefg")
        #expect(config.redirectURI == "com.googleusercontent.apps.1234567890-abcdefg:/oauth2redirect")
        #expect(!GoogleOAuthConfig(clientID: "").isConfigured)
        #expect(!GoogleOAuthConfig(clientID: "YOUR_CLIENT_ID").isConfigured)
    }

    @Test func pkceMatchesRFC7636() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let fresh = PKCE.make()
        #expect(fresh.verifier.count == 43)
        #expect(fresh.verifier != PKCE.make().verifier)
    }

    @Test func authorizationURLAsksForCodeWithPKCE() throws {
        let url = GoogleOAuth.authorizationURL(config: config, pkce: PKCE(verifier: "v"), state: "s1")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let value = { (name: String) in items.first { $0.name == name }?.value }
        #expect(url.host == "accounts.google.com")
        #expect(value("response_type") == "code")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("redirect_uri") == config.redirectURI)
        #expect(value("state") == "s1")
        #expect(value("scope")?.contains("https://www.googleapis.com/auth/calendar.events") == true)
        #expect(value("client_secret") == nil)
    }

    @Test func readsTheRedirect() throws {
        let ok = URL(string: "com.googleusercontent.apps.1:/oauth2redirect?state=s1&code=4/abc&scope=email")!
        #expect(try GoogleOAuth.code(fromRedirect: ok, expectedState: "s1") == "4/abc")
        #expect(throws: GoogleOAuthError.stateMismatch) { try GoogleOAuth.code(fromRedirect: ok, expectedState: "other") }
        let denied = URL(string: "com.googleusercontent.apps.1:/oauth2redirect?error=access_denied&state=s1")!
        #expect(throws: GoogleOAuthError.denied("access_denied")) { try GoogleOAuth.code(fromRedirect: denied, expectedState: "s1") }
    }

    @Test func tokenRequestsAreFormsWithoutASecret() throws {
        let request = GoogleOAuth.tokenRequest(code: "4/abc", pkce: PKCE(verifier: "verif"), config: config)
        #expect(request.url == GoogleOAuthConfig.tokenEndpoint)
        #expect(request.httpMethod == "POST")
        let body = String(data: try #require(request.httpBody), encoding: .utf8) ?? ""
        #expect(body.contains("grant_type=authorization_code"))
        #expect(body.contains("code=4%2Fabc"))
        #expect(body.contains("code_verifier=verif"))
        #expect(body.contains("redirect_uri=com.googleusercontent.apps.1234567890-abcdefg%3A%2Foauth2redirect"))
        #expect(!body.contains("client_secret"))
        let refresh = String(data: try #require(GoogleOAuth.refreshRequest(refreshToken: "1//r", config: config).httpBody), encoding: .utf8) ?? ""
        #expect(refresh.contains("grant_type=refresh_token"))
        #expect(refresh.contains("refresh_token=1%2F%2Fr"))
    }

    @Test func readsTokensAndErrors() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let ok = #"{"access_token":"ya29.a","expires_in":3599,"refresh_token":"1//r","scope":"email","token_type":"Bearer","id_token":"x.y.z"}"#
        let tokens = try GoogleOAuth.tokens(from: Data(ok.utf8), status: 200, now: now)
        #expect(tokens.accessToken == "ya29.a")
        #expect(tokens.refreshToken == "1//r")
        #expect(tokens.expiresAt == now.addingTimeInterval(3599))
        #expect(tokens.isFresh(at: now))
        #expect(!tokens.isFresh(at: now.addingTimeInterval(3560)))
        let bad = #"{"error":"invalid_grant","error_description":"Token has been expired or revoked."}"#
        #expect(throws: GoogleOAuthError.invalidGrant) { try GoogleOAuth.tokens(from: Data(bad.utf8), status: 400, now: now) }
        // A refresh brings no refresh token: the old one stays.
        let refreshed = tokens.refreshed(with: GoogleTokenSet(accessToken: "ya29.b", refreshToken: nil, expiresAt: now.addingTimeInterval(7200)))
        #expect(refreshed.accessToken == "ya29.b")
        #expect(refreshed.refreshToken == "1//r")
    }

    @Test func identityFromIDToken() {
        let claims = #"{"sub":"10769150350006150715113082367","email":"pol@example.com","name":"Pol","picture":"https://lh3.googleusercontent.com/a/x"}"#
        let payload = PKCE.base64URL(Data(claims.utf8))
        let identity = GoogleOAuth.identity(fromIDToken: "eyJhbGciOiJSUzI1NiJ9.\(payload).sig")
        #expect(identity == GoogleIdentity(subject: "10769150350006150715113082367", email: "pol@example.com", name: "Pol", pictureURL: "https://lh3.googleusercontent.com/a/x"))
        #expect(GoogleOAuth.identity(fromIDToken: "nonsense") == nil)
    }
}

struct GoogleCalendarAPITests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: Fixtures

    static let calendarListJSON = #"""
    {"kind":"calendar#calendarList","items":[
      {"id":"pol@example.com","summary":"pol@example.com","backgroundColor":"#9fe1e7","foregroundColor":"#000000","primary":true,"accessRole":"owner","selected":true,"timeZone":"Europe/Madrid"},
      {"id":"en.spain#holiday@group.v.calendar.google.com","summary":"Holidays in Spain","backgroundColor":"#16a765","accessRole":"reader"},
      {"id":"abc123@group.calendar.google.com","summary":"Team","summaryOverride":"Work team","backgroundColor":"#f83a22","accessRole":"writer"}
    ]}
    """#

    static let eventsJSON = #"""
    {"kind":"calendar#events","etag":"\"p33k\"","items":[
      {"id":"e1","status":"confirmed","summary":"Design review","start":{"dateTime":"2026-12-14T16:45:00+01:00","timeZone":"Europe/Madrid"},"end":{"dateTime":"2026-12-14T19:45:00+01:00"},"updated":"2026-12-10T09:12:44.123Z","htmlLink":"https://www.google.com/calendar/event?eid=e1","colorId":"11",
       "attendees":[{"email":"pol@example.com","self":true,"responseStatus":"accepted"},{"email":"ana@example.com","responseStatus":"needsAction"}]},
      {"id":"e2","status":"confirmed","summary":"Holiday","start":{"date":"2026-12-17"},"end":{"date":"2026-12-18"}},
      {"id":"sumabc","status":"confirmed","summary":"Write chapter","start":{"dateTime":"2026-12-15T09:00:00Z"},"end":{"dateTime":"2026-12-15T11:00:00Z"},
       "extendedProperties":{"private":{"sumSession":"1","sumPlannedID":"P1","sumBlocks":"1"}}},
      {"id":"e4","status":"confirmed","summary":"Lunch","start":{"dateTime":"2026-12-16T13:00:00+01:00"},"end":{"dateTime":"2026-12-16T14:00:00+01:00"},
       "attendees":[{"email":"pol@example.com","self":true,"responseStatus":"declined"}]}
    ]}
    """#

    private func decodeEvents() throws -> [GoogleEvent] {
        struct Page: Decodable { var items: [GoogleEvent] }
        return try RFC3339.decoder().decode(Page.self, from: Data(Self.eventsJSON.utf8)).items
    }

    // MARK: Parsing

    @Test func readsTheCalendarList() throws {
        struct Page: Decodable { var items: [GoogleCalendarEntry] }
        let items = try RFC3339.decoder().decode(Page.self, from: Data(Self.calendarListJSON.utf8)).items
        #expect(items.count == 3)
        #expect(items[0].isPrimary && items[0].isWritable)
        #expect(!items[1].isWritable)
        #expect(items[2].name == "Work team")
        #expect(items[2].colorHex == "#f83a22")
    }

    @Test func readsTimedAllDayAndMarkedEvents() throws {
        let events = try decodeEvents()
        #expect(events[0].interval(calendar: calendar) == DateInterval(start: at(16, 45), end: at(19, 45)))
        #expect(events[0].updated != nil)
        #expect(!events[0].isAllDay)
        #expect(events[1].isAllDay)
        #expect(events[1].interval(calendar: calendar) == DateInterval(start: at(0, day: 17), end: at(0, day: 18)))
        #expect(SumEventMarker.plannedID(of: events[2]) == "P1")
        #expect(SumEventMarker.plannedID(of: events[0]) == nil)
        #expect(events[3].isDeclined)
        #expect(!events[0].isDeclined)
    }

    // MARK: The rule between Google and sum.

    @Test func plainEventsAreContextOnly() throws {
        let events = try decodeEvents()
        let now = at(8)
        // Untracked calendar: everything not sum.'s own is context, never a session.
        #expect(CalendarSyncRule.role(of: events[0], calendarTracked: false, now: now, calendar: calendar) == .context)
        #expect(CalendarSyncRule.role(of: events[1], calendarTracked: false, now: now, calendar: calendar) == .context)
        // sum.'s own events are sessions whichever calendar they sit in.
        #expect(CalendarSyncRule.role(of: events[2], calendarTracked: false, now: now, calendar: calendar) == .session(plannedID: "P1"))
    }

    @Test func trackedCalendarsLinkOnlyTimedUpcomingAcceptedEvents() throws {
        let events = try decodeEvents()
        let now = at(8)
        #expect(CalendarSyncRule.role(of: events[0], calendarTracked: true, now: now, calendar: calendar) == .trackable)
        // All day, declined, or over: still only context.
        #expect(CalendarSyncRule.role(of: events[1], calendarTracked: true, now: now, calendar: calendar) == .context)
        #expect(CalendarSyncRule.role(of: events[3], calendarTracked: true, now: now, calendar: calendar) == .context)
        #expect(CalendarSyncRule.role(of: events[0], calendarTracked: true, now: at(20), calendar: calendar) == .context)
    }

    @Test func linkingKeepsTheEventAndMakesOneSessionEverywhere() throws {
        let event = try decodeEvents()[0]
        let ref = CalendarRef(accountID: "pol@example.com", calendarID: "pol@example.com")
        let session = try #require(CalendarSyncRule.linkedSession(from: event, in: ref, blocksApps: true, now: at(8), calendar: calendar))
        #expect(session.id == "gcal-e1")
        #expect(session.googleEventID == "e1")
        #expect(session.origin == .googleEvent)
        #expect(session.taskName == "Design review")
        #expect(session.interval == DateInterval(start: at(16, 45), end: at(19, 45)))
        #expect(CalendarSyncRule.mirrors(session))
        #expect(CalendarSyncRule.linkedSession(from: try decodeEvents()[1], in: ref, blocksApps: true, now: at(8), calendar: calendar) == nil)
        var local = session
        local.calendar = nil
        #expect(!CalendarSyncRule.mirrors(local))
    }

    @Test func googleEditsFlowBackOnlyWhileTheSessionMayChange() {
        let session = PlannedSession(id: "P1", taskName: "Write", start: at(9, day: 15), end: at(11, day: 15), calendar: CalendarRef(accountID: "a", calendarID: "c"), updatedAt: at(7))
        var moved = GoogleEvent(id: GoogleEventID.forPlanned("P1"), summary: "Write", start: GoogleEventTime(dateTime: at(10, day: 15)), end: GoogleEventTime(dateTime: at(12, day: 15)))
        moved.extendedProperties = GoogleExtendedProperties(private: ["sumSession": "1", "sumPlannedID": "P1"])
        moved.updated = at(8)
        guard case .update(let updated) = CalendarSyncRule.pulled(moved, into: session, now: at(8, 30), calendar: calendar) else {
            Issue.record("expected an update")
            return
        }
        #expect(updated.start == at(10, day: 15))
        #expect(updated.updatedAt == at(8))
        // sum.'s own write coming back (newer, but the same): nothing to do.
        var echo = moved
        echo.start = GoogleEventTime(dateTime: at(9, day: 15))
        echo.end = GoogleEventTime(dateTime: at(11, day: 15))
        #expect(CalendarSyncRule.pulled(echo, into: session, now: at(8, 30), calendar: calendar) == .nothing)
        // Older than sum.'s own edit: sum. wins.
        moved.updated = at(6)
        #expect(CalendarSyncRule.pulled(moved, into: session, now: at(8, 30), calendar: calendar) == .nothing)
        // Running: frozen, Google can't move it.
        moved.updated = at(9, 30, day: 15)
        #expect(CalendarSyncRule.pulled(moved, into: session, now: at(9, 45, day: 15), calendar: calendar) == .nothing)
        // Deleted in Google while still to come: the session goes.
        var cancelled = moved
        cancelled.status = "cancelled"
        cancelled.updated = at(8)
        #expect(CalendarSyncRule.pulled(cancelled, into: session, now: at(8, 30), calendar: calendar) == .delete)
    }

    @Test func aDeletedOccurrenceInGoogleSkipsItInSum() {
        let series = PlannedSession(id: "S", start: at(9), end: at(10), calendar: CalendarRef(accountID: "a", calendarID: "c"), repeats: .daily, updatedAt: at(7))
        var instance = GoogleEvent(id: GoogleEventID.instance(of: GoogleEventID.forPlanned("S"), start: at(9, day: 16)))
        instance.status = "cancelled"
        instance.recurringEventId = GoogleEventID.forPlanned("S")
        instance.originalStartTime = GoogleEventTime(dateTime: at(9, day: 16))
        instance.updated = at(8)
        #expect(CalendarSyncRule.pulled(instance, into: series, now: at(8, 30), calendar: calendar) == .skip("20261216"))
    }

    @Test func recurringMastersAreNotLinkedDirectlyAndNotionEditsWithoutMarkerUpdateInsteadOfDeleting() {
        let ref = CalendarRef(accountID: "a", calendarID: "sum-cal")
        // Recurring master from Google/Notion Calendar: must NOT be linked as a single non-recurring session.
        var master = GoogleEvent(id: "master1", summary: "deep work session", start: GoogleEventTime(dateTime: at(14, 15, day: 15)), end: GoogleEventTime(dateTime: at(20, 0, day: 15)))
        master.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,TH,FR"]
        #expect(!CalendarSyncRule.isLinkable(master, now: at(8), calendar: calendar))
        #expect(CalendarSyncRule.linkedSession(from: master, in: ref, blocksApps: true, now: at(8), calendar: calendar) == nil)

        // Expanded recurring instance IS linkable, preserves event.updated, and follows edits & cancellations.
        var instance = GoogleEvent(id: "master1_20261215T131500Z", summary: "deep work session", start: GoogleEventTime(dateTime: at(14, 15, day: 15)), end: GoogleEventTime(dateTime: at(20, 0, day: 15)))
        instance.recurringEventId = "master1"
        instance.updated = at(7)
        #expect(CalendarSyncRule.isLinkable(instance, now: at(8), calendar: calendar))
        guard let session = CalendarSyncRule.linkedSession(from: instance, in: ref, blocksApps: true, now: at(8), calendar: calendar) else {
            Issue.record("expected linked instance session")
            return
        }
        #expect(session.updatedAt == at(7))

        // Edited in Google Calendar / Notion Calendar (NO SumEventMarker): updates instead of deleting!
        var editedInstance = instance
        editedInstance.end = GoogleEventTime(dateTime: at(18, 0, day: 15))
        editedInstance.summary = "deep work short"
        editedInstance.updated = at(8)
        guard case .update(let updated) = CalendarSyncRule.pulled(editedInstance, into: session, now: at(8, 30), calendar: calendar) else {
            Issue.record("expected instance update without SumEventMarker")
            return
        }
        #expect(updated.end == at(18, 0, day: 15))
        #expect(updated.taskName == "deep work short")

        // Single non-recurring event edited in Notion Calendar (NO SumEventMarker): updates instead of deleting!
        let singleSession = PlannedSession(id: "gcal-single1", taskName: "deep work session", start: at(14, 15, day: 16), end: at(18, 0, day: 16), calendar: ref, googleEventID: "single1", origin: .googleEvent, updatedAt: at(7))
        var editedSingle = GoogleEvent(id: "single1", summary: "deep work session", start: GoogleEventTime(dateTime: at(14, 30, day: 16)), end: GoogleEventTime(dateTime: at(18, 30, day: 16)))
        editedSingle.updated = at(8)
        guard case .update(let updatedSingle) = CalendarSyncRule.pulled(editedSingle, into: singleSession, now: at(8, 30), calendar: calendar) else {
            Issue.record("expected single event update without SumEventMarker")
            return
        }
        #expect(updatedSingle.start == at(14, 30, day: 16))
        #expect(updatedSingle.end == at(18, 30, day: 16))

        // Explicit unlink marker ("sumSession"="0") or cancellation deletes the instance session.
        var unlinked = editedInstance
        unlinked.extendedProperties = GoogleExtendedProperties(private: SumEventMarker.unlinked)
        #expect(CalendarSyncRule.pulled(unlinked, into: session, now: at(8, 30), calendar: calendar) == .delete)
        #expect(!CalendarSyncRule.isLinkable(unlinked, now: at(8), calendar: calendar))

        var cancelledInstance = instance
        cancelledInstance.status = "cancelled"
        cancelledInstance.updated = at(8)
        #expect(CalendarSyncRule.pulled(cancelledInstance, into: session, now: at(8, 30), calendar: calendar) == .delete)
    }

    @Test func legacyPlannedSessionDecodesDeleteInGoogleAsFalse() throws {
        let json = #"{"id":"gcal-old","start":0,"end":3600,"isDeleted":true,"isUnlinked":false,"updatedAt":0}"#
        let decoded = try JSONDecoder().decode(PlannedSession.self, from: Data(json.utf8))
        #expect(decoded.isDeleted)
        #expect(!decoded.deleteInGoogle)
    }

    // MARK: IDs and bodies

    @Test func eventIDsAreValidBase32hexAndReversible() {
        let id = GoogleEventID.forPlanned("6F1C2A4E-1111-2222-3333-444455556666")
        #expect(id.hasPrefix("sum"))
        #expect(id.allSatisfy { "0123456789abcdefghijklmnopqrstuv".contains($0) })
        #expect((5...1024).contains(id.count))
        #expect(GoogleEventID.plannedID(fromEventID: id) == "6F1C2A4E-1111-2222-3333-444455556666")
        #expect(GoogleEventID.plannedID(fromEventID: GoogleEventID.instance(of: id, start: at(9))) == "6F1C2A4E-1111-2222-3333-444455556666")
        #expect(GoogleEventID.instance(of: "abc", start: at(9)) == "abc_20261214T080000Z")
    }

    @Test func writeBodyCarriesTheMarkerAndRecurrence() throws {
        var session = PlannedSession(id: "P1", taskName: "Write", projectID: "proj", start: at(9), end: at(11), blocksApps: false,
                                     calendar: CalendarRef(accountID: "a", calendarID: "c"), repeats: .weekdays, repeatUntil: at(0, day: 31))
        session.skipped = ["20261216"]
        let zone = TimeZone(identifier: "Europe/Madrid")!
        let body = GoogleEventWrite.make(for: session, title: session.title(), projectName: "Thesis", timeZone: zone, calendar: calendar)
        #expect(body.summary == "Write")
        #expect(body.start == .init(dateTime: "2026-12-14T08:00:00Z", timeZone: "Europe/Madrid"))
        #expect(body.extendedProperties.private?["sumSession"] == "1")
        #expect(body.extendedProperties.private?["sumPlannedID"] == "P1")
        #expect(body.extendedProperties.private?["sumBlocks"] == "0")
        #expect(body.recurrence == ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;UNTIL=20261231T225959Z", "EXDATE;TZID=Europe/Madrid:20261216T090000"])
        #expect(body.description?.contains("Thesis") == true)
        // A linked event keeps its own description and gets no rule.
        session.origin = .googleEvent
        let linked = GoogleEventWrite.make(for: session, title: "Write", timeZone: zone, calendar: calendar)
        #expect(linked.description == nil)
        #expect(linked.recurrence == nil)
        // Fingerprints change exactly when the body does.
        #expect(body.fingerprint == GoogleEventWrite.make(for: { var s = session; s.origin = .sum; return s }(), title: session.title(), projectName: "Thesis", timeZone: zone, calendar: calendar).fingerprint)
        #expect(body.fingerprint != linked.fingerprint)
    }

    @Test func recurrenceRulesReadBack() {
        let monday = at(9)
        #expect(GoogleRecurrence.parse(nil, start: monday, calendar: calendar)?.repeats == .never)
        #expect(GoogleRecurrence.parse(["RRULE:FREQ=DAILY"], start: monday, calendar: calendar)?.repeats == .daily)
        #expect(GoogleRecurrence.parse(["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"], start: monday, calendar: calendar)?.repeats == .weekdays)
        #expect(GoogleRecurrence.parse(["RRULE:FREQ=WEEKLY;BYDAY=MO"], start: monday, calendar: calendar)?.repeats == .weekly)
        #expect(GoogleRecurrence.parse(["RRULE:FREQ=WEEKLY;BYDAY=TU"], start: monday, calendar: calendar) == nil)
        #expect(GoogleRecurrence.parse(["RRULE:FREQ=DAILY;INTERVAL=2"], start: monday, calendar: calendar) == nil)
        let until = GoogleRecurrence.parse(["RRULE:FREQ=DAILY;UNTIL=20261231T225959Z"], start: monday, calendar: calendar)?.until
        #expect(until == at(0, day: 31))
    }

    // MARK: Requests

    @Test func requestsEncodeCalendarIDsAndQueries() throws {
        let range = DateInterval(start: at(0), end: at(0, day: 21))
        let list = GoogleCalendarRequests.events(calendarID: "en.spain#holiday@group.v.calendar.google.com", in: range, etag: "\"p33k\"")
        let url = try #require(list.url?.absoluteString)
        #expect(url.hasPrefix("https://www.googleapis.com/calendar/v3/calendars/en.spain%23holiday@group.v.calendar.google.com/events?"))
        #expect(url.contains("timeMin=2026-12-13T23%3A00%3A00Z"))
        #expect(url.contains("singleEvents=true"))
        #expect(list.value(forHTTPHeaderField: "If-None-Match") == "\"p33k\"")
        let changes = try #require(GoogleCalendarRequests.changes(calendarID: "pol@example.com", updatedMin: at(8), from: at(0)).url?.absoluteString)
        #expect(changes.contains("updatedMin=2026-12-14T07%3A00%3A00Z"))
        #expect(changes.contains("showDeleted=true"))
        #expect(!changes.contains("privateExtendedProperty"))
        let sum = try #require(GoogleCalendarRequests.changes(calendarID: "pol@example.com", updatedMin: at(8), from: at(0), onlySum: true).url?.absoluteString)
        #expect(sum.contains("privateExtendedProperty=sumSession%3D1"))
        let insert = GoogleCalendarRequests.insert(calendarID: "pol@example.com", event: GoogleEventWrite.make(for: PlannedSession(id: "P", start: at(9), end: at(10)), title: "x"))
        #expect(insert.httpMethod == "POST")
        #expect(insert.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let delete = GoogleCalendarRequests.delete(calendarID: "pol@example.com", eventID: "sumabc")
        #expect(delete.httpMethod == "DELETE")
        #expect(delete.url?.path() == "/calendar/v3/calendars/pol@example.com/events/sumabc")
    }

    // MARK: Client

    @Test func clientRefreshesOnceOn401() async throws {
        let transport = FakeTransport(responses: [
            (401, Data()),
            (200, Data(Self.calendarListJSON.utf8)),
        ])
        let refreshes = Counter()
        let client = GoogleCalendarClient(transport: transport) { force in
            if force { await refreshes.increment() }
            return force ? "fresh" : "stale"
        }
        let calendars = try await client.calendars()
        #expect(calendars.count == 3)
        #expect(await refreshes.value == 1)
        let sent = await transport.sent
        #expect(sent.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer stale", "Bearer fresh"])
    }

    @Test func clientReportsNotModifiedAndMapsErrors() async throws {
        let transport = FakeTransport(responses: [(304, Data()), (409, Data()), (410, Data()), (200, Data(Self.eventsJSON.utf8))])
        let client = GoogleCalendarClient(transport: transport) { _ in "t" }
        let range = DateInterval(start: at(0), end: at(0, day: 21))
        #expect(try await client.events(calendarID: "c", in: range, etag: "\"x\"") == .notModified)
        await #expect(throws: GoogleAPIError.conflict) {
            try await client.insert(calendarID: "c", event: GoogleEventWrite.make(for: PlannedSession(start: at(9), end: at(10)), title: "x"))
        }
        // Deleting what is already gone is fine.
        try await client.delete(calendarID: "c", eventID: "gone")
        guard case .events(let events, let etag) = try await client.events(calendarID: "c", in: range) else {
            Issue.record("expected events")
            return
        }
        #expect(events.count == 4)
        #expect(etag == "\"p33k\"")
    }
}

private actor Counter {
    var value = 0
    func increment() { value += 1 }
}

private actor FakeTransport: HTTPTransport {
    private var responses: [(Int, Data)]
    private(set) var sent: [URLRequest] = []

    init(responses: [(Int, Data)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.append(request)
        let (status, data) = responses.isEmpty ? (500, Data()) : responses.removeFirst()
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
