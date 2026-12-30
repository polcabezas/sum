import SwiftUI
import SumCore

// The small controls on chart cards: a capsule switch for two or three choices, and a capsule that opens a
// short list of choices in a popover. Both sit a step above the card (subtle fill), like chips.

// MARK: - Capsule switch

/// A few choices as a small capsule switch, e.g. Kinds | Apps. Pass `onCanvas` when it sits on the canvas rather
/// than on a card: it then gets a card-level tray of its own.
struct CapsulePicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    var onCanvas = false
    var label: String?
    let title: (Value) -> String
    var isEnabled: (Value) -> Bool = { _ in true }
    @Namespace private var pill

    init(
        options: [Value],
        selection: Binding<Value>,
        onCanvas: Bool = false,
        title: @escaping (Value) -> String,
        isEnabled: @escaping (Value) -> Bool = { _ in true }
    ) {
        self.options = options
        _selection = selection
        self.onCanvas = onCanvas
        self.title = title
        self.isEnabled = isEnabled
    }

    init(_ label: String, options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.init(options: options, selection: selection, title: title)
        self.label = label
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    selection = option
                } label: {
                    Text(title(option))
                        .font(SumType.caption.weight(on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if on {
                                Capsule(style: .continuous)
                                    .fill(onCanvas ? SumTheme.selectedFill : Color.primary.opacity(0.1))
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.sumPress)
                .disabled(!isEnabled(option))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(SumMotion.snappy, value: selection)
        .padding(2)
        .background {
            if onCanvas {
                Capsule(style: .continuous).fill(SumTheme.cardBackground)
                    .overlay(Capsule(style: .continuous).strokeBorder(SumTheme.edge, lineWidth: 1))
            } else {
                Capsule(style: .continuous).fill(SumTheme.subtleFill)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label ?? "")
    }
}

// MARK: - Option popover

/// A small capsule naming the current choice; it opens the list of choices beside it.
/// `isActive` fills it a step darker, for a filter that hides something.
struct OptionButton<Content: View>: View {
    let title: String
    var symbol: String?
    var isActive = false
    let help: String
    @ViewBuilder let content: (_ dismiss: @escaping () -> Void) -> Content
    @State private var shown = false

    var body: some View {
        Button {
            shown = true
        } label: {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(title)
                    .font(SumType.caption.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(SumTheme.faint)
            }
            .foregroundStyle(isActive ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(isActive ? SumTheme.selectedFill : SumTheme.subtleFill))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.sumPress)
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(title)
        .popover(isPresented: $shown, arrowEdge: .popoverBelow) {
            VStack(alignment: .leading, spacing: 0) {
                content { shown = false }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(width: 236)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// A heading inside an option popover.
struct OptionHeading: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        SectionEyebrow(title)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }
}

/// One choice in an option popover, with a checkmark when chosen. A disabled one says why underneath.
struct OptionRow: View {
    let title: String
    var detail: String?
    let isOn: Bool
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(SumType.body)
                    if let detail {
                        Text(detail)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 16)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .disabled(!isEnabled)
        .help(detail ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension KindFilter {
    /// The filter's symbol on a control: a funnel, filled while it hides something.
    var symbol: String {
        self == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
    }
}

// MARK: - Chip flow

/// Chips in rows, each at its own width, wrapping onto a new row when one is full.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(in: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { row in row.last.map { $0.x + $0.size.width } ?? 0 }.max() ?? 0
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in rows(in: bounds.width, subviews: subviews) {
            for item in row {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
            }
        }
    }

    private struct Item {
        let index: Int
        let x: CGFloat
        let size: CGSize
    }

    private struct Row: RandomAccessCollection {
        var items: [Item] = []
        var y: CGFloat = 0
        var height: CGFloat = 0
        var startIndex: Int { items.startIndex }
        var endIndex: Int { items.endIndex }
        subscript(position: Int) -> Item { items[position] }
    }

    private func rows(in width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        var x: CGFloat = 0
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if !row.items.isEmpty, x + spacing + size.width > width {
                let next = row.y + row.height + spacing
                rows.append(row)
                row = Row(y: next)
                x = 0
            } else if !row.items.isEmpty {
                x += spacing
            }
            row.items.append(Item(index: index, x: x, size: size))
            row.height = max(row.height, size.height)
            x += size.width
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Palette

/// Colours for chart series. Kinds and categories keep their own colours; devices and apps, which have none,
/// take fixed accents in a fixed order (checked for colour-blind separation), so a series never changes colour
/// when others are hidden.
enum ChartPalette {
    /// The top apps, most time first.
    static let apps: [Color] = [
        .adaptive(light: Color(hex: "#257DE0"), dark: Color(hex: "#338CED")),
        .adaptive(light: Color(hex: "#F47230"), dark: Color(hex: "#E76624")),
        .adaptive(light: Color(hex: "#00B894"), dark: Color(hex: "#00A888")),
        .adaptive(light: Color(hex: "#F2A600"), dark: Color(hex: "#D28E05")),
        .adaptive(light: Color(hex: "#EE7FAC"), dark: Color(hex: "#E24D8B")),
        .adaptive(light: Color(hex: "#6A4CE2"), dark: Color(hex: "#9887EF")),
    ]

    /// Everything past the top apps.
    static let other = Color.adaptive(light: Color(hex: "#B4B4BA"), dark: Color(hex: "#5C5C62"))

    static func device(_ kind: DeviceKind) -> Color {
        switch kind {
        case .mac: return .adaptive(light: Color(hex: "#6A4CE2"), dark: Color(hex: "#9887EF"))
        case .iPhone: return .adaptive(light: Color(hex: "#F47230"), dark: Color(hex: "#E76624"))
        case .iPad: return .adaptive(light: Color(hex: "#00B894"), dark: Color(hex: "#00A888"))
        }
    }

    static func app(rank: Int) -> Color {
        rank >= 0 && rank < apps.count ? apps[rank] : other
    }

    static func color(_ style: StackedSeries.Style) -> Color {
        switch style {
        case .kind(let kind):
            return kind.tintColor
        case .category(let hex, let shade):
            // Categories sharing a colour step towards the card, so each band still reads on its own.
            let steps: [Double] = [0, 0.32, 0.52, 0.66, 0.76, 0.84]
            let base = Color(hex: hex)
            return shade == 0 ? base : base.mix(with: SumTheme.cardBackground, by: steps[min(shade, steps.count - 1)])
        case .device(let kind):
            return device(kind)
        case .app(let rank):
            return app(rank: rank)
        case .other:
            return other
        }
    }
}
