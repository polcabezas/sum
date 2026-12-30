import SwiftData
import SwiftUI
import SumCore

public struct RootNavigationView: View {
    @Query(sort: \WorkCategoryModel.sortOrder)
    private var categories: [WorkCategoryModel]

    @Query(sort: \CategorizationRuleModel.priority, order: .reverse)
    private var rules: [CategorizationRuleModel]

    @Query(sort: \DeviceProfileModel.lastSeenAt, order: .reverse)
    private var devices: [DeviceProfileModel]

    @State private var state = DashboardState.shared
    private var focus: FocusTimerController { .shared }
    @State private var staleAdjustRequest: StaleAdjust?
    @State private var pendingAdjustRequest: StaleAdjust?

    private struct StaleAdjust: Identifiable {
        let id = UUID()
        let entry: RunningEntry
        let suggestedEnd: Date
    }
    #if os(macOS)
    @State private var sidebarOpen = true
    @State private var layoutSidebarOpen = true
    @State private var sidebarGeneration = 0
    #else
    @State private var columns: NavigationSplitViewVisibility = .automatic
    @State private var sidebarHidden = false
    #endif
    /// Pages opened since the window opened, kept alive behind the one shown (Mac and iPad).
    @State private var initialSection: SumSection
    @State private var visited: [SumSection]
    @State private var cachedCategories: [CategoryDescriptor] = DefaultCatalog.categories
    @State private var cachedRules: [CategorizationRuleDescriptor] = DefaultCatalog.rules
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var categoryDescriptors: [CategoryDescriptor] { cachedCategories }
    private var ruleDescriptors: [CategorizationRuleDescriptor] { cachedRules }

