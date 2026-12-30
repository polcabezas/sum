import SwiftUI

/// Plain rows with one quiet pill for the current section. It never uses the accent colour,
/// so the current section reads the same in light and dark mode. The pill slides to the row
/// you pick. ⌘1 to ⌘5 switch sections; ⌘, opens Settings.
struct SidebarView: View {
    @Binding var selection: SumSection
    @Namespace private var pill
    @State private var activePill: SumSection = DashboardState.shared.selectedSection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let primarySections: [SumSection] = SumSection.allCases.filter { $0 != .settings }

    private var pillAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : SumMotion.snappy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SidebarRow.spacing) {
            Text("sum.")
                .font(SumType.title)
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            ForEach(Array(Self.primarySections.enumerated()), id: \.element) { index, section in
                SidebarRow(section: section, isSelected: section == activePill, pill: pill) {
                    pick(section)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Spacer(minLength: 0)
            SidebarRow(section: .settings, isSelected: activePill == .settings, pill: pill) {
                pick(.settings)
            }
            #if !os(macOS)
            .keyboardShortcut(",", modifiers: .command)
            #endif
        }
        .onChange(of: selection, initial: true) { _, next in
            if activePill != next {
                withAnimation(pillAnimation) { activePill = next }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SumTheme.sidebarBackground, ignoresSafeAreaEdges: .all)
        .overlay(alignment: .trailing) {
            SumTheme.hairline
                .frame(width: 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: activePill)
        #endif
    }

    /// Slides the pill immediately on its own local animation transaction while selecting the page without
    /// wrapping the destination tree in the sidebar's spring.
    private func pick(_ section: SumSection) {
        if activePill != section {
            withAnimation(pillAnimation) { activePill = section }
        }
        DashboardState.shared.select(section)
    }
}

private struct SidebarRow: View {
    let section: SumSection
    let isSelected: Bool
    let pill: Namespace.ID
    let action: () -> Void

    // Sized for a finger on iPad, for the pointer on the Mac.
    #if os(iOS)
    static let spacing: CGFloat = 4
    private static let font = Font.system(size: 17)
    private static let inset: CGFloat = 12
    private static let minHeight: CGFloat = 44
    #else
    static let spacing: CGFloat = 2
    private static let font = SumType.body
    private static let inset: CGFloat = 10
    private static let minHeight: CGFloat = 0
    #endif

    var body: some View {
        Button(action: action) {
            Label(section.title, systemImage: section.symbol)
                .font(isSelected ? Self.font.weight(.semibold) : Self.font)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Self.inset)
                .padding(.vertical, 7)
                .frame(minHeight: Self.minHeight)
                .background {
                    if isSelected {
                        RoundedRectangle.sum(SumTheme.compactRadius)
                            .fill(SumTheme.selectedFill)
                            .matchedGeometryEffect(id: "selection", in: pill)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.sumRow)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
