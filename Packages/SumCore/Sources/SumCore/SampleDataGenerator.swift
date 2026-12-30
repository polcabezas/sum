import Foundation

/// About three years of deterministic sample history for Mac, iPhone and iPad, ending at `referenceDate`
/// (today runs up to that moment), to see every screen as if sum. had been tracking for years.
///
/// - Rhythm: work days with two focus blocks on the Mac, lighter weekends with the odd side project,
///   two weeks off in August and at Christmas with almost no Mac use.
/// - Trends: focus improves over the years, with two rough stretches, a seasonal swing (sharper in winter)
///   and day-to-day noise, so years, months and weeks all compare in interesting ways. Phone time falls.
/// - Apps shift: VS Code, then Cursor, then Zed beside Xcode; Terminal to Ghostty; ChatGPT to Claude;
///   Notion to Obsidian; Safari to Arc and back. The iPad arrives `iPadMonths` before the end.
/// - Work blocks are Mac sessions flagged `isFocusSession`, as the tracker marks them while a focus timer
///   runs; leisure inside one is already Distraction. Every block has its timer entry (bundle `io.sum.focus`)
///   from the timer's start to the block's end, with a task and one of the sample `projects`, as the timer
///   saves it. Some blocks are away from the screen, so only their entry records them. App sessions never
///   overlap on one device and entries never overlap each other: only an entry lies over its block's sessions.
/// - Tasks repeat from day to day and move on over the years (the books read, the features built, the
///   clients), with a job hunt during the two rough stretches.
///
/// Roughly 35–45k records. Each has `isSampleData == true` and an ID starting with "sample-" plus its date,
/// so it can be removed without touching real history. The sample projects' IDs start with "sample-project-".
public enum SampleDataGenerator {
    public static let macDeviceID = "sample-device-macbook-pro"
    public static let iPhoneDeviceID = "sample-device-iphone"
    public static let iPadDeviceID = "sample-device-ipad-pro"
    /// The iPad joins this many months before the end of the history.
    public static let iPadMonths = 18

    /// Every sample project's ID starts with this, so the projects go with the sample history.
    public static let projectIDPrefix = "sample-project-"

    /// The projects the sample's timer entries belong to, with their palette colours.
    public static let projects: [ProjectDescriptor] = SampleProject.allCases.map(\.descriptor)

    public static func isSampleProject(_ id: String?) -> Bool {
        id?.hasPrefix(projectIDPrefix) ?? false
    }

    public static func generate(
        years: Int = 3,
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> [ActivityRecord] {
        let today = calendar.startOfDay(for: referenceDate)
        guard let first = calendar.date(byAdding: .year, value: -max(1, years), to: today) else { return [] }
        let iPadStart = calendar.date(byAdding: .month, value: -iPadMonths, to: today) ?? today
        let dayCount = max(1, calendar.dateComponents([.day], from: first, to: today).day ?? 1)
        var records: [ActivityRecord] = []
        records.reserveCapacity(dayCount * 40)

        for index in 0...dayCount {
            guard let start = calendar.date(byAdding: .day, value: index, to: first), start < referenceDate else { continue }
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: start)
            let (year, month, day, weekday) = (parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1, parts.weekday ?? 2)
            var builder = DayBuilder(
                start: start,
                cutoff: min(end, referenceDate),
                key: year * 10_000 + month * 100 + day,
                progress: Double(index) / Double(dayCount),
                season: Double(month - 1) + Double(day) / 31,
                weekday: weekday,
                hasIPad: start >= iPadStart
            )
            // Two weeks in August (a different fortnight each year) and Christmas to New Year.
            let summer = 3 + (year % 3) * 7
            let holiday = (month == 8 && (summer..<summer + 14).contains(day)) || (month == 12 && day >= 23) || (month == 1 && day == 1)
            if holiday {
                builder.holiday()
            } else if weekday == 1 || weekday == 7 {
                builder.weekend(sideProject: true)
            } else if builder.rng.chance(0.015) {
                builder.weekend(sideProject: false) // a day off
            } else {
                builder.workDay()
            }
            records += builder.records
        }
        return records.sorted { $0.startDate < $1.startDate }
    }
}

// MARK: - Randomness

/// SplitMix64: fast, well mixed and the same on every platform.
private struct RNG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 ..< 1
    mutating func double() -> Double { Double(next() >> 11) * 0x1.0p-53 }
    mutating func double(_ range: ClosedRange<Double>) -> Double { range.lowerBound + double() * (range.upperBound - range.lowerBound) }
    mutating func int(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    mutating func chance(_ probability: Double) -> Bool { double() < probability }
    mutating func pick<T>(_ items: [T]) -> T { items[Int(next() % UInt64(items.count))] }
    /// A duration in seconds, given in minutes.
    mutating func minutes(_ range: ClosedRange<Double>) -> Double { double(range) * 60 }
}