    private var categoriesFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(categories.count)
        for category in categories {
            hasher.combine(category.categoryID)
            hasher.combine(category.updatedAt)
            hasher.combine(category.sortOrder)
        }
        return hasher.finalize()
    }

    private var rulesFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(rules.count)
        for rule in rules {
            hasher.combine(rule.ruleID)
            hasher.combine(rule.updatedAt)
            hasher.combine(rule.priority)
            hasher.combine(rule.isEnabled)
        }
        return hasher.finalize()
    }

    public init() {
        let initial = DashboardState.shared.selectedSection
        _initialSection = State(initialValue: initial)
        _visited = State(initialValue: [initial])
    }

    public var body: some View {
        Group {
            #if os(iOS)
            if horizontalSizeClass == .compact {
                compactTabLayout
            } else {
                splitViewLayout
            }
            #else
            splitViewLayout
            #endif
        }
        .onChange(of: categoriesFingerprint, initial: true) {
            let next = categories.isEmpty ? DefaultCatalog.categories : categories.map { $0.toDescriptor() }
            if next != cachedCategories { cachedCategories = next }
        }
        .onChange(of: rulesFingerprint, initial: true) {
            let next = rules.isEmpty ? DefaultCatalog.rules : rules.map { $0.toDescriptor() }
            if next != cachedRules { cachedRules = next }
        }
        .sheet(isPresented: $state.showQuickLogSheet) {
            QuickLogSheet(categories: categoryDescriptors)
        }
        .sheet(isPresented: Binding(
            get: { focus.staleAssessment != nil && focus.entry != nil },
            set: { if !$0 { focus.dismissStalePrompt() } }
        ), onDismiss: {
            if let next = pendingAdjustRequest {
                pendingAdjustRequest = nil
                staleAdjustRequest = next
            }
        }) {
            if let assessment = focus.staleAssessment, let entry = focus.entry {
                StaleTimerRecoveryView(
                    assessment: assessment,
                    entry: entry,
                    project: FocusEntryStore.shared.project(entry.projectID)
                ) { suggested in
                    pendingAdjustRequest = StaleAdjust(entry: entry, suggestedEnd: suggested)
                }
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
            }
        }
        .sheet(item: $staleAdjustRequest) { request in
            PastEntrySheet(adjusting: request.entry, suggestedEnd: request.suggestedEnd) {
                staleAdjustRequest = nil
            }
        }
        #if os(iOS)
        // No scroll bars anywhere on iPhone and iPad, sheets included.
        .scrollIndicators(.never)
        #endif
    }

    // MARK: - Mac & iPad

    #if os(macOS)
    /// From a metric's history, back to the page it was opened from.
    private var backButton: some View {
        Button(action: goBack) {
            Image(systemName: "chevron.left")
        }
        .help(backTitle)
        .accessibilityLabel(backTitle)
        .keyboardShortcut(.cancelAction)
    }
    #endif

    private var backName: String { (state.backSection ?? .analytics).title }
    private var backTitle: String { "Back to \(backName)" }

    private func goBack() { state.goBack() }

    #if os(macOS)
    private static let sidebarWidth: CGFloat = 200

    private var splitViewLayout: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let detailWidth = max(0, width - (layoutSidebarOpen ? Self.sidebarWidth : 0))
            ZStack(alignment: .topLeading) {
                detailColumn
                    .frame(width: detailWidth)
                    .frame(maxHeight: .infinity)
                    .offset(x: sidebarOpen ? Self.sidebarWidth : 0)

                SidebarView(selection: $state.selectedSection)
                    .frame(width: Self.sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .offset(x: sidebarOpen ? 0 : -Self.sidebarWidth)
                    .allowsHitTesting(sidebarOpen)
                    .accessibilityHidden(!sidebarOpen)
            }
            .frame(width: width, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
        .containerBackground(SumTheme.canvasBackground, for: .window)
        .navigationTitle(state.selectedSection.title)
        // No title text or toolbar band: content runs to the top, like Gemini.
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: toggleSidebar) {
                    Image(systemName: "sidebar.left")
                }
                .help(sidebarOpen ? "Hide Sidebar" : "Show Sidebar")
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
            // Beside the sidebar's button, so the system gives both the same size and height and the page keeps its top.
            if state.backSection != nil {
                if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
                ToolbarItem(placement: .navigation) { backButton }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSumSidebar)) { _ in
            toggleSidebar()
        }
    }

    private var detailColumn: some View {
        pages
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The entry bar at the foot of every screen; its "+" logs a past activity.
            // A fixed band, not a safe area inset: an inset is measured against the page, which made SwiftUI
            // lay out every page's whole content an extra time on each tab switch.
            .safeAreaPadding(.bottom, EntryDock.height)
            .overlay(alignment: .bottom) { EntryDock { state.showQuickLogSheet = true } }
            // Pages run to the window's top: the window buttons sit over the sidebar. With the sidebar hidden
            // they would sit over the page, so it starts below them, and a fade keeps them readable as it
            // scrolls up under them. Under the tooltips, which may float up there.
            .ignoresSafeArea(.container, edges: layoutSidebarOpen ? .top : [])
            .overlay(alignment: .top) {
                if !sidebarOpen {
                    HeaderFade()
                        .transition(.opacity)
                }
            }
            .tooltipLayer()
            .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
    }

    /// Slides the sidebar and detail via a pure GPU offset transform so zero layout passes run during the
    /// animation: closing commits the wider width once up front; opening commits the narrower width once on completion.
    private func toggleSidebar() {
        let next = !sidebarOpen
        sidebarGeneration &+= 1
        let gen = sidebarGeneration
        if !next {
            // Closing: commit full width once before sliding so no gap appears on the trailing edge.
            layoutSidebarOpen = false
        }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.92)) {
            sidebarOpen = next
        } completion: {
            if sidebarGeneration == gen {
                layoutSidebarOpen = next
            }
        }
    }
    #else
    /// The sidebar's button, the same one whether it's open or hidden and on every page. The system's own comes and
    /// goes with its title bar, and looks different.
    private func sidebarButton(shows: Bool) -> some View {
        GlassButton(symbol: "sidebar.left", label: shows ? "Show Sidebar" : "Hide Sidebar") {
            withAnimation { columns = shows ? .all : .detailOnly }
        }
    }

    /// Beside the sidebar's button, as on the Mac: back to the page this one was opened from.
    @ViewBuilder
    private var pageBackButton: some View {
        if state.backSection != nil {
            GlassButton(symbol: "chevron.left", label: backTitle, action: goBack)
                .keyboardShortcut(.cancelAction)
                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
        }
    }

    private var startsBelowButton: Bool { state.selectedSection == .settings || state.selectedSection == .rules }

    private var splitViewLayout: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(selection: $state.selectedSection)
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack(spacing: GlassButton.spacing) {
                        Spacer(minLength: 0)
                        pageBackButton
                        sidebarButton(shows: false)
                    }
                    .padding(.trailing, GlassButton.leading)
                }
                .toolbar(removing: .sidebarToggle)
                .toolbar(.hidden, for: .navigationBar)
                // As narrow as on the Mac, instead of the system's 320.
                .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
        } detail: {
            pages
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tooltipLayer()
                .background(SumTheme.canvasBackground)
                // No title bar: the sidebar names the page, which starts right under the status bar. While the sidebar
                // is hidden its button floats at the top left, and the page's first row makes room for it. Settings
                // and Rules are lists with no such row, so they start below it.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if sidebarHidden && startsBelowButton { Color.clear.frame(height: GlassButton.size) }
                }
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .top) { StatusBarBacking() }
                .overlay(alignment: .topLeading) {
                    if sidebarHidden {
                        HStack(spacing: GlassButton.spacing) {
                            sidebarButton(shows: true)
                            pageBackButton
                        }
                        .padding(.leading, GlassButton.leading)
                    }
                }
                // Beside the sidebar the page starts well in from the window's edge.
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minX + $0.safeAreaInsets.leading < 100 } action: {
                    sidebarHidden = $0
                    state.sidebarButtonRoom = $0 ? GlassButton.leading + GlassButton.size + 12 - 24 : 0
                }
                // The shared timer at the foot of every page, as on iPhone.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if state.selectedSection != .settings && state.selectedSection != .rules {
                        TimerDock()
                            .frame(maxWidth: 720)
                            .frame(maxWidth: .infinity)
                    }
                }
        }
    }
    #endif

    /// On both Mac and iPad, a page is built the first time the user settles on it and then kept alive behind
    /// the one shown: building a page (its layout and layers) can stall a switch, while showing a kept one costs
    /// ~0 ms. Hidden pages are off screen to their views, so they don't tick, load or watch.
    private var pages: some View {
        let selected = state.selectedSection
        let shown = visited.contains(selected) ? visited : visited + [selected]
        let activeIndex = shown.firstIndex(of: selected) ?? 0
        return PageStack(activeIndex: activeIndex) {
            ForEach(shown) { section in
                let isShown = section == selected
                // Only opacity and order change: modifiers that reach every view inside (hit testing,
                // accessibility, environment) made SwiftUI re-check both whole pages on each switch. The page
                // shown is opaque and on top, so it takes every click and scroll.
                DeferredPageShell(
                    section: section,
                    isSelected: isShown,
                    mountImmediately: section == initialSection
                ) {
                    pageSlot(for: section)
                }
                .modifier(PageTravel(
                    isShown: isShown,
                    side: section.order > selected.order ? 1 : -1,
                    startVisible: section == initialSection
                ))
                .zIndex(isShown ? 1 : 0)
                .environment(\.page, section)
            }
        }
        .onChange(of: selected, initial: true) { _, section in
            if !visited.contains(section) { visited.append(section) }
        }
    }

    // MARK: - iPhone

    #if os(iOS)
    /// Five tabs at most: Rules opens from Settings instead of having its own.
    private static let tabSections: [SumSection] = SumSection.allCases.filter { $0 != .rules }

    /// Rules has no tab on iPhone, so choosing it (from a shortcut or a link) lands on Settings.
    private var compactSelection: Binding<SumSection> {
        Binding {
            state.selectedSection == .rules ? .settings : state.selectedSection
        } set: {
            state.select($0)
        }
    }

    private var compactTabLayout: some View {
        TabView(selection: compactSelection) {
            ForEach(Self.tabSections) { section in
                let isSelected = compactSelection.wrappedValue == section
                let mountImmediately = section == initialSection || (initialSection == .rules && section == .settings)
                NavigationStack {
                    DeferredPageShell(
                        section: section,
                        isSelected: isSelected,
                        mountImmediately: mountImmediately
                    ) {
                        pageSlot(for: section)
                    }
                    .modifier(TabArrival(section: section, selected: compactSelection.wrappedValue))
                        .tooltipLayer()
                        // The shared timer at the foot of every tab: start, stop, or join what a Mac runs.
                        // Not on Settings, where there's nothing to time.
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if section != .settings { TimerDock() } else { DockPanel(floats: false).frame(height: 10) }
                        }
                        // Only Settings shows a title bar on iPhone (for its navigation hierarchy & jump-back button):
                        // elsewhere the tab names the page, and the page starts right under the status bar.
                        .navigationTitle(section.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(section == .settings ? .automatic : .hidden, for: .navigationBar)
                        .overlay(alignment: .top) {
                            if section != .settings { StatusBarBacking() }
                        }
                        .toolbar {
                            if section == .settings, let back = state.backSection {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button(action: goBack) {
                                        HStack(spacing: 4) {
                                            Image(systemName: "chevron.left")
                                            Text(back.title)
                                        }
                                    }
                                    .accessibilityLabel(backTitle)
                                }
                            }
                        }
                }
                .tabItem { Label(section.title, systemImage: section.symbol) }
                .tag(section)
            }
        }
    }
    #endif

    private func pageSlot(for section: SumSection) -> some View {
        PageContentSlot(
            section: section,
            state: state,
            categoryDescriptors: categoryDescriptors,
            ruleDescriptors: ruleDescriptors,
            categories: categories,
            rules: rules,
            devices: devices
        )
        .equatable()
    }
}

