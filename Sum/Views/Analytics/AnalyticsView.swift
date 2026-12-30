import SwiftUI
import SumCore

/// Analytics: every daily metric against the person's own normal range, then where a period's time went.
/// A card grows into the metric's full history (see Travel.swift) and the back button shrinks it into the card again.
public struct AnalyticsView: View {
    @Bindable public var state: DashboardState
    public let categories: [CategoryDescriptor]

    @State private var model = AnalyticsModel()
    @State private var isOnScreen = true
    @State private var schedules: [FocusSchedule] = []
    @State private var schedulesTask: Task<Void, Never>?
    /// The metric open in a sheet (iPhone).
    @State private var sheet: MetricSelection?

    @AppStorage("analyticsDevice") private var deviceRaw = AnalyticsDevice.all.rawValue
    @AppStorage("analyticsPeriod") private var periodRaw = BriefPeriod.last(30).storageValue
    @AppStorage("analyticsKinds") private var kindsRaw = AnalyticsKindFilter.all.rawValue
    @AppStorage("analyticsBarSize") private var barSizeRaw = AnalyticsBarSize.auto.rawValue
    @AppStorage("analyticsMetricFilter") private var metricFilterRaw = MetricFilter.all.rawValue

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(\.page) private var pageSection
    private var isPageShown: Bool { pageSection.map { state.selectedSection == $0 } ?? true }

    private let cardColumns = [GridItem(.adaptive(minimum: 260), spacing: 12)]

    public init(state: DashboardState, categories: [CategoryDescriptor]) {
        self.state = state
        self.categories = categories
    }

    // MARK: - Settings

    private var device: Binding<AnalyticsDevice> {
        Binding { AnalyticsDevice(rawValue: deviceRaw) ?? .all } set: { deviceRaw = $0.rawValue }
    }

    private var period: Binding<BriefPeriod> {
        Binding { BriefPeriod(storageValue: periodRaw) ?? .last(30) } set: { periodRaw = $0.storageValue }
    }

    private var kinds: Binding<AnalyticsKindFilter> {
        Binding { AnalyticsKindFilter(rawValue: kindsRaw) ?? .all } set: { kindsRaw = $0.rawValue }
    }

    private var metricFilter: Binding<MetricFilter> {
        Binding { MetricFilter(rawValue: metricFilterRaw) ?? .all } set: { metricFilterRaw = $0.rawValue }
    }

    private var barSize: Binding<AnalyticsBarSize> {
        Binding { AnalyticsBarSize(rawValue: barSizeRaw) ?? .auto } set: { barSizeRaw = $0.rawValue }
    }

    private var request: AnalyticsModel.Request { request(schedules: schedules) }

    private func request(schedules: [FocusSchedule]) -> AnalyticsModel.Request {
        AnalyticsModel.Request(
            deviceKind: device.wrappedValue.kind,
            period: period.wrappedValue,
            kinds: kinds.wrappedValue,
            barSize: barSize.wrappedValue,
            categories: categories,
            schedules: schedules
        )
    }

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    // MARK: - Body