// MARK: - Apps and sites

private struct App {
    let bundleID: String
    let name: String
    let category: String
    var domain: String? = nil
    var titles: [String] = []
}

/// A website, opened in whichever browser the period uses.
private struct Site {
    let domain: String
    let category: String
    let titles: [String]
}

private enum Catalog {
    private typealias C = DefaultCatalog

    // Mac
    static let xcode = App(bundleID: "com.apple.dt.Xcode", name: "Xcode", category: C.engineeringID,
                           titles: ["sum — AnalyticsEngine.swift", "sum — BriefView.swift", "sum — SumStore.swift", "sum — TimelineView.swift", "Side Project — ContentView.swift"])
    static let vsCode = App(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", category: C.engineeringID,
                            titles: ["index.ts — web", "README.md — sum", "server.py — hub"])
    static let cursor = App(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", category: C.engineeringID,
                            titles: ["sum_hub.py — Server", "SyncPayload.swift — sum", "page.tsx — site"])
    static let zed = App(bundleID: "dev.zed.Zed", name: "Zed", category: C.engineeringID,
                         titles: ["sum — IntervalMath.swift", "site — layout.tsx"])
    static let terminal = App(bundleID: "com.apple.Terminal", name: "Terminal", category: C.engineeringID,
                              titles: ["zsh — swift test", "zsh — git status"])
    static let ghostty = App(bundleID: "com.mitchellh.ghostty", name: "Ghostty", category: C.engineeringID,
                             titles: ["swift test — SumCore", "git rebase — sum", "xcodegen generate"])
    static let figma = App(bundleID: "com.figma.Desktop", name: "Figma", category: C.designID,
                           titles: ["sum — Brief redesign", "Icon explorations", "Marketing site"])
    static let notion = App(bundleID: "notion.id", name: "Notion", category: C.writingID, titles: ["Roadmap", "Weekly notes", "Product spec"])
    static let obsidian = App(bundleID: "md.obsidian", name: "Obsidian", category: C.writingID, titles: ["Architecture notes", "Daily note", "Ideas"])
    static let linear = App(bundleID: "com.linear", name: "Linear", category: C.planningID, titles: ["My issues", "Current cycle", "Roadmap"])
    static let things = App(bundleID: "com.culturedcode.ThingsMac", name: "Things", category: C.planningID, titles: ["Today", "Upcoming"])
    static let calendar = App(bundleID: "com.apple.iCal", name: "Calendar", category: C.planningID)
    static let zoom = App(bundleID: "us.zoom.xos", name: "zoom.us", category: C.meetingsID, titles: ["Zoom Meeting"])
    static let slack = App(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", category: C.communicationID,
                           titles: ["#general — Slack", "#engineering — Slack", "Direct messages — Slack"])
    static let mail = App(bundleID: "com.apple.mail", name: "Mail", category: C.communicationID, titles: ["Inbox", "Inbox (3)"])
    static let messages = App(bundleID: "com.apple.MobileSMS", name: "Messages", category: C.communicationID)
    static let finder = App(bundleID: "com.apple.finder", name: "Finder", category: C.utilitiesID, titles: ["Downloads", "Documents"])
    static let claude = App(bundleID: "com.anthropic.claudefordesktop", name: "Claude", category: C.researchID)
    static let spotify = App(bundleID: "com.spotify.client", name: "Spotify", category: C.breakID)
    static let safari = App(bundleID: "com.apple.Safari", name: "Safari", category: C.researchID)
    static let arc = App(bundleID: "company.thebrowser.Browser", name: "Arc", category: C.researchID)
    static let breakTimer = App(bundleID: "io.sum.break", name: "Break", category: C.breakID, titles: ["Recovery Break"])