/// Prevents hidden pages in `PageStack` from re-evaluating their bodies when switching tabs or when unrelated
/// `@Query` models change.
private struct PageContentSlot: View {
    let section: SumSection
    let state: DashboardState
    let categoryDescriptors: [CategoryDescriptor]
    let ruleDescriptors: [CategorizationRuleDescriptor]
    let categories: [WorkCategoryModel]
    let rules: [CategorizationRuleModel]
    let devices: [DeviceProfileModel]

    @ViewBuilder
    var body: some View {
        switch section {
        case .brief:
            BriefView(state: state, categories: categoryDescriptors)
        case .timeline:
            TimelineView(state: state, categories: categoryDescriptors)
        case .analytics:
            AnalyticsView(state: state, categories: categoryDescriptors)
        case .calendar:
            CalendarView()
        case .rules:
            RulesView(categories: categories, rules: rules).equatable()
        case .settings:
            DevicesAndSettingsView(
                state: state,
                devices: devices,
                categories: categoryDescriptors,
                rules: ruleDescriptors
            )
        }
    }
}

extension PageContentSlot: @MainActor Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.section == rhs.section else { return false }
        switch lhs.section {
        case .brief, .timeline, .analytics:
            return lhs.state === rhs.state && lhs.categoryDescriptors == rhs.categoryDescriptors
        case .calendar:
            return true
        case .rules:
            return lhs.categoryDescriptors == rhs.categoryDescriptors
                && lhs.ruleDescriptors == rhs.ruleDescriptors
        case .settings:
            return lhs.state === rhs.state
                && lhs.categoryDescriptors == rhs.categoryDescriptors
                && lhs.ruleDescriptors == rhs.ruleDescriptors
                && lhs.devices.count == rhs.devices.count
                && zip(lhs.devices, rhs.devices).allSatisfy {
                    $0.deviceID == $1.deviceID
                        && $0.lastSeenAt == $1.lastSeenAt
                        && $0.isTrackingEnabled == $1.isTrackingEnabled
                        && $0.deviceName == $1.deviceName
                }
        }
    }
}

