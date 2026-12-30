#if os(macOS)
import SwiftUI
import SumCore

/// Focus blocks on a timetable, as in the Focus app. A scheduled block starts on its own and blocks like any
/// session; while any block runs nothing here can change.
struct SchedulesCard: View {
    private var scheduler: FocusScheduler { .shared }

    var body: some View {
        let locked = scheduler.isLocked
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Schedules", trailing: locked ? "Locked during a block" : nil)
                if scheduler.schedules.isEmpty {
                    Text("Block on a timetable, e.g. weekdays 9:00–17:00. A scheduled block starts on its own, and only Emergency Exit ends it early.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(scheduler.schedules) { schedule in
                    ScheduleRow(schedule: schedule)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Button {
                    withAnimation(SumMotion.snappy) { scheduler.add() }
                } label: {
                    Label("Add schedule", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .padding(.top, 2)
            }
            .disabled(locked)
            .animation(SumMotion.snappy, value: scheduler.schedules)
        }
    }
}

private struct ScheduleRow: View {
    let schedule: FocusSchedule

    var body: some View {
        HStack(spacing: 12) {
            Toggle("On", isOn: binding(\.enabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            WeekdayPicker(selection: binding(\.weekdays))
                .opacity(schedule.enabled ? 1 : 0.45)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                DatePicker("From", selection: time(\.startMinute), displayedComponents: .hourAndMinute)
                Text("–").foregroundStyle(.secondary)
                DatePicker("To", selection: time(\.endMinute), displayedComponents: .hourAndMinute)
            }
            .labelsHidden()
            .datePickerStyle(.field)
            .opacity(schedule.enabled ? 1 : 0.45)
            Button {
                withAnimation(SumMotion.snappy) { FocusScheduler.shared.remove(schedule.id) }
            } label: {
                Image(systemName: "minus.circle")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sumRow)
            .foregroundStyle(.secondary)
            .help("Delete this schedule")
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<FocusSchedule, Value>) -> Binding<Value> {
        Binding {
            schedule[keyPath: keyPath]
        } set: { value in
            var changed = schedule
            changed[keyPath: keyPath] = value
            FocusScheduler.shared.update(changed)
        }
    }

    /// Minutes after midnight, shown as a time of day.
    private func time(_ keyPath: WritableKeyPath<FocusSchedule, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: .now)
        return Binding {
            midnight.addingTimeInterval(TimeInterval(schedule[keyPath: keyPath]) * 60)
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            var changed = schedule
            changed[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            FocusScheduler.shared.update(changed)
        }
    }
}
#endif