    // iPhone
    static let phoneMessages = App(bundleID: "com.apple.MobileSMS", name: "Messages", category: C.communicationID)
    static let whatsApp = App(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp", category: C.communicationID)
    static let phoneMail = App(bundleID: "com.apple.mobilemail", name: "Mail", category: C.communicationID)
    static let phoneSlack = App(bundleID: "com.tinyspeck.chatlyio", name: "Slack", category: C.communicationID)
    static let instagram = App(bundleID: "com.burbn.instagram", name: "Instagram", category: C.entertainmentID)
    static let tikTok = App(bundleID: "com.zhiliaoapp.musically", name: "TikTok", category: C.entertainmentID)
    static let youTube = App(bundleID: "com.google.ios.youtube", name: "YouTube", category: C.entertainmentID)
    static let x = App(bundleID: "com.atebits.Tweetie2", name: "X", category: C.entertainmentID)
    static let reddit = App(bundleID: "com.reddit.Reddit", name: "Reddit", category: C.entertainmentID)
    static let maps = App(bundleID: "com.apple.Maps", name: "Maps", category: C.uncategorizedID)
    static let photos = App(bundleID: "com.apple.mobileslideshow", name: "Photos", category: C.uncategorizedID)
    static let phoneSpotify = App(bundleID: "com.spotify.client", name: "Spotify", category: C.breakID)
    static let kindle = App(bundleID: "com.amazon.Lassen", name: "Kindle", category: C.researchID)
    static let phoneSafari = App(bundleID: "com.apple.mobilesafari", name: "Safari", category: C.uncategorizedID)
    static let phoneThings = App(bundleID: "com.culturedcode.ThingsTouch", name: "Things", category: C.planningID)

    // iPad
    static let books = App(bundleID: "com.apple.iBooks", name: "Books", category: C.researchID)
    static let netflix = App(bundleID: "com.netflix.Netflix", name: "Netflix", category: C.entertainmentID)
    static let procreate = App(bundleID: "com.savageinteractive.procreate", name: "Procreate", category: C.designID)
    static let freeform = App(bundleID: "com.apple.freeform", name: "Freeform", category: C.designID)
    static let goodnotes = App(bundleID: "com.goodnotesapp.x", name: "Goodnotes", category: C.writingID)
    static let tabletNewsletter = App(bundleID: "com.apple.mobilesafari", name: "Safari", category: C.researchID,
                                      domain: "substack.com", titles: ["Newsletter — Substack"])
}

private enum Sites {
    private typealias C = DefaultCatalog

    static let appleDocs = Site(domain: "developer.apple.com", category: C.engineeringID,
                                titles: ["SwiftData | Apple Developer Documentation", "Swift Charts | Apple Developer Documentation"])
    static let swiftOrg = Site(domain: "swift.org", category: C.engineeringID, titles: ["Swift Forums", "Swift.org — Documentation"])
    static let stackOverflow = Site(domain: "stackoverflow.com", category: C.engineeringID, titles: ["SwiftData predicate with an optional — Stack Overflow"])
    static let gitHub = Site(domain: "github.com", category: C.engineeringID, titles: ["Pull requests · sum", "Issues · sum", "Actions · sum"])
    static let chatGPT = Site(domain: "chatgpt.com", category: C.researchID, titles: ["ChatGPT"])
    static let claude = Site(domain: "claude.ai", category: C.researchID, titles: ["Claude"])
    static let googleDocs = Site(domain: "docs.google.com", category: C.writingID, titles: ["Launch plan — Google Docs", "Quarterly notes — Google Docs"])
    static let meet = Site(domain: "meet.google.com", category: C.meetingsID, titles: ["Weekly sync — Google Meet", "1:1 — Google Meet"])
    static let leisure = [
        Site(domain: "x.com", category: C.entertainmentID, titles: ["Home / X"]),
        Site(domain: "youtube.com", category: C.entertainmentID, titles: ["Lo-fi beats — YouTube", "Tech review — YouTube", "Match highlights — YouTube"]),
        Site(domain: "reddit.com", category: C.entertainmentID, titles: ["r/swift", "r/apple"]),
        Site(domain: "news.ycombinator.com", category: C.entertainmentID, titles: ["Hacker News"])
    ]
    static let learning = [
        Site(domain: "youtube.com", category: C.researchID,
             titles: ["WWDC: What's new in SwiftUI — YouTube", "SwiftUI tutorial: Charts — YouTube", "CS193p lecture 4 — YouTube"]),
        Site(domain: "substack.com", category: C.researchID, titles: ["Newsletter — Substack"]),
        Site(domain: "medium.com", category: C.researchID, titles: ["Medium"]),
        Site(domain: "en.wikipedia.org", category: C.researchID, titles: ["Wikipedia"]),
        Site(domain: "arxiv.org", category: C.researchID, titles: ["arXiv"])
    ]
    static let netflix = Site(domain: "netflix.com", category: C.entertainmentID, titles: ["Netflix"])
}

// MARK: - Projects and tasks

/// The sample's projects: each with a palette colour, the category its making and away entries get, and tasks
/// that move on over the history.
enum SampleProject: String, CaseIterable {
    case sum, client, jobHunt, reading, admin, writing

    var id: String { SampleDataGenerator.projectIDPrefix + rawValue }

    var descriptor: ProjectDescriptor {
        // A fixed date keeps the sample the same on every run; sample projects never sync.
        ProjectDescriptor(id: id, name: name, colorHex: color, updatedAt: Date(timeIntervalSinceReferenceDate: 0))
    }

