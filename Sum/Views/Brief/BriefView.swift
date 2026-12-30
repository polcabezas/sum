import SwiftUI
import SumCore

/// Daily Overview: one day across all devices, modeled with Bevel-inspired proportions and clarity.
/// - Clean typographic day header (`Today ▾`), with clickable `<` `>` arrows on Mac/iPad and swipe left/right on iPhone.
/// - Tapping the day expands a Bevel-style Liquid Glass calendar drawer with conditional-colored mini rings per day.
/// - One North Star Focus Score ring paired with a Liquid Glass Daily Coach & Actionable Insights card.
public struct BriefView: View {
    @Bindable public var state: DashboardState
    public let categories: [CategoryDescriptor]

    @State private var model = BriefModel.shared
    @State private var showsCalendar = false
    @State private var contentWidth: CGFloat = 0
    @AppStorage("overviewCalendarMetric") private var calendarMetric: OverviewCalendarMetric = .focusScore
    @AppStorage("briefChartBars") private var chartBars: ChartBarSize = .auto
    @AppStorage("briefChartGrouping") private var chartGrouping: ChartGrouping = .kind
    @AppStorage("briefChartKinds") private var chartKinds: KindFilter = .all
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The metric open in a sheet (iPhone).
    @State private var sheet: MetricSelection?
    /// Current day page bound to the native horizontal paging ScrollView on iPhone.
    @State private var pagedDay: Date? = Calendar.current.startOfDay(for: Date())
    #endif
    @Environment(\.page) private var page
    private var isPageShown: Bool { page.map { state.selectedSection == $0 } ?? true }

    public init(state: DashboardState, categories: [CategoryDescriptor]) {
        self.state = state
        self.categories = categories
    }

    /// Overview is always a single day across all devices.
    private var dayPeriod: BriefPeriod {
        if state.period.span == .day { return state.period }
        return .today
    }

    private var selectedDay: Date {
        Calendar.current.startOfDay(for: dayPeriod.interval().start)
    }

    private var canStepForward: Bool {
        dayPeriod.canStepForward()
    }

    private var request: BriefModel.Request {
        BriefModel.Request(period: dayPeriod, deviceKinds: [], categories: categories)
    }

    private var chartOptions: BriefChartOptions {
        BriefChartOptions(bars: chartBars, grouping: chartGrouping, kinds: chartKinds)
    }

    /// On iPhone a history slides up in a sheet; elsewhere it grows out of its card, beside the sidebar.
    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    private var isWide: Bool { contentWidth >= 740 }

    private var kpiColumns: Int {
        if isCompact || contentWidth < 560 { return 2 }
        if contentWidth >= 1000 { return 5 }
        return 3
    }

    private func open(_ metric: DailyMetric.ID, from origin: ZoomOrigin) {
        #if os(iOS)
        if isCompact {
            sheet = MetricSelection(id: metric)
            return
        }
        #endif
        state.open(metric, from: origin)
    }

    private func selectDay(_ day: Date) {
        let clamped = min(Calendar.current.startOfDay(for: Date()), Calendar.current.startOfDay(for: day))
        let distance = Calendar.current.dateComponents([.day], from: selectedDay, to: clamped).day ?? 0
        withAnimation(SumMotion.snappy) {
            state.period = BriefPeriod.custom(from: clamped, to: clamped)
            showsCalendar = false
        }
        #if os(iOS)
        if isCompact {
            if abs(distance) <= 1 {
                withAnimation(SumMotion.snappy) { pagedDay = clamped }
            } else {
                pagedDay = clamped
            }
        }
        #endif
    }

    private func stepDay(_ delta: Int) {
        if delta > 0 && !canStepForward { return }
        withAnimation(SumMotion.snappy) {
            state.period = dayPeriod.stepped(delta)
        }
    }

    public var body: some View {
        let metric = state.metric(on: .brief)
        ZStack {
            overview
                .accessibilityHidden(metric != nil)
            if !isCompact {
                ZoomStage(item: metric, origin: state.metricOrigin) { metric in
                    StandaloneMetricPage(metric: Binding { metric } set: { state.openMetric = $0 }, categories: categories)
                }
            }
        }
        #if os(iOS)
        .sheet(item: $sheet) { selection in
            StandaloneMetricSheet(metric: selection.id, categories: categories)
        }
        #endif
    }

