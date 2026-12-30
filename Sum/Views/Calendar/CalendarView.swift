import SwiftUI
import SumCore

/// The Calendar tab, after Notion Calendar: a mini month and your calendars on the left, the week (or a day) on the
/// right with a now-line, and a card beside whatever you click. sum.'s planned sessions sit with your Google events
/// and the focus entries you tracked; drag on an empty slot to plan one, drag it to move it, drag its edge to
/// change its length. A planned session in progress keeps its plan fixed (its blocking holds until its end); its entry
/// edits like any.
///
/// Light on the machine: only the week on screen is laid out, once per change; the now-line moves once a minute
/// while the window is seen; Google loads when the tab shows, every five minutes while it stays, and on return
/// to the app. Nothing animates as data arrives.
struct CalendarView: View {
    @State private var model = CalendarModel()
    @State private var isOnScreen = true
    /// Shown as a page (the Mac's detail column, or its own tab on iPhone).
    @State private var isShown = false
    /// Opened or closed with its button; collapsed by default.
    @State private var sidebarChoice: Bool = false
    private var showsSidebar: Bool { sidebarChoice }
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var google: GoogleCalendarService { .shared }
    private var visible: Bool { isOnScreen && isShown }

    /// What makes the layout change, so it is worked out again only then.
    private struct RebuildKey: Equatable {
        var planned: Int
        var events: Int
        var projects: Int
        var running: String?
        var plan: String?
    }

    private struct LoadKey: Equatable {
        var range: DateInterval
        var entries: Int
    }

    var body: some View {
        content
            .background(SumTheme.canvasBackground)
            // Hidden when the window can't be seen or another page is shown (Mac pages are kept, not removed).
            .trackingOnScreen($isOnScreen)
            .onAppear { isShown = true }
            .onDisappear { isShown = false }
            .onChange(of: DashboardState.shared.selectedSection) { _, section in
                if section == .calendar {
                    model.goToToday(animated: false)
                }
            }
            .onChange(of: rebuildKey) { model.rebuild() }
            // Entries across the scrollable window: when it changes, or when entries do, while on screen.
            // Brief 60ms settle so rapidly scrubbing past Calendar cancels before touching SwiftData.
            .task(id: visible ? LoadKey(range: model.windowRange, entries: FocusEntryStore.shared.version) : nil) {
                guard visible else { return }
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                if !model.hasRebuilt { model.rebuild() }
                await model.loadEntries()
            }
            // Google: prefetch previous, current, and next week on show / change of week, then every five minutes.
            .task(id: visible ? model.week : nil) {
                guard visible, google.isConfigured, !google.accounts.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                await google.refreshCalendarsIfStale()
                while !Task.isCancelled {
                    await google.refresh(ranges: model.prefetchWeeks)
                    try? await Task.sleep(for: .seconds(300))
                }
            }
    }

    private var rebuildKey: RebuildKey {
        let focus = FocusTimerController.shared
        return RebuildKey(
            planned: PlannedSessionStore.shared.version,
            events: google.eventsVersion,
            projects: FocusEntryStore.shared.projectsVersion,
            running: focus.isRunning ? "\(focus.entry?.id ?? "")|\(focus.taskName ?? "")|\(focus.projectID ?? "")" : nil,
            plan: focus.plannedOccurrenceID
        )
    }

    @ViewBuilder
    private var content: some View {
        #if os(iOS)
        if sizeClass == .compact {
            CompactCalendar(model: model)
        } else {
            regular
        }
        #else
        regular
        #endif
    }