    private var name: String {
        switch self {
        case .sum: return "sum."
        case .client: return "Client work"
        case .jobHunt: return "Side project"
        case .reading: return "Reading"
        case .admin: return "Admin"
        case .writing: return "Writing"
        }
    }

    private var color: String {
        let palette = ProjectDescriptor.palette
        switch self {
        case .sum: return palette[0]
        case .client: return palette[1]
        case .jobHunt: return palette[2]
        case .reading: return palette[3]
        case .admin: return palette[4]
        case .writing: return palette[6]
        }
    }

    /// The category of an entry that isn't a building block (those are Engineering, as the timer saves them).
    var category: String {
        typealias C = DefaultCatalog
        switch self {
        case .sum, .client: return C.designID
        case .jobHunt, .writing: return C.writingID
        case .reading: return C.researchID
        case .admin: return C.planningID
        }
    }

    /// Tasks in the order they come up across the history (or across a job hunt).
    var timeline: [String] {
        switch self {
        case .sum:
            return ["Prototype tracker", "Menu bar timer", "SwiftData models", "Categorization rules", "Sync engine",
                    "Hub server", "iPhone Shortcuts", "Timeline redesign", "Browser extension", "Brief redesign",
                    "Blocking", "Focus timers", "Analytics tab"]
        case .client:
            return ["Northwind dashboard", "Northwind API", "Fabrikam onboarding", "Fabrikam iOS app",
                    "Contoso design system", "Contoso web app", "Tailspin checkout"]
        case .jobHunt:
            return ["Prototype UI", "Landing page", "Beta onboarding", "User interviews", "Release notes"]
        case .reading:
            return ["The Pragmatic Programmer", "Designing Data-Intensive Applications", "Deep Work", "Thinking in Systems",
                    "The Design of Everyday Things", "Shape Up", "Four Thousand Weeks", "Refactoring UI"]
        case .admin:
            return ["Quarterly planning"]
        case .writing:
            return ["Blog: Charts in SwiftUI", "Conference talk", "Blog: Sync without a server", "Launch post", "Blog: Normal ranges"]
        }
    }

    /// Tasks that come up at any time.
    var evergreen: [String] {
        switch self {
        case .sum: return ["Bug fixes", "Code review"]
        case .client: return ["Code review", "Estimates"]
        case .jobHunt: return ["Backlog triage"]
        case .reading: return ["Papers"]
        case .admin: return ["Invoices", "Weekly review", "Inbox", "Taxes"]
        case .writing: return ["Newsletter"]
        }
    }

    /// The two rough stretches of the history, when a job hunt runs beside the work.
    static let jobHunts: [ClosedRange<Double>] = [0.37...0.50, 0.75...0.84]

    static func jobHunt(at t: Double) -> ClosedRange<Double>? {
        jobHunts.first { $0.contains(t) }
    }
}

/// What a work block is for, which decides its project.
private enum BlockPurpose {
    /// Code, at the editor and terminal.
    case building
    /// Design, docs and planning on screen.
    case making
    /// Away from the screen: reading, planning or writing on paper.
    case away
    /// A weekend side session.
    case weekend
}

// MARK: - One day

private struct DayBuilder {
    let start: Date
    let cutoff: Date
    let key: Int
    /// 0 three years ago, 1 today.
    let t: Double
    /// How focused the day is, 0–1: improves over the years, with rough stretches, seasons and noise.
    let q: Double
    let hasIPad: Bool
    var rng: RNG
    private(set) var records: [ActivityRecord] = []
    /// Seconds after `start` when each device (Mac, iPhone, iPad) is next free, so sessions never overlap.
    private var free: [Double] = [0, 0, 0]
    private var phone: [Wish] = []
    private var tablet: [Wish] = []

    private struct Wish {
        var at: Double
        var app: App
        var minutes: ClosedRange<Double>
    }

    init(start: Date, cutoff: Date, key: Int, progress: Double, season: Double, weekday: Int, hasIPad: Bool) {
        self.start = start
        self.cutoff = cutoff
        self.key = key
        self.t = progress
        self.hasIPad = hasIPad
        var rng = RNG(state: 0x5355_4D2E_5341_4D50 ^ (UInt64(key) &* 0x9E37_79B9_7F4A_7C15))
        _ = rng.next()
        var q = 0.32 + 0.40 * progress
        q -= Self.dip(progress, from: 0.40, to: 0.45, depth: 0.25)
        q -= Self.dip(progress, from: 0.78, to: 0.82, depth: 0.15)
        q += 0.05 * cos(2 * .pi * (season - 0.7) / 12) // sharpest in January, loosest in July
        q += weekday == 2 ? 0.03 : (weekday == 6 ? -0.04 : 0) // keen Mondays, loose Fridays
        q += rng.double(-0.08...0.08)
        self.q = min(0.95, max(0.1, q))
        self.rng = rng
    }

