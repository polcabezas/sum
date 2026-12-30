import SwiftUI
import SumCore

/// ‹ [Period ▾] ›: the arrows step to the previous or next period of the same kind,
/// the title opens a list of periods and a custom range.
struct BriefPeriodControl: View {
    @Binding var period: BriefPeriod
    /// On a narrow screen: tighter, and a long title shrinks so the row's other controls keep their place.
    var isCompact = false
    /// Shown in place of the arrow when compact, where there's no room beside the control.
    var isLoading = false
    @State private var showsPicker = false

    var body: some View {
        let now = Date()
        HStack(spacing: 0) {
            step(-1, symbol: "chevron.left", help: "Previous period")

            Button {
                showsPicker = true
            } label: {
                HStack(spacing: 5) {
                    Text(period.title(now: now))
                        .font(SumType.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(isCompact ? 0.7 : 1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .opacity(isCompact && isLoading ? 0 : 1)
                        .overlay {
                            if isCompact && isLoading {
                                ProgressView().controlSize(.small).scaleEffect(0.6)
                            }
                        }
                }
                .padding(.horizontal, isCompact ? 4 : 10)
                .frame(height: 28)
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
            }
            .buttonStyle(.sumRow)
            .help("Choose a period")
            .popover(isPresented: $showsPicker, arrowEdge: .popoverBelow) {
                PeriodPicker(period: $period, isPresented: $showsPicker)
                    .presentationCompactAdaptation(.popover)
            }

            step(1, symbol: "chevron.right", help: "Next period")
                .disabled(!period.canStepForward(now: now))
        }
        .controlTray()
        .fixedSize(horizontal: !isCompact, vertical: true)
    }

    private func step(_ count: Int, symbol: String, help: String) -> some View {
        Button {
            period = period.stepped(count)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .help(help)
    }
}

/// The list of periods, with a checkmark on the current one, and a custom range.
private struct PeriodPicker: View {
    @Binding var period: BriefPeriod
    @Binding var isPresented: Bool
    @State private var from: Date
    @State private var to: Date

    init(period: Binding<BriefPeriod>, isPresented: Binding<Bool>) {
        _period = period
        _isPresented = isPresented
        let now = Date()
        let range = period.wrappedValue.interval(now: now)
        let last = min(now, range.end.addingTimeInterval(-1))
        _to = State(initialValue: last)
        _from = State(initialValue: min(range.start, last))
    }

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 0) {
            ForEach(BriefPeriod.presets, id: \.self) { preset in
                Button {
                    choose(preset)
                } label: {
                    HStack {
                        Text(preset.title(now: now))
                        Spacer(minLength: 16)
                        if preset == period {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .font(SumType.body)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
                }
                .buttonStyle(.sumRow)
            }

            Divider().padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 8) {
                SectionEyebrow("Custom range")
                DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from...max(from, now), displayedComponents: .date)
                HStack {
                    Spacer()
                    Button {
                        choose(.custom(from: from, to: to))
                    } label: {
                        Text("Apply")
                            .font(SumType.headline)
                            .foregroundStyle(SumTheme.canvasBackground)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(Capsule(style: .continuous).fill(Color.primary))
                    }
                    .buttonStyle(.sumPress)
                }
            }
            .font(SumType.body)
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: 260)
    }

    private func choose(_ choice: BriefPeriod) {
        period = choice
        isPresented = false
    }
}
