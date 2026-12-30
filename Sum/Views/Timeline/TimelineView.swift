import Charts
import SwiftData
import SwiftUI
import SumCore

public struct TimelineView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable public var state: DashboardState
    public let categories: [CategoryDescriptor]

    /// The selected day, week or month, worked out in the background. Starts as what the page last showed.
    @State private var loaded: TimelineContent?
    /// What `loaded` was loaded for.
    @State private var loadedKey: LoadKey?
    /// When `loaded` was worked out: new activity reloads the span shown at most every few seconds.
    @State private var loadedAt: Date = .distantPast
    /// The week or month a day was opened from, to go back to.
    @State private var cameFrom: (span: TimelineSpan, date: Date)?
    @State private var isOnScreen = true
    @State private var inspectingSession: ActivitySessionModel?
    @State private var categoryMap: [String: CategoryDescriptor]
    @State private var store = SumStore.shared
    @AppStorage("timelineSpan") private var span: TimelineSpan = .day
    @AppStorage("timelineSource") private var source: TimelineSource = .activity
    @AppStorage("timelineDevice") private var deviceFilter: TimelineDeviceFilter = .all
    @AppStorage("timelineKinds") private var kindFilter: KindFilter = .all
    @AppStorage("timelineShortBlocks") private var shortBlocks: ShortBlockFilter = .off

    init(state: DashboardState, categories: [CategoryDescriptor]) {
        _state = Bindable(state)
        self.categories = categories
        _categoryMap = State(initialValue: Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) }))
        // What the page showed last time, at once: it's checked, and refreshed if its days changed, right after.
        if let last = TimelineCache.latest {
            _loaded = State(initialValue: last.content)
            _loadedKey = State(initialValue: last.key)
        }
    }

    private var data: TimelineData? {
        if case .activity(let data)? = loaded { return data }
        return nil
    }

    private var entries: EntriesData? {
        if case .entries(let entries)? = loaded { return entries }
        return nil
    }

    /// The day, week or month around the picked date.
    private var spanInterval: DateInterval {
        span.interval(containing: state.timelineDate)
    }

    /// Showing one day, and it is today: the live card and the log follow it.
    private var isViewingToday: Bool {
        span == .day && Calendar.current.isDateInToday(state.timelineDate)
    }

    /// The day, week or month shown holds the present moment.
    private var isViewingNow: Bool {
        spanInterval.contains(Date())
    }

    /// What the data depends on. Nil while the window can't be seen, so tracker writes in the
    /// background never trigger a reload; the data catches up the moment it is visible again.
    private var loadKey: LoadKey? {
        guard isOnScreen else { return nil }
        return wantedKey(mutation: store.lastMutationAt)
    }

    /// Entries don't depend on the device, kinds and categories filters: changing those keeps them.
    private func wantedKey(mutation: Date) -> LoadKey {
        let isActivity = source == .activity
        return LoadKey(
            source: source,
            span: span,
            start: spanInterval.start,
            device: isActivity ? deviceFilter : .all,
            kinds: isActivity ? kindFilter : .all,
            categories: isActivity ? categories : [],
            mutation: mutation
        )
    }

    /// The shown data is still the previous span's, or the previous filters', while the new one loads.
    private var isStale: Bool {
        guard loaded != nil, let loadedKey else { return true }
        return !loadedKey.showsSame(as: wantedKey(mutation: loadedKey.mutation))
    }

    /// What's loaded is of the other kind (Activity while Entries is picked): show the skeleton instead.
    private var showsOtherSource: Bool {
        loadedKey?.source != source
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                navigationHeader.besideSidebarButton()

                if let loaded, !showsOtherSource {
                    Group {
                        switch loaded {
                        case .activity(let data): content(data)
                        case .entries(let entries):
                            EntriesTimeline(data: entries, showsNow: isViewingNow, onOpenDay: openDay) {
                                state.showQuickLogSheet = true
                            }
                        }
                    }
                    .opacity(isStale ? 0.55 : 1)
                    .arrives(loadedKey.map { ShownKey(source: $0.source, span: $0.span, start: $0.start) }) { old, new in
                        guard let old, let new else { return nil }
                        return old.change(to: new)
                    }
                } else {
                    loadingSkeleton
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .padding(.top, PageTop.padding(18))
            .animation(SumMotion.skeletonFade, value: loaded == nil || showsOtherSource)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
            .fitsPageWidth()
        }
        .background(SumTheme.canvasBackground)
        .trackingOnScreen($isOnScreen)
        .onChange(of: categories) { _, new in
            categoryMap = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        }
        .task(id: loadKey) {
            guard let key = loadKey else { return }
            await load(key)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: state.timelineDate)
        .sensoryFeedback(.selection, trigger: span)
        #endif
        .sheet(item: $inspectingSession) { session in
            SessionInspectorSheet(session: session, categories: categories)
        }
    }

    @ViewBuilder
    private func content(_ data: TimelineData) -> some View {
        if !data.hasData {
            TimelineEmptyOrLiveContent(
                data: data,
                categoryMap: categoryMap,
                isViewingNow: isViewingNow,
                isViewingToday: isViewingToday,
                isOnScreen: isOnScreen,
                device: $deviceFilter,
                kinds: $kindFilter,
                shortBlocks: $shortBlocks,
                onOpenDay: openDay,
                onInspect: inspect
            )
        } else {
            if isViewingNow {
                LiveChartWrapper(
                    data: data,
                    categoryMap: categoryMap,
                    device: $deviceFilter,
                    kinds: $kindFilter,
                    shortBlocks: $shortBlocks,
                    onOpenDay: openDay
                )
            } else {
                SwimlaneChart(
                    data: data,
                    live: nil,
                    categoryMap: categoryMap,
                    showsNow: false,
                    device: $deviceFilter,
                    kinds: $kindFilter,
                    shortBlocks: $shortBlocks,
                    onOpenDay: openDay
                )
            }

            if span == .day && data.span == .day {
                if isViewingToday {
                    LiveNowCardView(
                        categoryMap: categoryMap,
                        isOnScreen: isOnScreen
                    )
                    TodayActivityLogWrapper(
                        data: data,
                        categoryMap: categoryMap,
                        timelineDate: state.timelineDate,
                        span: span,
                        onInspect: inspect
                    )
                } else {
                    ActivityLogCard(
                        rows: data.logRows,
                        count: data.sessions.count,
                        categoryMap: categoryMap,
                        timelineDate: state.timelineDate,
                        span: span,
                        onInspect: inspect
                    )
                }
            }
        }
    }

    private var loadingSkeleton: some View {
        VStack(alignment: .leading, spacing: 16) {
            SumCard {
                VStack(alignment: .leading, spacing: 14) {
                    SkeletonBlock(width: 160, height: 10)
                    SkeletonBlock(height: 150, radius: 10)
                }
            }
            SumCard {
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBlock(width: 120, height: 10)
                    ForEach(0..<4, id: \.self) { _ in SkeletonBlock(height: 32, radius: 8) }
                }
            }
        }
        .transition(.opacity)
    }

    /// Shows `key`'s span: what's on screen or kept in the cache while its days haven't changed, else worked out
    /// again from the day cache (which reads from the store only the days that changed). Then the span before
    /// it is got ready in the background, so stepping back is instant.
    private func load(_ key: LoadKey) async {
        let log = store.changeLog
        if let loadedKey, loaded != nil, loadedKey.showsSame(as: key) {
            if !log.changed(since: loadedKey.mutation, overlapping: key.interval) {
                // Nothing in these days changed (a write to another day, or back on the page): keep it.
                self.loadedKey = key
                if let loaded { TimelineCache.store(key, loaded) }
                await prefetchPrevious(of: key)
                return
            }
            // New sessions here: let a burst of writes settle, and reload at most every 10 s (a week or month
            // less often); the live session is drawn up to now meanwhile.
            let interval: TimeInterval = key.span == .day ? 10 : 30
            let wait = max(key.span == .day ? 0.3 : 2, interval - Date().timeIntervalSince(loadedAt))
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
        } else if let hit = TimelineCache.lookup(key) {
            loaded = hit.content
            loadedKey = hit.key
            if !log.changed(since: hit.key.mutation, overlapping: key.interval) {
                loadedKey = key
                TimelineCache.store(key, hit.content)
                await prefetchPrevious(of: key)
                return
            }
            // Show what was kept first, then bring it up to date.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
        } else {
            // Fresh miss: short settle delay so rapid tab switches past Timeline cancel before reading the store.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
        }
        guard let computed = await Self.compute(key, store: store, priority: .userInitiated), !Task.isCancelled else { return }
        loadedKey = key
        loaded = computed
        loadedAt = Date()
        TimelineCache.store(key, computed)
        await prefetchPrevious(of: key)
    }

    /// The span before `key`'s, worked out quietly and kept in the cache, unless it's there and up to date.
    private func prefetchPrevious(of key: LoadKey) async {
        var previous = key
        previous.start = Calendar.current.date(byAdding: .day, value: -key.span.days, to: key.start) ?? key.start
        if let kept = TimelineCache.lookup(previous), !store.changeLog.changed(since: kept.key.mutation, overlapping: previous.interval) {
            return
        }
        // After the span shown has drawn, and only while it's still the one shown.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let computed = await Self.compute(previous, store: store, priority: .utility), !Task.isCancelled else { return }
        TimelineCache.store(previous, computed, isShown: false)
    }

    /// The span's sessions from the day cache, then its lanes (or its entries), off the main thread.
    private static func compute(_ key: LoadKey, store: SumStore, priority: TaskPriority) async -> TimelineContent? {
        let interval = key.interval
        guard let records = try? await store.cachedRecords(in: interval) else { return nil }
        return await Task.detached(priority: priority) { () -> TimelineContent in
            switch key.source {
            case .activity:
                return .activity(TimelineData(
                    records: records,
                    span: key.span,
                    interval: interval,
                    device: key.device.kind,
                    kinds: key.kinds,
                    categories: key.categories
                ))
            case .entries:
                return .entries(EntriesData(records: records, span: key.span, interval: interval))
            }
        }.value
    }

    private func inspect(_ id: String) {
        let descriptor = FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.sessionID == id })
        inspectingSession = (try? modelContext.fetch(descriptor))?.first
    }

    /// A day lane of a week or month was picked: show that day.
    private func openDay(_ day: Date) {
        cameFrom = (span, state.timelineDate)
        state.timelineDate = day
        span = .day
    }

    /// "‹ Week": back to the week or month the day was opened from.
    @ViewBuilder
    private var backToSpan: some View {
        if span == .day, let cameFrom {
            BackLink(title: cameFrom.span.title) {
                state.timelineDate = cameFrom.date
                span = cameFrom.span
            }
            .transition(.opacity.combined(with: .offset(x: 8)))
        }
    }

    // MARK: - Header

    /// "Last 7 days", "8–14 Dec": the span shown, beside the date picker.
    private var spanTitle: String? {
        guard span != .day else { return nil }
        if spanInterval.contains(Date()) { return span.currentTitle }
        let last = spanInterval.end.addingTimeInterval(-1)
        return (spanInterval.start..<last).formatted(.interval.day().month(.abbreviated))
    }

    private var navigationHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                backToSpan
                sourcePicker
                dateControls
                spanPicker
                Spacer(minLength: 8)
                summary
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    sourcePicker
                    dateControls
                }
                HStack(spacing: 10) {
                    backToSpan
                    spanPicker
                    Spacer(minLength: 8)
                    summary
                }
            }
            // iPhone, where the dates of a week or month need a row to share.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    sourcePicker
                    Spacer(minLength: 8)
                    summary
                }
                HStack(spacing: 10) {
                    dateStepper
                    Spacer(minLength: 0)
                    nowButton
                    loader
                }
                HStack(spacing: 10) {
                    backToSpan
                    spanPicker
                    Spacer(minLength: 0)
                    spanLabel
                }
            }
        }
        .animation(SumMotion.snappy, value: isViewingNow)
        .animation(SumMotion.snappy, value: isStale)
        .animation(SumMotion.snappy, value: span)
        // Picking a span by hand is leaving the week the day came from.
        .onChange(of: span) { _, new in if new != .day { cameFrom = nil } }
    }

    private var dateControls: some View {
        HStack(spacing: 10) {
            dateStepper
            spanLabel
            nowButton
            loader
        }
    }

    private var dateStepper: some View {
        HStack(spacing: 10) {
            Button {
                shift(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(SumType.body.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(SumTheme.subtleFill))
            }
            .buttonStyle(.sumPress)
            .help("Previous \(span.title.lowercased())")
            .accessibilityLabel("Previous \(span.title.lowercased())")

            DatePicker(
                "Day",
                selection: $state.timelineDate,
                displayedComponents: .date
            )
            .labelsHidden()

            Button {
                shift(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(SumType.body.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(SumTheme.subtleFill))
            }
            .buttonStyle(.sumPress)
            .help("Next \(span.title.lowercased())")
            .accessibilityLabel("Next \(span.title.lowercased())")
        }
    }

    @ViewBuilder
    private var spanLabel: some View {
        if let spanTitle {
            Text(spanTitle)
                .font(SumType.headline)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.opacity)
        }
    }

    /// Back to today, or the last 7 or 30 days.
    @ViewBuilder
    private var nowButton: some View {
        if !isViewingNow {
            Button(span.currentTitle) {
                state.timelineDate = Date()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    @ViewBuilder
    private var loader: some View {
        if loaded != nil && !showsOtherSource && isStale {
            InlineLoader()
        }
    }

    /// Activity (what the devices tracked) or Entries (what was logged with the timer).
    private var sourcePicker: some View {
        CapsulePicker(options: TimelineSource.allCases, selection: $source, onCanvas: true) { $0.title }
            .help("\(TimelineSource.activity.help)\n\(TimelineSource.entries.help)")
            .fixedSize()
    }

    private var spanPicker: some View {
        CapsulePicker("Span", options: TimelineSpan.allCases, selection: $span) { $0.title }
            .help("One day, or a week or month by day")
    }

    private var summary: some View {
        HStack(spacing: 14) {
            if source == .entries {
                figure("TRACKED", DurationFormatting.compact(entries?.total ?? 0))
                figure("ENTRIES", "\(entries?.count ?? 0)")
            } else {
                figure("ACTIVE", DurationFormatting.compact(data?.snapshot.wallClockDuration ?? 0))
                figure("SCORE", data?.snapshot.score.map { "\(Int($0.rounded()))" } ?? "–", tint: CategoryKind.work.tintColor)
            }
        }
        .fixedSize()
    }

    private func figure(_ label: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(SumType.micro.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(SumType.numeric)
                .foregroundStyle(tint)
        }
    }

    /// Steps back or forward by the span: a day, 7 days or 30 days. Never past today.
    private func shift(_ delta: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: delta * span.days, to: state.timelineDate) {
            state.timelineDate = min(next, Date())
        }
    }
}

// MARK: - Isolated Live Subviews

/// Computes the live Mac record inside its own view so tracker ticks never re-render `TimelineView`.
private struct LiveChartWrapper: View {
    let data: TimelineData
    let categoryMap: [String: CategoryDescriptor]
    @Binding var device: TimelineDeviceFilter
    @Binding var kinds: KindFilter
    @Binding var shortBlocks: ShortBlockFilter
    let onOpenDay: (Date) -> Void

    #if os(macOS)
    @State private var macTracker = MacActivityTracker.shared
    #endif

    private var liveRecord: ActivityRecord? {
        if DemoMode.shared.isActive {
            guard device.allows(.mac) else { return nil }
            let start = Date().addingTimeInterval(-4 * 60)
            return ActivityRecord(
                id: "demo-live-mac",
                deviceID: SampleDataGenerator.macDeviceID,
                deviceName: "MacBook Pro",
                deviceKind: .mac,
                bundleID: "com.apple.dt.Xcode",
                appName: "Xcode",
                windowTitle: "SumCore — Swift",
                domain: nil,
                categoryID: DefaultCatalog.engineeringID,
                startDate: start,
                endDate: Date(),
                source: .macAutomatic,
                isSampleData: true
            )
        }
        #if os(macOS)
        guard macTracker.isTracking, !macTracker.isPaused, !macTracker.isIdle, !macTracker.isScreenLocked,
              let start = macTracker.currentSessionStart, let id = macTracker.currentSessionID,
              device.allows(.mac) else { return nil }
        return ActivityRecord(
            id: id,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            deviceKind: .mac,
            bundleID: macTracker.currentBundleID,
            appName: macTracker.currentAppName,
            windowTitle: macTracker.currentWindowTitle,
            domain: macTracker.currentDomain,
            categoryID: macTracker.currentCategoryID,
            startDate: start,
            endDate: start.addingTimeInterval(60),
            source: .macAutomatic
        )
        #else
        return nil
        #endif
    }

    var body: some View {
        SwimlaneChart(
            data: data,
            live: liveRecord,
            categoryMap: categoryMap,
            showsNow: true,
            device: $device,
            kinds: $kinds,
            shortBlocks: $shortBlocks,
            onOpenDay: onOpenDay
        )
    }
}

/// Only mounted when the selected span has no saved data, keeping `macTracker`/`focusTimer` off `TimelineView.body`.
private struct TimelineEmptyOrLiveContent: View {
    let data: TimelineData
    let categoryMap: [String: CategoryDescriptor]
    let isViewingNow: Bool
    let isViewingToday: Bool
    let isOnScreen: Bool
    @Binding var device: TimelineDeviceFilter
    @Binding var kinds: KindFilter
    @Binding var shortBlocks: ShortBlockFilter
    let onOpenDay: (Date) -> Void
    let onInspect: (String) -> Void

    @State private var focusTimer = FocusTimerController.shared
    @State private var store = SumStore.shared
    #if os(macOS)
    @State private var macTracker = MacActivityTracker.shared
    #endif

    private var hasLiveActivity: Bool {
        #if os(macOS)
        if isViewingNow && macTracker.isTracking && !macTracker.isPaused && !macTracker.isIdle && !macTracker.isScreenLocked && macTracker.currentSessionStart != nil {
            return true
        }
        #endif
        guard isViewingToday else { return false }
        if store.activeShortcutStartDate != nil { return true }
        return focusTimer.isRunning && focusTimer.startDate != nil
    }

    var body: some View {
        if !hasLiveActivity {
            EmptyDashboardCard()
        } else {
            if isViewingNow {
                LiveChartWrapper(
                    data: data,
                    categoryMap: categoryMap,
                    device: $device,
                    kinds: $kinds,
                    shortBlocks: $shortBlocks,
                    onOpenDay: onOpenDay
                )
            } else {
                SwimlaneChart(
                    data: data,
                    live: nil,
                    categoryMap: categoryMap,
                    showsNow: false,
                    device: $device,
                    kinds: $kinds,
                    shortBlocks: $shortBlocks,
                    onOpenDay: onOpenDay
                )
            }

            if data.span == .day && isViewingToday {
                LiveNowCardView(categoryMap: categoryMap, isOnScreen: isOnScreen)
                TodayActivityLogWrapper(
                    data: data,
                    categoryMap: categoryMap,
                    timelineDate: data.interval.start,
                    span: .day,
                    onInspect: onInspect
                )
            }
        }
    }
}

/// Green live tracking indicator with second-by-second timer, isolated so 1s ticks never invalidate the rest of Timeline.
private struct LiveNowCardView: View {
    let categoryMap: [String: CategoryDescriptor]
    let isOnScreen: Bool

    @State private var focusTimer = FocusTimerController.shared
    @State private var store = SumStore.shared
    #if os(macOS)
    @State private var macTracker = MacActivityTracker.shared
    #endif

    private var hasLiveBanner: Bool {
        if DemoMode.shared.isActive { return true }
        #if os(macOS)
        if macTracker.isTracking && !macTracker.isPaused && !macTracker.isIdle && !macTracker.isScreenLocked && macTracker.currentSessionStart != nil {
            return true
        }
        #endif
        if store.activeShortcutStartDate != nil { return true }
        return focusTimer.isRunning && focusTimer.startDate != nil
    }

    var body: some View {
        if hasLiveBanner {
            card
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
        }
    }

    private var card: some View {
        // Ticks every second only while the window can be seen.
        SwiftUI.TimelineView(.periodic(from: .now, by: isOnScreen ? 1 : 3600)) { context in
            let now = context.date

            let demo = DemoMode.shared.isActive
            #if os(macOS)
            let isMacLive = !demo && macTracker.isTracking && !macTracker.isPaused && !macTracker.isIdle && !macTracker.isScreenLocked && macTracker.currentSessionStart != nil
            let start = demo ? now.addingTimeInterval(-4 * 60) : (isMacLive ? (macTracker.currentSessionStart ?? now) : (focusTimer.startDate ?? now))
            let isBrowser = isMacLive && BrowserClassifier.isBrowser(bundleID: macTracker.currentBundleID, appName: macTracker.currentAppName)
            let liveDomain = isMacLive ? macTracker.currentDomain : nil
            let isWeb = isBrowser && (liveDomain?.isEmpty == false)
            let title = demo ? "Xcode" : (isMacLive ? (isWeb ? (liveDomain ?? macTracker.currentAppName) : macTracker.currentAppName) : focusTimer.title)
            let subtitle: String = {
                if demo { return "SumCore — Swift · MacBook Pro" }
                if isMacLive {
                    if isWeb {
                        let pagePart = macTracker.currentWindowTitle.flatMap { $0.isEmpty ? nil : "\($0) · " } ?? ""
                        return "\(pagePart)\(macTracker.currentAppName)"
                    }
                    return macTracker.currentWindowTitle ?? DeviceIdentity.currentName
                }
                return "Focus Session · \(DeviceIdentity.currentName)"
            }()
            let bundleID = demo ? "com.apple.dt.Xcode" : (isMacLive ? macTracker.currentBundleID : "io.sum.focus")
            let catID = demo ? DefaultCatalog.engineeringID : (isMacLive ? macTracker.currentCategoryID : focusTimer.categoryID)
            #else
            let isShortcutLive = !demo && store.activeShortcutStartDate != nil && store.activeShortcutAppName != nil
            let start = demo ? (focusTimer.startDate ?? now.addingTimeInterval(-22 * 60)) : (isShortcutLive ? (store.activeShortcutStartDate ?? now) : (focusTimer.startDate ?? now))
            let isWeb = false
            let liveDomain: String? = nil
            let title = demo ? focusTimer.title : (isShortcutLive ? (store.activeShortcutAppName ?? "App") : focusTimer.title)
            let subtitle = demo
                ? "Focus Session · MacBook Pro"
                : (isShortcutLive
                    ? "Shortcuts Automation · \(DeviceIdentity.currentName)"
                    : "Focus Session · \(DeviceIdentity.currentName)")
            let bundleID = demo ? "io.sum.focus" : (isShortcutLive ? (store.activeShortcutBundleID ?? "") : "io.sum.focus")
            let catID = demo ? focusTimer.categoryID : (isShortcutLive ? (store.activeShortcutCategoryID ?? DefaultCatalog.uncategorizedID) : focusTimer.categoryID)
            #endif

            let cat = categoryMap[catID]
            let elapsed = max(0, now.timeIntervalSince(start))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    LiveDot()
                    Text("LIVE NOW")
                        .font(SumType.caption.weight(.bold))
                        .tracking(0.9)
                        .foregroundStyle(SumTheme.positive)
                    Spacer()
                    Text("Started \(start.formatted(date: .omitted, time: .shortened))")
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(start, format: .dateTime.hour().minute())
                            .font(SumType.caption.weight(.semibold).monospacedDigit())
                        Text("Now")
                            .font(SumType.caption.weight(.semibold))
                            .foregroundStyle(SumTheme.positive)
                    }
                    .frame(width: 48, alignment: .trailing)

                    RoundedRectangle.sum(2)
                        .fill(SumTheme.positive)
                        .frame(width: 3, height: 36)

                    ActivityIconView(
                        appName: title,
                        bundleID: bundleID,
                        domain: liveDomain,
                        isWebsite: isWeb,
                        fallbackSymbol: cat?.symbol ?? "bolt.fill",
                        fallbackColor: SumTheme.positive,
                        size: 28
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(SumType.headline)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                            DeviceTagChip(kind: DeviceIdentity.currentKind, compact: true)
                            Text("TRACKING")
                                .font(SumType.micro.weight(.bold))
                                .tracking(0.6)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule(style: .continuous).fill(SumTheme.positive.opacity(0.18)))
                                .foregroundStyle(SumTheme.positive)
                        }
                        Text(subtitle)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(DurationFormatting.timer(elapsed))
                            .font(SumType.headline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(SumTheme.positive)
                        Text(cat?.name ?? "Active")
                            .font(SumType.caption)
                            .foregroundStyle(Color(hex: cat?.colorHex ?? "#38C04A"))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // The glow on the card's shape and edge only, so the words get no halo.
                RoundedRectangle.sum().fill(SumTheme.positive.opacity(0.07))
                    .overlay(RoundedRectangle.sum().strokeBorder(SumTheme.positive.opacity(0.4), lineWidth: 1.2))
                    .shadow(color: SumTheme.positive.opacity(0.12), radius: 12, y: 5)
            }
        }
    }
}

