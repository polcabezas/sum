import SwiftUI
import SumCore

// MARK: - Settings Hierarchy

/// Top-level Bevel-inspired groups that organise Settings into clear mental buckets.
enum SettingsGroup: String, CaseIterable, Identifiable, Sendable {
    case focusAndAlerts
    case trackingAndCapture
    case devicesAndData

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focusAndAlerts: return "Focus & Alerts"
        case .trackingAndCapture: return "Tracking & Capture"
        case .devicesAndData: return "Devices & Data"
        }
    }

    func categories(includeRules: Bool) -> [SettingsCategory] {
        switch self {
        case .focusAndAlerts:
            var items: [SettingsCategory] = [.focusGoal, .notifications, .blockingAndSchedules]
            if includeRules { items.append(.rulesAndCategories) }
            return items
        case .trackingAndCapture:
            return [.activityTracking, .integrations]
        case .devicesAndData:
            return [.syncAndDevices, .dataAndStorage]
        }
    }
}

/// Individual sub-categories within each `SettingsGroup`.
enum SettingsCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case focusGoal
    case notifications
    case blockingAndSchedules
    case rulesAndCategories
    case activityTracking
    case integrations
    case syncAndDevices
    case dataAndStorage

    var id: String { rawValue }

    var group: SettingsGroup {
        switch self {
        case .focusGoal, .notifications, .blockingAndSchedules, .rulesAndCategories:
            return .focusAndAlerts
        case .activityTracking, .integrations:
            return .trackingAndCapture
        case .syncAndDevices, .dataAndStorage:
            return .devicesAndData
        }
    }

    var title: String {
        switch self {
        case .focusGoal: return "Focus Goal"
        case .notifications: return "Notifications"
        case .blockingAndSchedules: return "Blocking & Schedules"
        case .rulesAndCategories: return "Rules & Categories"
        case .activityTracking: return "Activity Tracking"
        case .integrations: return "Integrations"
        case .syncAndDevices: return "Sync & Devices"
        case .dataAndStorage: return "Data & Storage"
        }
    }

    var subtitle: String {
        switch self {
        case .focusGoal:
            return "Daily target & active days"
        case .notifications:
            #if os(iOS)
            return "Timer nudges, schedules & Live Activity"
            #else
            return "Timer nudges, schedules & daily wrap-ups"
            #endif
        case .blockingAndSchedules:
            #if os(macOS)
            return "Blocked apps, sites & timetables"
            #else
            return "Shortcuts blocking & schedules"
            #endif
        case .rulesAndCategories:
            return "Auto-categorization & review"
        case .activityTracking:
            #if os(macOS)
            return "Auto-tracker, Screen Log & browsers"
            #else
            return "Shortcuts silent logging"
            #endif
        case .integrations:
            return "Google Calendar sync"
        case .syncAndDevices:
            return "Hub connection & Apple devices"
        case .dataAndStorage:
            return "Export, import & sample data"
        }
    }

    var symbol: String {
        switch self {
        case .focusGoal: return "target"
        case .notifications: return "bell.fill"
        case .blockingAndSchedules: return "shield.fill"
        case .rulesAndCategories: return "tag.fill"
        case .activityTracking:
            #if os(macOS)
            return "desktopcomputer"
            #else
            return "bolt.horizontal.circle.fill"
            #endif
        case .integrations: return "link"
        case .syncAndDevices: return "arrow.triangle.2.circlepath"
        case .dataAndStorage: return "externaldrive.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .focusGoal: return Color(hex: "#3B82F6")
        case .notifications: return Color(hex: "#F97316")
        case .blockingAndSchedules: return Color(hex: "#22C55E")
        case .rulesAndCategories: return Color(hex: "#EC4899")
        case .activityTracking: return Color(hex: "#8B5CF6")
        case .integrations: return Color(hex: "#0EA5E9")
        case .syncAndDevices: return Color(hex: "#14B8A6")
        case .dataAndStorage: return Color(hex: "#64748B")
        }
    }

    var target: SettingsTarget? {
        switch self {
        case .notifications: return .notifications
        case .integrations: return .integrations
        case .syncAndDevices: return .sync
        default: return nil
        }
    }

    init?(target: SettingsTarget) {
        switch target {
        case .sync: self = .syncAndDevices
        case .integrations: self = .integrations
        case .notifications: self = .notifications
        }
    }
}

// MARK: - Live Trailing Status

struct SettingsStatusValue: Equatable, Sendable {
    enum Tone: Sendable {
        case neutral, positive, warning
    }

    let text: String
    var tone: Tone = .neutral

    var color: Color {
        switch tone {
        case .neutral: return SumTheme.faint
        case .positive: return SumTheme.positive
        case .warning: return SumTheme.negative
        }
    }
}

// MARK: - Bevel-Inspired Components (G2 Continuous & Concentric Radii)