/// Defers constructing heavy page views until the user settles on a tab (35 ms). On frame 0 it renders a
/// lightweight `PageSkeletonView` so the sidebar pill / tab bar animates immediately with zero jank; rapid
/// tab scrubbing cancels intermediate mount tasks before any view tree or SQLite query runs.
private struct DeferredPageShell<Content: View>: View {
    let section: SumSection
    let isSelected: Bool
    let mountImmediately: Bool
    @ViewBuilder let content: () -> Content

    @State private var isMounted: Bool

    init(
        section: SumSection,
        isSelected: Bool,
        mountImmediately: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.section = section
        self.isSelected = isSelected
        self.mountImmediately = mountImmediately
        self.content = content
        _isMounted = State(initialValue: mountImmediately)
    }

    var body: some View {
        ZStack {
            if isMounted {
                content()
                    .transition(.opacity)
            } else {
                PageSkeletonView(section: section)
                    .transition(.opacity)
            }
        }
        .animation(SumMotion.skeletonFade, value: isMounted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
        .task(id: isSelected) {
            guard isSelected, !isMounted else { return }
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled else { return }
            withAnimation(SumMotion.skeletonFade) {
                isMounted = true
            }
        }
    }
}

/// Ultra-lightweight static skeleton shown on frame 0 during a tab's first mount. Uses no `@Query`, no timers,
/// no shimmer animation, and only continuous G2 rounded blocks so it renders in a fraction of a millisecond.
private struct PageSkeletonView: View {
    let section: SumSection
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if section == .calendar {
                calendarSkeleton
            } else {
                VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
                    header
                    switch section {
                    case .brief:
                        briefSkeleton
                    case .analytics:
                        kpiRow
                        SumCard {
                            VStack(alignment: .leading, spacing: 14) {
                                SkeletonBlock(width: 140, height: 14, radius: 6)
                                RoundedRectangle.sum(SumTheme.compactRadius)
                                    .fill(SumTheme.subtleFill)
                                    .frame(height: isCompact ? 180 : 220)
                            }
                        }
                        if !isCompact {
                            HStack(spacing: 16) {
                                listCard(rows: 3)
                                listCard(rows: 3)
                            }
                        } else {
                            listCard(rows: 3)
                        }
                    case .timeline:
                        SumCard {
                            HStack(spacing: 10) {
                                ForEach(0..<4, id: \.self) { _ in
                                    SkeletonBlock(height: 18, radius: 8)
                                }
                            }
                        }
                        listCard(rows: 6)
                    case .calendar:
                        EmptyView()
                    case .rules:
                        listCard(rows: 6)
                    case .settings:
                        listCard(rows: 4)
                        listCard(rows: 3)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, isCompact ? 16 : 24)
                .padding(.top, PageTop.padding(24))
                .frame(maxWidth: 1080, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    /// Matches the new Bevel Overview layout 1:1 (Score Ring + Daily Coach Card + KPI tiles + Chart + lower cards).
    private var briefSkeleton: some View {
        VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
            if isCompact {
                VStack(alignment: .leading, spacing: 20) {
                    briefScoreHeroSkeleton(ringSize: 132)
                    briefCoachSkeleton
                }
            } else {
                HStack(alignment: .center, spacing: 24) {
                    briefScoreHeroSkeleton(ringSize: 140)
                        .frame(minWidth: 250, maxWidth: 310)
                    briefCoachSkeleton
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: isCompact ? 2 : 5), spacing: 12) {
                ForEach(0..<5, id: \.self) { _ in
                    SumCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBlock(width: 72, height: 14, radius: 4)
                            SkeletonBlock(width: 64, height: 26, radius: 6)
                            SkeletonBlock(width: 84, height: 15, radius: 5)
                            SkeletonBlock(height: 8, radius: 4)
                            VStack(alignment: .leading, spacing: 4) {
                                SkeletonBlock(width: 108, height: 11, radius: 4)
                                SkeletonBlock(width: 76, height: 11, radius: 4)
                            }
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                        }
                    }
                }
            }
            SumCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        SkeletonBlock(width: 110, height: 12)
                        Spacer()
                        HStack(spacing: 6) {
                            SkeletonBlock(width: 64, height: 26, radius: SumTheme.compactRadius)
                            SkeletonBlock(width: 72, height: 26, radius: SumTheme.compactRadius)
                            SkeletonBlock(width: 62, height: 26, radius: SumTheme.compactRadius)
                        }
                    }
                    SkeletonBlock(height: 180, radius: 8)
                    HStack(spacing: 8) {
                        SkeletonBlock(width: 68, height: 22, radius: 11)
                        SkeletonBlock(width: 78, height: 22, radius: 11)
                        SkeletonBlock(width: 72, height: 22, radius: 11)
                    }
                }
            }
            if !isCompact {
                HStack(alignment: .top, spacing: 16) {
                    listCard(rows: 3)
                    listCard(rows: 5)
                }
            } else {
                listCard(rows: 3)
            }
        }
    }

    private func briefScoreHeroSkeleton(ringSize: CGFloat) -> some View {
        VStack(spacing: 16) {
            SkeletonBlock(width: 90, height: 10)
            SkeletonBlock(width: ringSize, height: ringSize, radius: ringSize / 2)
            VStack(spacing: 6) {
                SkeletonBlock(width: 108, height: 15, radius: 7)
                SkeletonBlock(width: 170, height: 13)
                HStack(spacing: 8) {
                    SkeletonBlock(width: 70, height: 22, radius: 11)
                    SkeletonBlock(width: 66, height: 22, radius: 11)
                    SkeletonBlock(width: 80, height: 22, radius: 11)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, isCompact ? 4 : 8)
    }

    private var briefCoachSkeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBlock(width: 210, height: 22, radius: 6)
            VStack(alignment: .leading, spacing: 7) {
                SkeletonBlock(height: 15, radius: 5)
                SkeletonBlock(height: 15, radius: 5)
                SkeletonBlock(height: 15, radius: 5)
                SkeletonBlock(width: 240, height: 15, radius: 5)
            }
            HStack(alignment: .center) {
                SkeletonBlock(width: 48, height: 13, radius: 4)
                Spacer(minLength: 12)
                SkeletonBlock(width: 36, height: 36, radius: 18)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle.sum(24).fill(SumTheme.cardBackground))
        .overlay(RoundedRectangle.sum(24).strokeBorder(SumTheme.edge, lineWidth: 1))
    }

    /// Matches the borderless, edge-to-edge Notion Calendar layout 1:1.
    private var calendarSkeleton: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                SkeletonBlock(width: 160, height: 22, radius: 7)
                SkeletonBlock(width: 68, height: 14, radius: 5)
                Spacer()
                SkeletonBlock(width: 96, height: 28, radius: SumTheme.compactRadius)
                SkeletonBlock(width: 58, height: 28, radius: SumTheme.compactRadius)
                SkeletonBlock(width: 56, height: 28, radius: SumTheme.compactRadius)
                SkeletonBlock(width: 28, height: 28, radius: SumTheme.compactRadius)
            }
            .padding(.horizontal, 20)
            .padding(.top, PageTop.padding(22))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    SkeletonBlock(width: 38, height: 10, radius: 4)
                        .padding(.horizontal, 8)
                    ForEach(0..<7, id: \.self) { _ in
                        SkeletonBlock(width: 56, height: 14, radius: 4)
                            .padding(.leading, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: 38)
                SumTheme.hairline.frame(height: 1)
                Color.clear.frame(height: 26)
                SumTheme.hairline.frame(height: 1)
                GeometryReader { geo in
                    let colW = max(36, (geo.size.width - 54) / 7)
                    ZStack(alignment: .topLeading) {
                        ForEach(1..<18, id: \.self) { i in
                            Rectangle()
                                .fill(SumTheme.hairline)
                                .frame(width: geo.size.width - 54, height: 1)
                                .offset(x: 54, y: CGFloat(i) * 48)
                        }
                        ForEach(0..<7, id: \.self) { i in
                            Rectangle()
                                .fill(SumTheme.hairline)
                                .frame(width: 1, height: geo.size.height)
                                .offset(x: 54 + CGFloat(i) * colW)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: 112, height: 22, radius: 7)
                SkeletonBlock(width: 180, height: 12, radius: 5)
            }
            Spacer(minLength: 8)
            SkeletonBlock(width: 72, height: 28, radius: SumTheme.compactRadius)
        }
    }

    private var kpiRow: some View {
        let count = isCompact ? 2 : 3
        return HStack(spacing: isCompact ? 12 : 16) {
            ForEach(0..<count, id: \.self) { _ in
                SumCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SkeletonBlock(width: 78, height: 11, radius: 4)
                        SkeletonBlock(width: 96, height: 28, radius: 7)
                        SkeletonBlock(width: 64, height: 12, radius: 5)
                    }
                }
            }
        }
    }

    private func listCard(rows: Int) -> some View {
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBlock(width: 124, height: 13, radius: 5)
                ForEach(0..<rows, id: \.self) { index in
                    HStack(spacing: 12) {
                        RoundedRectangle.sum(6)
                            .fill(SumTheme.subtleFill)
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 5) {
                            SkeletonBlock(width: index.isMultiple(of: 2) ? 160 : 120, height: 12, radius: 4)
                            SkeletonBlock(width: index.isMultiple(of: 2) ? 90 : 140, height: 10, radius: 4)
                        }
                        Spacer(minLength: 8)
                        SkeletonBlock(width: 48, height: 14, radius: 5)
                    }
                }
            }
        }
    }
}

