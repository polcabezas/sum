#if os(macOS)
import AppKit
#endif
import SwiftUI
import SumCore

/// The days side by side under their names, an all-day row, then 24 hours that scroll both vertically and
/// horizontally (across past and future days/weeks, Notion Calendar style), with every item as a block placed by
/// `CalendarModel`. On the Mac: drag on an empty slot to plan a session (a click plans an hour), drag a planned
/// session to move it, drag its top or bottom edge to change its length. Click anything for its card.
/// Plain reference box storing live scroll offset without triggering SwiftUI `body` invalidation.
private final class ScrollMetrics {
    var offset: CGPoint = .zero
}

struct CalendarGrid: View {
    @Bindable var model: CalendarModel
    let days: [Date]
    /// How many day columns fit across the viewport at once (nil = all `days`, no horizontal scroll).
    var visibleDayCount: Int? = nil
    var hourHeight: CGFloat = 48
    /// The days' names above the grid; off where a week strip above already names the day (iPhone).
    var showsDayHeader = true

    static let gutter: CGFloat = 54
    private static let space = "calendar-grid"
    private static let dayHeaderHeight: CGFloat = 38

    /// The drag in progress, drawn as a ghost block; nothing else redraws while it moves.
    @State private var drag: GridDrag?
    /// The background click that closed a card doesn't also plan a session.
    @State private var swallowing = false
    @State private var problem: String?
    @State private var scrollPosition = ScrollPosition(idType: Never.self, edge: .top)
    /// Non-observed offset store so 120 Hz scrolling never invalidates `body`.
    @State private var metrics = ScrollMetrics()
    @State private var didInitialScroll = false
    @State private var isUserScrolling = false
    @State private var lastColumnWidth: CGFloat = 0
    @State private var allDayHeight: CGFloat = 26
    @Environment(\.onScreen) private var onScreen
    private var isOnScreen: Bool { onScreen.isVisible }

    #if os(macOS)
    private let canDrag = true
    #else
    private let canDrag = false
    #endif

    private var effectiveVisibleCount: Int {
        max(1, min(visibleDayCount ?? days.count, max(days.count, 1)))
    }

    private var isHorizontallyScrollable: Bool {
        days.count > effectiveVisibleCount
    }

    private enum GridDrag: Equatable {
        case create(anchor: Date, current: Date)
        case move(id: String, interval: DateInterval)
        case resize(id: String, interval: DateInterval)

        var id: String? {
            switch self {
            case .create: nil
            case .move(let id, _), .resize(let id, _): id
            }
        }

        var interval: DateInterval {
            switch self {
            case let .create(anchor, current):
                let start = min(anchor, current)
                let end = max(anchor, current)
                return DateInterval(start: start, end: max(end, start.addingTimeInterval(TimeInterval(PlannedRules.snapMinutes * 60))))
            case .move(_, let interval), .resize(_, let interval):
                return interval
            }
        }
    }

    private var calendar: Calendar { .current }

    var body: some View {
        if isHorizontallyScrollable {
            grid
        } else {
            grid
                // Compact single-day view (iPhone): slide when stepping between days.
                .arrives(days) { old, new in
                    if old.count != new.count { return new.count < old.count ? .closer : .wider }
                    guard let from = old.first, let to = new.first, from != to else { return nil }
                    return to > from ? .forward : .back
                }
        }
    }

    private var grid: some View {
        GeometryReader { geo in
            let viewportWidth = max(0, geo.size.width - Self.gutter)
            let columnWidth = max(36, viewportWidth / CGFloat(effectiveVisibleCount))
            let totalWidth = columnWidth * CGFloat(days.count)
            let totalHeight = hourHeight * 24
            let headerHeight = (showsDayHeader ? Self.dayHeaderHeight : 0) + allDayHeight + 1

            #if os(macOS)
            NativeCalendarScrollView(
                gutterWidth: Self.gutter,
                headerHeight: headerHeight,
                contentWidth: totalWidth,
                contentHeight: totalHeight,
                allowsHorizontalScroll: isHorizontallyScrollable,
                columnWidth: columnWidth,
                visibleDayCount: effectiveVisibleCount,
                dayCount: days.count,
                initialOrigin: initialOrigin(columnWidth: columnWidth),
                scrollCommand: scrollCommand(columnWidth: columnWidth),
                onVisibleDayChanged: { centerIndex in
                    guard isHorizontallyScrollable, didInitialScroll,
                          days.indices.contains(centerIndex) else { return }
                    model.updateVisibleDay(days[centerIndex])
                },
                onScrollEnded: { currentOrigin in
                    metrics.offset = currentOrigin
                    guard isHorizontallyScrollable, didInitialScroll else { return nil }
                    let firstIndex = min(days.count - 1, max(0, Int((currentOrigin.x / columnWidth).rounded())))
                    let shiftDays = model.recenterWindowIfNeeded(around: days[firstIndex])
                    guard shiftDays != 0 else { return nil }
                    let newX = max(0, currentOrigin.x - CGFloat(shiftDays) * columnWidth)
                    let adjusted = CGPoint(x: newX, y: currentOrigin.y)
                    metrics.offset = adjusted
                    return adjusted
                },
                onOriginChanged: { origin in
                    metrics.offset = origin
                },
                corner: {
                    cornerCell
                },
                header: {
                    VStack(spacing: 0) {
                        if showsDayHeader {
                            dayHeaderStrip(columnWidth: columnWidth)
                        }
                        allDayStrip(columnWidth: columnWidth)
                            .onGeometryChange(for: CGFloat.self) { max(26, $0.size.height.rounded()) } action: { newHeight in
                                if abs(newHeight - allDayHeight) > 0.5 { allDayHeight = newHeight }
                            }
                        SumTheme.hairline.frame(height: 1)
                    }
                    .frame(width: totalWidth, alignment: .topLeading)
                    .background(SumTheme.canvasBackground)
                },
                gutter: {
                    timeGutter
                        .frame(width: Self.gutter, height: totalHeight, alignment: .topLeading)
                        .background(SumTheme.canvasBackground)
                },
                body: {
                    ZStack(alignment: .topLeading) {
                        gridLines(columnWidth)
                        scheduleBands(columnWidth)
                        emptySlots(columnWidth, width: totalWidth)
                        blocks(columnWidth)
                        ghost(columnWidth)
                        nowLine(columnWidth)
                    }
                    .frame(width: totalWidth, height: totalHeight, alignment: .topLeading)
                    .coordinateSpace(.named(Self.space))
                }
            )
            .overlay(alignment: .top) { problemBanner }
            .onAppear {
                lastColumnWidth = columnWidth
                didInitialScroll = true
            }
            #else
            ScrollView(isHorizontallyScrollable ? [.horizontal, .vertical] : [.vertical]) {
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        gridLines(columnWidth)
                        scheduleBands(columnWidth)
                        emptySlots(columnWidth, width: totalWidth)
                        blocks(columnWidth)
                        ghost(columnWidth)
                        nowLine(columnWidth)
                    }
                    .frame(width: totalWidth, height: totalHeight, alignment: .topLeading)
                    .coordinateSpace(.named(Self.space))
                    .offset(x: Self.gutter, y: headerHeight)

                    timeGutter
                        .frame(width: Self.gutter, height: totalHeight, alignment: .topLeading)
                        .background(SumTheme.canvasBackground)
                        .offset(x: 0, y: headerHeight)
                        .visualEffect { content, proxy in
                            let x = proxy.frame(in: .scrollView).minX
                            return content.offset(x: -x)
                        }
                        .zIndex(9)

                    VStack(spacing: 0) {
                        if showsDayHeader {
                            dayHeaderStrip(columnWidth: columnWidth)
                        }
                        allDayStrip(columnWidth: columnWidth)
                            .onGeometryChange(for: CGFloat.self) { max(26, $0.size.height.rounded()) } action: { newHeight in
                                if abs(newHeight - allDayHeight) > 0.5 { allDayHeight = newHeight }
                            }
                        SumTheme.hairline.frame(height: 1)
                    }
                    .frame(width: totalWidth, alignment: .topLeading)
                    .background(SumTheme.canvasBackground)
                    .offset(x: Self.gutter, y: 0)
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .scrollView).minY
                        return content.offset(y: -y)
                    }
                    .zIndex(10)