    private static func dip(_ t: Double, from a: Double, to b: Double, depth: Double) -> Double {
        t > a && t < b ? depth * sin(.pi * (t - a) / (b - a)) : 0
    }

    private static func h(_ hour: Double, _ minute: Double = 0) -> Double { hour * 3600 + minute * 60 }

    // MARK: Day shapes

    mutating func workDay() {
        let arrival = Self.h(8, 20) + rng.minutes(0...55)
        var m = mac(Catalog.mail, at: arrival, 3...9)
        m = mac(Catalog.slack, at: m + gap(), 3...10)
        if rng.chance(0.4) { m = mac(rng.chance(0.5) ? Catalog.calendar : Catalog.things, at: m + gap(), 1...4) }

        m = block(from: m + rng.minutes(1...5), minutes: rng.double(70...125) * (0.6 + 0.8 * q), building: true)
        if rng.chance(0.5) { m = mac(Catalog.breakTimer, at: m + 20, 5...10, source: .focusTimer) }

        m = mac(Catalog.slack, at: m + gap(), 4...12)
        if rng.chance(0.5) { m = mac(web(Sites.gitHub), at: m + gap(), 3...10) }
        if rng.chance(0.6) {
            let meeting = rng.chance(0.65) ? web(Sites.meet) : Catalog.zoom
            m = mac(meeting, at: max(m + gap(), Self.h(11, 30) + rng.minutes(0...30)), 25...55)
        }

        // Lunch away from the Mac.
        let lunch = max(m + gap(), Self.h(12, 50) + rng.minutes(0...35))
        for i in 0..<rng.int(1...3) {
            phone.append(Wish(at: lunch + Double(i) * rng.minutes(8...15), app: social(), minutes: 4...15))
        }
        if hasIPad && rng.chance(0.4) {
            tablet.append(Wish(at: lunch + rng.minutes(10...20), app: rng.chance(0.6) ? Catalog.books : Catalog.tabletNewsletter, minutes: 15...35))
        }
        m = lunch + rng.minutes(40...70)

        m = mac(rng.chance(0.6) ? Catalog.mail : Catalog.slack, at: m, 3...9)
        if rng.chance(0.2) {
            // A block away from the screen (reading, sketching on paper) that only the focus timer records.
            m = awayBlock(at: m + gap(), 45...90)
        } else {
            m = block(from: m + gap(), minutes: rng.double(50...100) * (0.6 + 0.8 * q), building: rng.chance(0.5))
        }

        // The rest of the afternoon: shallow work, messages and browsing, looser on unfocused days.
        let leave = Self.h(17, 20) + rng.minutes(0...100)
        while m < leave {
            let (app, minutes) = afternoonStep()
            m = mac(app, at: m + rng.minutes(0.3...6), minutes)
        }
        if rng.chance(0.15 + 0.2 * (1 - q)) {
            mac(web(rng.chance(0.5) ? Sites.netflix : Sites.leisure[1]), at: Self.h(21) + rng.minutes(0...60), 15...50)
        }

        // iPhone: a morning check, glances through the day (more when unfocused), the evening.
        var at = Self.h(7, 5) + rng.minutes(0...20)
        for _ in 0..<rng.int(2...4) {
            phone.append(Wish(at: at, app: rng.chance(0.5) ? chat() : social(), minutes: 2...12))
            at += rng.minutes(5...20)
        }
        for _ in 0..<Int(1 + (1 - q) * 8 + rng.double(0...1.5)) {
            phone.append(Wish(at: rng.double(arrival...leave), app: rng.chance(0.5) ? chat() : social(), minutes: 1...7))
        }
        evening()
        placeMobile()
    }

    mutating func weekend(sideProject: Bool) {
        var at = Self.h(8, 30) + rng.minutes(0...60)
        for _ in 0..<rng.int(5...9) {
            let app = rng.pick([social(), social(), chat(), Catalog.maps, Catalog.photos, Catalog.phoneSpotify, Catalog.phoneSafari, Catalog.kindle])
            phone.append(Wish(at: at, app: app, minutes: 4...25))
            at += rng.minutes(40...110)
        }
        if hasIPad {
            var at = Self.h(10) + rng.minutes(0...90)
            for _ in 0..<rng.int(2...3) {
                let app = rng.pick([Catalog.books, Catalog.kindle, Catalog.netflix, Catalog.youTube, Catalog.procreate, Catalog.goodnotes])
                tablet.append(Wish(at: at, app: app, minutes: 20...70))
                at += rng.minutes(120...240)
            }
        }
        if sideProject && rng.chance(0.3 + 0.25 * t) {
            let focused = rng.chance(0.5)
            let m = block(from: Self.h(10) + rng.minutes(0...240), minutes: rng.double(45...150), building: true, focus: focused, weekend: true)
            mac(web(rng.pick(Sites.leisure)), at: m + gap(), 5...20)
        }
        placeMobile()
    }

