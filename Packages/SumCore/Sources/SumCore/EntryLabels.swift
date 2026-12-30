import Foundation

/// Checks Leisure and Distraction labels against the real times of the focus entries, and makes the apps an entry
/// uses for learning (`LearningApps`) Learning inside it.
///
/// A session is labelled when it is saved, by what its device knows then: an iPhone may not have heard that an entry
/// ended, entries are edited later, and a visit can run past the end of one. Every device that knows the entries runs
/// this after syncing and comes to the same answer, so it doesn't matter which one gets there first.
public struct EntryLabels: Sendable {
    /// What a session, or one piece of it, should be.
    public struct Piece: Sendable, Hashable {
        public var start: Date
        public var end: Date
        public var categoryID: String
        public var inEntry: Bool
        /// Learning because its entry says so.
        public var isLearning = false
    }

    /// A session isn't cut closer than this to where it, or its last piece, begins or ends.
    static let shortest: TimeInterval = 30

    private let engine: CategorizationEngine
    private let kinds: [String: CategoryKind]
    private let entries: WorkBlocks

    public init(engine: CategorizationEngine, categories: [CategoryDescriptor], entries: WorkBlocks) {
        self.engine = engine
        self.entries = entries
        kinds = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
    }

    /// The pieces a session should be in; nil when it is right as it is. The first one keeps the session's ID.
    public func change(for record: ActivityRecord) -> [Piece]? {
        guard !record.keepsItsLabel, record.endDate > record.startDate, record.categoryID != DefaultCatalog.breakID,
              record.categoryID == DefaultCatalog.distractionID || kinds[record.categoryID] == .leisure || record.learnedInEntry == true else { return nil }
        let key = LearningApps.key(appName: record.appName, windowTitle: record.windowTitle, domain: record.domain)
        var pieces: [Piece] = []
        var start = record.startDate
        for edge in entries.edges(from: record.startDate, to: record.endDate) + [record.endDate] {
            let isLast = edge == record.endDate
            guard isLast || (edge.timeIntervalSince(start) >= Self.shortest && record.endDate.timeIntervalSince(edge) >= Self.shortest) else { continue }
            let middle = start.addingTimeInterval(edge.timeIntervalSince(start) / 2)
            let inEntry = entries.contains(middle)
            let isLearning = inEntry && key.map { entries.isLearning($0, at: middle) } == true
            let category = isLearning ? DefaultCatalog.researchID : inEntry ? DefaultCatalog.distractionID : leisure(of: record)
            if let last = pieces.last, last.inEntry == inEntry, last.isLearning == isLearning {
                pieces[pieces.count - 1].end = edge
            } else {
                pieces.append(Piece(start: start, end: edge, categoryID: category, inEntry: inEntry, isLearning: isLearning))
            }
            start = edge
        }
        // Flagged as part of an entry on a Mac, outside every one.
        let isWronglyFlagged = pieces.count == 1 && record.isFocusSession && !pieces[0].inEntry
        return pieces.count > 1 || pieces[0].categoryID != record.categoryID || pieces[0].isLearning != (record.learnedInEntry == true) || isWronglyFlagged ? pieces : nil
    }

    /// The category it has outside entries.
    private func leisure(of record: ActivityRecord) -> String {
        guard record.categoryID == DefaultCatalog.distractionID || record.learnedInEntry == true else { return record.categoryID }
        let plain = engine.categorize(bundleID: record.bundleID, appName: record.appName, windowTitle: record.windowTitle, domain: record.domain)
        return plain != DefaultCatalog.breakID && kinds[plain] == .leisure ? plain : DefaultCatalog.entertainmentID
    }

    /// The ID of the piece that begins at `start`, the same on every device.
    public static func pieceID(of id: String, at start: Date) -> String {
        "\(id)@\(Int(start.timeIntervalSinceReferenceDate.rounded(.down)))"
    }
}
