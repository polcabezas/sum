import SwiftUI

/// A round button floating over a page: the system's Liquid Glass, or a material before it existed.
struct GlassButton: View {
    /// The size of the system's toolbar buttons on iPad.
    static let size: CGFloat = 44
    /// From the edge of the window or the sidebar.
    static let leading: CGFloat = 10
    static let spacing: CGFloat = 8

    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let icon = Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
            if #available(iOS 26.0, macOS 26.0, *) {
                icon.glassEffect(in: Circle())
            } else {
                icon.background(.regularMaterial, in: Circle())
            }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    /// For a page's first row: room for the buttons at the top left, while the sidebar is hidden (iPad).
    func besideSidebarButton() -> some View { modifier(SidebarButtonRoom()) }

    /// iPhone and iPad show no scroll bars. Sheets need to be told themselves: they don't take it from the page under.
    @ViewBuilder
    func hidesTouchScrollBars() -> some View {
        #if os(iOS)
        scrollIndicators(.never)
        #else
        self
        #endif
    }

    /// For the content of a page's scroll view, last: exactly as wide as the screen on iPhone and iPad. A vertical
    /// scroll view otherwise grows with its widest row, and the whole page slides sideways.
    @ViewBuilder
    func fitsPageWidth() -> some View {
        #if os(iOS)
        containerRelativeFrame(.horizontal)
        #else
        self
        #endif
    }

    /// Native Liquid Glass surface using the device's default configuration (respects Clear/Tinted system settings),
    /// matching the system tab bar / navbar identically.
    @ViewBuilder
    func sumGlassSurface(radius: CGFloat = 22, clear: Bool = false, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle.sum(radius)
        if #available(iOS 26.0, macOS 26.0, *) {
            self
                .glassEffect(in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(SumTheme.edge, lineWidth: 1))
                .shadow(color: SumTheme.shadowColor.opacity(0.14), radius: 16, x: 0, y: 8)
        }
    }

    /// Native Liquid Glass capsule using the device's default configuration.
    @ViewBuilder
    func sumGlassCapsule(clear: Bool = false, interactive: Bool = true) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(in: Capsule())
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(SumTheme.edge, lineWidth: 0.75))
        }
    }

    /// Native Liquid Glass circular button using the device's default configuration.
    @ViewBuilder
    func sumGlassCircle(clear: Bool = false, interactive: Bool = true) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(in: Circle())
        } else {
            self
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(SumTheme.edge, lineWidth: 0.75))
        }
    }
}

private struct SidebarButtonRoom: ViewModifier {
    func body(content: Content) -> some View {
        let state = DashboardState.shared
        // A page opened from another has its way back beside the sidebar's button.
        let back = state.sidebarButtonRoom > 0 && state.backSection != nil ? GlassButton.size + GlassButton.spacing : 0
        content.padding(.leading, state.sidebarButtonRoom + back)
    }
}
