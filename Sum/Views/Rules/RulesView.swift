import SwiftData
import SwiftUI
import SumCore

public struct RulesView: View {
    @Environment(\.modelContext) private var modelContext
    public let categories: [WorkCategoryModel]
    public let rules: [CategorizationRuleModel]

    @State private var showAddRule: Bool = false
    @State private var showAddCategory: Bool = false
    @State private var recategorizeBanner: String?
    @State private var isReapplying = false
    /// Unknown apps and sites just filed, until the next count leaves them out.
    @State private var filed: Set<String> = []
    /// How many sessions each rule matches and each category holds, counted in the background.
    @State private var stats: RuleStats? = RulesStatsCache.stats
    /// Pagination limits so large rule/category lists mount smoothly.
    @State private var rulesLimit: Int = Self.rulesPageSize
    @State private var categoriesLimit: Int = Self.categoriesPageSize
    /// Lightweight inline filter when there are more than 12 rules.
    @State private var ruleSearchQuery: String = ""

    private static let rulesPageSize = 25
    private static let rulesBatchSize = 40
    private static let categoriesPageSize = 20
    private static let categoriesBatchSize = 20

    private var categoryDescriptors: [CategoryDescriptor] {
        categories.map { $0.toDescriptor() }
    }



    /// What each kind means, so the score is never a mystery.
    private var kindsCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow("Kinds")
                ForEach(CategoryKind.allCases) { kind in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle()
                            .fill(kind.tintColor)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.displayName)
                                .font(SumType.headline)
                            Text(kind.meaning)
                                .font(SumType.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if stats == nil {
                    needsReviewLoadingCard
                        .transition(.opacity)
                } else if let unknown = stats?.unknown.filter({ !filed.contains($0.id) }).prefix(6), !unknown.isEmpty {
                    NeedsReviewCard(unknown: Array(unknown), categories: categoryDescriptors, isBusy: isReapplying, file: { file($0, under: $1) })
                        .transition(.opacity)
                }

                kindsCard

                categoriesCard

                rulesCard
            }
            .padding(18)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
            // What needs review is counted in the background: the rest makes room for it.
            .animation(SumMotion.skeletonFade, value: stats == nil)
            .fitsPageWidth()
        }
        // Over the page wherever it's scrolled, so the result of a change deep in the list is seen.
        .overlay(alignment: .top) {
            ZStack {
                if isReapplying || recategorizeBanner != nil { banner }
            }
            .animation(SumMotion.snappy, value: isReapplying)
            .animation(SumMotion.snappy, value: recategorizeBanner)
        }
        .background(SumTheme.canvasBackground)
        .refreshWhileOnScreen(id: rules.map { $0.toDescriptor() }) { [rules] in
            // Counting reads the whole history. Debounce 120ms so rapid tab scrubbing cancels before touching SQLite;
            // new sessions only nudge the counts, so they're counted again at most once a minute (and never while hidden).
            let descriptors = rules.map { $0.toDescriptor() }
            let rulesChanged = stats == nil || descriptors != RulesStatsCache.rules
            let wait = rulesChanged ? 0.12 : max(0.12, RulesStatsCache.interval - Date().timeIntervalSince(RulesStatsCache.at))
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled,
                  let computed = try? await SumStore.shared.inBackground({ try RuleStats(container: $0, rules: descriptors) }),
                  !Task.isCancelled else { return }
            stats = computed
            RulesStatsCache.keep(computed, rules: descriptors)
        }
        .trackingOnScreen()
        .sheet(isPresented: $showAddRule) {
            NewRuleSheet(categories: categoryDescriptors, activities: stats?.activities ?? []) { name in
                reapply(done: "Added \u{201C}\(name)\u{201D} and re-applied all rules.")
            }
        }
        .sheet(isPresented: $showAddCategory) {
            NewCategorySheet(existingCount: categories.count)
        }
    }

    private var banner: some View {
        HStack(spacing: 10) {
            if isReapplying {
                InlineLoader("Re-applying rules to every session…")
            } else if let banner = recategorizeBanner {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(SumTheme.positive)
                Text(banner)
                    .font(SumType.body)
                    .contentTransition(.opacity)
                Button("OK") { recategorizeBanner = nil }
                    .buttonStyle(.sumPress)
                    .font(SumType.caption.weight(.semibold))
            }
        }
        .floatingBanner()
    }

    private func file(_ item: UnknownActivity, under categoryID: String) {
        guard !isReapplying else { return }
        isReapplying = true
        recategorizeBanner = nil
        withAnimation(SumMotion.snappy) { _ = filed.insert(item.id) }
        let name = categories.first { $0.categoryID == categoryID }?.name ?? "its category"
        Task {
            let updated = await SumStore.shared.fileUnder(categoryID, domain: item.domain, bundleID: item.bundleID, appName: item.appName)
            isReapplying = false
            recategorizeBanner = "\(item.name) is now \(name) on every device. Updated \(updated) session\(updated == 1 ? "" : "s")."
        }
    }

    private var needsReviewLoadingCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    SectionEyebrow("Needs Review")
                    InlineLoader("Checking…")
                }
                HStack(spacing: 10) {
                    SkeletonBlock(width: 22, height: 22, radius: 6)
                    VStack(alignment: .leading, spacing: 5) {
                        SkeletonBlock(width: 148, height: 12, radius: 4)
                        SkeletonBlock(width: 72, height: 9, radius: 4)
                    }
                    Spacer()
                    SkeletonBlock(width: 164, height: 24, radius: 8)
                }
                Divider().opacity(0.35)
                HStack(spacing: 10) {
                    SkeletonBlock(width: 22, height: 22, radius: 6)
                    VStack(alignment: .leading, spacing: 5) {
                        SkeletonBlock(width: 124, height: 12, radius: 4)
                        SkeletonBlock(width: 64, height: 9, radius: 4)
                    }
                    Spacer()
                    SkeletonBlock(width: 164, height: 24, radius: 8)
                }
            }
        }
        .transition(.opacity)
    }

    // MARK: - Categories

    private var categoriesCard: some View {
        let visibleCategories = Array(categories.prefix(categoriesLimit))
        let remaining = max(0, categories.count - visibleCategories.count)
        return SumCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionEyebrow("Categories", trailing: "\(categories.count)")
                    Button {
                        showAddCategory = true
                    } label: {
                        Label("New Category", systemImage: "plus")
                            .font(SumType.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleCategories) { category in
                        categoryRow(category)

                        if category.categoryID != visibleCategories.last?.categoryID {
                            Divider().opacity(0.4)
                        }
                    }
                }

                if remaining > 0 {
                    Divider().opacity(0.4)
                    showMoreButton("Show more (\(remaining) remaining)") {
                        withAnimation(SumMotion.snappy) {
                            categoriesLimit += Self.categoriesBatchSize
                        }
                    }
                }
            }
        }
    }

    private func categoryRow(_ category: WorkCategoryModel) -> some View {
        let total = stats?.categories[category.categoryID]
        return HStack(spacing: 10) {
            Image(systemName: category.symbol)
                .font(SumType.body.weight(.semibold))
                .foregroundStyle(Color(hex: category.colorHex))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle.sum(7).fill(Color(hex: category.colorHex).opacity(0.14)))

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(SumType.headline)
                Text(category.kind.displayName)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            .hoverTip {
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.kind.meaning)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 240, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let stats {
                        TooltipRow(color: Color(hex: category.colorHex), label: "Sessions", value: "\(stats.categories[category.categoryID]?.count ?? 0)")
                        TooltipRow(label: "Time", value: DurationFormatting.compact(stats.categories[category.categoryID]?.duration ?? 0))
                    } else {
                        InlineLoader("Counting…")
                    }
                }
            }

            Spacer()

            if let total {
                Text(DurationFormatting.compact(total.duration))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(SumTheme.faint)
            }

            Picker("Type", selection: Binding(
                get: { category.kind },
                set: { newValue in
                    withAnimation(SumMotion.snappy) {
                        category.kind = newValue
                        category.updatedAt = Date()
                    }
                    try? modelContext.save()
                }
            )) {
                ForEach(CategoryKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 120)

            if !category.isSystem {
                Button(role: .destructive) {
                    withAnimation(SumMotion.snappy) {
                        modelContext.delete(category)
                        try? modelContext.save()
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(SumType.caption)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.sumRow)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .transition(.opacity)
    }

    // MARK: - Rules

    private var rulesCard: some View {
        let categoryMap = Dictionary(categories.map { ($0.categoryID, $0.toDescriptor()) }, uniquingKeysWith: { a, _ in a })
        let query = ruleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredRules: [CategorizationRuleModel] = query.isEmpty ? rules : rules.filter { rule in
            rule.name.localizedCaseInsensitiveContains(query)
                || rule.pattern.localizedCaseInsensitiveContains(query)
                || rule.field.displayName.localizedCaseInsensitiveContains(query)
                || rule.matchType.displayName.localizedCaseInsensitiveContains(query)
                || (categoryMap[rule.categoryID]?.name.localizedCaseInsensitiveContains(query) ?? false)
        }
        let visibleRules = Array(filteredRules.prefix(rulesLimit))
        let remaining = max(0, filteredRules.count - visibleRules.count)
        let trailing = query.isEmpty ? "\(rules.count)" : "\(filteredRules.count) of \(rules.count)"

        return SumCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    SectionEyebrow("Auto-Categorization Rules", trailing: trailing)

                    Button {
                        reapply(done: "Re-applied all rules.")
                    } label: {
                        if isReapplying {
                            InlineLoader("Re-applying…")
                        } else {
                            Label("Re-apply Rules", systemImage: "arrow.triangle.2.circlepath")
                                .font(SumType.caption.weight(.medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isReapplying)

                    Button {
                        showAddRule = true
                    } label: {
                        Label("New Rule", systemImage: "plus")
                            .font(SumType.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if rules.count > 12 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                        TextField("Filter rules…", text: $ruleSearchQuery)
                            .textFieldStyle(.plain)
                            .font(SumType.body)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            #endif
                        if !ruleSearchQuery.isEmpty {
                            Button {
                                ruleSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(SumType.caption)
                                    .foregroundStyle(SumTheme.faint)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear filter")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle.sum(SumTheme.compactRadius).fill(SumTheme.subtleFill))
                }

                if visibleRules.isEmpty && !query.isEmpty {
                    Text("No rules match \u{201C}\(query)\u{201D}.")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visibleRules) { rule in
                            ruleRow(rule, category: categoryMap[rule.categoryID])

                            if rule.ruleID != visibleRules.last?.ruleID {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }

                if remaining > 0 {
                    Divider().opacity(0.35)
                    showMoreButton("Show more (\(remaining) remaining)") {
                        withAnimation(SumMotion.snappy) {
                            rulesLimit += Self.rulesBatchSize
                        }
                    }
                }
            }
        }
    }

    private func showMoreButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Spacer()
                Text(title)
                    .font(SumType.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
    }

    private func ruleRow(_ rule: CategorizationRuleModel, category cat: CategoryDescriptor?) -> some View {
        let matches = stats?.matches[rule.ruleID]
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { val in
                    withAnimation(SumMotion.snappy) {
                        rule.isEnabled = val
                        rule.updatedAt = Date()
                    }
                    try? modelContext.save()
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: rule.isEnabled)
            #endif

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name)
                    .font(SumType.headline)
                Text("\(rule.field.displayName) \(rule.matchType.displayName.lowercased()) \"\(rule.pattern)\"")
                    .font(SumType.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
            .hoverTip {
                VStack(alignment: .leading, spacing: 4) {
                    if let matches {
                        TooltipRow(label: "Matches", value: "\(matches) session\(matches == 1 ? "" : "s")")
                    } else {
                        InlineLoader("Counting…")
                    }
                    if let cat {
                        TooltipRow(color: Color(hex: cat.colorHex), label: "Files under", value: cat.name)
                    }
                    TooltipRow(label: "Priority", value: "\(rule.priority) · higher wins")
                }
                .frame(minWidth: 190)
            }

            Spacer()

            if let matches {
                Text("\(matches)")
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(SumTheme.faint)
                    .help("Sessions this rule matches")
            }

            if let cat {
                Text(cat.name)
                    .font(SumType.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(Color(hex: cat.colorHex).opacity(0.14)))
                    .foregroundStyle(Color(hex: cat.colorHex))
            }

            Text("P\(rule.priority)")
                .font(SumType.caption.monospacedDigit())
                .foregroundStyle(SumTheme.faint)
                .frame(width: 28, alignment: .trailing)

            Button(role: .destructive) {
                withAnimation(SumMotion.snappy) {
                    modelContext.delete(rule)
                    try? modelContext.save()
                }
            } label: {
                Image(systemName: "trash")
                    .font(SumType.caption)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sumRow)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .transition(.opacity)
    }

    /// Shows progress straight away, then re-labels every session in the background.
    private func reapply(done message: String) {
        guard !isReapplying else { return }
        isReapplying = true
        recategorizeBanner = nil
        Task {
            let updated = await SumStore.shared.reapplyRules()
            isReapplying = false
            recategorizeBanner = "\(message) Updated \(updated) session\(updated == 1 ? "" : "s")."
        }
    }
}

// MARK: - Counts (built off the main thread)

/// One distinct app, site or window title, and how many sessions it has.
private struct Activity: Sendable {
    var bundleID: String
    var appName: String
    var windowTitle: String?
    var domain: String?
    var count: Int

    func matches(_ rule: CategorizationRuleDescriptor, _ engine: CategorizationEngine) -> Bool {
        engine.matches(rule: rule, bundleID: bundleID, appName: appName, windowTitle: windowTitle, domain: domain)
    }
}

private struct RuleStats: Sendable {
    var matches: [String: Int] = [:]
    var categories: [String: (count: Int, duration: TimeInterval)] = [:]
    /// The biggest apps and sites no rule knows, most time first. Browsers without a site say nothing about what was
    /// on, so they aren't asked about.
    var unknown: [UnknownActivity] = []
    /// Every distinct activity once, so rules are matched per activity rather than per session.
    var activities: [Activity] = []

    /// Reads every session once, a batch at a time, in the background.
    init(container: ModelContainer, rules: [CategorizationRuleDescriptor]) throws {
        var totals: [String: (count: Int, duration: TimeInterval)] = [:]
        var counts: [String: Activity] = [:]
        var unknowns: [String: UnknownActivity] = [:]
        let browsers = DefaultCatalog.rules.filter { DefaultCatalog.browserRuleIDs.contains($0.id) }
        let matcher = CategorizationEngine(rules: [])
        // Every session counts; time counts a focus entry only where no device has anything else, as everywhere.
        var coverage = FocusEntryCoverage.Stream()
        func addTime(_ record: ActivityRecord) {
            totals[record.categoryID, default: (0, 0)].duration += record.duration
        }
        try SumStore.forEachSession(in: container) { session in
            totals[session.categoryID, default: (0, 0)].count += 1
            coverage.add(session.toRecord(), addTime)
            if session.categoryID == DefaultCatalog.uncategorizedID, session.labelledByHand != true, session.bundleID != FocusEntry.bundleID {
                let item = UnknownActivity(bundleID: session.bundleID, appName: session.appName, domain: session.domain.flatMap { $0.isEmpty ? nil : $0 }, duration: 0)
                unknowns[item.id, default: item].duration += session.duration
            }
            let key = "\(session.bundleID)\u{1F}\(session.appName)\u{1F}\(session.windowTitle ?? "")\u{1F}\(session.domain ?? "")"
            counts[key, default: Activity(bundleID: session.bundleID, appName: session.appName, windowTitle: session.windowTitle, domain: session.domain, count: 0)].count += 1
        }
        coverage.finish(addTime)
        categories = totals
        unknown = unknowns.values
            .filter { item in
                item.duration >= 60 && (item.domain != nil || !browsers.contains {
                    matcher.matches(rule: $0, bundleID: item.bundleID, appName: item.appName, windowTitle: nil, domain: nil)
                })
            }
            .sorted { ($0.duration, $1.id) > ($1.duration, $0.id) }
            .prefix(30).map { $0 }
        activities = Array(counts.values)
        let engine = CategorizationEngine(rules: [])
        for rule in rules {
            matches[rule.id] = activities.reduce(0) { $0 + ($1.matches(rule, engine) ? $1.count : 0) }
        }
    }
}

// MARK: - Sheets

private struct NewRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let categories: [CategoryDescriptor]
    /// Distinct activities with their session counts, counted in the background by the Rules page.
    let activities: [Activity]
    /// Called with the new rule's name once it is saved; the caller re-applies the rules.
    let onCreated: (String) -> Void

    @State private var name: String = ""
    @State private var field: RuleMatchField = .appName
    @State private var matchType: RuleMatchType = .contains
    @State private var pattern: String = ""
    @State private var categoryID: String = DefaultCatalog.engineeringID
    @State private var priority: Int = 85

    private var previewMatchCount: Int {
        guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        let draft = CategorizationRuleDescriptor(
            name: name,
            field: field,
            matchType: matchType,
            pattern: pattern,
            categoryID: categoryID,
            priority: priority
        )
        let engine = CategorizationEngine(rules: [])
        return activities.reduce(0) { $0 + ($1.matches(draft, engine) ? $1.count : 0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Match Criteria") {
                    TextField("Rule Name (e.g. Linear Engineering)", text: $name)
                    Picker("Field", selection: $field) {
                        ForEach(RuleMatchField.allCases) { f in
                            Text(f.displayName).tag(f)
                        }
                    }
                    Picker("Condition", selection: $matchType) {
                        ForEach(RuleMatchType.allCases) { t in
                            Text(t.displayName).tag(t)
                        }
                    }
                    TextField("Pattern (e.g. github.com, Xcode)", text: $pattern)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                }

                Section("Action") {
                    Picker("Assign Category", selection: $categoryID) {
                        ForEach(categories) { cat in
                            Text(cat.name).tag(cat.id)
                        }
                    }
                    Stepper("Priority: \(priority)", value: $priority, in: 1...100, step: 5)
                    LabeledContent("Matches Existing Sessions") {
                        let count = previewMatchCount
                        Text("\(count)")
                            .monospacedDigit()
                    }
                }
            }
            .formStyle(.grouped)
            .hidesTouchScrollBars()
            .navigationTitle("New Rule")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "\(field.displayName): \(pattern)"
                            : name
                        let rule = CategorizationRuleModel(
                            descriptor: CategorizationRuleDescriptor(
                                name: resolvedName,
                                field: field,
                                matchType: matchType,
                                pattern: pattern.trimmingCharacters(in: .whitespacesAndNewlines),
                                categoryID: categoryID,
                                priority: priority
                            )
                        )
                        modelContext.insert(rule)
                        try? modelContext.save()
                        dismiss()
                        onCreated(resolvedName)
                    }
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}

private struct NewCategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let existingCount: Int

    @State private var name: String = ""
    @State private var kind: CategoryKind = .work
    @State private var colorHex: String = "#2E80E0"
    @State private var symbol: String = "star"

    private let palette = CategoryKind.allCases.map(\.defaultColorHex)
    private let symbols = ["star", "bolt.fill", "book", "paintbrush", "hammer", "terminal", "video", "bubble.left", "music.note", "flame"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Category") {
                    TextField("Name (e.g. Deep Reading)", text: $name)
                    Picker("Classification", selection: $kind) {
                        ForEach(CategoryKind.allCases) { k in
                            Text(k.displayName).tag(k)
                        }
                    }
                }

                Section("Appearance") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 32))], spacing: 10) {
                        ForEach(palette, id: \.self) { hex in
                            Button {
                                withAnimation(SumMotion.snappy) { colorHex = hex }
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: colorHex == hex ? 2.5 : 0)
                                            .padding(-3)
                                    )
                            }
                            .buttonStyle(.sumPress)
                        }
                    }
                    .padding(.vertical, 4)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 36))], spacing: 10) {
                        ForEach(symbols, id: \.self) { sym in
                            Button {
                                withAnimation(SumMotion.snappy) { symbol = sym }
                            } label: {
                                Image(systemName: sym)
                                    .frame(width: 30, height: 30)
                                    .background(
                                        RoundedRectangle.sum(7)
                                            .fill(symbol == sym ? Color(hex: colorHex).opacity(0.2) : SumTheme.subtleFill)
                                    )
                                    .foregroundStyle(symbol == sym ? Color(hex: colorHex) : .secondary)
                            }
                            .buttonStyle(.sumPress)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .formStyle(.grouped)
            .hidesTouchScrollBars()
            .navigationTitle("New Category")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: colorHex)
            .sensoryFeedback(.selection, trigger: symbol)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let slug = name.lowercased()
                            .replacingOccurrences(of: " ", with: "-")
                            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
                        let id = slug.isEmpty ? UUID().uuidString : "\(slug)-\(Int.random(in: 100...999))"
                        let cat = WorkCategoryModel(
                            descriptor: CategoryDescriptor(
                                id: id,
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                symbol: symbol,
                                colorHex: colorHex,
                                kind: kind,
                                sortOrder: existingCount,
                                isSystem: false
                            )
                        )
                        modelContext.insert(cat)
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }
}

/// The last counts, kept across visits so the page shows them at once.
@MainActor
private enum RulesStatsCache {
    static let interval: TimeInterval = 60
    private(set) static var stats: RuleStats?
    private(set) static var rules: [CategorizationRuleDescriptor] = []
    private(set) static var at: Date = .distantPast

    static func keep(_ stats: RuleStats, rules: [CategorizationRuleDescriptor]) {
        self.stats = stats
        self.rules = rules
        at = Date()
    }
}

/// SwiftData fetches the rules and categories again after every save (each tracked app switch), and hands over the
/// same objects in a new array: without this, every save rebuilt each rule row, even with the page hidden. Edits to
/// a rule or category still redraw it, through the models the rows read.
extension RulesView: @MainActor Equatable {
    public static func == (a: RulesView, b: RulesView) -> Bool {
        a.rules.elementsEqual(b.rules, by: ===) && a.categories.elementsEqual(b.categories, by: ===)
    }
}