    private var overview: some View {
        let horizontalPadding: CGFloat = isCompact ? 16 : 24
        let sectionSpacing: CGFloat = isCompact ? 20 : 24
        return Group {
            #if os(iOS)
            if isCompact {
                compactOverview(horizontalPadding: horizontalPadding, sectionSpacing: sectionSpacing)
            } else {
                regularOverview(horizontalPadding: horizontalPadding, sectionSpacing: sectionSpacing)
            }
            #else
            regularOverview(horizontalPadding: horizontalPadding, sectionSpacing: sectionSpacing)
            #endif
        }
        // Floating Liquid Glass calendar overlay: sits ABOVE the hero ring and KPI cards so native
        // Liquid Glass actually refracts the live content underneath instead of sitting on a flat canvas.
        .overlay(alignment: .top) {
            if showsCalendar {
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(SumMotion.snappy) { showsCalendar = false }
                        }

                    OverviewCalendarDrawer(
                        selectedDay: selectedDay,
                        categories: categories,
                        metric: $calendarMetric,
                        onSelectDay: selectDay
                    )
                    .frame(maxWidth: isCompact ? .infinity : 420, alignment: .leading)
                    .besideSidebarButton()
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, PageTop.padding(isCompact ? 16 : 24) + 46)
                    .frame(maxWidth: 1080, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
                .zIndex(20)
            }
        }
        .background(SumTheme.canvasBackground)
        .onAppear {
            if state.period.span != .day { state.period = .today }
            #if os(iOS)
            if pagedDay == nil { pagedDay = selectedDay }
            #endif
            model.setChart(chartOptions)
            model.show(request)
            #if os(iOS)
            model.loadCalendarMonth(selectedDay, categories: categories)
            #endif
        }
        .onChange(of: request) { _, new in model.show(new) }
        .onChange(of: chartOptions) { _, new in model.setChart(new) }
        .onDisappear { model.stop() }
        .onChange(of: isPageShown) { _, shown in
            if shown {
                if state.period.span != .day { state.period = .today }
                #if os(iOS)
                pagedDay = selectedDay
                #endif
                model.setChart(chartOptions)
                model.show(request)
            } else {
                model.stop()
            }
        }
        #if os(macOS)
        .background { WindowVisibilityReader { model.setVisible($0) } }
        #else
        .onChange(of: scenePhase) { _, phase in model.setVisible(phase != .background) }
        .sensoryFeedback(.selection, trigger: selectedDay)
        #endif
    }

    private func regularOverview(horizontalPadding: CGFloat, sectionSpacing: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                header.besideSidebarButton()
                content
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, 28)
            .padding(.top, PageTop.padding(isCompact ? 16 : 24))
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
            .fitsPageWidth()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if abs(width - contentWidth) > 2 { contentWidth = width }
            }
        }
        #if os(iOS)
        .refreshable { await HubSyncEngine.shared.refresh() }
        #endif
    }

    // MARK: - iPhone Seamless Side-by-Side Day Pager (Bevel-style)

    #if os(iOS)
    /// Continuous list of selectable days up to Today so horizontal paging works smoothly across any number of days.
    private var pagerDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let daysBackToSelected = max(0, cal.dateComponents([.day], from: selectedDay, to: today).day ?? 0)
        let totalBack = max(90, daysBackToSelected + 14)
        return (-totalBack...0).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }

    /// Fixed top header above a native horizontal paging ScrollView where every page is a real, full Overview day.
    private func compactOverview(horizontalPadding: CGFloat, sectionSpacing: CGFloat) -> some View {
        VStack(spacing: 0) {
            header
                .besideSidebarButton()
                .padding(.horizontal, horizontalPadding)
                .padding(.top, PageTop.padding(16))
                .padding(.bottom, 8)
                .frame(maxWidth: 1080, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background(SumTheme.canvasBackground)
                .zIndex(10)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(pagerDays, id: \.self) { day in
                        ScrollView(.vertical, showsIndicators: true) {
                            dayPageContent(for: day, sectionSpacing: sectionSpacing)
                                .padding(.horizontal, horizontalPadding)
                                .padding(.top, 8)
                                .padding(.bottom, 28)
                                .frame(maxWidth: 1080, alignment: .leading)
                                .frame(maxWidth: .infinity)
                                .fitsPageWidth()
                        }
                        .refreshable { await HubSyncEngine.shared.refresh() }
                        .containerRelativeFrame(.horizontal)
                        .id(day)
                        .onAppear {
                            model.ensureDay(day, categories: categories, prefetchNeighbors: day == selectedDay)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $pagedDay)
            .scrollDisabled(showsCalendar)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if abs(width - contentWidth) > 2 { contentWidth = width }
            }
            .onChange(of: pagedDay) { _, newDay in
                guard let newDay else { return }
                let normalized = Calendar.current.startOfDay(for: newDay)
                if normalized != selectedDay {
                    state.period = BriefPeriod.custom(from: normalized, to: normalized)
                }
                model.prefetchAdjacent(around: normalized, categories: categories)
            }
            .onChange(of: selectedDay) { _, newDay in
                if pagedDay != newDay {
                    pagedDay = newDay
                }
            }
        }
    }

    @ViewBuilder
    private func dayPageContent(for day: Date, sectionSpacing: CGFloat) -> some View {
        let snap = model.snapshot(for: day)
        let isCurrent = Calendar.current.isDate(day, inSameDayAs: selectedDay)
        let report = snap?.report ?? (isCurrent ? model.report : nil)
        let kpis = snap?.kpis ?? (isCurrent ? model.kpis : nil)
        let coach = snap?.coach ?? (isCurrent ? model.coach : nil)
        let chart = snap?.chart ?? (isCurrent ? model.chart : nil)

        ZStack(alignment: .topLeading) {
            if let report {
                if report.isEmpty {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        if let coach {
                            DailyCoachCard(summary: coach)
                        }
                        EmptyDashboardCard()
                    }
                    .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        VStack(alignment: .leading, spacing: sectionSpacing) {
                            heroSection(report, kpis: kpis, coach: coach)
                            tilesView(kpis: kpis)
                        }

                        if let chart {
                            BriefKindChart(
                                series: chart,
                                interval: report.interval,
                                automatic: report.granularity,
                                bars: $chartBars,
                                grouping: $chartGrouping,
                                kinds: $chartKinds
                            )
                        }

                        lowerDetails(report)
                    }
                    .transition(.opacity)
                }
            } else {
                skeleton
                    .transition(.opacity)
            }
        }
        .animation(SumMotion.skeletonFade, value: report == nil)
    }
    #endif

    // MARK: - Header (Plain Day + Small Chevron; Mac/iPad keeps clickable arrows)

    private var header: some View {
        HStack(spacing: 8) {
            #if os(macOS)
            dayStepArrow(-1, symbol: "chevron.left", help: "Previous day")
            #else
            if !isCompact {
                dayStepArrow(-1, symbol: "chevron.left", help: "Previous day")
            }
            #endif

            Button {
                withAnimation(SumMotion.snappy) { showsCalendar.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(dayHeaderTitle)
                        .font(SumType.title)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showsCalendar ? 180 : 0))
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 4)
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
            }
            .buttonStyle(.sumRow)
            .help(showsCalendar ? "Hide calendar" : "Show monthly calendar summary")
            .accessibilityLabel("\(dayHeaderTitle), \(showsCalendar ? "hide" : "show") calendar")

            #if os(macOS)
            dayStepArrow(1, symbol: "chevron.right", help: "Next day")
                .disabled(!canStepForward)
            #else
            if !isCompact {
                dayStepArrow(1, symbol: "chevron.right", help: "Next day")
                    .disabled(!canStepForward)
            }
            #endif

            if model.isLoading && model.report != nil {
                InlineLoader()
            }

            Spacer(minLength: 8)

            DayStatusButton(day: selectedDay, isCompact: isCompact)
        }
    }

    private func dayStepArrow(_ delta: Int, symbol: String, help: String) -> some View {
        Button {
            stepDay(delta)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .help(help)
    }

    private var dayHeaderTitle: String {
        let cal = Calendar.current
        if cal.isDateInToday(selectedDay) { return "Today" }
        if cal.isDateInYesterday(selectedDay) { return "Yesterday" }
        let sameYear = cal.isDate(selectedDay, equalTo: Date(), toGranularity: .year)
        return sameYear
            ? selectedDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : selectedDay.formatted(.dateTime.day().month(.abbreviated).year())
    }

    // MARK: - Main Content

    @ViewBuilder
    private var content: some View {
        ZStack(alignment: .topLeading) {
            if let report = model.report {
                if report.isEmpty {
                    VStack(alignment: .leading, spacing: 20) {
                        if let coach = model.coach {
                            DailyCoachCard(summary: coach)
                        }
                        EmptyDashboardCard()
                    }
                    .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
                        VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
                            heroSection(report)
                            tiles
                        }
                        #if os(macOS)
                        .onHover { if $0 { MetricPreload.warm(categories: categories) } }
                        #else
                        .task {
                            try? await Task.sleep(for: .seconds(1.5))
                            if !Task.isCancelled { MetricPreload.warm(categories: categories) }
                        }
                        #endif

                        if let chart = model.chart {
                            BriefKindChart(
                                series: chart,
                                interval: report.interval,
                                automatic: report.granularity,
                                bars: $chartBars,
                                grouping: $chartGrouping,
                                kinds: $chartKinds
                            )
                        }

                        lowerDetails(report)
                    }
                    .transition(.opacity)
                }
            } else {
                skeleton
                    .transition(.opacity)
            }
        }
        .animation(SumMotion.skeletonFade, value: model.report == nil)
    }

    // MARK: - Hero (Single Focus Score Ring + Liquid Glass Daily Coach)

    @ViewBuilder
    private func heroSection(_ report: BriefReport, kpis: BriefKPIs? = nil, coach: DailyCoachSummary? = nil) -> some View {
        let resolvedKPIs = kpis ?? model.kpis
        let resolvedCoach = coach ?? model.coach
        if isWide {
            HStack(alignment: .center, spacing: 24) {
                scoreHero(report, kpis: resolvedKPIs, ringSize: 140)
                    .frame(minWidth: 250, maxWidth: 310)
                if let resolvedCoach {
                    DailyCoachCard(summary: resolvedCoach)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                scoreHero(report, kpis: resolvedKPIs, ringSize: 132)
                if let resolvedCoach {
                    DailyCoachCard(summary: resolvedCoach)
                }
            }
        }
    }

    private func scoreHero(_ report: BriefReport, kpis: BriefKPIs?, ringSize: CGFloat) -> some View {
        let value = report.scoreValue.map { Int($0.rounded()) }
        let glowColor = SumTheme.scoreColor(Double(value ?? 0))
        return VStack(spacing: 16) {
            Text("FOCUS SCORE")
                .font(SumType.micro.weight(.bold))
                .tracking(1.0)
                .foregroundStyle(.secondary)

            ZoomButton(radius: ringSize / 2) { open(.focusScore, from: $0) } label: {
                FocusScoreRing(score: value, size: ringSize, lineWidth: 11)
                    .contentShape(Circle())
            }
            .background {
                if value != nil {
                    RadialGradient(
                        colors: [glowColor.opacity(0.14), glowColor.opacity(0.03), .clear],
                        center: .center,
                        startRadius: ringSize * 0.2,
                        endRadius: ringSize * 1.15
                    )
                    .frame(width: ringSize * 2.2, height: ringSize * 2.2)
                    .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(value.map { "Focus Score, \($0) of 100" } ?? "No focus score")
            .accessibilityHint("Opens its history")

            VStack(spacing: 6) {
                if let kpis, let item = kpis[.focusScore] {
                    StatusLine(status: item.status, tone: item.tone, label: item.status == .noData ? noScore(report) : nil)
                    Text(isEarly(report) ? "Not everything was tracked yet, so it has no score." : item.caption(basis: kpis.basis))
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                scoreParts(report)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, isWide ? 8 : 4)
    }

    private func noScore(_ report: BriefReport) -> String {
        isEarly(report) ? "Before full tracking" : isDayOff(report) ? "Inactive day" : "Nothing yet"
    }

    private func isEarly(_ report: BriefReport) -> Bool {
        !report.dayScores.isEmpty && report.dayScores.allSatisfy(\.isEarly)
    }

    private func isDayOff(_ report: BriefReport) -> Bool {
        report.dayScores.count == 1 && report.dayScores[0].isWorkday == false
    }

    @ViewBuilder
    private func scoreParts(_ report: BriefReport) -> some View {
        if report.dayScores.count == 1, let day = report.dayScores.first, let score = day.score {
            let focus = Int(score.focusPoints.rounded())
            let leisure = Int(score.leisureCost.rounded())
            let distraction = Int(score.distractionCost.rounded())
            HStack(spacing: 8) {
                scorePart("Focus", "+\(focus)", CategoryKind.work)
                if leisure > 0 { scorePart("Leisure", "−\(leisure)", .leisure) }
                if distraction > 0 { scorePart("Distraction", "−\(distraction)", .distraction) }
            }
            .padding(.top, 4)
            .hoverTip {
                VStack(alignment: .leading, spacing: 4) {
                    TooltipRow(color: CategoryKind.work.tintColor, label: "Focus", value: "\(DurationFormatting.compact(day.day.focus)) of \(DurationFormatting.compact(score.goal))")
                    TooltipRow(label: "Of it, deep", value: DurationFormatting.percentage(day.day.deepShare))
                    TooltipRow(color: CategoryKind.leisure.tintColor, label: "Leisure", value: DurationFormatting.compact(day.day.leisure))
                    if score.cancelledLeisure >= 60 {
                        TooltipRow(label: "Earned by deep work", value: DurationFormatting.compact(score.cancelledLeisure))
                    }
                    TooltipRow(color: CategoryKind.distraction.tintColor, label: "Distraction", value: DurationFormatting.compact(day.day.distraction))
                    TooltipRow(label: "Interruptions", value: "\(day.day.interruptions)")
                }
                .frame(minWidth: 190)
            }
        }
    }

    private func scorePart(_ label: String, _ points: String, _ kind: CategoryKind) -> some View {
        HStack(spacing: 4) {
            Circle().fill(kind.tintColor).frame(width: 6, height: 6)
            Text("\(label) \(points)")
                .font(SumType.micro.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
        .accessibilityElement(children: .combine)
    }

    // MARK: - KPI Tiles

    @ViewBuilder
    private var tiles: some View {
        tilesView(kpis: model.kpis)
    }

    @ViewBuilder
    private func tilesView(kpis: BriefKPIs?) -> some View {
        ZStack(alignment: .topLeading) {
            if let kpis {
                BriefKPICards(kpis: kpis, columnCount: kpiColumns) { metric, origin in
                    open(metric, from: origin)
                }
                .transition(.opacity)
            } else {
                tileSkeleton
                    .transition(.opacity)
            }
        }
        .animation(SumMotion.skeletonFade, value: kpis == nil)
    }

    // MARK: - Devices & Top Apps (Paired on Wide, Stacked on Compact)

    @ViewBuilder
    private func lowerDetails(_ report: BriefReport) -> some View {
        let hasDevices = !report.devices.isEmpty
        let hasApps = !report.apps.isEmpty
        if hasDevices && hasApps && isWide {
            HStack(alignment: .top, spacing: 16) {
                devicesCard(report)
                topAppsCard(report)
            }
        } else {
            if hasDevices { devicesCard(report) }
            if hasApps { topAppsCard(report) }
        }
    }

    private func devicesCard(_ report: BriefReport) -> some View {
        SumCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Devices")
                ForEach(report.devices) { device in
                    HStack(spacing: 10) {
                        Image(systemName: device.kind.symbolName)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(device.kind.displayName)
                            .font(SumType.headline)
                            .frame(width: 60, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous).fill(SumTheme.subtleFill)
                                Capsule(style: .continuous)
                                    .fill(Color.primary)
                                    .frame(width: max(4, geo.size.width * device.share))
                            }
                            .frame(height: 6)
                            .frame(maxHeight: .infinity)
                        }
                        .frame(height: 14)
                        Text(device.trend.format(device.trend.current))
                            .font(SumType.numeric)
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                    .font(SumType.body)
                    .contentShape(Rectangle())
                    .hoverTip { deviceTip(device, comparison: report.comparison) }
                }
            }
        }
    }

    private func deviceTip(_ device: BriefReport.Device, comparison: String) -> some View {
        let duration = device.trend.current
        return VStack(alignment: .leading, spacing: 4) {
            Text(device.kind.displayName).font(SumType.caption.weight(.semibold))
            TooltipRow(label: "Share of total", value: DurationFormatting.percentage(device.share))
            TooltipRow(label: "Focus", value: DurationFormatting.percentage(duration > 0 ? device.focusDuration / duration : 0))
            TooltipRow(label: comparison.sentenceCased, value: DurationFormatting.compact(device.trend.previous))
            TooltipRow(label: "Change", value: device.trend.changeText)
            if let top = device.topAppName {
                TooltipRow(label: "Top app", value: top)
            }
        }
        .frame(minWidth: 170, alignment: .leading)
    }

    private func topAppsCard(_ report: BriefReport) -> some View {
        SumCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Top apps and sites")
                ForEach(report.apps) { row in
                    let app = row.app
                    HStack(spacing: 10) {
                        ActivityIconView(
                            appName: app.appName,
                            bundleID: app.bundleID,
                            domain: app.domain,
                            isWebsite: app.isWebsite,
                            fallbackSymbol: app.category.symbol,
                            size: 20
                        )
                        Text(app.appName)
                            .font(SumType.headline)
                            .lineLimit(1)
                        Circle()
                            .fill(app.category.kind.tintColor)
                            .frame(width: 6, height: 6)
                        Spacer()
                        Text(DurationFormatting.compact(app.duration))
                            .font(SumType.numeric)
                    }
                    .contentShape(Rectangle())
                    .hoverTip { appTip(row, comparison: report.comparison) }
                }
            }
        }
    }

    private func appTip(_ row: BriefReport.App, comparison: String) -> some View {
        let app = row.app
        return VStack(alignment: .leading, spacing: 4) {
            Text(app.appName).font(SumType.caption.weight(.semibold))
            TooltipRow(color: app.category.kind.tintColor, label: app.category.name, value: app.category.kind.displayName)
            TooltipRow(label: "Share of total", value: DurationFormatting.percentage(app.share))
            TooltipRow(label: comparison.sentenceCased, value: DurationFormatting.compact(row.trend.previous))
            TooltipRow(label: "Change", value: row.trend.changeText)
            if !app.deviceKinds.isEmpty {
                TooltipRow(label: "On", value: app.deviceKinds.map(\.displayName).joined(separator: ", "))
            }
        }
        .frame(minWidth: 170, alignment: .leading)
    }

    // MARK: - Skeleton

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
            VStack(alignment: .leading, spacing: isCompact ? 20 : 24) {
                heroSkeleton
                tileSkeleton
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
            lowerDetailsSkeleton
        }
    }

    @ViewBuilder
    private var heroSkeleton: some View {
        if isWide {
            HStack(alignment: .center, spacing: 24) {
                scoreHeroSkeleton(ringSize: 140)
                    .frame(minWidth: 250, maxWidth: 310)
                coachCardSkeleton
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                scoreHeroSkeleton(ringSize: 132)
                coachCardSkeleton
            }
        }
    }

    private func scoreHeroSkeleton(ringSize: CGFloat) -> some View {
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
        .padding(.vertical, isWide ? 8 : 4)
    }

    /// Matches `DailyCoachCard`'s exact geometry: radius 24, padding 20, bold headline, 4-line paragraph,
    /// bottom timestamp + 36×36 circular expand button.
    private var coachCardSkeleton: some View {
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

    @ViewBuilder
    private var lowerDetailsSkeleton: some View {
        if isWide {
            HStack(alignment: .top, spacing: 16) {
                listCardSkeleton(rows: 3)
                listCardSkeleton(rows: 5)
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                listCardSkeleton(rows: 3)
                listCardSkeleton(rows: 5)
            }
        }
    }

    private func listCardSkeleton(rows: Int) -> some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SkeletonBlock(width: 100, height: 11)
                ForEach(0..<rows, id: \.self) { _ in
                    HStack(spacing: 10) {
                        SkeletonBlock(width: 22, height: 22, radius: 6)
                        SkeletonBlock(width: 120, height: 12)
                        Spacer()
                        SkeletonBlock(width: 44, height: 12)
                    }
                }
            }
        }
    }

    /// Matches `BriefKPICard` pixel-for-pixel: padding 14, spacing 8, title, 26pt value, 15pt status, 8pt gauge, 30pt caption.
    private var tileSkeleton: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: kpiColumns), spacing: 12) {
            ForEach(0..<BriefKPIs.overview.count, id: \.self) { _ in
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
    }
}

// MARK: - Words

private extension MetricTrend {
    /// "+12%", "−8%", "No change", or "–" when there was nothing before.
    var changeText: String {
        guard let change else { return "–" }
        if isFlat { return "No change" }
        return "\(change > 0 ? "+" : "−")\(Int((abs(change) * 100).rounded()))%"
    }
}

private extension String {
    /// "yesterday by this time" → "Yesterday by this time".
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}