                    cornerCell
                        .visualEffect { content, proxy in
                            let frame = proxy.frame(in: .scrollView)
                            return content.offset(x: -frame.minX, y: -frame.minY)
                        }
                        .zIndex(11)
                }
                .frame(width: Self.gutter + totalWidth, height: headerHeight + totalHeight, alignment: .topLeading)
            }
            .scrollPosition($scrollPosition)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                geometry.contentOffset
            } action: { _, newOffset in
                metrics.offset = newOffset
            }
            .onScrollGeometryChange(for: Int.self) { geometry in
                guard isHorizontallyScrollable, columnWidth > 0, !days.isEmpty else { return -1 }
                let firstIndex = Int((geometry.contentOffset.x / columnWidth).rounded())
                return min(days.count - 1, max(0, firstIndex + effectiveVisibleCount / 2))
            } action: { _, centerIndex in
                guard isHorizontallyScrollable, didInitialScroll, isUserScrolling,
                      days.indices.contains(centerIndex) else { return }
                model.updateVisibleDay(days[centerIndex])
            }
            .onScrollPhaseChange { _, newPhase in
                switch newPhase {
                case .interacting, .decelerating, .tracking:
                    isUserScrolling = true
                case .idle:
                    isUserScrolling = false
                    if isHorizontallyScrollable && didInitialScroll {
                        recenterIfNeeded(columnWidth: columnWidth)
                    }
                default:
                    break
                }
            }
            .overlay(alignment: .top) { problemBanner }
            .onAppear {
                lastColumnWidth = columnWidth
                scrollToInitialPosition(columnWidth: columnWidth)
            }
            .onChange(of: columnWidth) { oldWidth, newWidth in
                guard isHorizontallyScrollable, didInitialScroll, oldWidth > 0, abs(oldWidth - newWidth) > 0.5 else {
                    lastColumnWidth = newWidth
                    return
                }
                let fraction = metrics.offset.x / oldWidth
                lastColumnWidth = newWidth
                let newX = max(0, fraction * newWidth)
                metrics.offset.x = newX
                scrollPosition.scrollTo(x: newX, y: metrics.offset.y)
            }
            .onChange(of: model.scrollRequest) { _, request in
                guard let request, isHorizontallyScrollable else { return }
                scrollTo(day: request.day, columnWidth: columnWidth, animated: request.animated)
            }
            #endif
        }
        .task(id: problem) {
            guard problem != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            problem = nil
        }
    }

    private var cornerCell: some View {
        VStack(spacing: 0) {
            if showsDayHeader {
                Text(CalendarLayout.gmtLabel(.current, at: model.anchor))
                    .font(SumType.micro)
                    .foregroundStyle(SumTheme.faint)
                    .frame(width: Self.gutter - 8, height: Self.dayHeaderHeight, alignment: .trailing)
                    .padding(.trailing, 8)
            }
            Text("All day")
                .font(SumType.micro)
                .foregroundStyle(SumTheme.faint)
                .frame(width: Self.gutter - 8, alignment: .trailing)
                .padding(.trailing, 8)
                .padding(.top, 7)
                .frame(height: allDayHeight, alignment: .top)
                .overlay(alignment: .top) { SumTheme.hairline.frame(height: 1) }
            SumTheme.hairline.frame(height: 1)
        }
        .frame(width: Self.gutter, alignment: .topLeading)
        .background(SumTheme.canvasBackground)
    }

    private func initialOrigin(columnWidth: CGFloat) -> CGPoint {
        let y = CGFloat(initialHour) * hourHeight
        let x: CGFloat = isHorizontallyScrollable
            ? (scrollX(for: targetDayForScroll(from: model.anchor), columnWidth: columnWidth) ?? 0)
            : 0
        return CGPoint(x: x, y: y)
    }

    #if os(macOS)
    private func scrollCommand(columnWidth: CGFloat) -> CalendarScrollCommand? {
        guard let request = model.scrollRequest,
              let x = scrollX(for: targetDayForScroll(from: request.day), columnWidth: columnWidth) else { return nil }
        return CalendarScrollCommand(id: request.id, x: x, animated: request.animated)
    }
    #endif

    private var initialHour: Int {
        days.contains(where: calendar.isDateInToday) ? max(0, calendar.component(.hour, from: .now) - 2) : 8
    }

    private func targetDayForScroll(from day: Date) -> Date {
        calendar.startOfDay(for: day)
    }

    private func scrollX(for day: Date, columnWidth: CGFloat) -> CGFloat? {
        guard let index = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: day) }) else { return nil }
        return max(0, CGFloat(index) * columnWidth)
    }

    private func scrollToInitialPosition(columnWidth: CGFloat) {
        let y = CGFloat(initialHour) * hourHeight
        let x: CGFloat
        if isHorizontallyScrollable {
            x = scrollX(for: targetDayForScroll(from: model.anchor), columnWidth: columnWidth) ?? 0
        } else {
            x = 0
        }
        metrics.offset = CGPoint(x: x, y: y)
        scrollPosition.scrollTo(x: x, y: y)
        didInitialScroll = true
    }

    private func scrollTo(day: Date, columnWidth: CGFloat, animated: Bool) {
        guard let x = scrollX(for: targetDayForScroll(from: day), columnWidth: columnWidth) else { return }
        let y = metrics.offset.y
        if animated {
            withAnimation(SumMotion.page) {
                scrollPosition.scrollTo(x: x, y: y)
            }
        } else {
            scrollPosition.scrollTo(x: x, y: y)
        }
    }

    private func recenterIfNeeded(columnWidth: CGFloat) {
        guard columnWidth > 0, !days.isEmpty else { return }
        let firstIndex = min(days.count - 1, max(0, Int((metrics.offset.x / columnWidth).rounded())))
        let firstVisibleDay = days[firstIndex]
        let shiftDays = model.recenterWindowIfNeeded(around: firstVisibleDay)
        if shiftDays != 0 {
            let newX = max(0, metrics.offset.x - CGFloat(shiftDays) * columnWidth)
            metrics.offset = CGPoint(x: newX, y: metrics.offset.y)
            scrollPosition.scrollTo(x: newX, y: metrics.offset.y)
        }
    }

    // MARK: Header rows

    private func dayHeaderStrip(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let isToday = calendar.isDateInToday(day)
                let isNarrow = columnWidth < 64
                // In a narrow column the weekday goes over the date.
                let row = isNarrow ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 5))
                Button {
                    model.mode = .day
                    model.selectDay(day, animated: false)
                } label: {
                    row {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(SumType.caption)
                            .foregroundStyle(isToday ? Color.primary : Color.secondary)
                        Text("\(calendar.component(.day, from: day))")
                            .font(SumType.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isToday ? Color.white : Color.primary)
                            .padding(.horizontal, isToday ? 5 : 0)
                            .padding(.vertical, isToday ? 2 : 0)
                            .background {
                                if isToday { RoundedRectangle.sum(5).fill(CalendarStyle.red) }
                            }
                    }
                    .lineLimit(1)
                    .padding(.leading, isNarrow ? 0 : 8)
                    .frame(width: columnWidth, height: Self.dayHeaderHeight, alignment: isNarrow ? .center : .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.sumPress)
                // One day on screen: the header is just its name, not a way to open it.
                .allowsHitTesting(effectiveVisibleCount > 1)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
            }
        }
    }

    private func allDayStrip(columnWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(days, id: \.self) { day in
                VStack(spacing: 2) {
                    ForEach(model.allDay[day] ?? []) { item in
                        AllDayChip(item: item, model: model)
                    }
                }
                .padding(.horizontal, 3)
                .frame(width: columnWidth, alignment: .top)
            }
        }
        .padding(.vertical, 3)
        .frame(minHeight: 26, alignment: .top)
        .overlay(alignment: .top) { SumTheme.hairline.frame(height: 1) }
    }

    // MARK: The hours (pinned left gutter)

    private var timeGutter: some View {
        ZStack(alignment: .topLeading) {
            hourRows
            nowPill
        }
        .frame(width: Self.gutter, height: hourHeight * 24, alignment: .topLeading)
    }

    /// One row per hour: its time in the gutter.
    private var hourRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                ZStack(alignment: .topLeading) {
                    if hour > 0 {
                        Text(String(format: "%02d:00", hour))
                            .font(SumType.micro.monospacedDigit())
                            .foregroundStyle(SumTheme.faint)
                            .frame(width: Self.gutter - 8, alignment: .trailing)
                            .offset(y: -6)
                    }
                    Color.clear
                }
                .frame(height: hourHeight)
            }
        }
        .accessibilityHidden(true)
    }

    /// The red current-time pill, pinned in the left gutter whenever today is in the window.
    @ViewBuilder
    private var nowPill: some View {
        if let today = days.first(where: calendar.isDateInToday) {
            if isOnScreen {
                SwiftUI.TimelineView(.everyMinute) { context in
                    nowPillView(date: context.date, day: today)
                }
            } else {
                nowPillView(date: .now, day: today)
            }
        }
    }

    private func nowPillView(date: Date, day: Date) -> some View {
        let y = CGFloat(CalendarLayout.minutes(of: date, from: day)) / 60 * hourHeight
        return Text(date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
            .font(SumType.micro.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(CalendarStyle.red))
            .frame(width: Self.gutter - 4, alignment: .trailing)
            .offset(y: y - 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Hour lines across the days and a line between days, as GPU-accelerated solid quads (zero Canvas backing store).
    private func gridLines(_ columnWidth: CGFloat) -> some View {
        let totalWidth = columnWidth * CGFloat(days.count)
        let totalHeight = hourHeight * 24
        return ZStack(alignment: .topLeading) {
            ForEach(1..<24, id: \.self) { hour in
                Rectangle()
                    .fill(SumTheme.hairline)
                    .frame(width: totalWidth, height: 1)
                    .offset(y: CGFloat(hour) * hourHeight)
            }
            ForEach(0..<days.count, id: \.self) { index in
                Rectangle()
                    .fill(SumTheme.hairline)
                    .frame(width: 1, height: totalHeight)
                    .offset(x: CGFloat(index) * columnWidth)
            }
        }
        .frame(width: totalWidth, height: totalHeight, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Scheduled blocks, hatched behind everything: they block on their own, with or without a planned session.
    private func scheduleBands(_ columnWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element) { index, day in
            ForEach(model.schedules[day] ?? [], id: \.self) { band in
                let top = y(of: band.start, on: day)
                let height = max(4, y(of: band.end, on: day) - top)
                ZStack(alignment: .topLeading) {
                    Hatching(color: Color.primary.opacity(0.06), spacing: 7)
                    Text("Scheduled block")
                        .font(SumType.micro)
                        .foregroundStyle(SumTheme.faint)
                        .padding(4)
                }
                .frame(width: columnWidth - 1, height: height, alignment: .topLeading)
                .clipped()
                .position(x: CGFloat(index) * columnWidth + columnWidth / 2 + 0.5, y: top + height / 2)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Making a session

    /// Where a click or drag on an empty slot plans a session.
    @ViewBuilder
    private func emptySlots(_ columnWidth: CGFloat, width: CGFloat) -> some View {
        let target = Color.clear
            .contentShape(Rectangle())
            .frame(width: width, height: hourHeight * 24)
        #if os(macOS)
        target.gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    if drag == nil && !swallowing {
                        // A click away from an open card closes it and plans nothing.
                        if model.selection != nil {
                            swallowing = true
                            model.selection = nil
                            model.discardDraft()
                            return
                        }
                    }
                    // Only a drag plans: a plain click leaves the grid as it was.
                    guard !swallowing, drag != nil || abs(value.translation.height) > 4 || abs(value.translation.width) > 4,
                          let date = date(at: value.location, columnWidth: columnWidth, snap: false) else { return }
                    let anchor = { if case .create(let anchor, _)? = drag { return anchor }; return floorToStep(self.date(at: value.startLocation, columnWidth: columnWidth, snap: false) ?? date) }()
                    drag = .create(anchor: anchor, current: PlannedRules.snap(date))
                }
                .onEnded { value in
                    defer { drag = nil; swallowing = false }
                    guard !swallowing, let interval = drag?.interval, case .create = drag else { return }
                    plan(interval)
                }
        )
        #else
        target.gesture(
            SpatialTapGesture(coordinateSpace: .named(Self.space)).onEnded { value in
                if model.selection != nil {
                    model.selection = nil
                    model.discardDraft()
                    return
                }
                guard let date = date(at: value.location, columnWidth: columnWidth, snap: false) else { return }
                plan(DateInterval(start: floorToStep(date), duration: 3600))
            }
        )
        #endif
    }

    /// A draft over `interval`, its card open. Its start never lies in the past.
    private func plan(_ interval: DateInterval) {
        let now = Date()
        guard interval.end > now.addingTimeInterval(PlannedRules.minimumLength) else {
            problem = "That time is over. Plan from now on."
            return
        }
        let start = max(interval.start, PlannedRules.snap(now.addingTimeInterval(7.5 * 60)))
        model.startDraft(DateInterval(start: start, end: max(interval.end, start.addingTimeInterval(TimeInterval(PlannedRules.snapMinutes * 60)))))
    }

    // MARK: Blocks

    private func blocks(_ columnWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element) { index, day in
            ForEach(model.timed[day] ?? []) { placed in
                // The block being dragged stays (taking it away would cancel the drag), faded under its ghost.
                let frame = frame(of: placed, dayIndex: index, columnWidth: columnWidth)
                block(placed, frame: frame, columnWidth: columnWidth)
                    .opacity(drag?.id == placed.id ? 0.35 : 1)
            }
        }
    }

    private func block(_ placed: PlacedItem, frame: CGRect, columnWidth: CGFloat) -> some View {
        let item = placed.item
        let movable = canDrag && item.isMovable
        return EventBlock(item: item, height: frame.height, isSelected: model.selection == item.id)
            .frame(width: frame.width, height: frame.height)
            .overlay(alignment: .top) {
                if movable { resizeHandle(item, edge: .top) }
            }
            .overlay(alignment: .bottom) {
                if movable { resizeHandle(item, edge: .bottom) }
            }
            .gesture(moveGesture(item, columnWidth: columnWidth), including: movable ? .all : .subviews)
            .onTapGesture { model.selection = item.id }
            .popover(isPresented: selectionBinding(item.id), arrowEdge: .trailing) {
                CalendarItemCard(item: item, model: model)
            }
            .position(x: frame.midX, y: frame.midY)
    }

    private func selectionBinding(_ id: String) -> Binding<Bool> {
        Binding {
            model.selection == id
        } set: { shown in
            guard !shown, model.selection == id else { return }
            model.selection = nil
            if id == CalendarModel.draftID { model.discardDraft() }
        }
    }

    private func moveGesture(_ item: CalendarItem, columnWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let minutes = (value.translation.height / hourHeight * 60 / CGFloat(PlannedRules.snapMinutes)).rounded() * CGFloat(PlannedRules.snapMinutes)
                let dayShift = days.count > 1 ? Int((value.translation.width / columnWidth).rounded()) : 0
                let shifted = item.interval.start.addingTimeInterval(TimeInterval(minutes) * 60)
                let start = calendar.date(byAdding: .day, value: dayShift, to: shifted) ?? shifted
                drag = .move(id: item.id, interval: DateInterval(start: start, duration: item.interval.duration))
            }
            .onEnded { _ in
                if let drag { commit(item, to: drag.interval) }
                drag = nil
            }
    }

    private func resizeHandle(_ item: CalendarItem, edge: VerticalEdge) -> some View {
        Color.clear
            .frame(height: 6)
            .contentShape(Rectangle())
            #if os(macOS)
            .pointerStyle(.frameResize(position: edge == .top ? .top : .bottom))
            #endif
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let step = TimeInterval(PlannedRules.snapMinutes * 60)
                        var interval = item.interval
                        if edge == .bottom {
                            let end = PlannedRules.snap(item.interval.end.addingTimeInterval(value.translation.height / hourHeight * 3600))
                            interval = DateInterval(start: interval.start, end: max(end, interval.start.addingTimeInterval(step)))
                        } else {
                            let start = PlannedRules.snap(item.interval.start.addingTimeInterval(value.translation.height / hourHeight * 3600))
                            interval = DateInterval(start: min(start, interval.end.addingTimeInterval(-step)), end: interval.end)
                        }
                        drag = .resize(id: item.id, interval: interval)
                    }
                    .onEnded { _ in
                        if let drag { commit(item, to: drag.interval) }
                        drag = nil
                    }
            )
    }

    /// A move or resize lands: a draft just takes it; a planned session is placed by the rules or springs back.
    private func commit(_ item: CalendarItem, to interval: DateInterval) {
        guard interval != item.interval else { return }
        switch item.kind {
        case .draft:
            guard var draft = model.draft else { return }
            draft.start = max(interval.start, PlannedRules.snap(Date().addingTimeInterval(7.5 * 60)))
            draft.end = max(interval.end, draft.start.addingTimeInterval(PlannedRules.minimumLength))
            model.updateDraft(draft)
        case .planned(let occurrence):
            var session = occurrence.session
            session.start = interval.start
            session.end = interval.end
            if case .failure(let reason) = PlannedSessionStore.shared.update(session) {
                problem = Self.describe(reason)
            }
        case .entry(let record):
            // What happened can't reach into the future; it's fitted between this device's other entries.
            let now = Date()
            guard interval.start < now else {
                problem = "Entries can't start in the future."
                return
            }
            let end = min(interval.end, now)
            guard end.timeIntervalSince(interval.start) >= 1,
                  FocusEntryStore.shared.updateEntry(
                      id: record.id,
                      task: record.taskName ?? FocusEntry.displayTask(of: record),
                      projectID: record.projectID,
                      interval: DateInterval(start: interval.start, end: end)
                  ) != nil else {
                problem = "Another entry already covers that time."
                return
            }
        default:
            return
        }
    }

    static func describe(_ problem: PlannedRules.Problem) -> String {
        switch problem {
        case .locked: "It's running: nothing changes until it ends."
        case .tooShort: "Planned sessions last at least 5 minutes."
        case .tooLong: "Planned sessions last at most 16 hours."
        case .inPast: "That time is over. Plan from now on."
        case .overlaps(let id) where id == "running": "A locked session runs then."
        case .overlaps: "Another planned session is there already."
        }
    }

    /// The block being dragged, where it would land.
    @ViewBuilder
    private func ghost(_ columnWidth: CGFloat) -> some View {
        if let drag, let index = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: drag.interval.start) }) {
            let interval = drag.interval
            let day = days[index]
            let top = y(of: interval.start, on: day)
            let bottom = y(of: min(interval.end, calendar.date(byAdding: .day, value: 1, to: day) ?? interval.end), on: day)
            let height = max(14, bottom - top - 1)
            let item = drag.id.flatMap { model.itemsByID[$0] }
            let shown = CalendarItem(
                id: "ghost",
                kind: .draft,
                interval: interval,
                title: item?.title ?? "New session",
                colorHex: item?.colorHex ?? GoogleCalendarService.shared.colorHex(GoogleCalendarService.shared.calendarForNewSessions) ?? CalendarModel.planHex
            )
            EventBlock(item: shown, height: height, isSelected: true)
                .frame(width: columnWidth - 8, height: height)
                .position(x: CGFloat(index) * columnWidth + columnWidth / 2 - 1, y: top + height / 2)
                .allowsHitTesting(false)
        }
    }

    // MARK: Now

    @ViewBuilder
    private func nowLine(_ columnWidth: CGFloat) -> some View {
        if let todayIndex = days.firstIndex(where: calendar.isDateInToday) {
            if isOnScreen {
                SwiftUI.TimelineView(.everyMinute) { context in
                    NowLine(date: context.date, day: days[todayIndex], todayIndex: todayIndex, dayCount: days.count, columnWidth: columnWidth, hourHeight: hourHeight)
                        // Planned sessions start and end on the minute: the blocks follow.
                        .onChange(of: context.date) { model.rebuild() }
                }
            } else {
                NowLine(date: .now, day: days[todayIndex], todayIndex: todayIndex, dayCount: days.count, columnWidth: columnWidth, hourHeight: hourHeight)
            }
        }
    }

    @ViewBuilder
    private var problemBanner: some View {
        if let problem {
            Text(problem)
                .font(SumType.caption.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(SumTheme.negative))
                .padding(.top, 44)
                .transition(.opacity)
        }
    }

    // MARK: Geometry

    private func y(of date: Date, on day: Date) -> CGFloat {
        CGFloat(CalendarLayout.minutes(of: date, from: day)) / 60 * hourHeight
    }

    private func frame(of placed: PlacedItem, dayIndex: Int, columnWidth: CGFloat) -> CGRect {
        let day = days[dayIndex]
        let top = y(of: placed.interval.start, on: day)
        let height = max(16, y(of: placed.interval.end, on: day) - top - 1)
        // A little room on the right of each day, to click an empty slot beside its blocks.
        let usable = columnWidth - 10
        let width = usable / CGFloat(placed.slot.columns)
        let x = CGFloat(dayIndex) * columnWidth + 2 + CGFloat(placed.slot.column) * width
        return CGRect(x: x, y: top, width: max(10, width - 2), height: height)
    }

    /// The time at a point of the grid.
    private func date(at point: CGPoint, columnWidth: CGFloat, snap: Bool) -> Date? {
        guard point.x >= 0, !days.isEmpty else { return nil }
        let index = min(days.count - 1, max(0, Int(point.x / columnWidth)))
        let minutes = min(24 * 60, max(0, point.y / hourHeight * 60))
        let date = days[index].addingTimeInterval(TimeInterval(minutes) * 60)
        return snap ? PlannedRules.snap(date) : date
    }

    private func floorToStep(_ date: Date) -> Date {
        let day = calendar.startOfDay(for: date)
        let step = TimeInterval(PlannedRules.snapMinutes * 60)
        return day.addingTimeInterval((date.timeIntervalSince(day) / step).rounded(.down) * step)
    }
}

