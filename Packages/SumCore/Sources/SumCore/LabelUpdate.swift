import Foundation

/// The change of 15 December 2026: past sessions follow the new labels too. Browsers on sites no rule knows stop
/// counting as Learning, iPad leisure in a work block is Distraction, and music in one isn't.
///
/// Only labels the old rules gave are changed. One that differs from both what they said inside and outside a work
/// block was picked by hand (that wasn't recorded then), so it stays, and is marked as picked.
public struct LabelUpdate: Sendable {
    public enum Change: Sendable, Equatable {
        case relabel(String)
        case byHand
    }

    private let current: CategorizationEngine
    private let old: CategorizationEngine
    private let kinds: [String: CategoryKind]
    private let blocks: WorkBlocks

    /// `rules` are the ones in use now, browser rules already changed.
    public init(rules: [CategorizationRuleDescriptor], categories: [CategoryDescriptor], blocks: WorkBlocks) {
        current = CategorizationEngine(rules: rules, categories: categories)
        old = CategorizationEngine(
            rules: rules.filter { !DefaultCatalog.addedRuleIDs.contains($0.id) }.map { rule in
                var rule = rule
                if DefaultCatalog.browserRuleIDs.contains(rule.id), rule.categoryID == DefaultCatalog.uncategorizedID { rule.categoryID = DefaultCatalog.researchID }
                return rule
            },
            categories: categories
        )
        kinds = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        self.blocks = blocks
    }

    /// nil when the session's label is right as it is.
    public func change(for record: ActivityRecord) -> Change? {
        guard !record.keepsItsLabel else { return nil }
        let plain = old.categorize(bundleID: record.bundleID, appName: record.appName, windowTitle: record.windowTitle, domain: record.domain)
        // The old context step: not on the iPad, but music too.
        let inBlock = kinds[plain] == .leisure && record.deviceKind != .iPad ? DefaultCatalog.distractionID : plain
        let label = current.categorize(record, in: blocks)
        if label == record.categoryID { return nil }
        // Nobody picks Uncategorized: a rule for it was added after it was tracked.
        guard record.categoryID == DefaultCatalog.uncategorizedID || record.categoryID == plain || record.categoryID == inBlock else { return .byHand }
        return .relabel(label)
    }
}