    public var body: some View {
        let metric = state.metric(on: .analytics)
        ZStack {
            // The page stays underneath, so going back finds it where it was scrolled.
            page
                .environment(\.showsHoverTips, false)
                .accessibilityHidden(metric != nil)
            if !isCompact {
                ZoomStage(item: metric, origin: state.metricOrigin) { metric in
                    if let library = model.library {
                        MetricDetailView(library: library, metric: Binding { metric } set: { state.openMetric = $0 }, isCompact: false)
                    }
                }
            }
        }
        .background(SumTheme.canvasBackground)
        .trackingOnScreen($isOnScreen)
        .onAppear {
            guard isPageShown else { return }
            showWithCachedSchedules()
        }
        .onChange(of: request) { _, new in
            guard isPageShown else { return }
            model.show(new)
        }
        .onChange(of: isOnScreen) { _, visible in
            if visible && isPageShown {
                refreshSchedulesIfNeeded()
            }
            model.setVisible(visible && isPageShown)
        }
        .onDisappear {
            schedulesTask?.cancel()
            schedulesTask = nil
            model.stop()
        }
        .onChange(of: isPageShown) { _, shown in
            if shown {
                showWithCachedSchedules()
            } else {
                schedulesTask?.cancel()
                schedulesTask = nil
                model.pause()
            }
        }
        #if os(iOS)
        .sheet(item: $sheet) { selection in
            if let library = model.library {
                MetricSheet(library: library, metric: selection.id)
            }
        }
        #endif
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: deviceRaw)
        .sensoryFeedback(.selection, trigger: periodRaw)
        #endif
    }

    /// Reuses already-decoded schedules synchronously when UserDefaults bytes match; otherwise decodes off-main.
    private func showWithCachedSchedules() {
        if let cached = AnalyticsSchedulesCache.currentIfUnchanged() {
            if schedules != cached { schedules = cached }
            model.show(request(schedules: cached))
        } else {
            refreshSchedulesIfNeeded()
        }
    }

    private func refreshSchedulesIfNeeded() {
        if let cached = AnalyticsSchedulesCache.currentIfUnchanged() {
            if schedules != cached { schedules = cached }
            return
        }
        schedulesTask?.cancel()
        schedulesTask = Task {
            let loaded = await AnalyticsSchedulesCache.loadAsync()
            guard !Task.isCancelled, isPageShown else { return }
            schedules = loaded
            model.show(request(schedules: loaded))
        }
    }

    private func open(_ metric: DailyMetric.ID, from origin: ZoomOrigin) {
        if isCompact {
            sheet = MetricSelection(id: metric)
        } else {
            state.open(metric, from: origin)
        }
    }

    /// Lazy, so only what is on screen is built: years of metrics and the period's sections below the fold
    /// cost nothing until scrolled to.
    private var page: some View {
        let cards = model.trendCards(period: period.wrappedValue, deviceKind: device.wrappedValue.kind, filter: metricFilter.wrappedValue)
        let showsTrendsSkeleton = cards == nil || (model.isLoadingTrends && model.library?.deviceKind != device.wrappedValue.kind)
        let showsBreakdownSkeleton = model.insights == nil || (model.isLoadingPeriod && model.isInsightsMismatch(period: period.wrappedValue, deviceKind: device.wrappedValue.kind, kinds: kinds.wrappedValue))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                topBar.besideSidebarButton()
                // Placeholders and empty states share a row with their header: a lazy stack keeps rows it
                // drops hidden for reuse, and a hidden placeholder's shimmer would keep animating.
                VStack(alignment: .leading, spacing: 24) {
                    trendsHeader(lens: cards?.lens)
                    trendsStatus(cards: cards, showsSkeleton: showsTrendsSkeleton)
                }
                if !showsTrendsSkeleton, let cards, !cards.groups.isEmpty {
                    trendGroups(cards)
                        .opacity(model.isLoadingTrends ? 0.55 : 1)
                }
                VStack(alignment: .leading, spacing: 24) {
                    breakdownHeader
                    breakdownStatus(showsSkeleton: showsBreakdownSkeleton)
                }
                .padding(.top, 4)
                if !showsBreakdownSkeleton {
                    breakdownSections
                        .opacity(model.isLoadingPeriod ? 0.55 : 1)
                }
            }
            .padding(.horizontal, isCompact ? 16 : 24)
            .padding(.bottom, isCompact ? 16 : 24)
            .padding(.top, PageTop.padding(24))
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
            .fitsPageWidth()
        }
    }

    // MARK: - Top bar

    /// The period and devices, for everything below: like the Overview's.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                periodControl
                Spacer(minLength: 0)
                DeviceFilterControl(selection: device)
            }
            VStack(alignment: .leading, spacing: 10) {
                periodControl
                DeviceFilterControl(selection: device)
            }
        }
    }

    private var periodControl: some View {
        HStack(spacing: 10) {
            BriefPeriodControl(period: period)
            if model.isLoadingTrends || model.isLoadingPeriod {
                InlineLoader()
            }
        }
    }

    // MARK: - Trends

    private func trendsHeader(lens: TrendsLens?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                trendsTitle(lens: lens)
                Spacer(minLength: 0)
                metricFilterControl
            }
            VStack(alignment: .leading, spacing: 12) {
                trendsTitle(lens: lens)
                metricFilterControl
            }
        }
    }

    private func trendsTitle(lens: TrendsLens?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Trends")
                .font(SumType.title)
            Text(lens?.subtitle ?? "Each day against your own last 30 days.")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
    }

    private var metricFilterControl: some View {
        ChoiceButton(
            options: MetricFilter.allCases,
            selection: metricFilter,
            label: metricFilter.wrappedValue.title,
            symbol: "line.3.horizontal.decrease",
            title: \.title,
            detail: \.detail,
            help: "Which metrics to show",
            heading: \.heading,
            isActive: metricFilter.wrappedValue != .all
        )
    }

    /// Loading, nothing tracked, or nothing passing the filter.
    @ViewBuilder
    private func trendsStatus(cards: AnalyticsModel.TrendCardsSnapshot?, showsSkeleton: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if showsSkeleton {
                trendsSkeleton
            } else if let cards {
                if cards.allCount == 0 {
                    emptyTrends(cards.library)
                        .transition(.opacity)
                } else if cards.passingCount == 0 {
                    noMatch(metricFilter.wrappedValue)
                        .transition(.opacity)
                }
            }
        }
        .animation(SumMotion.skeletonFade, value: showsSkeleton)
    }

    /// Each group is its own lazy row: groups below the fold aren't built until scrolled to.
    @ViewBuilder
    private func trendGroups(_ cards: AnalyticsModel.TrendCardsSnapshot) -> some View {
        let library = cards.library
        ForEach(cards.groups, id: \.id) { group in
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow(group.title)
                LazyVGrid(columns: cardColumns, spacing: 12) {
                    ForEach(group.metrics) { metric in
                        if let series = library[metric.id], let item = cards.items[metric.id] {
                            MetricCard(series: series, item: item, lens: cards.lens) { open(metric.id, from: $0) }
                        }
                    }
                }
            }
        }
    }

    private func noMatch(_ filter: MetricFilter) -> some View {
        SumCard(padding: 22) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(filter.emptyTitle)
                        .font(SumType.headline)
                    Text("Try another period or filter.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button("Show all") {
                    withAnimation(SumMotion.snappy) { metricFilter.wrappedValue = .all }
                }
                .buttonStyle(.sumRow)
            }
        }
    }

    private func emptyTrends(_ library: MetricLibrary) -> some View {
        SumCard(padding: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text(library.days.isEmpty ? "Nothing tracked yet" : "Nothing tracked in this period")
                    .font(SumType.headline)
                Text(library.deviceKind.map { "No \($0.displayName) activity to measure. Pick another period, device or All." }
                     ?? "Trends appear once sum. has a day of activity to measure.")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var trendsSkeleton: some View {
        LazyVGrid(columns: cardColumns, spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                SumCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 10) {
                        SkeletonBlock(width: 110, height: 10)
                        HStack(alignment: .bottom, spacing: 12) {
                            SkeletonBlock(width: 80, height: 26)
                            Spacer(minLength: 4)
                            SkeletonBlock(width: 104, height: 36, radius: 8)
                        }
                        SkeletonBlock(width: 130, height: 10)
                    }
                }
            }
        }
        .transition(.opacity)
        .accessibilityLabel("Loading")
    }

    // MARK: - Breakdown

    private var breakdownHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text("Where time went").font(SumType.title)
                Spacer(minLength: 0)
                periodControls
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Where time went").font(SumType.title)
                periodControls
            }
        }
    }

    private var periodControls: some View {
        HStack(spacing: 10) {
            ChoiceButton(
                options: AnalyticsKindFilter.allCases,
                selection: kinds,
                label: kinds.wrappedValue.title,
                symbol: "line.3.horizontal.decrease",
                title: \.title,
                detail: \.detail,
                help: "Which kinds of time to count",
                isActive: kinds.wrappedValue != .all
            )
        }
    }

    /// Loading or nothing tracked, under the header.
    @ViewBuilder
    private func breakdownStatus(showsSkeleton: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if showsSkeleton {
                breakdownSkeleton
            } else if let insights = model.insights, insights.isEmpty {
                SumCard(padding: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Nothing tracked in this period")
                            .font(SumType.headline)
                        Text("Try another period, device or kind.")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(SumMotion.skeletonFade, value: showsSkeleton)
    }

    private var breakdownSkeleton: some View {
        VStack(spacing: 16) {
            ForEach(0..<2, id: \.self) { _ in
                SumCard {
                    VStack(alignment: .leading, spacing: 14) {
                        SkeletonBlock(width: 120, height: 10)
                        SkeletonBlock(height: 150, radius: 10)
                    }
                }
            }
        }
        .transition(.opacity)
        .accessibilityLabel("Loading")
    }

    @ViewBuilder
    private var breakdownSections: some View {
        if let insights = model.insights, !insights.isEmpty {
            AnalyticsSections(insights: insights, barSize: barSize, showsDevices: device.wrappedValue == .all)
            // Projects and tasks from focus timers, for the same period and device.
            ProjectsReportCard(
                interval: period.wrappedValue.interval(),
                deviceKinds: device.wrappedValue.kind.map { [$0] } ?? []
            )
        }
    }
}

// MARK: - A metric's own page

#if os(iOS)
/// A metric's history in a sheet that slides up over its page (iPhone); a swipe down or Done puts it away.
struct MetricSheet: View {
    let library: MetricLibrary
    @State var metric: DailyMetric.ID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MetricDetailView(library: library, metric: $metric, isCompact: true)
                .tooltipLayer()
                .navigationTitle(library[metric]?.metric.name ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .scrollIndicators(.never)
        .presentationDragIndicator(.visible)
    }
}

/// The same over another page (the Overview), which reads the metrics itself.
struct StandaloneMetricSheet: View {
    let metric: DailyMetric.ID
    let categories: [CategoryDescriptor]

    var body: some View {
        MetricLoader(metric: metric, categories: categories) { library in
            MetricSheet(library: library, metric: metric)
        }
        .presentationDragIndicator(.visible)
    }
}
#endif

/// A metric's history over a page other than Analytics (Mac and iPad).
struct StandaloneMetricPage: View {
    @Binding var metric: DailyMetric.ID
    let categories: [CategoryDescriptor]

    var body: some View {
        MetricLoader(metric: metric, categories: categories) { library in
            MetricDetailView(library: library, metric: $metric, isCompact: false)
        }
    }
}

/// Reads the metrics for a page that doesn't have them: from what Analytics kept, or with a moment's placeholder.
private struct MetricLoader<Content: View>: View {
    let metric: DailyMetric.ID
    let categories: [CategoryDescriptor]
    @ViewBuilder let content: (MetricLibrary) -> Content
    private var model: AnalyticsModel { MetricPreload.model }

    var body: some View {
        ZStack {
            if let library = model.library {
                content(library)
                    .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    SkeletonBlock(width: 140, height: 28, radius: 10)
                    SkeletonBlock(height: 360, radius: SumTheme.cornerRadius)
                    Spacer(minLength: 0)
                }
                .padding(24)
                .frame(maxWidth: 1080)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
                .accessibilityLabel("Loading")
            }
        }
        .animation(SumMotion.skeletonFade, value: model.library == nil)
        .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
        .onAppear { MetricPreload.open(metric, categories: categories) }
        .onDisappear { MetricPreload.close() }
    }
}