/// Filters out the currently active live Mac session from today's precomputed rows without regrouping.
private struct TodayActivityLogWrapper: View {
    let data: TimelineData
    let categoryMap: [String: CategoryDescriptor]
    let timelineDate: Date
    let span: TimelineSpan
    let onInspect: (String) -> Void

    #if os(macOS)
    @State private var macTracker = MacActivityTracker.shared
    #endif

    private var liveSessionID: String? {
        #if os(macOS)
        if macTracker.isTracking && !macTracker.isPaused && !macTracker.isIdle && !macTracker.isScreenLocked {
            return macTracker.currentSessionID
        }
        #endif
        return nil
    }

    var body: some View {
        let filtered = TimelineData.excludingLiveSession(liveSessionID, from: data.logRows)
        ActivityLogCard(
            rows: filtered.rows,
            count: max(0, data.sessions.count - filtered.removedCount),
            categoryMap: categoryMap,
            timelineDate: timelineDate,
            span: span,
            onInspect: onInspect
        )
    }
}

// MARK: - Past Activity Log (with Expandable Browser Website Dropdowns)

private struct ActivityLogCard: View {
    let rows: [LogRowItem]
    let count: Int
    let categoryMap: [String: CategoryDescriptor]
    let timelineDate: Date
    let span: TimelineSpan
    let onInspect: (String) -> Void

