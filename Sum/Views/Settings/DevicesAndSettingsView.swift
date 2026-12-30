import SwiftData
import SwiftUI
import SumCore
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

public struct DevicesAndSettingsView: View {
    @Bindable public var state: DashboardState
    public let devices: [DeviceProfileModel]
    public let categories: [CategoryDescriptor]
    public let rules: [CategorizationRuleDescriptor]

    @State private var hubSync = HubSyncEngine.shared
    @State private var store = SumStore.shared
    @State private var focusGoalStore = FocusGoalStore.shared
    @State private var notificationSettings = NotificationSettingsStore.shared
    @State private var notificationManager = NotificationManager.shared
    @State private var googleCalendar = GoogleCalendarService.shared
    @State private var deviceNameDraft: String = DeviceIdentity.currentName
    @State private var statusBanner: String?
    /// Selected category in the two-pane layout (updates immediately on frame 0 for instant highlight & press feedback).
    @State private var selectedCategory: SettingsCategory = .focusGoal
    /// Category whose detail view is currently mounted (commits after a short settle tick when cold).
    @State private var renderedCategory: SettingsCategory = .focusGoal
    /// Categories already mounted once this session; revisiting them skips the skeleton delay.
    @State private var warmCategories: Set<SettingsCategory> = [.focusGoal]
    /// Category pushed inside a compact iPhone NavigationStack.
    @State private var pushedCategory: SettingsCategory?
    /// Category open inside the narrow macOS/iPad single-column fallback.
    @State private var narrowSelectedCategory: SettingsCategory?
    /// Measured container width for switching between two-pane and compact layouts.
    @State private var availableWidth: CGFloat = 0
    /// The card another page led to, lit for a moment.
    @State private var lit: SettingsTarget?
    @State private var showImporter: Bool = false
    @State private var showExporter: Bool = false
    @State private var exportDoc: SumExportDocument?
    @State private var exportFilename: String = "sum-backup.json"
    @State private var exportContentType: UTType = .json

    /// Work in flight: each shows a loader the moment it is tapped.
    @State private var working: Set<Work> = []
    /// Totals per device and whether sample data exists, counted while the window can be seen.
    @State private var stats: SessionStats? = SessionStatsCache.stats
    /// What the sample data button shows until the store catches up with the tap.
    @State private var sampleOverride: Bool?
    /// Maximum device rows shown before revealing a pagination button.
    @State private var deviceLimit: Int = Self.devicePageSize

    #if os(macOS)
    @State private var macTracker = MacActivityTracker.shared
    @State private var launchAtLogin: Bool = MacActivityTracker.shared.launchAtLogin
    @AppStorage(IdlePrompt.enabledKey) private var asksAboutIdleTime = true
    @State private var browsers: [BrowserInfo] = BrowserListCache.browsers ?? []
    @State private var browsersLoaded: Bool = BrowserListCache.browsers != nil
    #else
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var phoneBlockActive = false
    @State private var phoneScheduleCount = 0
    #endif

    private static let wideLayoutBreakpoint: CGFloat = 720
    private static let masterPaneWidth: CGFloat = 280
    private static let devicePageSize: Int = 12

    private enum Work: Hashable {
        case sync, csv, json, importing, samples
        case browser(String)
    }

    private var isWideLayout: Bool {
        #if os(macOS)
        return availableWidth == 0 ? true : availableWidth >= Self.wideLayoutBreakpoint
        #else
        if horizontalSizeClass == .compact { return false }
        return availableWidth == 0 ? true : availableWidth >= Self.wideLayoutBreakpoint
        #endif
    }

    private var isCompactiPhone: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    private var activeCategory: SettingsCategory? {
        if isWideLayout { return renderedCategory }
        if isCompactiPhone { return pushedCategory }
        return narrowSelectedCategory
    }

    private var needsSessionStats: Bool {
        activeCategory == .syncAndDevices || activeCategory == .dataAndStorage
    }

