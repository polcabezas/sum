import Foundation

/// A task and project tracked before, offered again while typing ("Previously tracked").
public struct TaskSuggestion: Identifiable, Sendable, Hashable {
    public var task: String?
    public var projectID: String?
    /// How many entries used it.
    public var count: Int
    public var lastUsed: Date
    /// Recency and frequency together; higher first.
    public var rank: Double
    /// What it used for learning the last time.
    public var learning: [String]? = nil
    /// Whether the last entry for this task was off-screen work.
    public var offScreen: Bool = false

    public var id: String { "\(task?.lowercased() ?? "")\u{1F}\(projectID ?? "")" }
}

/// A suggestion that matches what was typed, with the characters that matched (offsets in characters).
public struct TaskSuggestionMatch: Identifiable, Sendable, Hashable {
    public var suggestion: TaskSuggestion
    public var taskHighlights: [Range<Int>]
    public var projectHighlights: [Range<Int>]

    public var id: String { suggestion.id }
}

/// Distinct task and project pairs from past focus entries, ranked by how recently and how often they were
/// tracked. Built once off the main thread from a bounded number of entries and kept small (`limit` pairs),
/// so matching a keystroke only walks this list, never the history.
public struct TaskSuggestionIndex: Sendable {
    public static let defaultLimit = 500

    public struct Use: Sendable, Hashable {
        public var task: String?
        public var projectID: String?
        public var date: Date
        public var learning: [String]?
        public var offScreen: Bool

        public init(task: String?, projectID: String?, date: Date, learning: [String]? = nil, offScreen: Bool = false) {
            self.learning = learning
            self.offScreen = offScreen
            self.task = task
            self.projectID = projectID
            self.date = date
        }
    }

    public private(set) var suggestions: [TaskSuggestion]
    /// Folded (case and accent insensitive) characters of each suggestion's task, one per character.
    private var foldedTasks: [[Character]]

    public static let empty = TaskSuggestionIndex(uses: [])

    public init(uses: [Use], now: Date = Date(), limit: Int = defaultLimit) {
        var byKey: [String: TaskSuggestion] = [:]
        for use in uses {
            let task = FocusEntry.cleanTask(use.task)
            guard task != nil || use.projectID != nil else { continue }
            let key = "\(task?.lowercased() ?? "")\u{1F}\(use.projectID ?? "")"
            if var existing = byKey[key] {
                existing.count += 1
                if use.date > existing.lastUsed {
                    existing.lastUsed = use.date
                    existing.task = task
                    existing.learning = use.learning
                    existing.offScreen = use.offScreen
                }
                byKey[key] = existing
            } else {
                byKey[key] = TaskSuggestion(task: task, projectID: use.projectID, count: 1, lastUsed: use.date, rank: 0, learning: use.learning, offScreen: use.offScreen)
            }
        }
        var ranked = byKey.values.map { suggestion -> TaskSuggestion in
            var suggestion = suggestion
            suggestion.rank = Self.rank(count: suggestion.count, lastUsed: suggestion.lastUsed, now: now)
            return suggestion
        }
        ranked.sort { $0.rank != $1.rank ? $0.rank > $1.rank : $0.lastUsed > $1.lastUsed }
        suggestions = Array(ranked.prefix(max(0, limit)))
        foldedTasks = suggestions.map { Self.fold($0.task ?? "") }
    }

    /// Each doubling of uses adds one point; recency adds up to four, halving every week.
    public static func rank(count: Int, lastUsed: Date, now: Date) -> Double {
        let ageDays = max(0, now.timeIntervalSince(lastUsed) / 86_400)
        return log2(1 + Double(max(0, count))) + 4 * pow(0.5, ageDays / 7)
    }

