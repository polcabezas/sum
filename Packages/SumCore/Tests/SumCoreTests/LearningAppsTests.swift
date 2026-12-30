import Foundation
import Testing
import SumCore

@Suite("Apps used for learning in an entry")
struct LearningAppsTests {
    private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }

    private func visit(_ from: Double, _ to: Double, app: String = "YouTube", domain: String? = nil, category: String = DefaultCatalog.distractionID, learned: Bool? = nil, byHand: Bool? = nil) -> ActivityRecord {
        ActivityRecord(deviceID: "d", deviceName: "D", deviceKind: .iPhone, bundleID: "b", appName: app, domain: domain, categoryID: category,
                       startDate: at(from), endDate: at(to), source: .iosShortcut, labelledByHand: byHand, learnedInEntry: learned)
    }

    private func labels(_ entries: [EntrySpan]) -> EntryLabels {
        EntryLabels(engine: CategorizationEngine(), categories: DefaultCatalog.categories, entries: WorkBlocks(entries: entries))
    }

    @Test("The app and its site go by one name on every device")
    func keys() {
        for name in ["YouTube", "youtube", "youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"] { #expect(LearningApps.key(name) == "youtube") }
        #expect(LearningApps.key(appName: "Safari", windowTitle: nil, domain: "m.youtube.com") == "youtube")
        #expect(LearningApps.key(appName: "Safari", windowTitle: nil, domain: "x.com") == LearningApps.key("X"))
        #expect(LearningApps.key("bbc.co.uk") == "bbc")
        #expect(LearningApps.key("Netflix") != LearningApps.key("YouTube"))
        #expect(LearningApps.key("  ") == nil)
        #expect(LearningApps.clean(["YouTube", "youtube.com", "Reddit"]) == ["YouTube", "Reddit"])
        #expect(LearningApps.clean([]) == nil)
        #expect(LearningApps.names(stored: LearningApps.stored(["YouTube", "Reddit"])) == ["YouTube", "Reddit"])
    }

    @Test("Inside the entry it is Learning; other apps stay Distraction, and outside it is Leisure")
    func labels() throws {
        let labels = labels([EntrySpan(DateInterval(start: at(0), end: at(60)), learning: ["YouTube"])])
        let inside = try #require(labels.change(for: visit(10, 20)))
        #expect(inside.map(\.categoryID) == [DefaultCatalog.researchID] && inside[0].isLearning)
        #expect(try #require(labels.change(for: visit(10, 20, app: "Safari", domain: "youtube.com"))).map(\.categoryID) == [DefaultCatalog.researchID])
        #expect(labels.change(for: visit(10, 20, app: "Netflix")) == nil)
        // Right already, and so left alone.
        #expect(labels.change(for: visit(10, 20, category: DefaultCatalog.researchID, learned: true)) == nil)
        // It runs on past the entry.
        let across = try #require(labels.change(for: visit(50, 80)))
        #expect(across.map(\.categoryID) == [DefaultCatalog.researchID, DefaultCatalog.entertainmentID])
        #expect(across.map(\.end) == [at(60), at(80)])
        // Labelled by hand: kept.
        #expect(labels.change(for: visit(10, 20, byHand: true)) == nil)
    }

    @Test("Taking it off the entry, or moving the entry, puts the visits back")
    func removed() {
        let learned = visit(10, 20, category: DefaultCatalog.researchID, learned: true)
        #expect(labels([EntrySpan(DateInterval(start: at(0), end: at(60)))]).change(for: learned)?.map(\.categoryID) == [DefaultCatalog.distractionID])
        #expect(labels([]).change(for: learned)?.map(\.categoryID) == [DefaultCatalog.entertainmentID])
        // Learning by a rule isn't the entry's to change.
        #expect(labels([]).change(for: visit(10, 20, category: DefaultCatalog.researchID)) == nil)
    }

    @Test("Only the entry that uses it: the next one right after doesn't")
    func neighbours() throws {
        let labels = labels([EntrySpan(DateInterval(start: at(0), end: at(60)), learning: ["YouTube"]), EntrySpan(DateInterval(start: at(60), end: at(120)))])
        #expect(try #require(labels.change(for: visit(50, 80))).map(\.categoryID) == [DefaultCatalog.researchID, DefaultCatalog.distractionID])
        #expect(labels.change(for: visit(70, 80)) == nil)
    }

    @Test("Switching task drops it, renaming keeps it")
    func switching() {
        var entry = RunningEntry(id: "a", start: at(0), learning: ["YouTube"])
        #expect(entry.switchTo(task: "Swift course", projectID: nil, at: at(30)) == .relabelled)
        #expect(entry.learning == ["YouTube"])
        _ = entry.switchTo(task: "Emails", projectID: nil, at: at(60))
        #expect(entry.learning == nil)
        #expect(entry.record(endingAt: at(90), deviceID: "d", deviceName: "D", deviceKind: .mac, categoryID: "c", appName: "Focus").learning == nil)
        _ = entry.switchTo(task: "Swift course", projectID: nil, learning: ["YouTube"], at: at(120))
        #expect(entry.learning == ["YouTube"])
    }

    @Test("Blocking lets through only what every block allowed before it began")
    func blocking() {
        func open(_ learning: [String]?, _ blocks: [[String]?]) -> Set<String> { FocusCommitment.openApps(for: learning, in: blocks) }
        #expect(open(["YouTube"], [["YouTube"]]) == ["youtube"])
        #expect(open(["YouTube"], [nil]).isEmpty)
        #expect(open(["YouTube", "Reddit"], [["YouTube"]]) == ["youtube"])
        #expect(open(["YouTube"], [["YouTube"], nil]).isEmpty)
        #expect(open(nil, [["YouTube"]]).isEmpty)
        // Two copies of one commitment: the stricter.
        let a = FocusCommitment(id: "c", kind: .lockedTimer, start: at(0), end: at(60), blocksApps: true, allowed: ["YouTube"])
        var b = a
        b.allowed = nil
        #expect(FocusCommitment.merged([a], [b], at: at(1)).first?.allowed == nil)
        #expect(FocusCommitment.merged([b], [a], at: at(1)).first?.allowed == nil)
        #expect(FocusCommitment.merged([a], [a], at: at(1)).first?.allowed == ["YouTube"])
    }

    @Test("\"@\" offers apps used before, then the most used, and completes what's typed")
    func suggestions() {
        let index = LearningAppIndex(used: ["Reddit"], leisure: [
            (appName: "Netflix", windowTitle: nil, domain: nil, seconds: 100),
            (appName: "Safari", windowTitle: nil, domain: "youtube.com", seconds: 5_000),
            (appName: "Safari", windowTitle: nil, domain: "skillshare.com", seconds: 300),
        ])
        #expect(Array(index.names.prefix(4)) == ["Reddit", "YouTube", "skillshare.com", "Netflix"])
        #expect(index.matches("yo").first == "YouTube")
        #expect(index.matches("yo", excluding: ["youtube.com"]).contains("YouTube") == false)
        #expect(LearningAppIndex.completion(of: "YouTube", typed: "yo") == "uTube")
        #expect(LearningAppIndex.completion(of: "YouTube", typed: "tube") == nil)
        #expect(LearningAppIndex.completion(of: "YouTube", typed: "") == nil)
        #expect(LearningAppIndex().names.contains("YouTube"))
    }

    @Test("A task done before brings its apps back")
    func taskMemory() {
        let index = TaskSuggestionIndex(uses: [
            .init(task: "Swift course", projectID: nil, date: at(0)),
            .init(task: "Swift course", projectID: nil, date: at(60), learning: ["YouTube"]),
        ])
        #expect(index.suggestions.first?.learning == ["YouTube"])
    }
}