/// The red line at the current time: strong across today, faint across the other days.
private struct NowLine: View {
    let date: Date
    let day: Date
    let todayIndex: Int
    let dayCount: Int
    let columnWidth: CGFloat
    let hourHeight: CGFloat

    var body: some View {
        let y = CGFloat(CalendarLayout.minutes(of: date, from: day)) / 60 * hourHeight
        let todayX = CGFloat(todayIndex) * columnWidth
        ZStack(alignment: .topLeading) {
            CalendarStyle.red.opacity(0.35)
                .frame(width: CGFloat(dayCount) * columnWidth, height: 1)
                .offset(x: 0, y: y)
            CalendarStyle.red
                .frame(width: columnWidth, height: 2)
                .offset(x: todayX, y: y - 0.5)
            Circle()
                .fill(CalendarStyle.red)
                .frame(width: 7, height: 7)
                .offset(x: todayX - 3.5, y: y - 3)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - A block

/// One item on the grid. Google events: tinted in their calendar's colour with a solid bar. Planned sessions: a
/// dashed outline, still to happen. Entries: filled, what happened. Running: filled with a lock.
struct EventBlock: View {
    let item: CalendarItem
    let height: CGFloat
    var isSelected = false
    @Environment(\.colorScheme) private var colorScheme

    private var isPastGoogle: Bool {
        if case .google = item.kind { return item.interval.end <= Date() }
        return false
    }

    var body: some View {
        let color = Color(hex: item.colorHex)
        let shape = RoundedRectangle.sum(6)
        let compact = height < 34
        let faded = isPastGoogle && !isSelected
        HStack(alignment: .top, spacing: 0) {
            if showsBar {
                UnevenRoundedRectangle(
                    topLeadingRadius: 6,
                    bottomLeadingRadius: 6,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 0,
                    style: .continuous
                )
                .fill(color.opacity(faded ? 0.4 : 1))
                .frame(width: 3)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    Text(compact ? "\(item.title), \(start)" : item.title)
                        .font(SumType.caption.weight(.semibold))
                        .lineLimit(compact ? 1 : max(1, Int((height - 18) / 15)))
                }
                if !compact {
                    Text(subtitle)
                        .font(SumType.micro.monospacedDigit())
                        .opacity(0.8)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(faded ? Color.secondary.opacity(0.75) : textColor)
            .padding(.horizontal, 5)
            .padding(.vertical, compact ? 1 : 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(fill(color)))
        .overlay {
            switch item.kind {
            case .planned, .draft:
                shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1.2, dash: [4, 2.5]))
            case .ended(_, let outcome):
                shape.strokeBorder(outcome.status == .missed ? Color.secondary.opacity(0.5) : color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
            default:
                EmptyView()
            }
        }
        .overlay {
            if isSelected { shape.strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5) }
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kindLabel): \(item.title), \(start) to \(end)")
        .accessibilityAddTraits(.isButton)
    }

    private var start: String { item.interval.start.formatted(date: .omitted, time: .shortened) }
    private var end: String { item.interval.end.formatted(date: .omitted, time: .shortened) }

    private var subtitle: String {
        let range = "\(start)–\(end)"
        switch item.kind {
        case .running(let occurrence): return "\(range) · \(occurrence.session.blocksApps ? "blocking until \(end)" : "in progress")"
        case .ended(_, let outcome): return "\(outcome.status.label) · \(outcome.summary)"
        case .live: return "\(start)–now"
        default: return item.detail.map { "\(range) · \($0)" } ?? range
        }
    }

    static func symbol(_ status: PlannedOutcome.Status) -> String {
        switch status {
        case .done: "checkmark.circle"
        case .partial, .endedEarly: "circle.lefthalf.filled"
        case .missed: "xmark.circle"
        case .upcoming, .running: "scope"
        }
    }

    private var showsBar: Bool {
        if case .google = item.kind { return true }
        return false
    }

    private var symbol: String? {
        switch item.kind {
        case .planned, .draft: "scope"
        case .running(let occurrence): occurrence.session.blocksApps ? "lock.fill" : "scope"
        case .ended(_, let outcome): Self.symbol(outcome.status)
        case .live: "record.circle"
        case .entry where item.fromPlan: "checkmark"
        default: nil
        }
    }

    private var solid: Bool {
        switch item.kind {
        case .entry, .live: true
        default: false
        }
    }

    private func fill(_ color: Color) -> Color {
        let dark = colorScheme == .dark
        switch item.kind {
        case .running: return color.opacity(dark ? 0.16 : 0.12)
        case .entry, .live: return color.opacity(dark ? 0.78 : 0.85)
        case .ended(_, let outcome): return outcome.status == .missed ? SumTheme.subtleFill : color.opacity(dark ? 0.08 : 0.06)
        case .planned, .draft: return color.opacity(isSelected ? 0.26 : (dark ? 0.18 : 0.12))
        case .google:
            if isPastGoogle && !isSelected {
                return color.opacity(dark ? 0.14 : 0.1)
            }
            return color.opacity(isSelected ? (dark ? 0.45 : 0.32) : (dark ? 0.3 : 0.2))
        }
    }

    private var textColor: Color {
        if solid { return .white }
        if case .ended = item.kind { return .secondary }
        return .primary
    }

    private var kindLabel: String {
        switch item.kind {
        case .planned, .draft: "Planned session"
        case .running: "Planned session, running"
        case .ended(_, let outcome): "Planned session, \(outcome.status.label.lowercased())"
        case .entry: "Focus entry"
        case .live: "Timer running"
        case .google: "Event"
        }
    }
}

/// An all-day event: a short bar in the all-day row.
private struct AllDayChip: View {
    let item: CalendarItem
    @Bindable var model: CalendarModel

    var body: some View {
        let color = Color(hex: item.colorHex)
        let isPast = item.interval.end <= Date()
        Text(item.title)
            .font(SumType.micro.weight(.semibold))
            .foregroundStyle(isPast ? Color.secondary.opacity(0.75) : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle.sum(5).fill(color.opacity(isPast ? 0.14 : 0.28)))
            .contentShape(RoundedRectangle.sum(5))
            .onTapGesture { model.selection = item.id }
            .popover(isPresented: Binding { model.selection == item.id } set: { if !$0, model.selection == item.id { model.selection = nil } }, arrowEdge: .bottom) {
                CalendarItemCard(item: item, model: model)
            }
    }
}

#if os(macOS)
private struct CalendarScrollCommand: Equatable {
    var id: UUID
    var x: CGFloat
    var animated: Bool
}

/// Pure AppKit 120 Hz ProMotion scroll container for the Calendar grid.
///
/// Mirrors how Apple Calendar and Notion Calendar achieve locked 120 fps scrolling with near-zero CPU:
/// - `bodyScrollView` is a layer-backed `NSScrollView` with scrollbars hidden (`hasVerticalScroller = false`,
///   `hasHorizontalScroller = false`) driving native trackpad momentum, inertia, and rubber-banding.
/// - `headerClipView` and `gutterClipView` sync via `NSView.boundsDidChangeNotification` inside
///   `CATransaction.setDisableActions(true)` — zero SwiftUI `.visualEffect`, zero `@State` updates, and
///   zero `AttributeGraph` invalidation during scrolling.
/// - SwiftUI is notified only when the integer center visible day actually changes (at most once per day crossed)
///   and when live scrolling finishes (for seamless edge recentering).
private struct NativeCalendarScrollView<Corner: View, Header: View, Gutter: View, BodyContent: View>: NSViewRepresentable {
    var gutterWidth: CGFloat
    var headerHeight: CGFloat
    var contentWidth: CGFloat
    var contentHeight: CGFloat
    var allowsHorizontalScroll: Bool
    var columnWidth: CGFloat
    var visibleDayCount: Int
    var dayCount: Int
    var initialOrigin: CGPoint
    var scrollCommand: CalendarScrollCommand?
    var onVisibleDayChanged: (Int) -> Void
    var onScrollEnded: (CGPoint) -> CGPoint?
    var onOriginChanged: (CGPoint) -> Void
    @ViewBuilder var corner: () -> Corner
    @ViewBuilder var header: () -> Header
    @ViewBuilder var gutter: () -> Gutter
    @ViewBuilder var body: () -> BodyContent

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(
            corner: NSHostingView(rootView: corner()),
            header: NSHostingView(rootView: header()),
            gutter: NSHostingView(rootView: gutter()),
            body: NSHostingView(rootView: body())
        )
        let coord = context.coordinator
        coord.container = view
        coord.setupObservers()
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        let coord = context.coordinator
        coord.onVisibleDayChanged = onVisibleDayChanged
        coord.onScrollEnded = onScrollEnded
        coord.onOriginChanged = onOriginChanged
        coord.columnWidth = columnWidth
        coord.visibleDayCount = visibleDayCount
        coord.dayCount = dayCount
        coord.allowsHorizontalScroll = allowsHorizontalScroll

        let oldColumnWidth = coord.lastColumnWidth
        coord.lastColumnWidth = columnWidth

        view.cornerHost.rootView = corner()
        view.headerHost.rootView = header()
        view.gutterHost.rootView = gutter()
        view.bodyHost.rootView = body()

        view.gutterWidth = gutterWidth
        view.headerHeight = headerHeight
        view.contentWidth = contentWidth
        view.contentHeight = contentHeight
        view.bodyScroll.hasHorizontalScroller = false
        view.bodyScroll.hasVerticalScroller = false
        view.bodyScroll.horizontalScrollElasticity = allowsHorizontalScroll ? .allowed : .none
        view.bodyScroll.verticalScrollElasticity = .allowed
        view.updateFrames()

        if !coord.didInitialScroll {
            coord.didInitialScroll = true
            coord.scrollImmediate(to: initialOrigin)
        } else if allowsHorizontalScroll, oldColumnWidth > 0, abs(oldColumnWidth - columnWidth) > 0.5 {
            // Preserve the leftmost visible day when resizing window or switching Day/Week mode.
            let current = view.bodyScroll.contentView.bounds.origin
            let fraction = current.x / oldColumnWidth
            coord.scrollImmediate(to: CGPoint(x: max(0, fraction * columnWidth), y: current.y))
        }

        if let cmd = scrollCommand, cmd.id != coord.lastCommandID {
            coord.lastCommandID = cmd.id
            let y = view.bodyScroll.contentView.bounds.origin.y
            coord.scroll(to: CGPoint(x: cmd.x, y: y), animated: cmd.animated)
        }
    }

    static func dismantleNSView(_ nsView: ContainerView, coordinator: Coordinator) {
        coordinator.teardownObservers()
    }

    /// Flipped clip view so y=0 is the top of the calendar grid.
    final class FlippedClipView: NSClipView {
        override var isFlipped: Bool { true }
    }

    final class ContainerView: NSView {
        override var isFlipped: Bool { true }

        let cornerHost: NSHostingView<Corner>
        let headerHost: NSHostingView<Header>
        let gutterHost: NSHostingView<Gutter>
        let bodyHost: NSHostingView<BodyContent>

        let headerClip = FlippedClipView()
        let gutterClip = FlippedClipView()
        let bodyScroll = NSScrollView()

        var gutterWidth: CGFloat = 54
        var headerHeight: CGFloat = 65
        var contentWidth: CGFloat = 1000
        var contentHeight: CGFloat = 1152

        init(
            corner: NSHostingView<Corner>,
            header: NSHostingView<Header>,
            gutter: NSHostingView<Gutter>,
            body: NSHostingView<BodyContent>
        ) {
            self.cornerHost = corner
            self.headerHost = header
            self.gutterHost = gutter
            self.bodyHost = body
            super.init(frame: .zero)
            wantsLayer = true

            let bodyClip = FlippedClipView()
            bodyClip.drawsBackground = false
            bodyClip.wantsLayer = true
            bodyClip.postsBoundsChangedNotifications = true
            bodyScroll.contentView = bodyClip
            bodyScroll.documentView = bodyHost
            bodyScroll.drawsBackground = false
            bodyScroll.hasVerticalScroller = false
            bodyScroll.hasHorizontalScroller = false
            bodyScroll.autohidesScrollers = true
            bodyScroll.borderType = .noBorder
            bodyScroll.wantsLayer = true
            bodyHost.wantsLayer = true

            headerClip.drawsBackground = false
            headerClip.wantsLayer = true
            headerClip.documentView = headerHost
            headerHost.wantsLayer = true

            gutterClip.drawsBackground = false
            gutterClip.wantsLayer = true
            gutterClip.documentView = gutterHost
            gutterHost.wantsLayer = true

            cornerHost.wantsLayer = true

            addSubview(bodyScroll)
            addSubview(gutterClip)
            addSubview(headerClip)
            addSubview(cornerHost)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            updateFrames()
        }

        func updateFrames() {
            let w = bounds.width
            let h = bounds.height
            guard w > 0, h > 0 else { return }

            let bodyW = max(0, w - gutterWidth)
            let bodyH = max(0, h - headerHeight)

            cornerHost.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: headerHeight)
            headerClip.frame = CGRect(x: gutterWidth, y: 0, width: bodyW, height: headerHeight)
            gutterClip.frame = CGRect(x: 0, y: headerHeight, width: gutterWidth, height: bodyH)
            bodyScroll.frame = CGRect(x: gutterWidth, y: headerHeight, width: bodyW, height: bodyH)

            let clampedW = max(contentWidth, bodyW)
            let clampedH = max(contentHeight, bodyH)
            headerHost.frame = CGRect(x: 0, y: 0, width: clampedW, height: headerHeight)
            gutterHost.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: clampedH)
            bodyHost.frame = CGRect(x: 0, y: 0, width: clampedW, height: clampedH)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var container: ContainerView?
        private var tokens: [NSObjectProtocol] = []

        var didInitialScroll = false
        var lastCommandID: UUID?
        var lastCenterIndex: Int = -1
        var lastColumnWidth: CGFloat = 0

        var columnWidth: CGFloat = 100
        var visibleDayCount: Int = 7
        var dayCount: Int = 35
        var allowsHorizontalScroll = true

        var onVisibleDayChanged: ((Int) -> Void)?
        var onScrollEnded: ((CGPoint) -> CGPoint?)?
        var onOriginChanged: ((CGPoint) -> Void)?

        func setupObservers() {
            guard let container else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: container.bodyScroll.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleBoundsChange() }
            })
            tokens.append(center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: container.bodyScroll,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleScrollEnded() }
            })
        }

        func teardownObservers() {
            let center = NotificationCenter.default
            for token in tokens { center.removeObserver(token) }
            tokens.removeAll()
        }

        private func handleBoundsChange() {
            guard let container else { return }
            let origin = container.bodyScroll.contentView.bounds.origin

            // Lock header & gutter directly in the same Core Animation commit — zero SwiftUI work!
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.headerClip.scroll(to: NSPoint(x: max(0, origin.x), y: 0))
            container.gutterClip.scroll(to: NSPoint(x: 0, y: max(0, origin.y)))
            CATransaction.commit()

            onOriginChanged?(origin)

            // Only notify SwiftUI when the first visible day actually crosses a boundary.
            if allowsHorizontalScroll, columnWidth > 0, dayCount > 0 {
                let firstIndex = min(dayCount - 1, max(0, Int((origin.x / columnWidth).rounded())))
                if firstIndex != lastCenterIndex {
                    lastCenterIndex = firstIndex
                    onVisibleDayChanged?(firstIndex)
                }
            }
        }

        private func handleScrollEnded() {
            guard let container else { return }
            let origin = container.bodyScroll.contentView.bounds.origin
            if let adjusted = onScrollEnded?(origin) {
                scrollImmediate(to: adjusted)
            }
        }

        func scrollImmediate(to origin: CGPoint) {
            guard let container else { return }
            let maxX = max(0, container.bodyHost.frame.width - container.bodyScroll.contentView.bounds.width)
            let maxY = max(0, container.bodyHost.frame.height - container.bodyScroll.contentView.bounds.height)
            let clamped = NSPoint(x: min(maxX, max(0, origin.x)), y: min(maxY, max(0, origin.y)))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.bodyScroll.contentView.scroll(to: clamped)
            container.bodyScroll.reflectScrolledClipView(container.bodyScroll.contentView)
            container.headerClip.scroll(to: NSPoint(x: clamped.x, y: 0))
            container.gutterClip.scroll(to: NSPoint(x: 0, y: clamped.y))
            CATransaction.commit()
            onOriginChanged?(clamped)
        }

        func scroll(to origin: CGPoint, animated: Bool) {
            guard let container else { return }
            if !animated {
                scrollImmediate(to: origin)
                return
            }
            let maxX = max(0, container.bodyHost.frame.width - container.bodyScroll.contentView.bounds.width)
            let maxY = max(0, container.bodyHost.frame.height - container.bodyScroll.contentView.bounds.height)
            let clamped = NSPoint(x: min(maxX, max(0, origin.x)), y: min(maxY, max(0, origin.y)))
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                container.bodyScroll.contentView.animator().setBoundsOrigin(clamped)
            }
        }
    }
}
#endif