    mutating func holiday() {
        var at = Self.h(9) + rng.minutes(0...60)
        for _ in 0..<rng.int(4...8) {
            let app = rng.pick([Catalog.maps, Catalog.photos, Catalog.instagram, Catalog.whatsApp, Catalog.phoneSpotify, Catalog.youTube, Catalog.phoneSafari])
            phone.append(Wish(at: at, app: app, minutes: 3...20))
            at += rng.minutes(60...150)
        }
        if hasIPad {
            for _ in 0..<rng.int(1...2) {
                tablet.append(Wish(at: Self.h(20) + rng.minutes(0...120), app: rng.chance(0.5) ? Catalog.netflix : Catalog.books, minutes: 25...60))
            }
        }
        if rng.chance(0.12) {
            let m = mac(Catalog.mail, at: Self.h(10) + rng.minutes(0...120), 5...15)
            if rng.chance(0.5) { mac(Catalog.slack, at: m + gap(), 3...8) }
        }
        placeMobile()
    }

    // MARK: Pieces

    /// A run of back-to-back Mac sessions. While focused they are flagged, leisure in them is Distraction, and the
    /// timer's entry lies over them, from the timer's start (just before the first session) to the last one's end.
    private mutating func block(from begin: Double, minutes: Double, building: Bool, focus: Bool = true, weekend: Bool = false) -> Double {
        let timerStart = max(begin, free[DeviceKind.mac.sortOrder])
        let end = begin + minutes * 60
        let distraction = 0.6 * (1 - q)
        var m = begin
        var first = true
        while m < end - 90 {
            if !first && rng.chance(distraction) {
                m = mac(web(rng.pick(Sites.leisure)), at: m + rng.double(5...30), 2...(4 + 8 * (1 - q)),
                        category: focus ? DefaultCatalog.distractionID : nil, focus: focus, until: end)
                continue
            }
            first = false
            let (app, length) = building ? buildStep() : makeStep()
            m = mac(app, at: m + rng.double(5...30), length, focus: focus, until: end)
        }
        if focus {
            let project = project(for: weekend ? .weekend : (building ? .building : .making))
            let category = building && project != .writing ? DefaultCatalog.engineeringID : project.category
            entry(project, task: task(in: project, building: building), category: category,
                  from: timerStart, to: free[DeviceKind.mac.sortOrder])
        }
        return m
    }

    /// A block away from the screen (reading, sketching or writing on paper) that only the timer's entry records.
    private mutating func awayBlock(at offset: Double, _ minutes: ClosedRange<Double>) -> Double {
        let project = project(for: .away)
        let lane = DeviceKind.mac.sortOrder
        let begin = max(offset, free[lane])
        let end = min(begin + rng.minutes(minutes), 86_340)
        free[lane] = end
        entry(project, task: task(in: project, building: false), category: project.category, from: begin, to: end)
        return end
    }

    /// Which project a block of this kind is for: client work pays the bills at first and sum. takes over, a job
    /// hunt runs through the rough stretches, and reading, writing and admin fill the rest.
    private mutating func project(for purpose: BlockPurpose) -> SampleProject {
        let hunting = SampleProject.jobHunt(at: t) != nil
        switch purpose {
        case .building:
            if hunting && rng.chance(0.15) { return .jobHunt }
            return rng.chance(0.35 + 0.45 * t) ? .sum : .client
        case .making:
            if hunting && rng.chance(0.45) { return .jobHunt }
            switch rng.double() {
            case ..<0.30: return .sum
            case ..<0.55: return .client
            case ..<0.80: return .writing
            default: return .admin
            }
        case .away:
            if hunting && rng.chance(0.3) { return .jobHunt }
            switch rng.double() {
            case ..<0.60: return .reading
            case ..<0.80: return .admin
            default: return .writing
            }
        case .weekend:
            return rng.chance(0.85) ? .sum : .writing
        }
    }

