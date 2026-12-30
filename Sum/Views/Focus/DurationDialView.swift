import SwiftUI
import SumCore

/// Toggl-style interactive 60-minute circular duration dial.
///
/// - **Running mode (`isRunning == true`):** Shows a draggable Play (`▶`) handle to scrub `start` forward/backward
///   across minutes, hours, and midnight, with `end` pinned to `now`.
/// - **Stopped mode (`isRunning == false`):** Shows draggable Play (`▶`) for `start`, Stop (`■`) for `end`, and an
///   opposite-vertex slide dot (`•`) outside the ring that shifts both `start` and `end` together while keeping
///   duration constant. Also includes an optional `ROUND DURATION` button below the center readout.
struct DurationDialView: View {
    @Binding var start: Date
    @Binding var end: Date
    let isRunning: Bool
    var minStart: Date = .distantPast
    var maxEnd: Date = Date()
    var accent: Color = .accentColor
    var onTapDuration: (() -> Void)?

    @State private var activeHandle: Handle?
    @State private var lastDragAngle: Double?
    /// Accumulates fractional minute movement so dragging stays smooth and quantized cleanly to minutes.
    @State private var residualMinutes: Double = 0
    @State private var hapticMinute: Int = 0

    private enum Handle {
        case start
        case end
        case slide
    }

    private let dialSize: CGFloat = 248
    private let dialPadding: CGFloat = 24
    private let ringWidth: CGFloat = 24
    private let handleSize: CGFloat = 34
    private let slideDotRadiusOffset: CGFloat = 24

    private var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    private var startAngle: Double { Self.angle(for: start) }
    private var endAngle: Double { Self.angle(for: end) }

    /// The sweep from `startAngle` clockwise to `endAngle` (full 2π circle when duration >= 60 min).
    private var sweepRadians: Double {
        if duration >= 3600 { return .pi * 2 }
        var diff = endAngle - startAngle
        if diff < 0 { diff += .pi * 2 }
        return max(0.02, diff)
    }

    /// Angle of the opposite-vertex slide dot: opposite the midpoint of the arc (matching Toggl Track).
    private var slideDotAngle: Double {
        let mid: Double
        if duration >= 3600 {
            mid = endAngle
        } else {
            mid = startAngle + sweepRadians / 2
        }
        return Self.normalized(mid + .pi)
    }