    public var body: some View {
        Group {
            if isWideLayout {
                twoPaneLayout
            } else if isCompactiPhone {
                compactListLayout
            } else {
                narrowDrillDownLayout
            }
        }
        .background(SumTheme.canvasBackground)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            availableWidth = width
            if width >= Self.wideLayoutBreakpoint, narrowSelectedCategory != nil, isWideLayout {
                narrowSelectedCategory = nil
            }
        }
        .onChange(of: state.settingsTarget, initial: true) { _, target in handleTarget(target) }
        .onChange(of: isWideLayout) { _, wide in
            if wide {
                // Keep whichever category the user was viewing in narrow mode (it was already active, so mount immediately).
                if let active = narrowSelectedCategory ?? pushedCategory {
                    selectedCategory = active
                    warmCategories.insert(active)
                    renderedCategory = active
                }
                narrowSelectedCategory = nil
                pushedCategory = nil
            }
        }
        // Deferred detail mount: left-pane highlight updates on frame 0; cold categories settle 20ms before mounting.
        .task(id: selectedCategory) {
            let target = selectedCategory
            if warmCategories.contains(target) {
                renderedCategory = target
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            warmCategories.insert(target)
            renderedCategory = target
        }
        .task {
            await notificationManager.refreshAuthorizationStatus()
        }
        #if os(iOS)
        .task(id: FocusTimerController.shared.isBlocking) {
            await refreshPhoneBlockingSummaryDebounced()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPhoneBlockingSummaryDebounced() }
        }
        #endif
        // Only scan the multi-year DB when Sync & Devices or Data & Storage is actually open,
        // with a 150ms settle delay so rapid scrubbing skips SQLite completely.
        .refreshWhileOnScreen(id: needsSessionStats) {
            guard needsSessionStats else { return }
            let urgent = stats == nil || sampleOverride != nil
            let wait = urgent ? 0.15 : max(0.15, SessionStatsCache.interval - Date().timeIntervalSince(SessionStatsCache.at))
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, needsSessionStats,
                  let computed = try? await store.inBackground({ try SessionStats(container: $0) }),
                  !Task.isCancelled else { return }
            stats = computed
            SessionStatsCache.keep(computed)
            if !working.contains(.samples) { sampleOverride = nil }
        }
        .trackingOnScreen()
        .fileExporter(
            isPresented: $showExporter,
            document: exportDoc,
            contentType: exportContentType,
            defaultFilename: exportFilename
        ) { _ in }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json]
        ) { result in
            switch result {
            case .success(let url):
                importBackup(from: url)
            case .failure(let error):
                show("Import canceled or failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Deep Links

    /// Brought here from another page for one category: selects/pushes it and lights its target card up.
    private func handleTarget(_ target: SettingsTarget?) {
        guard let target, let category = SettingsCategory(target: target) else { return }
        selectedCategory = category
        if warmCategories.contains(category) {
            renderedCategory = category
        }
        if isCompactiPhone {
            pushedCategory = category
        } else if !isWideLayout || availableWidth == 0 {
            // Preserve the target even if frame-0 width hasn't settled yet on a narrow iPad split window.
            narrowSelectedCategory = category
        }
        state.settingsTarget = nil
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(SumMotion.snappy) { lit = target }
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(SumMotion.snappy) { lit = nil }
        }
    }

    // MARK: - Layouts

    /// Wide layout for macOS and iPad regular width: two-pane Master–Detail.
    private var twoPaneLayout: some View {
        HStack(spacing: 0) {
            masterPane
                .frame(width: Self.masterPaneWidth)
                .frame(maxHeight: .infinity)

            detailPane(for: selectedCategory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var masterPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Settings")
                    .font(SumType.title)
                    .padding(.horizontal, 6)

                groupedCategoriesList(style: .sidebar, includeRules: false) { category in
                    withAnimation(SumMotion.snappy) {
                        selectedCategory = category
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 24)
        }
        .background(SumTheme.canvasBackground, ignoresSafeAreaEdges: .all)
        .overlay(alignment: .trailing) {
            SumTheme.hairline
                .frame(width: 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .animation(SumMotion.snappy, value: selectedCategory)
    }

    private func detailPane(for category: SettingsCategory) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsDetailHeader(category: category)
                if renderedCategory == category {
                    detailContent(for: category)
                        .id(category)
                        .transition(.opacity)
                } else {
                    SettingsDetailSkeleton(category: category)
                        .id("skeleton-\(category.rawValue)")
                        .transition(.opacity)
                }
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .fitsPageWidth()
            .animation(SumMotion.snappy, value: statusBanner)
            .animation(SumMotion.snappy, value: working)
            .animation(SumMotion.skeletonFade, value: renderedCategory)
        }
        .background(SumTheme.canvasBackground)
        .overlay(alignment: .top) { banner.animation(SumMotion.snappy, value: statusBanner) }
    }

    /// Compact iPhone layout inside `RootNavigationView`'s `NavigationStack`.
    private var compactListLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                groupedCategoriesList(style: .drillDown, includeRules: true) { category in
                    pushedCategory = category
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fitsPageWidth()
        }
        .background(SumTheme.canvasBackground)
        .overlay(alignment: .top) { banner.animation(SumMotion.snappy, value: statusBanner) }
        #if os(iOS)
        .navigationDestination(item: $pushedCategory) { category in
            compactDetailDestination(for: category)
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private func compactDetailDestination(for category: SettingsCategory) -> some View {
        if category == .rulesAndCategories {
            RulesDestinationView()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    detailContent(for: category)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fitsPageWidth()
                .animation(SumMotion.snappy, value: statusBanner)
                .animation(SumMotion.snappy, value: working)
            }
            .background(SumTheme.canvasBackground)
            .overlay(alignment: .top) { banner.animation(SumMotion.snappy, value: statusBanner) }
            .tooltipLayer()
            .navigationTitle(category.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
    #endif

    /// Narrow macOS/iPad split-window fallback (`< 720pt` without an outer `NavigationStack`).
    @ViewBuilder
    private var narrowDrillDownLayout: some View {
        if let active = narrowSelectedCategory {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        BackLink(title: "Settings") {
                            withAnimation(SumMotion.snappy) { narrowSelectedCategory = nil }
                        }
                        Spacer()
                    }
                    SettingsDetailHeader(category: active)
                    if renderedCategory == active {
                        detailContent(for: active)
                            .transition(.opacity)
                    } else {
                        SettingsDetailSkeleton(category: active)
                    }
                }
                .padding(18)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
                .fitsPageWidth()
                .animation(SumMotion.snappy, value: statusBanner)
                .animation(SumMotion.snappy, value: working)
                .animation(SumMotion.snappy, value: renderedCategory)
            }
            .background(SumTheme.canvasBackground)
            .overlay(alignment: .top) { banner.animation(SumMotion.snappy, value: statusBanner) }
            .transition(.opacity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Settings")
                        .font(SumType.title)
                        .padding(.horizontal, 4)

                    groupedCategoriesList(style: .drillDown, includeRules: false) { category in
                        withAnimation(SumMotion.snappy) {
                            selectedCategory = category
                            narrowSelectedCategory = category
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
                .fitsPageWidth()
            }
            .background(SumTheme.canvasBackground)
            .overlay(alignment: .top) { banner.animation(SumMotion.snappy, value: statusBanner) }
            .transition(.opacity)
        }
    }

    // MARK: - Grouped List & Live Summaries

    private func groupedCategoriesList(
        style: SettingsRowStyle,
        includeRules: Bool,
        onSelect: @escaping (SettingsCategory) -> Void
    ) -> some View {
        ForEach(SettingsGroup.allCases) { group in
            let items = group.categories(includeRules: includeRules)
            SettingsGroupSection(group: group, style: style) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, category in
                    SettingsCategoryRow(
                        category: category,
                        style: style,
                        isSelected: style == .sidebar && selectedCategory == category,
                        status: status(for: category)
                    ) {
                        onSelect(category)
                    }

                    if style == .drillDown && index < items.count - 1 {
                        Divider()
                            .opacity(0.45)
                            .padding(.leading, 56)
                    }
                }
            }
        }
    }

    private func status(for category: SettingsCategory) -> SettingsStatusValue? {
        switch category {
        case .focusGoal:
            let goal = focusGoalStore.goals.current
            return SettingsStatusValue(text: "\(FocusGoalCard.hours(goal.hours)) · \(goal.weekdays.count)d")

        case .notifications:
            if !notificationSettings.preferences.isEnabled {
                return SettingsStatusValue(text: "Off")
            }
            switch notificationManager.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                return SettingsStatusValue(text: "On", tone: .positive)
            case .denied:
                return SettingsStatusValue(text: "Blocked", tone: .warning)
            case .notDetermined:
                return SettingsStatusValue(text: "Setup")
            @unknown default:
                return nil
            }

        case .blockingAndSchedules:
            #if os(macOS)
            let blocker = Blocker.shared
            if blocker.isActive {
                return SettingsStatusValue(text: "Active", tone: .positive)
            }
            let count = blocker.list.apps.count + blocker.list.domains.count
            return count > 0 ? SettingsStatusValue(text: "\(count)") : SettingsStatusValue(text: "None")
            #else
            if phoneBlockActive {
                return SettingsStatusValue(text: "Active", tone: .positive)
            }
            if phoneScheduleCount > 0 {
                return SettingsStatusValue(text: phoneScheduleCount == 1 ? "1 schedule" : "\(phoneScheduleCount) schedules")
            }
            return nil
            #endif

        case .rulesAndCategories:
            return rules.isEmpty ? nil : SettingsStatusValue(text: "\(rules.count)")

        case .activityTracking:
            #if os(macOS)
            if macTracker.isPaused {
                return SettingsStatusValue(text: "Paused", tone: .warning)
            } else if macTracker.isIdle {
                return SettingsStatusValue(text: "Idle")
            } else {
                return SettingsStatusValue(text: "Active", tone: .positive)
            }
            #else
            if let activeApp = store.activeShortcutAppName, store.activeShortcutStartDate != nil {
                return SettingsStatusValue(text: activeApp, tone: .positive)
            }
            return SettingsStatusValue(text: "Ready")
            #endif

        case .integrations:
            let count = googleCalendar.accounts.count
            return count > 0
                ? SettingsStatusValue(text: "\(count) connected", tone: .positive)
                : SettingsStatusValue(text: "Not connected")

        case .syncAndDevices:
            if working.contains(.sync) || hubSync.isSyncing {
                return SettingsStatusValue(text: "Syncing…")
            }
            return SettingsStatusValue(text: devices.count == 1 ? "1 device" : "\(devices.count) devices")

        case .dataAndStorage:
            return hasSampleData ? SettingsStatusValue(text: "Sample on") : nil
        }
    }

    // MARK: - Detail Content Router

    @ViewBuilder
    private func detailContent(for category: SettingsCategory) -> some View {
        switch category {
        case .focusGoal:
            FocusGoalCard()

        case .notifications:
            NotificationsSettingsCard(highlightTopCard: lit == .notifications)
                .id(SettingsTarget.notifications)

        case .blockingAndSchedules:
            #if os(macOS)
            BlockListView()
            SchedulesCard()
            #else
            PhoneBlockingCard()
            #endif

        case .rulesAndCategories:
            EmptyView()

        case .activityTracking:
            #if os(macOS)
            macTrackerCard
            macScreenLogCard
            macBrowserTrackingCard
            #else
            iosCaptureCard
            #endif

        case .integrations:
            IntegrationsCard()
                .arrivalGlow(lit == .integrations)
                .id(SettingsTarget.integrations)

        case .syncAndDevices:
            syncEnginesCard
                .arrivalGlow(lit == .sync)
                .id(SettingsTarget.sync)
            syncedDevicesCard

        case .dataAndStorage:
            dataManagementCard
        }
    }

    // MARK: - Status Banner

    /// What just happened, over the page wherever it's scrolled: exporting is at its foot.
    @ViewBuilder
    private var banner: some View {
        if let statusBanner {
            HStack(spacing: 10) {
                if working.contains(.samples) || working.contains(.importing) {
                    InlineLoader()
                } else {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .transition(.scale.combined(with: .opacity))
                }
                Text(statusBanner)
                    .font(SumType.body)
                    .contentTransition(.opacity)
                Button("OK") { show(nil) }
                    .buttonStyle(.sumPress)
                    .font(SumType.caption.weight(.semibold))
            }
            .floatingBanner()
        }
    }

    // MARK: - Sync & Devices Cards

    private var syncEnginesCard: some View {
        let isSyncing = working.contains(.sync) || hubSync.isSyncing
        return SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Sync", trailing: "self-hosted hub")

                HStack {
                    SyncIcon(isSyncing: isSyncing, hasSynced: hubSync.lastSyncedAt != nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isSyncing ? "Syncing…" : hubSync.lastStatusMessage)
                            .font(SumType.headline)
                            .contentTransition(.opacity)
                        Text("Every device uploads its own sessions and downloads the others' from the hub, over Tailscale. Keep Tailscale on.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        working.insert(.sync)
                        Task {
                            await hubSync.syncNow()
                            working.remove(.sync)
                        }
                    } label: {
                        if isSyncing {
                            InlineLoader()
                        } else {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                }
                .animation(SumMotion.snappy, value: isSyncing)
                .animation(SumMotion.smooth, value: hubSync.lastStatusMessage)

                HStack(spacing: 8) {
                    Text("Hub")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                    if DemoMode.shared.isActive {
                        TextField("", text: .constant(DemoData.hubURL))
                            .textFieldStyle(.roundedBorder)
                            .disabled(true)
                    } else {
                        TextField("https://your-hub.tailnet.ts.net:8443", text: $hubSync.hubURL)
                            .textFieldStyle(.roundedBorder)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            #endif
                    }
                }

                Divider().opacity(0.45)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text("This Device Name")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        deviceNameInputRow
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This Device Name")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                        deviceNameInputRow
                    }
                }
            }
        }
    }

    private var deviceNameInputRow: some View {
        HStack(spacing: 8) {
            TextField("Device Name", text: $deviceNameDraft)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
            Button("Save") {
                DeviceIdentity.setCustomName(deviceNameDraft)
                SumStore.shared.registerCurrentDevice()
                show("Updated device name to \(DeviceIdentity.currentName).")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var syncedDevicesCard: some View {
        let visibleDevices = Array(devices.prefix(deviceLimit))
        let remaining = max(0, devices.count - visibleDevices.count)
        return SumCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow("Registered Apple Devices", trailing: "\(devices.count)")

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleDevices) { device in
                        HStack(spacing: 12) {
                            Image(systemName: device.deviceKind.symbolName)
                                .font(SumType.title)
                                .foregroundStyle(device.deviceKind.tintColor)
                                .frame(width: 34, height: 34)
                                .background(RoundedRectangle.sum(8).fill(SumTheme.subtleFill))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(device.deviceName)
                                        .font(SumType.headline)
                                    if device.deviceID == DeviceIdentity.currentID {
                                        Text("THIS DEVICE")
                                            .font(SumType.micro.weight(.bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.16)))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text("\(device.osVersion) · Seen \(device.lastSeenAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(SumType.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let stats {
                                let total = stats.devices[device.deviceID] ?? (0, 0)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(DurationFormatting.compact(total.duration))
                                        .font(SumType.numeric)
                                    Text("\(total.count) sessions")
                                        .font(SumType.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .transition(.opacity)
                            } else {
                                VStack(alignment: .trailing, spacing: 4) {
                                    SkeletonBlock(width: 52, height: 12)
                                    SkeletonBlock(width: 72, height: 9)
                                }
                            }
                        }
                        .padding(.vertical, 6)

                        if device.deviceID != visibleDevices.last?.deviceID {
                            Divider().opacity(0.4)
                        }
                    }
                }

                if remaining > 0 {
                    Divider().opacity(0.4)
                    Button {
                        withAnimation(SumMotion.snappy) {
                            deviceLimit = devices.count
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text("Show all devices (\(remaining) more)")
                                .font(SumType.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.sumRow)
                }
            }
        }
    }

    // MARK: - Activity Tracking Sub-Cards

    #if os(macOS)
    /// Sub-card 1: Automatic Background Tracker.
    private var macTrackerCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Automatic Background Tracker")

                HStack(spacing: 12) {
                    Circle()
                        .fill(macTracker.isPaused ? SumTheme.negative : (macTracker.isIdle ? Color.gray : SumTheme.positive))
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(macTracker.isPaused ? "Tracking Paused" : (macTracker.isIdle ? "Idle (Auto-Paused)" : "Actively Tracking"))
                            .font(SumType.headline)
                            .contentTransition(.opacity)
                        Text("Frontmost: \(macTracker.currentAppName)\(macTracker.currentDomain.map { " · \($0)" } ?? "")")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(macTracker.isPaused ? "Resume" : "Pause") {
                        withAnimation(SumMotion.snappy) { macTracker.togglePaused() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Divider().opacity(0.4)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Idle Auto-Pause Threshold")
                            .font(SumType.body)
                        Text("Stops logging after this long without keyboard & mouse. The idle prompt below uses the same time.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Idle Auto-Pause Threshold", selection: idleMinutes) {
                        ForEach(idleMinuteChoices, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                Toggle("Ask what to do with the time you were gone", isOn: $asksAboutIdleTime)

                Divider().opacity(0.4)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Window Titles & Browser Domains (Optional)")
                            .font(SumType.body)
                        Text(macTracker.hasAccessibilityAccess
                             ? "Accessibility granted — browser websites and document titles are categorized automatically."
                             : "Without Accessibility, sum. tracks every Mac app automatically. Grant Accessibility for site-level accuracy.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if macTracker.hasAccessibilityAccess {
                        Label("Enabled", systemImage: "checkmark.seal.fill")
                            .font(SumType.caption.weight(.semibold))
                            .foregroundStyle(SumTheme.positive)
                    } else {
                        Button("Grant Access") {
                            macTracker.requestAccessibilityPermission()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Toggle("Launch sum. automatically at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        // Registering with the system can take a moment: let the switch flip first.
                        afterFrame { macTracker.setLaunchAtLogin(enabled) }
                    }
            }
        }
    }

    /// Sub-card 2: Exact iPhone & iPad Times (Screen Log).
    private var macScreenLogCard: some View {
        SumCard {
            ScreenLogStatusView()
        }
    }

    /// Sub-card 3: Zero-Extension Browser Website Tracking.
    private var macBrowserTrackingCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Browser Website Tracking")

                HStack(alignment: .top, spacing: 12) {
                    Text("Reads the active tab URL & title directly via macOS Automation (respecting private tabs). Click Test next to your browser once to approve macOS Automation.")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Automation Settings") {
                        BrowserTabInspector.shared.openAutomationSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }

                if !browsersLoaded {
                    Divider().opacity(0.4)
                    VStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { index in
                            HStack(spacing: 10) {
                                SkeletonBlock(width: 22, height: 22, radius: 6)
                                VStack(alignment: .leading, spacing: 4) {
                                    SkeletonBlock(width: index == 0 ? 84 : (index == 1 ? 108 : 72), height: 11, radius: 4)
                                    SkeletonBlock(width: 190, height: 9, radius: 4)
                                }
                                Spacer()
                                SkeletonBlock(width: 96, height: 22, radius: 6)
                            }
                            .padding(.vertical, 2)
                            if index < 2 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                    .accessibilityHidden(true)
                } else if !browsers.isEmpty {
                    Divider().opacity(0.4)
                    VStack(spacing: 8) {
                        ForEach(Array(browsers.enumerated()), id: \.element.bundleID) { index, browser in
                            browserRow(browser)
                            if index < browsers.count - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(SumMotion.snappy, value: browsersLoaded)
        }
        .task { await loadBrowsersIfNeeded() }
    }

    private func loadBrowsersIfNeeded() async {
        if let cached = BrowserListCache.browsers {
            browsers = cached
            browsersLoaded = true
            return
        }
        let entries = BrowserListCache.supportedBrowsers
        let found = await Task.detached(priority: .utility) {
            entries.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
        }.value
        guard !Task.isCancelled else { return }
        BrowserListCache.keep(found)
        browsers = found
        browsersLoaded = true
    }

    /// Minutes of no input before the Mac counts as idle: for app tracking and the idle prompt alike.
    private var idleMinutes: Binding<Int> {
        Binding(
            get: { Int(macTracker.idleThresholdSeconds / 60) },
            set: { macTracker.idleThresholdSeconds = TimeInterval($0 * 60) }
        )
    }

    /// Toggl's steps, plus a value set before them (the old stepper went from 1 to 20).
    private var idleMinuteChoices: [Int] {
        Set([5, 10, 15, 30, idleMinutes.wrappedValue]).sorted()
    }

    private func browserRow(_ browser: BrowserInfo) -> some View {
        let authState = BrowserTabInspector.shared.status(for: browser.bundleID)
        let isTesting = working.contains(.browser(browser.bundleID))
        return HStack(spacing: 10) {
            ActivityIconView(
                appName: browser.name,
                bundleID: browser.bundleID,
                size: 22
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(browser.name)
                    .font(SumType.caption.weight(.semibold))
                Text(browserStatusLabel(authState))
                    .font(SumType.caption)
                    .foregroundStyle(authState == .granted ? SumTheme.positive : (authState == .denied ? SumTheme.negative : .secondary))
                    .contentTransition(.opacity)
            }
            Spacer()
            Button {
                working.insert(.browser(browser.bundleID))
                // The test talks to the browser in the background (and may ask for permission).
                Task {
                    show(await macTracker.testBrowserTracking(bundleID: browser.bundleID))
                    working.remove(.browser(browser.bundleID))
                }
            } label: {
                if isTesting {
                    InlineLoader()
                } else {
                    Text("Test & Authorize")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(isTesting)
        }
        .padding(.vertical, 2)
    }
    #else
    private var iosCaptureCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("iPhone & iPad Automatic Capture")

                // Pillar A (Primary — Works on Free Personal Team!): Shortcuts Silent Background Logging
                Label("Shortcuts Silent Background Logging", systemImage: "bolt.horizontal.circle.fill")
                    .font(SumType.headline)
                    .foregroundStyle(Color.primary)

                // Live Shortcuts Automation Status Pill
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if store.activeShortcutStartDate != nil {
                            LiveDot()
                        } else {
                            Circle()
                                .fill(store.lastShortcutEventAt != nil ? SumTheme.positive : Color.secondary.opacity(0.45))
                                .frame(width: 8, height: 8)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            if let activeApp = store.activeShortcutAppName, let start = store.activeShortcutStartDate {
                                Text("Currently tracking \(activeApp) (since \(start.formatted(date: .omitted, time: .shortened)))")
                                    .font(SumType.caption.weight(.semibold))
                                    .foregroundStyle(SumTheme.positive)
                            } else if let lastSummary = store.lastShortcutEventSummary, let lastAt = store.lastShortcutEventAt {
                                Text("Last trigger: \(lastSummary)")
                                    .font(SumType.caption.weight(.semibold))
                                Text(lastAt.formatted(.relative(presentation: .named)))
                                    .font(SumType.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Waiting for first Shortcuts trigger")
                                    .font(SumType.caption.weight(.semibold))
                                Text("Follow the 2-step setup below — sessions sync straight to iCloud Drive automatically when an app closes.")
                                    .font(SumType.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if store.activeShortcutStartDate != nil {
                            Button("Finish Now") {
                                if let dur = SumStore.shared.finalizePendingShortcutSession() {
                                    Task { await HubSyncEngine.shared.flushOutboundSnapshotNow() }
                                    show("Saved \(DurationFormatting.compact(dur)) and synced.")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle.sum(10).fill(SumTheme.subtleFill))

                ExactUntilLabel()

                Text("Fastest setup (~90 sec once for your top 5–8 apps):\n1. Open Apple Shortcuts → Automation → '+' → App → pick 1 app (e.g. Instagram) → Is Opened + Run Immediately (Notify OFF) → sum. → Log App Opened (App Name: Instagram).\n2. Create ONE shared Close automation: '+' → App → select ALL tracked apps at once → Is Closed + Run Immediately (Notify OFF) → sum. → Log App Closed (leave App Name blank).\nSessions save locally, then go straight to your sync hub.")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
            .sensoryFeedback(.success, trigger: statusBanner) { _, new in new != nil }
        }
    }

    private func refreshPhoneBlockingSummaryDebounced() async {
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        phoneBlockActive = FocusSync.activeBlock() != nil
        phoneScheduleCount = FocusSync.schedules.count
    }
    #endif

    // MARK: - Data & Storage Card

    private var dataManagementCard: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Your Data")

                FlowLayout(spacing: 10) {
                    Button {
                        export(csv: true)
                    } label: {
                        if working.contains(.csv) {
                            InlineLoader("Preparing…")
                        } else {
                            Label("Export CSV", systemImage: "tablecells")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(working.contains(.csv))

                    Button {
                        export(csv: false)
                    } label: {
                        if working.contains(.json) {
                            InlineLoader("Preparing…")
                        } else {
                            Label("Export JSON", systemImage: "doc.badge.arrow.up")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(working.contains(.json))

                    Button {
                        showImporter = true
                    } label: {
                        if working.contains(.importing) {
                            InlineLoader("Importing…")
                        } else {
                            Label("Import JSON", systemImage: "square.and.arrow.down")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(working.contains(.importing))
                }

                Divider()

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Demo mode")
                            .font(SumType.headline)
                        Text(DemoMode.shared.isActive
                             ? "Every screen is showing 100% synthetic demo data (mock sessions, active timer, calendar, and devices). Your real data is hidden and untouched."
                             : "Switch the entire app to 100% synthetic mock data for demos or screenshots. Zero personal data is shown; your real history stays untouched.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 12)
                    if working.contains(.samples) || DemoMode.shared.isTransitioning {
                        InlineLoader(DemoMode.shared.isActive ? "Exiting…" : "Loading…")
                    } else {
                        Toggle("", isOn: Binding(
                            get: { DemoMode.shared.isActive },
                            set: { setSampleData($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
                .animation(SumMotion.snappy, value: DemoMode.shared.isActive)
            }
        }
    }

    private var hasSampleData: Bool {
        sampleOverride ?? stats?.hasSampleData ?? false
    }

    // MARK: - Actions

    private func show(_ message: String?) {
        withAnimation(SumMotion.snappy) { statusBanner = message }
    }

    /// Switches Demo Mode on or off, cleanly swapping the entire UI between real and synthetic data.
    private func setSampleData(_ enable: Bool) {
        guard !working.contains(.samples) else { return }
        working.insert(.samples)
        sampleOverride = enable
        show(enable ? "Switching to Demo Mode…" : "Restoring your real data…")
        Task {
            await DemoMode.shared.setEnabled(enable)
            working.remove(.samples)
            show(enable ? "Demo Mode is on. Zero personal data is shown." : "Demo Mode is off. Your real history is back.")
        }
    }

    /// Reads the real sessions and builds the file in the background, then opens the save panel.
    /// Exports never include sample data.
    private func export(csv: Bool) {
        let work: Work = csv ? .csv : .json
        guard !working.contains(work) else { return }
        working.insert(work)
        let categories = categories
        let rules = rules
        Task {
            let data = try? await store.inBackground { container -> Data in
                var records: [ActivityRecord] = []
                try SumStore.forEachSession(in: container, matching: #Predicate { $0.isSampleData == false }) { records.append($0.toRecord()) }
                if csv { return Data(DataExporter.csv(records: records, categories: categories).utf8) }
                return try DataExporter.json(records: records, categories: categories, rules: rules)
            }
            working.remove(work)
            guard let data else {
                show("Export failed.")
                return
            }
            exportDoc = SumExportDocument(data: data)
            exportContentType = csv ? .commaSeparatedText : .json
            exportFilename = csv ? "sum-full-export.csv" : "sum-backup.json"
            showExporter = true
        }
    }

    /// Reads the file in the background, then merges it.
    private func importBackup(from url: URL) {
        working.insert(.importing)
        show("Importing \(url.lastPathComponent)…")
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> Result<Data, any Error> in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Result { try Data(contentsOf: url) }
            }.value
            do {
                let count = try SumStore.shared.importJSON(read.get())
                show("Imported \(count) sessions into sum.")
            } catch {
                show("Import failed: \(error.localizedDescription)")
            }
            working.remove(.importing)
        }
    }

    #if os(macOS)
    private func browserStatusLabel(_ state: BrowserAutomationState) -> String {
        switch state {
        case .granted: return "Connected — reading active tab URL & title"
        case .denied: return "Automation permission denied (enable in System Settings)"
        case .unsupported: return "Window title fallback only"
        case .unknown: return "Ready — click Test & Authorize while open"
        }
    }
    #endif
}

#if os(iOS)
/// Lazy destination wrapper so compact iPhone Settings can push `RulesView` without changing
/// `DevicesAndSettingsView`'s public initializer signature.
private struct RulesDestinationView: View {
    @Query(sort: \WorkCategoryModel.sortOrder)
    private var categories: [WorkCategoryModel]

    @Query(sort: \CategorizationRuleModel.priority, order: .reverse)
    private var rules: [CategorizationRuleModel]

    var body: some View {
        RulesView(categories: categories, rules: rules)
            .equatable()
            .tooltipLayer()
            .navigationTitle(SumSection.rules.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

/// Totals per device for real sessions, and whether sample data exists, read a batch at a time in the background.
/// (Sample devices are never registered, so their rows would never show here.)
private struct SessionStats: Sendable {
    var devices: [String: (count: Int, duration: TimeInterval)] = [:]
    var hasSampleData = false
    let version = UUID()

    init(container: ModelContainer) throws {
        var totals: [String: (count: Int, duration: TimeInterval)] = [:]
        // Every session counts; time counts a focus entry only where no device has anything else, as everywhere.
        var coverage = FocusEntryCoverage.Stream()
        func addTime(_ record: ActivityRecord) {
            totals[record.deviceID, default: (0, 0)].duration += record.duration
        }
        try SumStore.forEachSession(in: container, matching: #Predicate { $0.isSampleData == false }) { session in
            totals[session.deviceID, default: (0, 0)].count += 1
            coverage.add(session.toRecord(), addTime)
        }
        coverage.finish(addTime)
        devices = totals
        var sample = FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.isSampleData == true })
        sample.fetchLimit = 1
        hasSampleData = try ModelContext(container).fetchCount(sample) > 0
    }
}

public struct SumExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.commaSeparatedText, .json] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#if os(macOS)
private struct BrowserInfo: Sendable, Hashable {
    let bundleID: String
    let name: String
}

/// Session cache for installed browsers so `NSWorkspace` lookups run at most once off the main actor.
@MainActor
private enum BrowserListCache {
    static let supportedBrowsers: [BrowserInfo] = [
        BrowserInfo(bundleID: "com.officecommun.search", name: "Search"),
        BrowserInfo(bundleID: "com.apple.Safari", name: "Safari"),
        BrowserInfo(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview"),
        BrowserInfo(bundleID: "company.thebrowser.Browser", name: "Arc"),
        BrowserInfo(bundleID: "com.google.Chrome", name: "Google Chrome"),
        BrowserInfo(bundleID: "com.google.Chrome.canary", name: "Chrome Canary"),
        BrowserInfo(bundleID: "com.brave.Browser", name: "Brave"),
        BrowserInfo(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
        BrowserInfo(bundleID: "com.kagi.kagimacOS", name: "Orion"),
        BrowserInfo(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"),
        BrowserInfo(bundleID: "com.operasoftware.Opera", name: "Opera")
    ]

    private(set) static var browsers: [BrowserInfo]?

    static func keep(_ list: [BrowserInfo]) {
        browsers = list
    }
}
#endif

/// The last totals, kept across visits so the page shows them at once.
@MainActor
private enum SessionStatsCache {
    static let interval: TimeInterval = 60
    private(set) static var stats: SessionStats?
    private(set) static var at: Date = .distantPast

    static func keep(_ stats: SessionStats) {
        self.stats = stats
        at = Date()
    }
}

/// Turns while a sync runs, and only while the page can be seen.
private struct SyncIcon: View {
    let isSyncing: Bool
    let hasSynced: Bool
    @Environment(\.onScreen) private var onScreen

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .foregroundStyle(hasSynced ? SumTheme.positive : Color.secondary)
            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: isSyncing && onScreen.isVisible)
    }
}