    /// A task of `project` for now: mostly the one of the moment in its timeline (sometimes the one before or
    /// after, as one thing winds down and the next starts), now and then one that comes up at any time.
    private mutating func task(in project: SampleProject, building: Bool) -> String {
        if project == .jobHunt && building { return "Take-home exercise" }
        let timeline = project.timeline
        let evergreen = project.evergreen
        if !evergreen.isEmpty, timeline.count <= 1 ? rng.chance(0.8) : rng.chance(0.2) { return rng.pick(evergreen) }
        var progress = t
        if project == .jobHunt, let hunt = SampleProject.jobHunt(at: t) {
            progress = (t - hunt.lowerBound) / (hunt.upperBound - hunt.lowerBound)
        }
        let position = progress * Double(timeline.count - 1) + rng.double(-0.6...0.6)
        return timeline[min(timeline.count - 1, max(0, Int(position.rounded())))]
    }

    /// The timer's entry from `begin` to `end` seconds after midnight, as the timer saves it. It may lie over the
    /// Mac's sessions, so it leaves the Mac's lane alone.
    private mutating func entry(_ project: SampleProject, task: String, category: String, from begin: Double, to end: Double) {
        let app = App(bundleID: FocusEntry.bundleID, name: "Focus", category: category, titles: [task])
        append(app, on: .mac, from: begin, to: end, category: category, focus: true, source: .focusTimer,
               task: task, projectID: project.id, minimum: 5 * 60)
    }

    private mutating func buildStep() -> (App, ClosedRange<Double>) {
        switch rng.double() {
        case ..<0.42: return (editor(), 12...40)
        case ..<0.60: return (t < 0.4 ? Catalog.terminal : Catalog.ghostty, 2...10)
        case ..<0.72: return (web(rng.chance(0.5 - 0.4 * t) ? Sites.stackOverflow : rng.pick([Sites.appleDocs, Sites.appleDocs, Sites.swiftOrg])), 3...12)
        case ..<0.84: return (web(Sites.gitHub), 3...9)
        default: return (assistant(), 2...10)
        }
    }

    private mutating func makeStep() -> (App, ClosedRange<Double>) {
        switch rng.double() {
        case ..<0.40: return (Catalog.figma, 15...45)
        case ..<0.62: return (t < 0.5 ? Catalog.notion : Catalog.obsidian, 10...35)
        case ..<0.75: return (web(Sites.googleDocs), 8...25)
        case ..<0.88: return (Catalog.linear, 5...15)
        default: return (assistant(), 3...10)
        }
    }

    private mutating func afternoonStep() -> (App, ClosedRange<Double>) {
        let leisure = 0.15 + 0.45 * (1 - q)
        let learning = 0.05 + 0.10 * t
        let roll = rng.double()
        if roll < leisure { return (web(rng.pick(Sites.leisure)), 3...16) }
        if roll < leisure + learning { return (web(rng.pick(Sites.learning)), 6...25) }
        if roll < leisure + learning + 0.2 + 0.3 * q {
            return rng.pick([(editor(), 5...20), (Catalog.figma, 5...20), (Catalog.linear, 3...10), (web(Sites.gitHub), 3...10), (web(Sites.googleDocs), 5...15)])
        }
        return rng.pick([(Catalog.slack, 3...10), (Catalog.mail, 3...8), (Catalog.messages, 1...4), (Catalog.finder, 1...3), (Catalog.spotify, 1...3)])
    }

    private mutating func evening() {
        var at = Self.h(19) + rng.minutes(0...45)
        for _ in 0..<rng.int(2...4) {
            phone.append(Wish(at: at, app: rng.chance(0.3) ? chat() : social(), minutes: 5...30))
            at += rng.minutes(25...70)
        }
        guard hasIPad else { return }
        for _ in 0..<rng.int(1...2) {
            let app = rng.pick([Catalog.netflix, Catalog.youTube, Catalog.books, Catalog.kindle, Catalog.procreate, Catalog.freeform])
            tablet.append(Wish(at: Self.h(20) + rng.minutes(0...150), app: app, minutes: 15...55))
        }
    }

    /// Era by era: VS Code, then Cursor, then Zed, always beside Xcode.
    private mutating func editor() -> App {
        if rng.chance(0.5) { return Catalog.xcode }
        if t < 0.3 { return Catalog.vsCode }
        return t < 0.65 || rng.chance(0.5) ? Catalog.cursor : Catalog.zed
    }

    /// ChatGPT at first, then Claude on the web and as an app.
    private mutating func assistant() -> App {
        if t < 0.33 || (t < 0.6 && rng.chance(0.5)) { return web(Sites.chatGPT) }
        return rng.chance(0.5) ? web(Sites.claude) : Catalog.claude
    }

    private mutating func social() -> App {
        let shortVideo = t > 0.3 && t < 0.75 ? Catalog.tikTok : Catalog.instagram
        return rng.pick([shortVideo, Catalog.instagram, Catalog.youTube, Catalog.x, Catalog.reddit])
    }