#if os(iOS)
/// A tab's page comes in from the side of the tab bar it's on.
private struct TabArrival: ViewModifier {
    let section: SumSection
    let selected: SumSection

    func body(content: Content) -> some View {
        content.arrives(selected) { old, new in
            new == section ? (new.order > old.order ? .forward : .back) : nil
        }
        // What shows at its edge and through it on the way in.
        .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
    }
}

/// The canvas behind the status bar, so a page scrolls under it without its words showing through the clock.
private struct StatusBarBacking: View {
    var body: some View {
        Color.clear
            .frame(height: 0)
            .frame(maxWidth: .infinity)
            .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .top)
            .allowsHitTesting(false)
    }
}
#endif

#if os(macOS)
/// The entry bar on every screen, in an opaque band at the foot of the detail column with room all round.
private struct EntryDock: View {
    let onLog: @MainActor () -> Void

    static let verticalPadding: CGFloat = 22
    /// The band's height, which pages leave free at their foot.
    static let height = verticalPadding * 2 + FocusEntryBar.dockHeight

    @State private var isOnScreen = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        FocusEntryBar(style: .dock, onLog: onLog)
        // Edge to edge with the pages' content (1080 less their 24 pt margins).
        .frame(maxWidth: 1032)
        .padding(.horizontal, 24)
        .frame(height: FocusEntryBar.dockHeight)
        .padding(.vertical, Self.verticalPadding)
        .frame(maxWidth: .infinity)
        // Highest surface on the page: subtle top border and a gentle upward fade matching the sidebar's edge.
        .background {
            SumTheme.dockBackground
                .overlay(alignment: .top) { SumTheme.subtleBorder.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.clear, SumTheme.shadowColor.opacity(dark ? 0.28 : 0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: dark ? 14 : 12)
            .offset(y: dark ? -14 : -12)
            .allowsHitTesting(false)
        }
        // The time ticks only while the window can be seen.
        .trackingOnScreen($isOnScreen)
    }
}

#endif

#if os(macOS)
/// The canvas colour behind the toolbar's buttons, easing to clear just below it, so content that scrolls up
/// fades out under the traffic lights and sidebar button instead of showing through them. It takes no clicks.
private struct HeaderFade: View {
    /// Solid behind the window buttons, then clear by this far below the toolbar: above where pages start (24).
    private static let below: CGFloat = 20
    private static let fade: CGFloat = 36

    var body: some View {
        GeometryReader { geo in
            // Reaching up under the toolbar, the reader's top inset is the toolbar's height.
            let height = max(geo.safeAreaInsets.top, 52) + Self.below
            let solid = height - Self.fade
            let start = solid / height
            VStack(spacing: 0) {
                LinearGradient(
                    stops: [
                        .init(color: SumTheme.canvasBackground, location: 0),
                        .init(color: SumTheme.canvasBackground, location: start),
                        .init(color: SumTheme.canvasBackground.opacity(0.7), location: start + (1 - start) * 0.35),
                        .init(color: SumTheme.canvasBackground.opacity(0.25), location: start + (1 - start) * 0.7),
                        .init(color: SumTheme.canvasBackground.opacity(0), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: height)
                Spacer(minLength: 0)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
