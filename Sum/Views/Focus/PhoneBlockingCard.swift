#if os(iOS)
import SwiftUI
import SumCore

/// iPhone and iPad can't block apps without a paid developer account, so sum. leans on Shortcuts and Screen Time:
/// an automation asks "Is sum. Focus On" whenever a distracting app opens, and sends you back to the Home Screen.
/// Shows whether a block is on now and the schedules synced from your Mac.
struct PhoneBlockingCard: View {
    @Environment(\.openURL) private var openURL
    @State private var block: FocusSync.Block?
    @State private var schedules: [FocusSchedule] = []

    var body: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Blocking on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")")

                Label(statusText, systemImage: block == nil ? "circle" : "hand.raised.fill")
                    .font(SumType.headline)
                    .foregroundStyle(block == nil ? Color.secondary : Color.primary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Schedules from your Mac")
                        .font(SumType.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if schedules.isEmpty {
                        Text("None yet. Add them in Settings in sum. on your Mac.")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(schedules) { schedule in
                        Text("\(Self.days(schedule.weekdays)) · \(Self.time(schedule.startMinute))–\(Self.time(schedule.endMinute))")
                            .font(SumType.body.monospacedDigit())
                            .foregroundStyle(schedule.enabled ? Color.primary : Color.secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    step(1, "In Shortcuts › Automation, tap +, choose App, pick the apps to block, tick Is Opened and Run Immediately.")
                    step(2, "Add the action Is sum. Focus On, then If › true › Go to Home Screen.")
                    step(3, "For a hard limit, set Settings › Screen Time › Downtime to the same hours and lock it with a passcode.")
                    step(4, "Optional, like Brick: an NFC automation that runs Toggle sum. Focus when you tap a sticker.")
                }

                Button {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                } label: {
                    Label("Open Shortcuts", systemImage: "square.2.layers.3d")
                }
                .buttonStyle(.bordered)
            }
        }
        // Again whenever this device's own block starts or stops.
        .task(id: FocusTimerController.shared.isBlocking) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private var statusText: String {
        switch block {
        case .until(let end)?: return "A block is on until \(end.formatted(date: .omitted, time: .shortened))."
        case .openEnded?: return "A block is on until its timer stops."
        case nil: return "No block is on right now."
        }
    }

    private func refresh() {
        block = FocusSync.activeBlock()
        schedules = FocusSync.schedules
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(SumType.caption.weight(.semibold).monospacedDigit())
                .frame(width: 18, height: 18)
                .background(Circle().fill(SumTheme.subtleFill))
            Text(text)
                .font(SumType.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Weekdays", "Weekends", "Every day", or the days in the user's week order.
    private static func days(_ weekdays: Set<Int>) -> String {
        switch weekdays {
        case [2, 3, 4, 5, 6]: return "Weekdays"
        case [1, 7]: return "Weekends"
        case Set(1...7): return "Every day"
        default:
            let calendar = Calendar.current
            return (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
                .filter(weekdays.contains)
                .map { calendar.shortWeekdaySymbols[$0 - 1] }
                .joined(separator: " ")
        }
    }

    private static func time(_ minute: Int) -> String {
        Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(minute) * 60)
            .formatted(date: .omitted, time: .shortened)
    }
}
#endif