    private mutating func chat() -> App {
        rng.pick([Catalog.phoneMessages, Catalog.whatsApp, Catalog.whatsApp, Catalog.phoneMail, Catalog.phoneSlack, Catalog.phoneThings])
    }

    /// Safari, Arc for a while, then Safari again.
    private var browser: App { t >= 0.35 && t < 0.75 ? Catalog.arc : Catalog.safari }

    private func web(_ site: Site) -> App {
        App(bundleID: browser.bundleID, name: browser.name, category: site.category, domain: site.domain, titles: site.titles)
    }

    private mutating func gap() -> Double { rng.double(15...120) }

    // MARK: Placing sessions

    /// iPhone and iPad sessions, placed in time order once the day is planned.
    private mutating func placeMobile() {
        // Phones get quieter and less noisy over the years.
        let leisureScale = 1.3 - 0.5 * t
        let noise = 1.25 - 0.55 * t
        for wish in phone.sorted(by: { $0.at < $1.at }) {
            let isLeisure = wish.app.category == DefaultCatalog.entertainmentID || wish.app.category == DefaultCatalog.breakID
            let isChat = wish.app.category == DefaultCatalog.communicationID
            add(wish.app, on: .iPhone, at: wish.at, seconds: rng.minutes(wish.minutes) * (isLeisure ? leisureScale : 1),
                source: rng.chance(0.15) ? .iosShortcut : .iosScreenTime,
                pickups: isChat ? rng.int(1...3) : rng.int(1...2),
                notifications: isChat ? Int(rng.double(2...9) * noise) : (isLeisure ? Int(rng.double(0...4) * noise) : 0))
        }
        for wish in tablet.sorted(by: { $0.at < $1.at }) {
            add(wish.app, on: .iPad, at: wish.at, seconds: rng.minutes(wish.minutes), source: .iosScreenTime, pickups: 1, notifications: rng.int(0...1))
        }
        phone = []
        tablet = []
    }

    @discardableResult
    private mutating func mac(
        _ app: App,
        at offset: Double,
        _ minutes: ClosedRange<Double>,
        category: String? = nil,
        focus: Bool = false,
        source: SessionSource = .macAutomatic,
        until limit: Double = .infinity
    ) -> Double {
        add(app, on: .mac, at: offset, seconds: rng.minutes(minutes), category: category, focus: focus, source: source, until: limit)
    }

    /// Adds a session at `offset` seconds after midnight, or once the device is free; returns when it ends.
    @discardableResult
    private mutating func add(
        _ app: App,
        on kind: DeviceKind,
        at offset: Double,
        seconds: Double,
        category: String? = nil,
        focus: Bool = false,
        source: SessionSource,
        pickups: Int = 0,
        notifications: Int = 0,
        until limit: Double = .infinity
    ) -> Double {
        let lane = kind.sortOrder
        let begin = max(offset, free[lane])
        let end = min(begin + seconds, limit, 86_340)
        guard end - begin >= 30 else { return begin }
        free[lane] = end
        append(app, on: kind, from: begin, to: end, category: category, focus: focus, source: source, pickups: pickups, notifications: notifications)
        return end
    }

    /// Saves a record from `begin` to `end` seconds after midnight, cut at the reference moment, unless less than
    /// `minimum` seconds of it are left.
    private mutating func append(
        _ app: App,
        on kind: DeviceKind,
        from begin: Double,
        to end: Double,
        category: String? = nil,
        focus: Bool = false,
        source: SessionSource,
        pickups: Int = 0,
        notifications: Int = 0,
        task: String? = nil,
        projectID: String? = nil,
        minimum: Double = 30
    ) {
        let startDate = start.addingTimeInterval(begin)
        let endDate = min(start.addingTimeInterval(end), cutoff)
        guard endDate.timeIntervalSince(startDate) >= minimum else { return }
        let device: (id: String, name: String) = switch kind {
        case .mac: (SampleDataGenerator.macDeviceID, "MacBook Pro")
        case .iPhone: (SampleDataGenerator.iPhoneDeviceID, "iPhone")
        case .iPad: (SampleDataGenerator.iPadDeviceID, "iPad Pro")
        }
        records.append(ActivityRecord(
            id: "sample-\(key)-\(records.count)",
            deviceID: device.id,
            deviceName: device.name,
            deviceKind: kind,
            bundleID: app.bundleID,
            appName: app.name,
            windowTitle: app.titles.isEmpty ? nil : rng.pick(app.titles),
            domain: app.domain,
            categoryID: category ?? app.category,
            startDate: startDate,
            endDate: endDate,
            source: source,
            isFocusSession: focus,
            isSampleData: true,
            pickups: pickups,
            notifications: notifications,
            taskName: task,
            projectID: projectID
        ))
    }
}