    @State private var expandedGroupIDs: Set<String> = []
    /// Rows of Past Activity shown: a busy day logs hundreds, and laying them all out slowed every visit.
    @State private var logLimit = Self.logPage

    private static let logPage = 25
    private static let logStep = 30

    var body: some View {
        let shown = rows.prefix(logLimit)
        SumCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow("Past Activity", trailing: "\(count) logged")

                if shown.isEmpty {
                    Text("Completed sessions will appear here once you switch apps or finish the live session above.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { row in
                            switch row {
                            case .single(let session):
                                singleSessionRow(session)
                            case .browserGroup(let group):
                                browserGroupRow(group)
                            }

                            if row.id != shown.last?.id {
                                Divider().opacity(0.45)
                            }
                        }
                    }
                    if rows.count > shown.count {
                        Button {
                            logLimit += Self.logStep
                        } label: {
                            Text("Show more (\(rows.count - shown.count))")
                                .font(SumType.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .controlTray(radius: 14)
                        }
                        .buttonStyle(.sumPress)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    }
                }
            }
        }
        .onChange(of: timelineDate) { logLimit = Self.logPage }
        .onChange(of: span) { logLimit = Self.logPage }
    }

    private func singleSessionRow(_ session: ActivityRecord) -> some View {
        let cat = categoryMap[session.categoryID]
        return Button {
            onInspect(session.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(session.startDate, format: .dateTime.hour().minute())
                        .font(SumType.caption.weight(.medium).monospacedDigit())
                    Text(session.endDate, format: .dateTime.hour().minute())
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(SumTheme.faint)
                }
                .frame(width: 48, alignment: .trailing)

                RoundedRectangle.sum(2)
                    .fill(Color(hex: cat?.colorHex ?? "#808080"))
                    .frame(width: 3, height: 32)

                ActivityIconView(
                    appName: session.appName,
                    bundleID: session.bundleID,
                    domain: session.domain,
                    isWebsite: false,
                    fallbackSymbol: cat?.symbol ?? "app.fill",
                    fallbackColor: Color(hex: cat?.colorHex ?? "#808080"),
                    size: 26
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(session.appName)
                            .font(SumType.headline)
                            .lineLimit(1)
                        DeviceTagChip(kind: session.deviceKind, compact: true)
                        if session.isFocusSession {
                            Image(systemName: "bolt.fill")
                                .font(SumType.micro)
                                .foregroundStyle(CategoryKind.work.tintColor)
                        }
                        if session.notWatching == true {
                            Image(systemName: "eye.slash")
                                .font(SumType.micro)
                                .foregroundStyle(.secondary)
                                .help("Marked as not watched: left out of the focus score")
                        }
                    }
                    if let detail = session.domain ?? session.windowTitle, !detail.isEmpty {
                        Text(detail)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(session.deviceName)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(DurationFormatting.compact(session.duration))
                        .font(SumType.numeric)
                    Text(cat?.name ?? "Uncategorized")
                        .font(SumType.caption)
                        .foregroundStyle(Color(hex: cat?.colorHex ?? "#808080"))
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
        .padding(.horizontal, -6)
        .contextMenu { notWatchingButton([session]) }
    }

    /// One tap takes entertainment left on out of the score, or puts it back.
    @ViewBuilder
    private func notWatchingButton(_ sessions: [ActivityRecord]) -> some View {
        let shown = sessions.filter { session in
            let kind = categoryMap[session.categoryID]?.kind
            return session.notWatching == true || ((kind == .leisure || kind == .distraction) && session.categoryID != DefaultCatalog.breakID)
        }
        if !shown.isEmpty {
            let marked = shown.allSatisfy { $0.notWatching == true }
            Button(marked ? "I was watching" : "I wasn't watching", systemImage: marked ? "eye" : "eye.slash") {
                SumStore.shared.setNotWatching(!marked, for: shown.map(\.id))
            }
        }
    }

    private func browserGroupRow(_ group: LogRowItem.BrowserGroup) -> some View {
        let isExpanded = expandedGroupIDs.contains(group.id)
        let primaryCat = categoryMap[group.primaryCatID]

        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(SumMotion.snappy) {
                    if isExpanded {
                        expandedGroupIDs.remove(group.id)
                    } else {
                        expandedGroupIDs.insert(group.id)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(group.start, format: .dateTime.hour().minute())
                            .font(SumType.caption.weight(.medium).monospacedDigit())
                        Text(group.end, format: .dateTime.hour().minute())
                            .font(SumType.caption.monospacedDigit())
                            .foregroundStyle(SumTheme.faint)
                    }
                    .frame(width: 48, alignment: .trailing)

                    RoundedRectangle.sum(2)
                        .fill(Color(hex: primaryCat?.colorHex ?? "#808080"))
                        .frame(width: 3, height: 32)

                    ActivityIconView(
                        appName: group.browserName,
                        bundleID: group.bundleID,
                        isWebsite: false,
                        fallbackSymbol: "globe",
                        fallbackColor: Color(hex: primaryCat?.colorHex ?? "#808080"),
                        size: 26
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(group.browserName)
                                .font(SumType.headline)
                                .lineLimit(1)
                                // Browsers' names are short: show them whole, and let the category wrap instead.
                                .fixedSize()
                            DeviceTagChip(kind: group.deviceKind, compact: true)
                            HStack(spacing: 3) {
                                let visits = "\(group.sessions.count) visit\(group.sessions.count == 1 ? "" : "s")"
                                // Just the number on iPhone and iPad, so the app's name keeps its room.
                                #if os(iOS)
                                Text("\(group.sessions.count)")
                                    .font(SumType.micro.weight(.medium).monospacedDigit())
                                    .fixedSize()
                                    .accessibilityLabel(visits)
                                #else
                                Text(visits)
                                    .font(SumType.micro.weight(.medium))
                                #endif
                                Image(systemName: "chevron.down")
                                    .font(SumType.micro.weight(.bold))
                                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                            .foregroundStyle(.secondary)
                        }
                        Text(group.subtitle)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(DurationFormatting.compact(group.totalDuration))
                            .font(SumType.numeric)
                        Text(primaryCat?.name ?? "Browsing")
                            .font(SumType.caption)
                            .foregroundStyle(Color(hex: primaryCat?.colorHex ?? "#808080"))
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.sumRow)
            .padding(.horizontal, -6)
            .contextMenu { notWatchingButton(group.sessions) }

            if isExpanded {
                BrowserWebsiteTimelineDropdown(
                    visits: group.chronological,
                    categoryMap: categoryMap,
                    showDate: false,
                    onSelectVisit: { rec in onInspect(rec.id) }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - Span and filters

/// How much the timeline shows: one day, or a week or month with a lane per day.
enum TimelineSpan: String, CaseIterable, Identifiable, Sendable {
    case day, week, month

    var id: Self { self }

    var title: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }

    /// The button that comes back to the present.
    var currentTitle: String {
        switch self {
        case .day: return "Today"
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        }
    }

    /// Days shown: one, or the 7 or 30 days ending on the chosen day, so the present is never a mostly empty week.
    var days: Int {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        }
    }

    func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let start = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        return DateInterval(start: start, end: end)
    }
}

/// The devices the timeline shows.
private enum TimelineDeviceFilter: String, CaseIterable, Identifiable, Sendable {
    case all, mac, iPhone, iPad

    var id: Self { self }

    init(_ kind: DeviceKind) {
        self = TimelineDeviceFilter(rawValue: kind.rawValue) ?? .all
    }

    /// Nil for all devices.
    var kind: DeviceKind? { DeviceKind(rawValue: rawValue) }

    var title: String { kind?.displayName ?? "All devices" }

    func allows(_ device: DeviceKind) -> Bool { kind.map { $0 == device } ?? true }
}

/// Blocks too short to matter, hidden to calm a busy timeline.
private enum ShortBlockFilter: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case underMinute = 60
    case underFiveMinutes = 300

    var id: Self { self }

    var title: String {
        switch self {
        case .off: return "Show all blocks"
        case .underMinute: return "Hide under 1 min"
        case .underFiveMinutes: return "Hide under 5 min"
        }
    }

    var seconds: TimeInterval { TimeInterval(rawValue) }
}

// MARK: - Timeline data (built off the main thread)

private struct LoadKey: Equatable, Sendable {
    var source: TimelineSource
    var span: TimelineSpan
    /// The span's first day.
    var start: Date
    var device: TimelineDeviceFilter
    var kinds: KindFilter
    var categories: [CategoryDescriptor]
    /// `SumStore.lastMutationAt` when it was asked for: the data is at least this fresh.
    var mutation: Date

    /// The same span, devices and kinds: only the sessions under them changed.
    func showsSame(as other: LoadKey) -> Bool {
        source == other.source && span == other.span && start == other.start && device == other.device
            && kinds == other.kinds && categories == other.categories
    }

    var interval: DateInterval {
        let end = Calendar.current.date(byAdding: .day, value: span.days, to: start) ?? start.addingTimeInterval(Double(span.days) * 86_400)
        return DateInterval(start: start, end: end)
    }
}

/// What the Timeline shows, for how the next thing comes in.
private struct ShownKey: Equatable {
    var source: TimelineSource
    var span: TimelineSpan
    var start: Date

    func change(to new: ShownKey) -> Arrival? {
        if source != new.source { return new.source == .entries ? .forward : .back }
        if span != new.span { return new.span.days < span.days ? .closer : .wider }
        return new.start > start ? .forward : new.start < start ? .back : nil
    }
}

/// A span's Activity lanes or its Entries.
private enum TimelineContent: Sendable {
    case activity(TimelineData)
    case entries(EntriesData)
}

/// The last few spans worked out, kept across visits to the tab: the one shown, the one before it (got ready
/// in the background) and a couple more. Each is shown again while the log says its days haven't changed.
@MainActor
private enum TimelineCache {
    static let limit = 4
    private static var entries: [(key: LoadKey, content: TimelineContent)] = []
    /// The span the page showed last.
    private(set) static var latest: (key: LoadKey, content: TimelineContent)?

    static func lookup(_ key: LoadKey) -> (key: LoadKey, content: TimelineContent)? {
        entries.first { $0.key.showsSame(as: key) }
    }

    static func store(_ key: LoadKey, _ content: TimelineContent, isShown: Bool = true) {
        entries.removeAll { $0.key.showsSame(as: key) }
        entries.insert((key, content), at: isShown ? 0 : min(1, entries.count))
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        if isShown { latest = (key, content) }
    }
}

private enum LogRowItem: Identifiable, Sendable {
    struct BrowserGroup: Sendable {
        let id: String
        let browserName: String
        let bundleID: String
        let deviceKind: DeviceKind
        let deviceName: String
        let sessions: [ActivityRecord]
        let chronological: [ActivityRecord]
        let start: Date
        let end: Date
        let totalDuration: TimeInterval
        let primaryCatID: String
        let subtitle: String
    }

    case single(ActivityRecord)
    case browserGroup(BrowserGroup)

    var id: String {
        switch self {
        case .single(let s): return "s-\(s.id)"
        case .browserGroup(let g): return "b-\(g.id)"
        }
    }
}

private struct TimelineData: Sendable {
    static let appLaneLimit = 8
    /// Across a week or month, the apps with a colour of their own; the rest are Other.
    static let topAppLimit = 6
    static let otherGroup = "other"

    let span: TimelineSpan
    let interval: DateInterval
    /// The devices with time in the span, whatever the device filter.
    let devicesWithData: [DeviceKind]
    /// One day only: newest first, at least a second long, on the devices shown.
    let sessions: [ActivityRecord]
    /// One day only: precomputed grouped browser/single rows built off the main thread.
    let logRows: [LogRowItem]
    let snapshot: AnalyticsSnapshot
    /// One day only: work blocks, joined into bands. A week or month keeps them per lane.
    let workBlocks: [DateInterval]
    /// From the first activity to the last, on `axisDay`; nil when nothing happened.
    let activity: DateInterval?
    /// The day the hour axis spans: the day itself, or the reference day every lane of a week or month is drawn on.
    let axisDay: DateInterval
    /// Every app and site of the span, by `appKey`.
    let apps: [String: TimelineApp]
    /// One day: a lane per device, its sessions joined into runs of one kind. A week or month: a lane per day.
    let kindLanes: [TimelineLane]
    /// One day: a lane for each top app or site. A week or month: a lane per day, its runs by app.
    let appLanes: [TimelineLane]
    /// A week or month: the apps coloured in Apps, most time first.
    let topApps: [String]

    var isMultiDay: Bool { span != .day }
    var hasData: Bool { !devicesWithData.isEmpty }

    init(
        records: [ActivityRecord],
        span: TimelineSpan,
        interval: DateInterval,
        device: DeviceKind?,
        kinds: KindFilter,
        categories: [CategoryDescriptor],
        calendar: Calendar = .current
    ) {
        self.span = span
        self.interval = interval
        let valid = records.filter { $0.duration >= 1 && $0.endDate > interval.start && $0.startDate < interval.end }
        devicesWithData = DeviceKind.allCases.filter { kind in valid.contains { $0.deviceKind == kind } }
        let onDevice = device.map { kind in valid.filter { $0.deviceKind == kind } } ?? valid
        let sortedSessions = span == .day ? onDevice.sorted { $0.startDate > $1.startDate } : []
        sessions = sortedSessions
        logRows = span == .day ? Self.buildLogRows(from: sortedSessions) : []
        snapshot = AnalyticsEngine.compute(
            // Every device's: what the others did tells what this one's time was beside.
            records: valid,
            categories: categories,
            filter: AnalyticsFilter(dateInterval: interval, deviceKinds: device.map { [$0] } ?? []),
            goals: FocusGoalStore.saved,
            calendar: calendar
        )
        let clamped = snapshot.filteredRecords
        // The band shows the timer's entries whole: the engine's records keep only what apps leave of them.
        let blocks = IntervalMath.merged(onDevice.compactMap { record -> DateInterval? in
            guard record.isWorkBlock else { return nil }
            let start = max(record.startDate, interval.start)
            let end = min(record.endDate, interval.end)
            return end.timeIntervalSince(start) >= 1 ? DateInterval(start: start, end: end) : nil
        }, tolerance: 60)

        // The focus timer's own record is the work block band, not time spent in an app.
        let keyed = clamped.filter { !($0.source == .focusTimer && $0.isWorkBlock) }.map { (key: Self.appKey($0), record: $0) }
        let apps = Dictionary(grouping: keyed, by: \.key).mapValues { TimelineApp($0.map(\.record)) }
        self.apps = apps

        let kindOf = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        func kind(_ record: ActivityRecord) -> CategoryKind { kindOf[record.categoryID] ?? .neutral }
        // The kinds filter hides time before runs are joined, so hidden time neither joins nor splits them.
        let shown = keyed.filter { kinds.includes(kind($0.record)) }
        var appTotals: [String: TimeInterval] = [:]
        for (key, record) in shown { appTotals[key, default: 0] += record.duration }
        let ranked = appTotals.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)

        if span == .day {
            axisDay = interval
            workBlocks = blocks
            activity = clamped.first.map { DateInterval(start: $0.startDate, end: clamped.map(\.endDate).max() ?? $0.endDate) }
            topApps = []

            let kindRuns = TimelineRuns.merge(shown.map { key, r in
                TimelineRuns.Session(
                    lane: r.deviceID, group: kind(r).rawValue,
                    label: key, device: r.deviceKind, start: r.startDate, end: r.endDate
                )
            })
            // One lane per device, so a Mac mini and a MacBook Pro each get their own.
            let devices = Dictionary(keyed.map { ($0.record.deviceID, $0.record) }, uniquingKeysWith: { first, _ in first })
            let runsByDevice = Dictionary(grouping: kindRuns, by: \.lane)
            kindLanes = devices
                .map { id, record in TimelineLane(id: id, device: record.deviceKind, name: record.deviceName, runs: runsByDevice[id] ?? []) }
                .sorted(by: TimelineLane.deviceOrder)

            let top = Array(ranked.prefix(Self.appLaneLimit))
            let topSet = Set(top)
            let appRuns = Dictionary(grouping: TimelineRuns.merge(shown.filter { topSet.contains($0.key) }.map { key, r in
                TimelineRuns.Session(lane: key, group: key, label: r.categoryID, device: r.deviceKind, start: r.startDate, end: r.endDate)
            }), by: \.lane)
            appLanes = top.map { TimelineLane(id: $0, app: apps[$0], runs: appRuns[$0] ?? []) }
        } else {
            // Each day's part of every session, moved onto one reference day so all lanes share the hours.
            let days = TimelineDays(covering: interval, calendar: calendar)
            axisDay = days.reference
            workBlocks = []
            let top = Array(ranked.prefix(Self.topAppLimit))
            topApps = top
            let topSet = Set(top)
            var kindSessions: [TimelineRuns.Session] = []
            var appSessions: [TimelineRuns.Session] = []
            var earliest: Date?
            var latest: Date?
            for (key, record) in keyed {
                let isShown = kinds.includes(kind(record))
                let group = kind(record).rawValue
                days.forEachPart(from: record.startDate, to: record.endDate) { day, start, end in
                    earliest = min(earliest ?? start, start)
                    latest = max(latest ?? end, end)
                    guard isShown, end > start else { return }
                    let lane = Self.dayLane(day)
                    kindSessions.append(.init(lane: lane, group: group, label: key, device: record.deviceKind, start: start, end: end))
                    appSessions.append(.init(lane: lane, group: topSet.contains(key) ? key : Self.otherGroup, label: key, device: record.deviceKind, start: start, end: end))
                }
            }
            activity = earliest.map { DateInterval(start: $0, end: max($0, latest ?? $0)) }

            var blocksByDay: [Int: [DateInterval]] = [:]
            for block in blocks {
                days.forEachPart(from: block.start, to: block.end) { day, start, end in
                    blocksByDay[day, default: []].append(DateInterval(start: start, end: max(start, end)))
                }
            }
            let kindRuns = Dictionary(grouping: TimelineRuns.merge(kindSessions), by: \.lane)
            let appRuns = Dictionary(grouping: TimelineRuns.merge(appSessions), by: \.lane)
            kindLanes = (0..<days.count).map { day in
                TimelineLane(id: Self.dayLane(day), day: days.starts[day], runs: kindRuns[Self.dayLane(day)] ?? [], workBlocks: blocksByDay[day] ?? [])
            }
            appLanes = (0..<days.count).map { day in
                TimelineLane(id: Self.dayLane(day), day: days.starts[day], runs: appRuns[Self.dayLane(day)] ?? [], workBlocks: blocksByDay[day] ?? [])
            }
        }
    }

    static func dayLane(_ day: Int) -> String { "day-\(day)" }

    /// Sites get lanes of their own, apart from the browser they were open in.
    static func site(_ record: ActivityRecord) -> String? {
        guard BrowserClassifier.isBrowser(bundleID: record.bundleID, appName: record.appName),
              let domain = record.domain?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !domain.isEmpty else { return nil }
        return domain
    }

    static func appKey(_ record: ActivityRecord) -> String {
        site(record).map { "web:\($0)" } ?? "app:\(record.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    /// Groups consecutive browser sessions (same browser + same device within 5 min gap) off the main thread.
    static func buildLogRows(from pastSessions: [ActivityRecord]) -> [LogRowItem] {
        // Past sessions are sorted descending (newest first)
        var rows: [LogRowItem] = []
        rows.reserveCapacity(pastSessions.count)
        var idx = 0
        while idx < pastSessions.count {
            let current = pastSessions[idx]
            if BrowserClassifier.isBrowser(bundleID: current.bundleID, appName: current.appName) {
                var group: [ActivityRecord] = [current]
                var cursor = idx + 1
                let currentName = current.appName.lowercased()
                while cursor < pastSessions.count {
                    let older = pastSessions[cursor]
                    let newestInPrev = group.last!
                    let sameBrowser = older.appName.lowercased() == currentName
                        && older.deviceID == current.deviceID
                    let gap = newestInPrev.startDate.timeIntervalSince(older.endDate)
                    if sameBrowser && gap <= 300 {
                        group.append(older)
                        cursor += 1
                    } else {
                        break
                    }
                }
                rows.append(
                    .browserGroup(
                        makeBrowserGroup(
                            id: current.id,
                            browserName: current.appName,
                            bundleID: current.bundleID,
                            deviceKind: current.deviceKind,
                            deviceName: current.deviceName,
                            sessions: group
                        )
                    )
                )
                idx = cursor
            } else {
                rows.append(.single(current))
                idx += 1
            }
        }
        return rows
    }

    static func makeBrowserGroup(
        id: String,
        browserName: String,
        bundleID: String,
        deviceKind: DeviceKind,
        deviceName: String,
        sessions: [ActivityRecord]
    ) -> LogRowItem.BrowserGroup {
        let chronological = sessions.sorted { $0.startDate < $1.startDate }
        let start = chronological.first?.startDate ?? Date()
        let end = chronological.last?.endDate ?? Date()
        var totalDuration: TimeInterval = 0
        var catDurations: [String: TimeInterval] = [:]
        var domainSet: Set<String> = []
        for s in sessions {
            totalDuration += s.duration
            catDurations[s.categoryID, default: 0] += s.duration
            if let domain = s.domain?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !domain.isEmpty {
                domainSet.insert(domain)
            }
        }
        let primaryCatID = catDurations.max(by: { $0.value < $1.value })?.key ?? DefaultCatalog.researchID
        let uniqueDomains = domainSet.sorted()
        let subtitle: String
        if uniqueDomains.isEmpty {
            subtitle = "\(sessions.count) browsing segment\(sessions.count == 1 ? "" : "s") · \(deviceName)"
        } else {
            let preview = uniqueDomains.prefix(3).joined(separator: ", ")
            let more = uniqueDomains.count > 3 ? " +\(uniqueDomains.count - 3)" : ""
            subtitle = "\(uniqueDomains.count) site\(uniqueDomains.count == 1 ? "" : "s"): \(preview)\(more)"
        }
        return LogRowItem.BrowserGroup(
            id: id,
            browserName: browserName,
            bundleID: bundleID,
            deviceKind: deviceKind,
            deviceName: deviceName,
            sessions: sessions,
            chronological: chronological,
            start: start,
            end: end,
            totalDuration: totalDuration,
            primaryCatID: primaryCatID,
            subtitle: subtitle
        )
    }

    /// Removes the live Mac session from precomputed log rows without regrouping the entire day.
    static func excludingLiveSession(_ liveID: String?, from rows: [LogRowItem]) -> (rows: [LogRowItem], removedCount: Int) {
        guard let liveID else { return (rows, 0) }
        for (index, row) in rows.enumerated() {
            switch row {
            case .single(let session):
                if session.id == liveID {
                    var copy = rows
                    copy.remove(at: index)
                    return (copy, 1)
                }
            case .browserGroup(let group):
                if let match = group.sessions.firstIndex(where: { $0.id == liveID }) {
                    var copy = rows
                    var remaining = group.sessions
                    remaining.remove(at: match)
                    if remaining.isEmpty {
                        copy.remove(at: index)
                    } else {
                        copy[index] = .browserGroup(
                            makeBrowserGroup(
                                id: group.id,
                                browserName: group.browserName,
                                bundleID: group.bundleID,
                                deviceKind: group.deviceKind,
                                deviceName: group.deviceName,
                                sessions: remaining
                            )
                        )
                    }
                    return (copy, 1)
                }
            }
        }
        return (rows, 0)
    }
}

/// An app or website, as the timeline names it.
private struct TimelineApp: Sendable {
    let name: String
    let bundleID: String
    let domain: String?
    let total: TimeInterval
    /// The category it spent the most time in.
    let categoryID: String

    /// From the sessions of one app or site.
    init(_ records: [ActivityRecord]) {
        var byCategory: [String: TimeInterval] = [:]
        for r in records { byCategory[r.categoryID, default: 0] += r.duration }
        let latest = records.max { $0.endDate < $1.endDate }
        domain = latest.flatMap(TimelineData.site)
        name = domain ?? latest?.appName ?? ""
        bundleID = latest?.bundleID ?? ""
        total = byCategory.values.reduce(0, +)
        categoryID = byCategory.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? DefaultCatalog.uncategorizedID
    }

    /// Its icon or favicon, else its category's symbol.
    @MainActor func icon(size: CGFloat, categories: [String: CategoryDescriptor]) -> ActivityIconView {
        let category = categories[categoryID]
        return ActivityIconView(
            appName: name,
            bundleID: bundleID,
            domain: domain,
            isWebsite: domain != nil,
            fallbackSymbol: category?.symbol ?? "app.fill",
            fallbackColor: Color(hex: category?.colorHex ?? "#808080"),
            size: size
        )
    }
}

/// One row of the timeline: a device in Kinds, an app or site in Apps, or a day of a week or month.
private struct TimelineLane: Sendable, Identifiable {
    let id: String
    var device: DeviceKind?
    /// The device's own name, e.g. "Mac mini", on a device lane.
    var name: String?
    var app: TimelineApp?
    /// The start of the day, on a day lane.
    var day: Date?
    var runs: [TimelineRun]
    /// A day lane's work blocks, on the reference day.
    var workBlocks: [DateInterval] = []

    /// Macs, then iPhones, then iPads; by name within each.
    static func deviceOrder(_ a: TimelineLane, _ b: TimelineLane) -> Bool {
        (a.device?.sortOrder ?? 0, a.name ?? "") < (b.device?.sortOrder ?? 0, b.name ?? "")
    }
}

private enum TimelineGrouping: String, CaseIterable, Identifiable {
    case kinds, apps
    var id: Self { self }
    var title: String { self == .kinds ? "Kinds" : "Apps" }
}

// MARK: - Multi-Device Timeline

/// The hours on one axis, zoomed to when things happened. One day: in Kinds a lane per device, its
/// sessions joined into blocks of one kind; in Apps a lane per top app or site. A week or month: a lane
/// per day, its blocks coloured by kind or by app. Hover (or touch and hold on iPhone) to light up one
/// block and see what it was; everything else dims.
private struct SwimlaneChart: View {
    let data: TimelineData
    let live: ActivityRecord?
    let categoryMap: [String: CategoryDescriptor]
    /// The span shown holds the present moment.
    let showsNow: Bool
    @Binding var device: TimelineDeviceFilter
    @Binding var kinds: KindFilter
    @Binding var shortBlocks: ShortBlockFilter
    let onOpenDay: (Date) -> Void

    @AppStorage("timelineGrouping") private var grouping: TimelineGrouping = .kinds
    @Environment(\.onScreen) private var onScreen
    private var isOnScreen: Bool { onScreen.isVisible }
    @State private var hoveredID: String?
    /// Where a finger is on the plot, on screens without a pointer.
    @State private var touch: CGPoint?

    private let axisHeight: CGFloat = 20

    private var laneGap: CGFloat { data.span == .month ? 4 : 8 }

    private var barHeight: CGFloat {
        switch data.span {
        case .day: return grouping == .kinds ? 28 : 22
        case .week: return 22
        case .month: return 14
        }
    }

    private var radius: CGFloat {
        switch data.span {
        case .day: return grouping == .kinds ? 6 : 5
        case .week: return 5
        case .month: return 4
        }
    }

    var body: some View {
        SumCard {
            // The live block and the now line move every 30 s, only while the window can be seen and now is shown.
            SwiftUI.TimelineView(.periodic(from: .now, by: isOnScreen && showsNow ? 30 : 3600)) { context in
                content(now: context.date)
            }
        }
        .onChange(of: grouping) { hoveredID = nil }
        .onChange(of: data.span) { hoveredID = nil }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: hoveredID) { _, new in new != nil }
        #endif
    }

    private func content(now: Date) -> some View {
        let lanes = lanes(now: now)
        let window = window(lanes, now: now)
        let lanesHeight = CGFloat(max(lanes.count, 1)) * (barHeight + laneGap) - laneGap
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    SectionEyebrow("Multi-Device Timeline", trailing: rangeText(window))
                    SectionEyebrow("Multi-Device Timeline")
                }
                CapsulePicker("Group by", options: TimelineGrouping.allCases, selection: $grouping) { $0.title }
                filterButton
            }
            GeometryReader { geo in
                plot(lanes, layout: layout(window, width: geo.size.width), now: now, size: geo.size, lanesHeight: lanesHeight)
            }
            .frame(height: lanesHeight + axisHeight)
            legend(lanes, window: window)
        }
        .animation(SumMotion.smooth, value: grouping)
    }

    // MARK: Filters

    private var activeFilters: Int {
        (device == .all ? 0 : 1) + (kinds == .all ? 0 : 1) + (shortBlocks == .off ? 0 : 1)
    }

    /// Devices, kinds and short blocks in one popover; it stays open so several can be set at once.
    private var filterButton: some View {
        let active = activeFilters
        // Only devices with time here, and the one picked even if it has none.
        let devices = DeviceKind.allCases.filter { data.devicesWithData.contains($0) || device.kind == $0 }
        return OptionButton(
            title: active == 0 ? "Filter" : "Filter · \(active)",
            symbol: active == 0 ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill",
            isActive: active > 0,
            help: "Filter the timeline"
        ) { _ in
            OptionHeading("Devices")
            OptionRow(title: TimelineDeviceFilter.all.title, isOn: device == .all) { choose { device = .all } }
            ForEach(devices) { kind in
                OptionRow(title: kind.displayName, isOn: device.kind == kind) { choose { device = TimelineDeviceFilter(kind) } }
            }
            Divider().padding(.vertical, 6)
            OptionHeading("Kinds")
            ForEach(KindFilter.allCases) { filter in
                OptionRow(title: filter.title, detail: filter.detail, isOn: kinds == filter) { choose { kinds = filter } }
            }
            Divider().padding(.vertical, 6)
            OptionHeading("Short blocks")
            ForEach(ShortBlockFilter.allCases) { option in
                OptionRow(title: option.title, isOn: shortBlocks == option) { choose { shortBlocks = option } }
            }
            if active > 0 {
                Divider().padding(.vertical, 6)
                OptionRow(title: "Clear filters", isOn: false) {
                    choose {
                        device = .all
                        kinds = .all
                        shortBlocks = .off
                    }
                }
            }
        }
    }

    private func choose(_ change: () -> Void) {
        hoveredID = nil
        withAnimation(SumMotion.snappy, change)
    }

    // MARK: Data

    /// The lanes to draw, with the session being tracked right now running up to `now`, and blocks under the
    /// shortest length shown left out.
    private func lanes(now: Date) -> [TimelineLane] {
        var lanes = grouping == .kinds ? data.kindLanes : data.appLanes
        if let live, now > live.startDate, kinds.includes(kind(live.categoryID)) {
            lanes = data.isMultiDay ? withLiveDay(lanes, live: live, now: now) : withLive(lanes, live: live, now: now)
        }
        let shortest = shortBlocks.seconds
        if shortest > 0 {
            for index in lanes.indices { lanes[index].runs.removeAll { $0.duration < shortest } }
        }
        return lanes
    }

    private func withLive(_ lanes: [TimelineLane], live: ActivityRecord, now: Date) -> [TimelineLane] {
        var lanes = lanes
        let byKind = grouping == .kinds
        let app = TimelineData.appKey(live)
        let session = TimelineRuns.Session(
            lane: byKind ? live.deviceID : app,
            group: byKind ? kind(live.categoryID).rawValue : app,
            label: byKind ? app : live.categoryID,
            device: live.deviceKind,
            start: live.startDate,
            end: now
        )
        if let i = lanes.firstIndex(where: { $0.id == session.lane }) {
            lanes[i].runs = TimelineRuns.extend(lanes[i].runs, with: session)
        } else if byKind {
            lanes.append(TimelineLane(id: session.lane, device: live.deviceKind, name: live.deviceName, runs: TimelineRuns.extend([], with: session)))
            lanes.sort(by: TimelineLane.deviceOrder)
        } else if lanes.count < TimelineData.appLaneLimit {
            lanes.append(TimelineLane(id: app, app: TimelineApp([live]), runs: TimelineRuns.extend([], with: session)))
        }
        return lanes
    }

    /// A week or month: the live session goes on today's lane, moved onto the axis day.
    private func withLiveDay(_ lanes: [TimelineLane], live: ActivityRecord, now: Date) -> [TimelineLane] {
        var lanes = lanes
        let calendar = Calendar.current
        guard let index = lanes.firstIndex(where: { $0.day.map { calendar.isDate($0, inSameDayAs: now) } ?? false }),
              let today = lanes[index].day else { return lanes }
        let app = TimelineData.appKey(live)
        let session = TimelineRuns.Session(
            lane: lanes[index].id,
            group: grouping == .kinds ? kind(live.categoryID).rawValue : (data.topApps.contains(app) ? app : TimelineData.otherGroup),
            label: app,
            device: live.deviceKind,
            start: onAxis(max(live.startDate, today)),
            end: onAxis(now)
        )
        lanes[index].runs = TimelineRuns.extend(lanes[index].runs, with: session)
        return lanes
    }

    /// A moment of a week or month at the same clock time on the axis day.
    private func onAxis(_ date: Date) -> Date {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        let seconds = Double((parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0))
        return data.axisDay.start.addingTimeInterval(min(seconds, data.axisDay.duration))
    }

    /// The hours to show: the activity, the live block and, for today, now.
    private func window(_ lanes: [TimelineLane], now: Date) -> DateInterval {
        let bounds = data.axisDay
        var dates = lanes.flatMap { $0.runs.flatMap { [$0.start, $0.end] } }
        if let activity = data.activity { dates += [activity.start, activity.end] }
        if data.isMultiDay {
            if dates.isEmpty { dates.append(bounds.start.addingTimeInterval(9 * 3600)) }
        } else if showsNow || dates.isEmpty {
            dates.append(now)
        }
        let clamped = dates.map { min(max($0, bounds.start), bounds.end) }
        return TimelineAxis.window(
            activity: DateInterval(start: clamped.min() ?? bounds.start, end: clamped.max() ?? bounds.start),
            day: bounds
        )
    }

    private func layout(_ window: DateInterval, width: CGFloat) -> PlotLayout {
        let labelWidth: CGFloat = data.isMultiDay ? 50 : min(124, width * 0.3)
        return PlotLayout(
            window: window,
            plotX: labelWidth + 8,
            plotWidth: max(1, width - labelWidth - 8),
            pitch: barHeight + laneGap,
            barHeight: barHeight
        )
    }

    private func kind(_ categoryID: String) -> CategoryKind {
        categoryMap[categoryID]?.kind ?? .neutral
    }

    /// Kinds lanes (devices or days) are coloured by kind; a day's apps by app; an app's lane by its category.
    private var colorsByApp: Bool { data.isMultiDay && grouping == .apps }

    private func kind(of run: TimelineRun, in lane: TimelineLane) -> CategoryKind {
        if colorsByApp { return kind(data.apps[run.group]?.categoryID ?? "") }
        return lane.app == nil ? CategoryKind(rawValue: run.group) ?? .neutral : kind(run.main ?? "")
    }

    private func color(_ run: TimelineRun, in lane: TimelineLane) -> Color {
        if colorsByApp { return appColor(run.group) }
        return lane.app == nil ? kind(of: run, in: lane).tintColor : Color(hex: categoryMap[run.main ?? ""]?.colorHex ?? "#808080")
    }

    /// A top app's own colour, in the order of time spent; grey for the rest.
    private func appColor(_ key: String) -> Color {
        data.topApps.firstIndex(of: key).map { ChartPalette.app(rank: $0) } ?? ChartPalette.other
    }

    private func rangeText(_ window: DateInterval) -> String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        return "\(window.start.formatted(style)) – \(window.end.formatted(style))"
    }

    private func isToday(_ lane: TimelineLane) -> Bool {
        lane.day.map { Calendar.current.isDateInToday($0) } ?? false
    }

    // MARK: Drawing

    private func plot(_ lanes: [TimelineLane], layout: PlotLayout, now: Date, size: CGSize, lanesHeight: CGFloat) -> some View {
        let ticks = TimelineAxis.ticks(in: layout.window, width: layout.plotWidth)
        let isEmpty = lanes.allSatisfy(\.runs.isEmpty)
        return ZStack(alignment: .topLeading) {
            backdrop(lanes, ticks: ticks, layout: layout, lanesHeight: lanesHeight)
            ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                laneRow(lane, index: index, layout: layout)
            }
            if showsNow {
                nowLine(lanes, layout: layout, now: now, lanesHeight: lanesHeight)
            }
            ForEach(ticks, id: \.self) { tick in
                Text(tick, format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 32)
                    .offset(x: min(layout.x(tick) - 16, size.width - 24), y: lanesHeight + 6)
            }
            if isEmpty && (activeFilters > 0 || data.isMultiDay) {
                Text(activeFilters > 0 ? "Nothing for these filters" : "Nothing tracked")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: layout.plotWidth, height: lanesHeight)
                    .offset(x: layout.plotX)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .pointerTip(isShown: hovered(in: lanes) != nil, touch: touch, onMove: { location in
            hover(location.flatMap { run(at: $0, in: lanes, layout: layout) })
        }) {
            if let hit = hovered(in: lanes) {
                RunTooltip(
                    run: hit.run,
                    lane: lanes[hit.index],
                    isLive: live != nil && showsNow && (data.isMultiDay ? isToday(lanes[hit.index]) && hit.run.end >= onAxis(now) : hit.run.end >= now),
                    apps: data.apps,
                    categoryMap: categoryMap,
                    appColor: colorsByApp ? appColor(hit.run.group) : nil
                )
            }
        }
        #if os(iOS)
        .onTapGesture { location in
            let hit = run(at: location, in: lanes, layout: layout)
            touch = hit?.id == hoveredID ? nil : location
            hover(hit?.id == hoveredID ? nil : hit)
        }
        .chartHold { location in
            touch = location
            hover(location.flatMap { run(at: $0, in: lanes, layout: layout) })
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline, \(rangeText(layout.window))")
        .accessibilityChildren {
            ForEach(lanes) { lane in Text(summary(lane)) }
        }
    }

    /// The dashed now line: across every lane of today, or on today's lane of a week or month.
    @ViewBuilder
    private func nowLine(_ lanes: [TimelineLane], layout: PlotLayout, now: Date, lanesHeight: CGFloat) -> some View {
        let stroke = StrokeStyle(lineWidth: 1, dash: [3, 3])
        if !data.isMultiDay, layout.window.contains(now) {
            let x = layout.x(now)
            Path { path in
                path.move(to: CGPoint(x: x, y: -6))
                path.addLine(to: CGPoint(x: x, y: lanesHeight + 4))
            }
            .stroke(SumTheme.positive.opacity(0.8), style: stroke)
        } else if data.isMultiDay, let index = lanes.firstIndex(where: isToday), layout.window.contains(onAxis(now)) {
            let x = layout.x(onAxis(now))
            let y = layout.y(index)
            Path { path in
                path.move(to: CGPoint(x: x, y: y - 3))
                path.addLine(to: CGPoint(x: x, y: y + barHeight + 3))
            }
            .stroke(SumTheme.positive.opacity(0.8), style: stroke)
        }
    }

    /// Hour grid and work blocks, behind the lanes: one band across every lane for a day, a band on each
    /// day's own lane for a week or month.
    private func backdrop(_ lanes: [TimelineLane], ticks: [Date], layout: PlotLayout, lanesHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for tick in ticks {
                    path.move(to: CGPoint(x: layout.x(tick), y: -4))
                    path.addLine(to: CGPoint(x: layout.x(tick), y: lanesHeight + 4))
                }
            }
            .stroke(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            ForEach(data.workBlocks, id: \.start) { block in
                let span = layout.span(block.start, block.end)
                RoundedRectangle.sum(4)
                    .fill(CategoryKind.work.tintColor.opacity(0.08))
                    .frame(width: span.width, height: lanesHeight + 8)
                    .offset(x: span.x, y: -4)
            }
            if data.isMultiDay {
                ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                    ForEach(lane.workBlocks, id: \.start) { block in
                        let span = layout.span(block.start, block.end)
                        RoundedRectangle.sum(radius)
                            .fill(CategoryKind.work.tintColor.opacity(0.1))
                            .frame(width: span.width, height: barHeight + 4)
                            .offset(x: span.x, y: layout.y(index) - 2)
                    }
                }
            }
        }
    }

    /// A lane's label, its faint track and its blocks.
    private func laneRow(_ lane: TimelineLane, index: Int, layout: PlotLayout) -> some View {
        let y = layout.y(index)
        return ZStack(alignment: .topLeading) {
            laneLabel(lane)
                .frame(width: layout.plotX - 8, height: barHeight, alignment: .leading)
                .offset(y: y)
            RoundedRectangle.sum(radius)
                .fill(Color.primary.opacity(0.04))
                .frame(width: layout.plotWidth, height: barHeight)
                .offset(x: layout.plotX, y: y)
            ForEach(lane.runs) { run in
                let frame = layout.frame(run, lane: index)
                RoundedRectangle.sum(radius)
                    .fill(color(run, in: lane))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(hoveredID == nil || hoveredID == run.id ? 1 : 0.28)
            }
        }
    }

    @ViewBuilder
    private func laneLabel(_ lane: TimelineLane) -> some View {
        if let app = lane.app {
            HStack(spacing: 6) {
                app.icon(size: 16, categories: categoryMap)
                Text(app.name).lineLimit(1)
            }
            .font(SumType.caption.weight(.medium))
        } else if let device = lane.device {
            HStack(spacing: 6) {
                Image(systemName: device.symbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(lane.name ?? device.displayName).lineLimit(1)
            }
            .font(SumType.caption.weight(.medium))
        } else if let day = lane.day {
            // A day of a week or month: pick it to see that day on its own.
            let today = isToday(lane)
            Button {
                onOpenDay(day)
            } label: {
                Text(day, format: .dateTime.weekday(.abbreviated).day())
                    .font(SumType.caption.weight(today ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(today ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sumPress)
            .help("Show \(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
        }
    }

    /// The kinds (or, for a week or month in Apps, the top apps) on screen, and the work block band when there is one.
    private func legend(_ lanes: [TimelineLane], window: DateInterval) -> some View {
        let hasWorkBlocks = data.isMultiDay
            ? lanes.contains { !$0.workBlocks.isEmpty }
            : data.workBlocks.contains { $0.intersects(window) }
        return FlowLayout(spacing: 12, lineSpacing: 6) {
            if colorsByApp {
                let shown = Set(lanes.flatMap { $0.runs.map(\.group) })
                ForEach(data.topApps.filter(shown.contains), id: \.self) { key in
                    HStack(spacing: 5) {
                        Circle().fill(appColor(key)).frame(width: 7, height: 7)
                        Text(data.apps[key]?.name ?? key)
                    }
                }
                if shown.contains(TimelineData.otherGroup) {
                    HStack(spacing: 5) {
                        Circle().fill(ChartPalette.other).frame(width: 7, height: 7)
                        Text("Other")
                    }
                }
            } else {
                let shown = Set(lanes.flatMap { lane in lane.runs.map { kind(of: $0, in: lane) } })
                ForEach(CategoryKind.allCases.filter(shown.contains)) { kind in
                    HStack(spacing: 5) {
                        Circle().fill(kind.tintColor).frame(width: 7, height: 7)
                        Text(kind.displayName)
                    }
                }
            }
            if hasWorkBlocks {
                HStack(spacing: 5) {
                    RoundedRectangle.sum(2)
                        .fill(CategoryKind.work.tintColor.opacity(0.2))
                        .frame(width: 12, height: 8)
                    Text("Work block")
                }
            }
        }
        .font(SumType.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func summary(_ lane: TimelineLane) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened)
        let blocks = lane.runs.map { run in
            let what = colorsByApp
                ? (data.apps[run.group]?.name ?? "Other")
                : (lane.app == nil ? kind(of: run, in: lane).displayName : DurationFormatting.compact(run.duration))
            return "\(what), \(run.start.formatted(style)) to \(run.end.formatted(style))"
        }
        let name = lane.app?.name ?? lane.name ?? lane.device?.displayName ?? lane.day?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? ""
        return "\(name): \(blocks.isEmpty ? "nothing" : blocks.joined(separator: "; "))"
    }

    // MARK: Hover

    private func hover(_ run: TimelineRun?) {
        guard run?.id != hoveredID else { return }
        hoveredID = run?.id
    }

    private func hovered(in lanes: [TimelineLane]) -> (index: Int, run: TimelineRun)? {
        guard let hoveredID else { return nil }
        for (index, lane) in lanes.enumerated() {
            if let run = lane.runs.first(where: { $0.id == hoveredID }) { return (index, run) }
        }
        return nil
    }

    /// The block under the pointer, or the nearest one within a few points on that lane, so even
    /// the shortest are easy to hit.
    private func run(at location: CGPoint, in lanes: [TimelineLane], layout: PlotLayout) -> TimelineRun? {
        let index = Int(((location.y + laneGap / 2) / layout.pitch).rounded(.down))
        guard location.x >= layout.plotX - 6, lanes.indices.contains(index) else { return nil }
        func distance(_ run: TimelineRun) -> CGFloat {
            let frame = layout.frame(run, lane: index)
            return location.x < frame.minX ? frame.minX - location.x : max(0, location.x - frame.maxX)
        }
        return lanes[index].runs
            .filter { distance($0) <= 6 }
            .min { (distance($0), $0.duration) < (distance($1), $1.duration) }
    }
}

/// Where things sit in the plot, in points.
struct PlotLayout {
    let window: DateInterval
    let plotX: CGFloat
    let plotWidth: CGFloat
    let pitch: CGFloat
    let barHeight: CGFloat

    func x(_ date: Date) -> CGFloat {
        plotX + plotWidth * CGFloat(date.timeIntervalSince(window.start) / max(window.duration, 1))
    }

    func y(_ lane: Int) -> CGFloat {
        CGFloat(lane) * pitch
    }

    /// From `start` to `end`, kept inside the plot and at least `minWidth` wide.
    func span(_ start: Date, _ end: Date, minWidth: CGFloat = 0) -> (x: CGFloat, width: CGFloat) {
        let maxX = plotX + plotWidth
        let low = min(max(x(start), plotX), maxX)
        let width = max(min(max(x(end), plotX), maxX) - low, minWidth)
        return (min(low, maxX - width), width)
    }

    /// A block, at least 3 pt wide so even the shortest still shows.
    func frame(_ run: TimelineRun, lane: Int) -> CGRect {
        let bar = span(run.start, run.end, minWidth: 3)
        return CGRect(x: bar.x, y: y(lane), width: bar.width, height: barHeight)
    }

}

/// What a block on the timeline was: its kind or app, device, day, time and length, and for a kind (or the
/// other apps of a day) the apps and sites inside it.
private struct RunTooltip: View {
    let run: TimelineRun
    let lane: TimelineLane
    let isLive: Bool
    let apps: [String: TimelineApp]
    let categoryMap: [String: CategoryDescriptor]
    /// A week or month in Apps: the block's app colour. Nil elsewhere.
    var appColor: Color?

    private var devices: String {
        run.devices.sorted { $0.sortOrder < $1.sortOrder }.map(\.displayName).joined(separator: ", ")
    }

    private var time: String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(run.start.formatted(style)) – \(isLive ? "now" : run.end.formatted(style))"
    }

    /// A week or month's block of one top app (not the other apps).
    private var dayApp: TimelineApp? {
        appColor == nil || run.group == TimelineData.otherGroup ? nil : apps[run.group]
    }

    /// Kinds, and the other apps of a day, list what was inside.
    private var listsParts: Bool {
        lane.app == nil && (appColor == nil || run.group == TimelineData.otherGroup)
    }

    var body: some View {
        TooltipCard {
            VStack(alignment: .leading, spacing: 6) {
                if let app = lane.app ?? dayApp {
                    let category = categoryMap[lane.app == nil ? app.categoryID : (run.main ?? app.categoryID)]
                    let color = Color(hex: category?.colorHex ?? "#808080")
                    HStack(spacing: 8) {
                        app.icon(size: 22, categories: categoryMap)
                        title(app.name)
                    }
                    Divider()
                    TooltipRow(color: color, label: "Category", value: category?.name ?? "Uncategorized")
                } else if let appColor {
                    HStack(spacing: 8) {
                        RoundedRectangle.sum(5)
                            .fill(appColor.opacity(0.5))
                            .frame(width: 22, height: 22)
                        title("Other apps")
                    }
                    Divider()
                } else {
                    let kind = CategoryKind(rawValue: run.group) ?? .neutral
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbolName)
                            .font(SumType.caption.weight(.semibold))
                            .foregroundStyle(kind.tintColor)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle.sum(5).fill(kind.tintColor.opacity(0.14)))
                        title(kind.displayName)
                    }
                    Divider()
                }
                if let day = lane.day {
                    TooltipRow(label: "Day", value: day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                }
                TooltipRow(label: "Time", value: time)
                TooltipRow(label: "Duration", value: DurationFormatting.compact(run.duration))
                if listsParts {
                    Divider()
                    ForEach(run.top(3), id: \.label) { part in
                        if let app = apps[part.label] {
                            HStack(spacing: 6) {
                                app.icon(size: 14, categories: categoryMap)
                                Text(app.name)
                                    .lineLimit(1)
                                    .frame(maxWidth: 160, alignment: .leading)
                                Spacer(minLength: 12)
                                Text(DurationFormatting.compact(part.seconds))
                                    .font(SumType.caption.weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 200)
        }
    }

    private func title(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(SumType.caption.weight(.semibold))
                .lineLimit(1)
            Text(devices)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: 200, alignment: .leading)
    }
}

// MARK: - Session Inspector & 1-Tap Rule Creator

private struct SessionInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var session: ActivitySessionModel
    let categories: [CategoryDescriptor]

    @State private var createRuleForFuture: Bool = false
    /// The category it had when the sheet opened: a different one was picked by hand.
    @State private var givenCategoryID: String?

    private var isEntertainment: Bool {
        let kind = categories.first { $0.id == session.categoryID }?.kind
        return (kind == .leisure || kind == .distraction) && session.categoryID != DefaultCatalog.breakID
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Session Details") {
                    LabeledContent("App", value: session.appName)
                    if !session.bundleID.isEmpty {
                        LabeledContent("Bundle ID", value: session.bundleID)
                    }
                    if let domain = session.domain, !domain.isEmpty {
                        LabeledContent("Domain", value: domain)
                    }
                    if let title = session.windowTitle, !title.isEmpty {
                        LabeledContent("Window", value: title)
                    }
                    LabeledContent("Device", value: "\(session.deviceName) (\(session.deviceKind.displayName))")
                    LabeledContent("Source", value: session.source.displayName)
                    LabeledContent("Duration", value: DurationFormatting.compact(session.duration))
                }

                Section("Categorization") {
                    Picker("Category", selection: $session.categoryID) {
                        ForEach(categories) { cat in
                            Label(cat.name, systemImage: cat.symbol)
                                .tag(cat.id)
                        }
                    }

                    Toggle("Always categorize \(session.domain ?? session.appName) this way", isOn: $createRuleForFuture)
                    Toggle("Mark as Focus Session", isOn: $session.isFocusSession)
                }

                if isEntertainment || session.notWatching == true {
                    Section {
                        Toggle("I wasn't watching", isOn: Binding(
                            get: { session.notWatching == true },
                            set: { session.notWatching = $0 ? true : nil }
                        ))
                    } footer: {
                        Text("Leaves it out of your focus score. It still counts as screen time.")
                    }
                }

                Section {
                    Button("Delete Session", role: .destructive) {
                        // Close first, then delete, so the sheet never shows a deleted session.
                        let doomed = session
                        dismiss()
                        afterFrame { SumStore.shared.emptySession(doomed) }
                    }
                }
            }
            .formStyle(.grouped)
            .hidesTouchScrollBars()
            .navigationTitle("Inspect Activity")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: session.categoryID)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        applyChanges()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { if givenCategoryID == nil { givenCategoryID = session.categoryID } }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 400)
        #endif
    }

    private func applyChanges() {
        session.updatedAt = Date()
        // A one-off pick stays whatever the rules say later; one made into a rule follows the rule.
        if createRuleForFuture {
            session.labelledByHand = nil
        } else if let givenCategoryID, givenCategoryID != session.categoryID {
            session.labelledByHand = true
        }
        if createRuleForFuture {
            let field: RuleMatchField
            let pattern: String
            let priority: Int
            if let domain = session.domain, !domain.isEmpty {
                field = .domain
                pattern = domain
                priority = 96
            } else if session.deviceKind == .mac && !session.bundleID.isEmpty && !session.bundleID.hasPrefix("manual.") {
                field = .bundleID
                pattern = session.bundleID
                priority = 82
            } else {
                field = .appName
                pattern = session.appName
                priority = 80
            }

            let rule = CategorizationRuleModel(
                descriptor: CategorizationRuleDescriptor(
                    name: "Always \(pattern)",
                    field: field,
                    matchType: .exact,
                    pattern: pattern,
                    categoryID: session.categoryID,
                    priority: priority
                )
            )
            modelContext.insert(rule)
            try? modelContext.save()
            // Re-labelling every session is slow: let the sheet close first.
            afterFrame { _ = SumStore.shared.recategorizeAllSessions() }
        } else {
            try? modelContext.save()
            SumStore.shared.notifyLocalChangeForSync(touching: [SumStore.span(session.startDate, session.endDate)])
        }
    }
}