    /// The best suggestions for `query`, best first. Every word typed must appear in the task or the project
    /// name, preferably at the start of a word; failing that, the letters typed must appear in the task in order
    /// (a looser, fuzzy match ranked after the others). An empty query gives the top-ranked suggestions.
    public func matches(_ query: String, projectNames: [String: String] = [:], limit: Int = 8) -> [TaskSuggestionMatch] {
        let words = query.split(whereSeparator: \.isWhitespace).map { Self.fold(String($0)) }
        guard !words.isEmpty else {
            return suggestions.prefix(limit).map { TaskSuggestionMatch(suggestion: $0, taskHighlights: [], projectHighlights: []) }
        }
        var scored: [(match: TaskSuggestionMatch, tier: Int, rank: Double, index: Int)] = []
        for (index, suggestion) in suggestions.enumerated() {
            let task = foldedTasks[index]
            let project = suggestion.projectID.flatMap { projectNames[$0] }.map(Self.fold) ?? []
            if let found = Self.wordMatch(words, task: task, project: project) {
                scored.append((
                    TaskSuggestionMatch(suggestion: suggestion, taskHighlights: found.task, projectHighlights: found.project),
                    found.tier, suggestion.rank, index
                ))
            } else if let fuzzy = Self.subsequence(words.flatMap { $0 }, in: task) {
                scored.append((TaskSuggestionMatch(suggestion: suggestion, taskHighlights: fuzzy, projectHighlights: []), 0, suggestion.rank, index))
            }
        }
        scored.sort { a, b in
            if a.tier != b.tier { return a.tier > b.tier }
            if a.rank != b.rank { return a.rank > b.rank }
            return a.index < b.index
        }
        return scored.prefix(limit).map(\.match)
    }

    /// The latest pairs, most recent first: what an empty field offers to pick up again.
    public func recent(limit: Int = 8) -> [TaskSuggestionMatch] {
        suggestions.sorted { $0.lastUsed > $1.lastUsed }
            .prefix(limit)
            .map { TaskSuggestionMatch(suggestion: $0, taskHighlights: [], projectHighlights: []) }
    }

    // MARK: - Matching

    /// Tier 3: the task starts with what was typed. 2: every word starts a word. 1: every word appears somewhere.
    private static func wordMatch(_ words: [[Character]], task: [Character], project: [Character]) -> (tier: Int, task: [Range<Int>], project: [Range<Int>])? {
        var taskRanges: [Range<Int>] = []
        var projectRanges: [Range<Int>] = []
        var allAtWordStart = true
        for word in words {
            if let found = find(word, in: task, avoiding: taskRanges) {
                taskRanges.append(found.range)
                allAtWordStart = allAtWordStart && found.atWordStart
            } else if let found = find(word, in: project, avoiding: projectRanges) {
                projectRanges.append(found.range)
                allAtWordStart = allAtWordStart && found.atWordStart
            } else {
                return nil
            }
        }
        // Ranges are in the order the words were typed, before merging.
        let startsTask = projectRanges.isEmpty && taskRanges.first?.lowerBound == 0 && isInOrder(taskRanges)
        let tier = allAtWordStart ? (startsTask ? 3 : 2) : 1
        return (tier, merge(taskRanges), merge(projectRanges))
    }

    /// The first place `word` starts a word in `text`, else its first place anywhere; never over a range already used.
    private static func find(_ word: [Character], in text: [Character], avoiding used: [Range<Int>]) -> (range: Range<Int>, atWordStart: Bool)? {
        guard !word.isEmpty, word.count <= text.count else { return nil }
        var anywhere: Range<Int>?
        for start in 0...(text.count - word.count) {
            let range = start..<(start + word.count)
            guard !used.contains(where: { $0.overlaps(range) }), text[range].elementsEqual(word) else { continue }
            if start == 0 || !(text[start - 1].isLetter || text[start - 1].isNumber) { return (range, true) }
            if anywhere == nil { anywhere = range }
        }
        return anywhere.map { ($0, false) }
    }

    /// Each typed letter in order, as early as possible.
    private static func subsequence(_ letters: [Character], in text: [Character]) -> [Range<Int>]? {
        guard !letters.isEmpty else { return nil }
        var ranges: [Range<Int>] = []
        var position = 0
        for letter in letters {
            guard let found = text[position...].firstIndex(of: letter) else { return nil }
            ranges.append(found..<(found + 1))
            position = found + 1
        }
        return merge(ranges)
    }

    private static func isInOrder(_ ranges: [Range<Int>]) -> Bool {
        zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound }
    }

    /// Sorted, with touching ranges joined.
    private static func merge(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var merged: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// One folded character per character, so offsets match the original text.
    static func fold(_ text: String) -> [Character] {
        text.map { character in
            String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).first ?? character
        }
    }
}