/// G2 continuous squircle icon badge with subtle vertical sheen, inner top catch-light, and crisp white SF Symbol.
struct SettingsIconBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        let radius = (size * 0.27).rounded()
        RoundedRectangle.sum(radius)
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.86), color],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                RoundedRectangle.sum(radius)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.32), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.hierarchical)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Sleek G2-rounded placeholder shown in the Settings detail pane while a cold sub-category settles before mounting.
struct SettingsDetailSkeleton: View {
    let category: SettingsCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch category {
            case .notifications:
                skeletonCard(rows: 2)
                skeletonSectionHeader
                skeletonCard(rows: 3)
            case .syncAndDevices:
                skeletonCard(rows: 2)
                skeletonCard(rows: 3, leadingTile: true)
            case .activityTracking:
                skeletonCard(rows: 3)
                skeletonCard(rows: 2)
            default:
                skeletonCard(rows: 3)
                skeletonCard(rows: 2)
            }
        }
        .accessibilityHidden(true)
        .transition(.opacity)
    }

    private var skeletonSectionHeader: some View {
        SkeletonBlock(width: 112, height: 11, radius: 5)
            .padding(.horizontal, 6)
            .padding(.top, 6)
    }

    private func skeletonCard(rows: Int, leadingTile: Bool = false) -> some View {
        SumCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBlock(width: 96, height: 10, radius: 5)

                ForEach(0..<rows, id: \.self) { index in
                    HStack(spacing: 12) {
                        if leadingTile {
                            SkeletonBlock(
                                width: 32,
                                height: 32,
                                radius: SumTheme.innerRadius(outer: SumTheme.cornerRadius, inset: 6)
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBlock(width: index.isMultiple(of: 2) ? 168 : 132, height: 13, radius: 5)
                            SkeletonBlock(width: index.isMultiple(of: 2) ? 240 : 196, height: 10, radius: 4)
                        }

                        Spacer(minLength: 8)

                        SkeletonBlock(width: 44, height: 22, radius: 11)
                    }

                    if index < rows - 1 {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
    }
}

/// Clean header shown at the top of each Settings detail pane on iPad and macOS.
struct SettingsDetailHeader: View {
    let category: SettingsCategory

    var body: some View {
        HStack(spacing: 14) {
            SettingsIconBadge(symbol: category.symbol, color: category.tintColor, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .font(SumType.title)
                    .foregroundStyle(.primary)
                Text(category.subtitle)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)
    }
}

enum SettingsLayout {
    /// Inset inside the master-pane group card so inner selected rows share the exact concentric center (`14 - 4 = 10`).
    static let sidebarCardInset: CGFloat = 4
}

/// Bevel-style grouped card with a quiet section heading above and concentric G2 corner geometry inside.
struct SettingsGroupSection<Content: View>: View {
    let group: SettingsGroup
    let style: SettingsRowStyle
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title)
                .font(SumType.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            switch style {
            case .sidebar:
                SumCard(padding: SettingsLayout.sidebarCardInset) {
                    VStack(spacing: 2) {
                        content()
                    }
                }
            case .drillDown:
                SumCard(padding: 0) {
                    VStack(spacing: 0) {
                        content()
                    }
                    .clipShape(RoundedRectangle.sum(SumTheme.cornerRadius))
                }
            }
        }
    }
}

enum SettingsRowStyle: Sendable {
    case sidebar
    case drillDown
}

/// Category row that adapts between two-pane master selection (concentric `10pt` G2 fill) and compact drill-down navigation.
struct SettingsCategoryRow: View {
    let category: SettingsCategory
    let style: SettingsRowStyle
    var isSelected: Bool = false
    var status: SettingsStatusValue?
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(
            SettingsRowButtonStyle(
                category: category,
                style: style,
                isSelected: isSelected,
                isHovered: hovered,
                status: status
            )
        )
        .onHover { hovered = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(style == .sidebar && isSelected ? .isSelected : [])
    }

    private var accessibilityTitle: String {
        if let status {
            return "\(category.title), \(status.text)"
        }
        return category.title
    }
}

private struct SettingsRowButtonStyle: ButtonStyle {
    let category: SettingsCategory
    let style: SettingsRowStyle
    let isSelected: Bool
    let isHovered: Bool
    let status: SettingsStatusValue?

    func makeBody(configuration: Configuration) -> some View {
        let isSidebar = style == .sidebar
        let innerRadius = SumTheme.innerRadius(
            outer: SumTheme.cornerRadius,
            inset: SettingsLayout.sidebarCardInset
        )

        HStack(spacing: isSidebar ? 10 : 12) {
            SettingsIconBadge(
                symbol: category.symbol,
                color: category.tintColor,
                size: isSidebar ? 26 : 30
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(isSidebar ? SumType.body.weight(isSelected ? .semibold : .medium) : SumType.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !isSidebar {
                    Text(category.subtitle)
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            if let status {
                Text(status.text)
                    .font(SumType.caption.weight(status.tone == .neutral ? .regular : .semibold).monospacedDigit())
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }

            if !isSidebar {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SumTheme.faint)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, isSidebar ? 9 : 14)
        .padding(.vertical, isSidebar ? 7 : 12)
        .frame(minHeight: isSidebar ? 40 : 56, alignment: .leading)
        .background {
            if isSidebar {
                let fill: Color = (isSelected || configuration.isPressed)
                    ? SumTheme.selectedFill
                    : (isHovered ? SumTheme.subtleFill : .clear)
                RoundedRectangle.sum(innerRadius)
                    .fill(fill)
            } else {
                let fill: Color = configuration.isPressed
                    ? SumTheme.selectedFill
                    : (isHovered ? SumTheme.subtleFill : .clear)
                fill
            }
        }
        .contentShape(Rectangle())
        .animation(SumMotion.snappy, value: configuration.isPressed)
        .animation(SumMotion.snappy, value: isHovered)
        .animation(SumMotion.snappy, value: isSelected)
    }
}