/// The metrics for a history opened outside Analytics, read a moment early (when the pointer reaches the cards), so
/// the page is there as it grows. Let go when nothing opens; Analytics' cache keeps them for a few minutes after.
@MainActor
enum MetricPreload {
    static let model = AnalyticsModel()
    private static var isOpen = false
    private static var expiry: Task<Void, Never>?

    static func warm(categories: [CategoryDescriptor]) {
        guard !isOpen else { return }
        show(nil, categories: categories)
        expiry?.cancel()
        expiry = Task {
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, !isOpen else { return }
            model.stop()
        }
    }

    static func open(_ metric: DailyMetric.ID, categories: [CategoryDescriptor]) {
        isOpen = true
        expiry?.cancel()
        show(metric, categories: categories)
    }

    static func close() {
        isOpen = false
        model.stop()
    }

    private static func show(_ metric: DailyMetric.ID?, categories: [CategoryDescriptor]) {
        // A metric the device filter hides opens with all devices.
        let kind = (UserDefaults.standard.string(forKey: "analyticsDevice").flatMap(AnalyticsDevice.init) ?? .all).kind
        let fits = metric.map { DailyMetric.named($0).devices.isShown(for: kind) } ?? true
        model.show(AnalyticsModel.Request(
            deviceKind: fits ? kind : nil,
            period: .last(30), kinds: .all, barSize: .auto, categories: categories, schedules: FocusSync.schedules
        ))
    }
}

/// Caches decoded `FocusSchedule` values against the raw `UserDefaults` bytes so tab switches skip JSON decoding.
@MainActor
private enum AnalyticsSchedulesCache {
    private static let key = "io.sum.focusSchedules"
    private static var rawData: Data?
    private static var decoded: [FocusSchedule] = []
    private static var hasLoaded = false

    static func currentIfUnchanged() -> [FocusSchedule]? {
        let raw = UserDefaults.standard.data(forKey: key)
        guard hasLoaded, raw == rawData else { return nil }
        return decoded
    }

    static func loadAsync() async -> [FocusSchedule] {
        let raw = UserDefaults.standard.data(forKey: key)
        if hasLoaded, raw == rawData { return decoded }
        let result: [FocusSchedule]
        if let raw {
            result = await Task.detached(priority: .userInitiated) {
                (try? JSONDecoder().decode([FocusSchedule].self, from: raw)) ?? []
            }.value
        } else {
            result = []
        }
        rawData = raw
        decoded = result
        hasLoaded = true
        return result
    }
}
