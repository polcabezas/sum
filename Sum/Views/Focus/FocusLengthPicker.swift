import SwiftUI
import SumCore

extension FocusLength {
    @MainActor func start(task: String?, projectID: String?, learning: [String]? = nil, offScreen: Bool? = nil, blocksApps: Bool) {
        FocusTimerController.shared.start(task: task, projectID: projectID, learning: learning, offScreen: offScreen, until: end(after: Date()), blocksApps: blocksApps)
    }
}

/// No end / For / Until, the lengths as chips, and when it would end. The end time moves on the minute, only
/// while shown. `blocks` says whether the session would block, for the lock note.
struct FocusLengthPicker: View {
    @Binding var length: FocusLength
    var blocks = true
    var isOnScreen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Length", selection: $length.mode) {
                Text("No end").tag(FocusLength.Mode.open)
                Text("For").tag(FocusLength.Mode.length)
                Text("Until").tag(FocusLength.Mode.until)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch length.mode {
            case .open:
                EmptyView()
            case .until:
                DatePicker("Until", selection: Binding { length.until } set: { length.setUntil($0) }, displayedComponents: .hourAndMinute)
                    #if os(macOS)
                    .datePickerStyle(.field)
                    #endif
                    .labelsHidden()
            case .length:
                HStack(spacing: 4) {
                    ForEach(FocusLength.presets, id: \.self) { minutes in
                        chip(minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h", selected: !length.isCustom && length.minutes == minutes) {
                            length.minutes = minutes
                            length.isCustom = false
                        }
                    }
                    chip("Custom", selected: length.isCustom) { length.isCustom = true }
                        .fixedSize()
                }
                if length.isCustom {
                    Stepper(value: $length.minutes, in: 5...1435, step: 5) {
                        Text(DurationFormatting.compact(TimeInterval(length.minutes) * 60))
                            .font(SumType.numeric)
                            .contentTransition(.numericText(value: Double(length.minutes)))
                    }
                    .transition(.opacity)
                }
            }

            SwiftUI.TimelineView(.periodic(from: Calendar.current.startOfDay(for: .now), by: isOnScreen ? 60 : 3600)) { context in
                Text(summary(now: context.date))
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
            }
        }
        .animation(SumMotion.snappy, value: length)
        .onAppear { length.refresh() }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: length.minutes)
        #endif
    }

    private func summary(now: Date) -> String {
        guard let end = length.end(after: now) else {
            return blocks ? "Runs until you stop it. Stop works any time." : "Runs until you stop it."
        }
        let when = length.mode == .until
            ? "Ends \(EndTime.text(end, now: now)), \(DurationFormatting.compact(end.timeIntervalSince(now))) from now"
            : "Ends at \(EndTime.text(end, now: now))"
        #if os(macOS)
        return blocks ? "\(when). Locked until then: only Emergency Exit ends it early." : "\(when)."
        #else
        return "\(when)."
        #endif
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(SumMotion.snappy, action)
        } label: {
            Text(title)
                .font(SumType.caption.weight(selected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(selected ? Color.accentColor.opacity(0.18) : SumTheme.subtleFill))
                .overlay(Capsule(style: .continuous).strokeBorder(selected ? Color.accentColor.opacity(0.5) : .clear, lineWidth: 1))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.sumPress)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