    var body: some View {
        let totalSize = dialSize + dialPadding * 2
        let ringRadius = (dialSize - ringWidth) / 2 - 14
        let center = CGPoint(x: totalSize / 2, y: totalSize / 2)

        ZStack {
            // Base dial track + 60 minute ticks + active arc.
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let track = Path(ellipseIn: CGRect(x: c.x - ringRadius, y: c.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                ctx.stroke(track, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))

                // Active arc.
                var arc = Path()
                if sweepRadians >= .pi * 1.999 {
                    arc.addArc(center: c, radius: ringRadius, startAngle: .radians(0), endAngle: .radians(.pi * 2), clockwise: false)
                } else {
                    arc.addArc(center: c, radius: ringRadius, startAngle: .radians(startAngle), endAngle: .radians(startAngle + sweepRadians), clockwise: false)
                }
                ctx.stroke(arc, with: .color(accent.opacity(0.78)), style: StrokeStyle(lineWidth: ringWidth, lineCap: .butt))

                // 60 concentric minute ticks inside the ring (12 major ticks at 5-minute marks).
                let tickOuter = ringRadius - ringWidth / 2 - 8
                for minute in 0..<60 {
                    let isMajor = minute % 5 == 0
                    let isCardinal = minute % 15 == 0
                    let length: CGFloat = isCardinal ? 8 : (isMajor ? 6 : 3.5)
                    let tickInner = tickOuter - length
                    let a = (Double(minute) / 60.0) * .pi * 2 - .pi / 2
                    var tick = Path()
                    tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * tickInner, y: c.y + CGFloat(sin(a)) * tickInner))
                    tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * tickOuter, y: c.y + CGFloat(sin(a)) * tickOuter))
                    ctx.stroke(tick, with: .color(.primary.opacity(isCardinal ? 0.45 : (isMajor ? 0.28 : 0.14))), lineWidth: isMajor ? 1.5 : 1)
                }
            }
            .frame(width: totalSize, height: totalSize)

            // Center duration box + optional ROUND DURATION button.
            VStack(spacing: 8) {
                Button {
                    onTapDuration?()
                } label: {
                    formattedDurationText
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SumTheme.cardBackground.opacity(0.75)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SumTheme.inputBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(onTapDuration == nil)

                if !isRunning {
                    Button("ROUND DURATION") {
                        roundDuration()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(accent)
                    .buttonStyle(.sumPress)
                }
            }

            // Opposite-vertex slide dot (stopped entries only): slides both start & end together.
            if !isRunning {
                let dotPos = point(center: center, radius: ringRadius + slideDotRadiusOffset, angle: slideDotAngle)
                Circle()
                    .fill(accent)
                    .frame(width: activeHandle == .slide ? 16 : 12, height: activeHandle == .slide ? 16 : 12)
                    .padding(14) // generous hit target
                    .contentShape(Circle())
                    .position(dotPos)
                    .accessibilityLabel("Move entire session")
                    .accessibilityHint("Drag around the dial to move start and end together")
                    .gesture(dragGesture(for: .slide, center: center))
            }

            // Stop handle (■) — scrubs end time (stopped entries only).
            if !isRunning {
                let endPos = point(center: center, radius: ringRadius, angle: endAngle)
                dialHandle(symbol: "stop.fill", color: SumTheme.negative, active: activeHandle == .end)
                    .position(endPos)
                    .zIndex(activeHandle == .end ? 3 : 1)
                    .accessibilityLabel("End time handle")
                    .gesture(dragGesture(for: .end, center: center))
            }

            // Play handle (▶) — scrubs start time (kept above Stop when overlapping at 0m/60m unless Stop is active).
            let startPos = point(center: center, radius: ringRadius, angle: startAngle)
            dialHandle(symbol: "play.fill", color: accent, active: activeHandle == .start)
                .position(startPos)
                .zIndex(activeHandle == .start ? 3 : 2)
                .accessibilityLabel("Start time handle")
                .gesture(dragGesture(for: .start, center: center))
        }
        .coordinateSpace(name: "durationDial")
        .frame(width: totalSize, height: totalSize)
        .frame(maxWidth: .infinity)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: hapticMinute)
        #endif
    }

    private var formattedDurationText: some View {
        let total = max(0, Int(duration.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(String(format: "%d:%02d", h, m))
                .font(.system(size: 32, weight: .bold, design: .rounded))
            Text(String(format: ":%02d", s))
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
    }

    private func dialHandle(symbol: String, color: Color, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color.black.opacity(0.85))
            .frame(width: handleSize, height: handleSize)
            .background(Circle().fill(color))
            .overlay(Circle().strokeBorder(color.opacity(0.35), lineWidth: active ? 6 : 3))
            .scaleEffect(active ? 1.12 : 1)
            .animation(SumMotion.snappy, value: active)
            .padding(8) // generous touch target
            .contentShape(Circle())
    }

    private func dragGesture(for handle: Handle, center: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("durationDial"))
            .onChanged { value in
                let angle = atan2(Double(value.location.y - center.y), Double(value.location.x - center.x))
                if activeHandle != handle {
                    activeHandle = handle
                    lastDragAngle = angle
                    residualMinutes = 0
                    return
                }
                guard let prev = lastDragAngle else {
                    lastDragAngle = angle
                    return
                }
                var delta = angle - prev
                // Wrap across -π / +π seam smoothly.
                if delta > .pi { delta -= .pi * 2 }
                if delta < -.pi { delta += .pi * 2 }
                lastDragAngle = angle

                // 2π radians == 60 minutes.
                let deltaMinutes = (delta / (.pi * 2)) * 60.0
                residualMinutes += deltaMinutes
                let wholeMinutes = Int(residualMinutes.rounded(.towardZero))
                guard wholeMinutes != 0 else { return }
                residualMinutes -= Double(wholeMinutes)
                apply(minutes: wholeMinutes, to: handle)
            }
            .onEnded { _ in
                activeHandle = nil
                lastDragAngle = nil
                residualMinutes = 0
            }
    }

    private func apply(minutes: Int, to handle: Handle) {
        let delta = TimeInterval(minutes * 60)
        switch handle {
        case .start:
            let upper = max(minStart, end.addingTimeInterval(-60))
            guard upper >= minStart else { return }
            let proposed = start.addingTimeInterval(delta)
            let clamped = min(max(proposed, minStart), upper)
            if clamped != start && clamped < end {
                start = clamped
                hapticMinute &+= 1
            }
        case .end:
            let lower = min(maxEnd, start.addingTimeInterval(60))
            guard maxEnd >= lower else { return }
            let proposed = end.addingTimeInterval(delta)
            let clamped = min(max(proposed, lower), maxEnd)
            if clamped != end && clamped > start {
                end = clamped
                hapticMinute &+= 1
            }
        case .slide:
            let span = max(1, end.timeIntervalSince(start))
            var newStart = start.addingTimeInterval(delta)
            var newEnd = newStart.addingTimeInterval(span)
            if newStart < minStart {
                newStart = minStart
                newEnd = min(maxEnd, minStart.addingTimeInterval(span))
            }
            if newEnd > maxEnd {
                newEnd = maxEnd
                newStart = max(minStart, maxEnd.addingTimeInterval(-span))
            }
            if newEnd > newStart && (newStart != start || newEnd != end) {
                start = newStart
                end = newEnd
                hapticMinute &+= 1
            }
        }
    }

    /// Rounds duration to the nearest 5-minute mark (minimum 5 min) by adjusting `end`, never past `maxEnd`.
    private func roundDuration() {
        let step: TimeInterval = 5 * 60
        let rounded = max(step, (duration / step).rounded() * step)
        let candidate = min(maxEnd, start.addingTimeInterval(rounded))
        if candidate > start.addingTimeInterval(60) {
            end = candidate
            hapticMinute &+= 1
        }
    }

    private func point(center: CGPoint, radius: CGFloat, angle: Double) -> CGPoint {
        CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
    }

    private static func angle(for date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.minute, .second], from: date)
        let minutes = Double(parts.minute ?? 0) + Double(parts.second ?? 0) / 60.0
        return normalized((minutes / 60.0) * .pi * 2 - .pi / 2)
    }

    private static func normalized(_ radians: Double) -> Double {
        var r = radians.truncatingRemainder(dividingBy: .pi * 2)
        if r < -.pi { r += .pi * 2 }
        if r > .pi { r -= .pi * 2 }
        return r
    }
}
