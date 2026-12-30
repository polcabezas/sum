import Foundation
import Testing
@testable import SumCore

@Suite("Task suggestions")
struct TaskSuggestionsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    private func uses(_ task: String?, _ project: String?, times: Int, lastDaysAgo: Double) -> [TaskSuggestionIndex.Use] {
        (0..<times).map { TaskSuggestionIndex.Use(task: task, projectID: project, date: daysAgo(lastDaysAgo + Double($0))) }
    }

    @Test("Distinct task and project pairs, counted case-insensitively, keeping the latest spelling")
    func distinctPairs() {
        let index = TaskSuggestionIndex(uses: [
            .init(task: "job hunt", projectID: "p", date: daysAgo(3)),
            .init(task: "Job Hunt", projectID: "p", date: daysAgo(1)),
            .init(task: "job hunt", projectID: nil, date: daysAgo(2)),
            .init(task: "  ", projectID: nil, date: daysAgo(1)),
        ], now: now)
        #expect(index.suggestions.count == 2)
        let withProject = index.suggestions.first { $0.projectID == "p" }
        #expect(withProject?.count == 2 && withProject?.task == "Job Hunt" && withProject?.lastUsed == daysAgo(1))
    }

    @Test("An empty field's list is the latest pairs, newest first, however often the older ones were used")
    func recentFirst() {
        let index = TaskSuggestionIndex(
            uses: uses("Writing", "p", times: 30, lastDaysAgo: 3) + uses("Email", nil, times: 1, lastDaysAgo: 0.1),
            now: now
        )
        #expect(index.matches("").first?.suggestion.task == "Writing")
        #expect(index.recent().map(\.suggestion.task) == ["Email", "Writing"])
        #expect(index.recent(limit: 1).count == 1)
    }

    @Test("Recent beats old at equal use; much more frequent beats slightly more recent")
    func ranking() {
        #expect(TaskSuggestionIndex.rank(count: 3, lastUsed: daysAgo(1), now: now) > TaskSuggestionIndex.rank(count: 3, lastUsed: daysAgo(10), now: now))
        #expect(TaskSuggestionIndex.rank(count: 40, lastUsed: daysAgo(2), now: now) > TaskSuggestionIndex.rank(count: 1, lastUsed: daysAgo(1), now: now))
        let index = TaskSuggestionIndex(
            uses: uses("rare old", nil, times: 1, lastDaysAgo: 60) + uses("daily", nil, times: 20, lastDaysAgo: 0) + uses("yesterday", nil, times: 1, lastDaysAgo: 1),
            now: now
        )
        #expect(index.suggestions.map(\.task) == ["daily", "yesterday", "rare old"])
    }

    @Test("The index keeps only the best pairs, so it stays small however long the history")
    func bounded() {
        let many = (0..<2_000).map { TaskSuggestionIndex.Use(task: "task \($0)", projectID: nil, date: daysAgo(Double($0) / 100)) }
        let index = TaskSuggestionIndex(uses: many, now: now, limit: 500)
        #expect(index.suggestions.count == 500)
        #expect(index.suggestions.first?.task == "task 0")
    }

    @Test("Each typed word matches at the start of a word, highlighted, like Toggl's \"job hu\"")
    func wordMatching() {
        let index = TaskSuggestionIndex(uses: uses("job hunt", "p", times: 2, lastDaysAgo: 0) + uses("Reset", nil, times: 1, lastDaysAgo: 0), now: now)
        let matches = index.matches("job hu")
        #expect(matches.map(\.suggestion.task) == ["job hunt"])
        #expect(matches.first?.taskHighlights == [0..<3, 4..<6])
    }

    @Test("A task that starts with the text comes before one that only contains it, then rank decides")
    func tiers() {
        let index = TaskSuggestionIndex(
            uses: uses("Code review", nil, times: 30, lastDaysAgo: 0)
                + uses("review notes", nil, times: 1, lastDaysAgo: 20)
                + uses("prereview", nil, times: 50, lastDaysAgo: 0),
            now: now
        )
        let tasks = index.matches("review").map(\.suggestion.task)
        #expect(tasks == ["review notes", "Code review", "prereview"])
    }

    @Test("Accents and case don't matter; highlights stay on the original characters")
    func folding() {
        let index = TaskSuggestionIndex(uses: uses("Révision Café", nil, times: 1, lastDaysAgo: 0), now: now)
        let match = index.matches("cafe").first
        #expect(match?.suggestion.task == "Révision Café")
        #expect(match?.taskHighlights == [9..<13])
    }

    @Test("Words can match the project name too")
    func projectNames() {
        let index = TaskSuggestionIndex(uses: uses("Write intro", "p1", times: 1, lastDaysAgo: 0) + uses("Write intro", "p2", times: 1, lastDaysAgo: 0), now: now)
        let matches = index.matches("write thesis", projectNames: ["p1": "Thesis", "p2": "Blog"])
        #expect(matches.count == 1)
        #expect(matches.first?.suggestion.projectID == "p1")
        #expect(matches.first?.taskHighlights == [0..<5])
        #expect(matches.first?.projectHighlights == [0..<6])
    }

    @Test("Letters in order match loosely, after every word match")
    func fuzzy() {
        let index = TaskSuggestionIndex(uses: uses("email triage", nil, times: 1, lastDaysAgo: 0) + uses("team sync", nil, times: 1, lastDaysAgo: 5), now: now)
        let matches = index.matches("emtr")
        #expect(matches.map(\.suggestion.task) == ["email triage"])
        #expect(matches.first?.taskHighlights == [0..<2, 6..<8])
        #expect(index.matches("zzz").isEmpty)
    }

    @Test("Nothing typed gives the top-ranked pairs; the list is capped")
    func emptyQuery() {
        let index = TaskSuggestionIndex(uses: (0..<20).flatMap { uses("t\($0)", nil, times: 1, lastDaysAgo: Double($0)) }, now: now)
        #expect(index.matches("  ", limit: 5).map(\.suggestion.task) == ["t0", "t1", "t2", "t3", "t4"])
        #expect(index.matches("t", limit: 8).count == 8)
    }
}
