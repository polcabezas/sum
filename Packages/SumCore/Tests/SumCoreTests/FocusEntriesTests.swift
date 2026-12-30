import Foundation
import Testing
@testable import SumCore

@Suite("Focus entries")
struct FocusEntriesTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return cal
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func entry(_ task: String?, _ project: String?, _ start: Date, minutes: Double, device: String = "mac") -> ActivityRecord {
        RunningEntry(start: start, taskName: task, projectID: project)
            .record(endingAt: start.addingTimeInterval(minutes * 60), deviceID: device, deviceName: device, deviceKind: .mac, categoryID: "work")
    }

    // MARK: Switching

    @Test("Switching task splits the entry at the switch: no gap, no overlap, nothing counted twice")
    func switchingSplits() {
        var running = RunningEntry(id: "a", start: at(14, 9), taskName: "Write docs", projectID: "p1")
        let result = running.switchTo(task: "Review PR", projectID: "p2", at: at(14, 9, 40), newID: "b")
        guard case let .split(finished, end) = result else {
            Issue.record("Expected a split, got \(result)")
            return
        }
        #expect(finished.id == "a" && finished.taskName == "Write docs" && finished.projectID == "p1")
        #expect(end == at(14, 9, 40))
        #expect(running.id == "b" && running.start == end && running.taskName == "Review PR" && running.projectID == "p2")

        let first = finished.record(endingAt: end, deviceID: "mac", deviceName: "Mac", deviceKind: .mac, categoryID: "work")
        let second = running.record(endingAt: at(14, 10, 30), deviceID: "mac", deviceName: "Mac", deviceKind: .mac, categoryID: "work")
        #expect(first.endDate == second.startDate)
        #expect(first.duration + second.duration == at(14, 10, 30).timeIntervalSince(at(14, 9)))
        #expect(first.id == "focus-a" && second.id == "focus-b")
        #expect(first.isFocusSession && first.bundleID == FocusEntry.bundleID && first.source == .focusTimer)
        #expect(first.windowTitle == "Write docs")
    }

    @Test("An unlabelled entry (a scheduled block, a blank timer) takes the first task typed, from its start")
    func labellingAnUnlabelledEntry() {
        var running = RunningEntry(id: "a", start: at(14, 9))
        #expect(running.switchTo(task: "Plan week", projectID: nil, at: at(14, 9, 30)) == .relabelled)
        #expect(running.id == "a" && running.start == at(14, 9) && running.taskName == "Plan week")
    }

    @Test("A task typed within the first seconds, or the same task in other case, relabels; the same one does nothing")
    func relabelling() {
        var running = RunningEntry(id: "a", start: at(14, 9), taskName: "Wrte docs")
        #expect(running.switchTo(task: "Write docs", projectID: nil, at: at(14, 9, 0, 10)) == .relabelled)
        #expect(running.taskName == "Write docs" && running.id == "a")
        #expect(running.switchTo(task: "write  docs ", projectID: nil, at: at(14, 9, 30)) == .relabelled)
        #expect(running.taskName == "write docs")
        #expect(running.switchTo(task: "write docs", projectID: nil, at: at(14, 9, 40)) == .unchanged)
        #expect(running.switchTo(task: "write docs", projectID: "p", at: at(14, 9, 50)) != .unchanged)
    }

    @Test("Tasks are trimmed and single-spaced; blank is no task")
    func cleaning() {
        #expect(FocusEntry.cleanTask("  job   hunt \n") == "job hunt")
        #expect(FocusEntry.cleanTask("   ") == nil)
        #expect(FocusEntry.cleanTask(nil) == nil)
        #expect(RunningEntry(start: at(14, 9), taskName: " ").isLabelled == false)
    }

    @Test("Older focus records show their logged name, but not the generic Focus")
    func displayTask() {
        let old = ActivityRecord(deviceID: "m", deviceName: "M", deviceKind: .mac, bundleID: FocusEntry.bundleID, appName: "Focus",
                                 startDate: at(14, 9), endDate: at(14, 10), source: .focusTimer, isFocusSession: true)
        #expect(FocusEntry.displayTask(of: old) == nil)
        var sample = old
        sample.appName = "Reading"
        #expect(FocusEntry.displayTask(of: sample) == "Reading")
        sample.taskName = "Chapter 3"
        #expect(FocusEntry.displayTask(of: sample) == "Chapter 3")
    }

    // MARK: Editing

    @Test("An edited entry is fitted between its neighbours, never over them")
    func fitting() {
        let others = [DateInterval(start: at(14, 9), end: at(14, 10)), DateInterval(start: at(14, 11), end: at(14, 12))]
        // Start moved into the 9:00 entry: pushed to its end. End moved into the 11:00 entry: pulled to its start.
        let fitted = FocusEntry.fit(DateInterval(start: at(14, 9, 30), end: at(14, 11, 30)), avoiding: others)
        #expect(fitted == DateInterval(start: at(14, 10), end: at(14, 11)))
        // A free spot stays as it is.
        let free = DateInterval(start: at(14, 10, 10), end: at(14, 10, 50))
        #expect(FocusEntry.fit(free, avoiding: others) == free)
        // Entirely inside another entry: no room.
        #expect(FocusEntry.fit(DateInterval(start: at(14, 9, 10), end: at(14, 9, 20)), avoiding: others) == nil)
        // Moved to another day: nothing in the way.
        let tomorrow = DateInterval(start: at(15, 9, 30), end: at(15, 10))
        #expect(FocusEntry.fit(tomorrow, avoiding: others) == tomorrow)
    }

    // MARK: The list

    @Test("Entries group by day, newest first, with repeats of a task and project folded into one row")
    func grouping() {
        let records = [
            entry("job hunt", "p", at(14, 9), minutes: 30),
            entry("Job hunt", "p", at(14, 11), minutes: 15),
            entry("job hunt", nil, at(14, 12), minutes: 10),
            entry("reading", nil, at(13, 22), minutes: 60),
            entry("deleted", nil, at(13, 8), minutes: 0),
            ActivityRecord(deviceID: "m", deviceName: "M", deviceKind: .mac, bundleID: "com.apple.Safari", appName: "Safari",
                           startDate: at(14, 9), endDate: at(14, 10), source: .macAutomatic, isFocusSession: true),
        ]
        let days = FocusEntryList.days(records, calendar: calendar)
        #expect(days.map(\.day) == [at(14, 0), at(13, 0)])
        #expect(days[0].duration == 55 * 60)
        #expect(days[0].groups.map(\.count) == [1, 2])
        #expect(days[0].groups[0].projectID == nil)
        #expect(days[0].groups[1].task == "Job hunt")
        #expect(days[0].groups[1].duration == 45 * 60)
        #expect(days[0].groups[1].entries.first?.startDate == at(14, 11))
        #expect(days[1].groups.map(\.task) == ["reading"])
    }

    // MARK: Compatibility

    @Test("Records saved or synced before tasks existed still decode, with no task or project")
    func oldRecordsDecode() throws {
        let json = """
        {"id":"focus-1","deviceID":"m","deviceName":"Mac","deviceKind":"mac","bundleID":"io.sum.focus","appName":"Focus",
         "categoryID":"work","startDate":"2026-12-14T09:00:00Z","endDate":"2026-12-14T10:00:00Z","source":"focusTimer",
         "isFocusSession":true,"isSampleData":false,"pickups":0,"notifications":0}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(ActivityRecord.self, from: Data(json.utf8))
        #expect(record.taskName == nil && record.projectID == nil)
        #expect(record.duration == 3600)

        var labelled = record
        labelled.taskName = "Write"
        labelled.projectID = "p"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let roundTrip = try decoder.decode(ActivityRecord.self, from: encoder.encode(labelled))
        #expect(roundTrip == labelled)
    }

    @Test("Old exports without tasks still import")
    func oldExportDecodes() throws {
        let json = """
        {"schemaVersion":1,"exportedAt":"2026-12-14T09:00:00Z","categories":[],"rules":[],"sessions":[
         {"id":"a","deviceID":"m","deviceName":"Mac","deviceKind":"mac","bundleID":"com.apple.Safari","appName":"Safari",
          "categoryID":"work","startDate":"2026-12-14T09:00:00Z","endDate":"2026-12-14T10:00:00Z","source":"macAutomatic",
          "isFocusSession":false,"isSampleData":false,"pickups":0,"notifications":0}]}
        """
        let envelope = try DataExporter.decodeJSON(Data(json.utf8))
        #expect(envelope.sessions.first?.taskName == nil)
    }

    // MARK: Projects

    @Test("Synced projects: new ones and newer edits are taken, older edits ignored")
    func projectMerge() {
        let now = at(14, 12)
        let local = [
            ProjectDescriptor(id: "a", name: "sum.", colorHex: "#2E80E0", updatedAt: now),
            ProjectDescriptor(id: "b", name: "Job hunt", colorHex: "#EC5A2A", updatedAt: now),
        ]
        let remote = [
            ProjectDescriptor(id: "a", name: "sum. app", colorHex: "#2E80E0", updatedAt: now.addingTimeInterval(60)),
            ProjectDescriptor(id: "b", name: "Old name", colorHex: "#EC5A2A", updatedAt: now.addingTimeInterval(-60)),
            ProjectDescriptor(id: "c", name: "Thesis", colorHex: "#38C04A", isArchived: true, updatedAt: now),
        ]
        let changes = ProjectDescriptor.changes(from: remote, comparedTo: local)
        #expect(Set(changes.map(\.id)) == ["a", "c"])
        #expect(changes.first { $0.id == "a" }?.name == "sum. app")
    }

    @Test("Projects decode without optional fields missing, and new ones take an unused colour")
    func projectColours() throws {
        let used = ProjectDescriptor.palette.prefix(3).map { ProjectDescriptor(name: $0, colorHex: $0) }
        #expect(ProjectDescriptor.nextColor(after: used) == ProjectDescriptor.palette[3])
        let all = ProjectDescriptor.palette.map { ProjectDescriptor(name: $0, colorHex: $0) }
        #expect(ProjectDescriptor.palette.contains(ProjectDescriptor.nextColor(after: all)))
        #expect(Set(ProjectDescriptor.palette).count == 12)
        #expect(ProjectDescriptor.cleanName("  Side   project ") == "Side project")
        #expect(ProjectDescriptor.cleanName(" ") == nil)
    }
}