    private var regular: some View {
        // Borderless, edge-to-edge calendar grid like Notion Calendar; optional sidebar on the right.
        VStack(spacing: 8) {
            CalendarHeader(model: model, showsSidebar: Binding { showsSidebar } set: { sidebarChoice = $0 })
                .padding(.horizontal, 20)
                .padding(.top, PageTop.padding(22))
            HStack(alignment: .top, spacing: 0) {
                CalendarGrid(model: model, days: model.windowDays, visibleDayCount: model.mode == .week ? 7 : 1)
                if showsSidebar {
                    SumTheme.hairline.frame(width: 1)
                    CalendarSidebar(model: model)
                        .frame(width: 224)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
    }
}

// MARK: - Header

/// "December 2026  Week 51", then the accounts, Day / Week, Today, ‹ › and the sidebar.
private struct CalendarHeader: View {
    @Bindable var model: CalendarModel
    @Binding var showsSidebar: Bool

    private var google: GoogleCalendarService { .shared }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(model.title)
                .font(SumType.title)
                .contentTransition(.opacity)
                .animation(SumMotion.page, value: model.title)
            Text("Week \(model.weekNumber)")
                .font(SumType.headline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if google.isRefreshing || !model.entriesLoaded { InlineLoader() }
                AccountAvatars()
                modePicker
                Button("Today") { model.goToToday() }
                    .lineLimit(1)
                    .fixedSize()
                    .font(SumType.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .buttonStyle(.sumRow)
                    .controlTray()
                    .hoverTip { Text("Go to today") }
                HStack(spacing: 0) {
                    iconButton("chevron.left", tip: model.mode == .week ? "Previous week" : "Previous day") { model.step(-1) }
                    iconButton("chevron.right", tip: model.mode == .week ? "Next week" : "Next day") { model.step(1) }
                }
                .controlTray()
                iconButton("sidebar.right", tip: showsSidebar ? "Hide the sidebar" : "Show the sidebar") {
                    withAnimation(SumMotion.page) { showsSidebar.toggle() }
                }
                    .controlTray()
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        }
        .padding(.horizontal, 4)
        .besideSidebarButton()
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(CalendarModel.Mode.allCases) { mode in
                let selected = model.mode == mode
                Button { model.mode = mode } label: {
                    Text(mode.label)
                        .font(SumType.caption.weight(selected ? .semibold : .regular))
                        // Never squeezed into "…" when the header is tight.
                        .fixedSize()
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(RoundedRectangle.sum(SumTheme.compactRadius).fill(selected ? SumTheme.selectedFill : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.sumPress)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .controlTray()
        .animation(SumMotion.snappy, value: model.mode)
    }

    private func iconButton(_ symbol: String, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
        .hoverTip { Text(tip) }
        .accessibilityLabel(tip)
    }
}

/// The connected accounts' pictures, overlapping a little, as Notion shows them.
struct AccountAvatars: View {
    var size: CGFloat = 24

    var body: some View {
        let accounts = GoogleCalendarService.shared.accounts
        HStack(spacing: -6) {
            ForEach(accounts.prefix(3)) { account in
                AccountAvatar(account: account, size: size)
                    .overlay(Circle().strokeBorder(SumTheme.canvasBackground, lineWidth: 2))
            }
        }
        .hoverTip { Text(accounts.map(\.email).joined(separator: "\n")) }
        .opacity(accounts.isEmpty ? 0 : 1)
        .accessibilityHidden(accounts.isEmpty)
    }
}

/// An account's Google picture, or its initial.
struct AccountAvatar: View {
    let account: GoogleAccount
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let url = account.pictureURL.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial
                }
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(account.email)
    }

    private var initial: some View {
        Circle()
            .fill(SumTheme.selectedFill)
            .overlay(
                Text(String((account.name ?? account.email).prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.secondary)
            )
    }
}

// MARK: - Sidebar

/// The mini month, then sum.'s own layers, then every account with its calendars.
private struct CalendarSidebar: View {
    @Bindable var model: CalendarModel

    private var google: GoogleCalendarService { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                MiniMonth(model: model)
                VStack(alignment: .leading, spacing: 2) {
                    SidebarHeading("sum.")
                    LayerRow(title: "Planned sessions", colorHex: CalendarModel.planHex, style: .dashed, isOn: $model.showsPlanned)
                    LayerRow(title: "Focus entries", colorHex: CalendarModel.inkHex, style: .solid, isOn: $model.showsEntries)
                    LayerRow(title: "Scheduled blocks", colorHex: CalendarModel.inkHex, style: .hatched, isOn: $model.showsSchedules)
                }
                if !google.isConfigured || google.accounts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SidebarHeading("Google Calendar")
                        Text(google.isConfigured
                             ? "Connect your Google accounts to see their calendars here and write planned sessions to them."
                             : "Google Calendar isn't set up in this build yet. See Settings › Integrations.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                        Button("Open Integrations") { DashboardState.shared.jumpToSettings(.integrations) }
                            .font(SumType.caption.weight(.semibold))
                            .buttonStyle(.sumPress)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.top, 4)
                    }
                }
                ForEach(google.accounts) { account in
                    VStack(alignment: .leading, spacing: 2) {
                        SidebarHeading(account.email, warning: account.needsReconnect ? "Reconnect in Settings" : nil)
                        // The calendars turned on in Settings; here they are shown or hidden. sum.'s own isn't
                        // listed: its events are the planned sessions above.
                        ForEach(account.contextCalendars.filter { account.isEnabled($0.id) }) { calendar in
                            let ref = account.ref(calendar)
                            CalendarRow(
                                name: calendar.name,
                                colorHex: calendar.colorHex,
                                isOn: Binding { google.isVisible(ref) } set: { google.setVisible(ref, $0) },
                                isDefault: false
                            )
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollIndicators(.never)
    }
}

private struct SidebarHeading: View {
    let title: String
    var warning: String?

    init(_ title: String, warning: String? = nil) {
        self.title = title
        self.warning = warning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(SumType.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(SumType.micro)
                    .foregroundStyle(SumTheme.negative)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
    }
}

/// A calendar: its colour as a square (filled while shown), its name, and "Default" for where new sessions go.
private struct CalendarRow: View {
    let name: String
    let colorHex: String
    @Binding var isOn: Bool
    var isDefault = false

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 9) {
                Swatch(colorHex: colorHex, filled: isOn)
                Text(name)
                    .font(SumType.body)
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isDefault {
                    Text("Default")
                        .font(SumType.micro)
                        .foregroundStyle(SumTheme.faint)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
        .accessibilityValue(isOn ? "Shown" : "Hidden")
    }
}

private struct LayerRow: View {
    let title: String
    let colorHex: String
    let style: Swatch.Style
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 9) {
                Swatch(colorHex: colorHex, filled: isOn, style: style)
                Text(title)
                    .font(SumType.body)
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
        .accessibilityValue(isOn ? "Shown" : "Hidden")
    }
}

/// A calendar's colour square.
struct Swatch: View {
    enum Style { case solid, dashed, hatched }

    let colorHex: String
    var filled = true
    var style: Style = .solid
    var size: CGFloat = 12

    var body: some View {
        let color = Color(hex: colorHex)
        let shape = RoundedRectangle.sum(3)
        ZStack {
            switch style {
            case .solid:
                shape.fill(filled ? color : .clear)
            case .dashed:
                shape.fill(filled ? color.opacity(0.25) : .clear)
                shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1.2, dash: [2, 1.5]))
            case .hatched:
                shape.fill(filled ? SumTheme.selectedFill : .clear)
                if filled { Hatching(color: color.opacity(0.6), spacing: 3).clipShape(shape) }
            }
            if !filled { shape.strokeBorder(color, lineWidth: 1.2) }
        }
        .frame(width: size, height: size)
    }
}

/// Diagonal lines, for scheduled blocks.
struct Hatching: View {
    var color: Color
    var spacing: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Mini month

/// The month with week numbers, today in a red badge and the week (or day) on screen highlighted. Click a day to
/// go to it.
struct MiniMonth: View {
    @Bindable var model: CalendarModel

    var body: some View {
        let calendar = Calendar.current
        let grid = CalendarLayout.monthGrid(for: model.shownMonth)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let weekdays = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
        let month = calendar.component(.month, from: model.shownMonth)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.shownMonth.formatted(.dateTime.month(.wide).year()))
                    .font(SumType.headline)
                Spacer()
                Button { model.stepMonth(-1) } label: { chevron("chevron.up") }
                    .buttonStyle(.sumRow)
                    .accessibilityLabel("Previous month")
                Button { model.stepMonth(1) } label: { chevron("chevron.down") }
                    .buttonStyle(.sumRow)
                    .accessibilityLabel("Next month")
            }
            .padding(.leading, 6)
            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                GridRow {
                    Text("").frame(width: 24)
                    ForEach(Array(weekdays.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(SumType.micro)
                            .foregroundStyle(SumTheme.faint)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(grid, id: \.first) { week in
                    let isShownWeek = model.mode == .week && week.contains { calendar.isDate($0, inSameDayAs: model.anchor) }
                    GridRow {
                        Text("\(CalendarLayout.weekNumber(of: week[3]))")
                            .font(SumType.micro.monospacedDigit())
                            .foregroundStyle(SumTheme.faint)
                            .frame(width: 24)
                        ForEach(week, id: \.self) { day in
                            dayCell(day, inMonth: calendar.component(.month, from: day) == month)
                        }
                    }
                    .background {
                        if isShownWeek {
                            RoundedRectangle.sum(7).fill(SumTheme.selectedFill)
                        }
                    }
                }
            }
        }
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
    }

    private func dayCell(_ day: Date, inMonth: Bool) -> some View {
        let calendar = Calendar.current
        let isToday = calendar.isDateInToday(day)
        let isSelected = model.mode == .day && calendar.isDate(day, inSameDayAs: model.anchor)
        return Button {
            model.selectDay(day)
        } label: {
            Text("\(calendar.component(.day, from: day))")
                .font(SumType.caption.weight(isToday ? .bold : .regular).monospacedDigit())
                .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : SumTheme.faint))
                .frame(width: 24, height: 22)
                .background {
                    if isToday {
                        RoundedRectangle.sum(6).fill(CalendarStyle.red)
                    } else if isSelected {
                        RoundedRectangle.sum(6).fill(SumTheme.selectedFill)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.sumPress)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
    }
}

enum CalendarStyle {
    /// Today and now, as Notion marks them.
    static let red = Color(hex: "#EB4D3D")
}
