import Foundation
import SumCore
import SwiftUI

public enum SumSection: String, CaseIterable, Identifiable, Hashable {
    case brief
    case timeline
    case analytics
    case calendar
    case rules
    case settings

    public var id: String { rawValue }

    /// Its place in the sidebar and the tab bar.
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public var title: String {
        switch self {
        case .brief: return "Overview"
        case .timeline: return "Timeline"
        case .analytics: return "Analytics"
        case .calendar: return "Calendar"
        case .rules: return "Rules"
        case .settings: return "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .brief: return "square.grid.2x2"
        case .timeline: return "clock"
        case .analytics: return "chart.xyaxis.line"
        case .calendar: return "calendar"
        case .rules: return "tag"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
@Observable
public final class DashboardState {
    /// The main window's state. The menu bar's "Settings…" selects a section through it.
    public static let shared = DashboardState()

    public var selectedSection: SumSection = .brief {
        didSet { if oldValue != selectedSection { travelSide = selectedSection.order > oldValue.order ? 1 : -1 } }
    }
    /// The side the page shown came from: 1 from below in the sidebar, -1 from above, 0 at the start.
    @ObservationIgnored private(set) var travelSide: CGFloat = 0
    /// The period the Overview shows.
    public var period: BriefPeriod = .today
    public var selectedDeviceKinds: Set<DeviceKind> = []
    public var timelineDate: Date = Date()
    public var showQuickLogSheet: Bool = false
    /// The metric whose history is open over the page it was opened from (Mac and iPad).
    public var openMetric: DailyMetric.ID?
    /// The page `openMetric` is over.
    private(set) var metricSection: SumSection = .analytics
    /// What its page grew out of, and shrinks back into.
    @ObservationIgnored private(set) var metricOrigin: ZoomOrigin?
    /// The page a jump to Settings came from: there's a way back to it.
    private(set) var returnSection: SumSection?
    /// The card in Settings a jump leads to, until Settings has shown it.
    var settingsTarget: SettingsTarget?
    /// Space the first row of a page leaves for the button that shows the sidebar (iPad, while it's hidden).
    public var sidebarButtonRoom: CGFloat = 0

    public init() {
        #if DEBUG
        // `-sumSection timeline` at launch opens on that section (screenshots, UI checks).
        if let raw = UserDefaults.standard.string(forKey: "sumSection"), let section = SumSection(rawValue: raw) {
            selectedSection = section
        }
        #endif
    }

    /// A click on `section` in the sidebar or the tab bar: always the section's own page. A metric left open closes;
    /// on its own page it goes back into its card.
    public func select(_ section: SumSection) {
        openMetric = nil
        returnSection = nil
        settingsTarget = nil
        selectedSection = section
    }

    /// Opens a metric's history over the page shown, growing out of `origin`.
    func open(_ metric: DailyMetric.ID, from origin: ZoomOrigin) {
        metricOrigin = origin
        metricSection = selectedSection
        openMetric = metric
    }

    /// The metric open over `section`.
    func metric(on section: SumSection) -> DailyMetric.ID? { metricSection == section ? openMetric : nil }

    /// A button elsewhere that leads to Settings: shows `target` there, and leaves a way back.
    func jumpToSettings(_ target: SettingsTarget? = nil) {
        let from = selectedSection
        select(.settings)
        if from != .settings { returnSection = from }
        settingsTarget = target
    }

    /// Where the back button leads: out of a metric's history, or to the page a jump came from.
    var backSection: SumSection? {
        if openMetric != nil, selectedSection == metricSection { return metricSection }
        return selectedSection == .settings ? returnSection : nil
    }

    public func goBack() {
        if openMetric != nil {
            openMetric = nil
        } else if let returnSection, selectedSection == .settings {
            select(returnSection)
        }
    }

    public func toggleDeviceKind(_ kind: DeviceKind) {
        if selectedDeviceKinds.contains(kind) {
            selectedDeviceKinds.remove(kind)
        } else {
            selectedDeviceKinds.insert(kind)
        }
    }
}

/// A metric whose history is open in a sheet (iPhone).
struct MetricSelection: Identifiable {
    let id: DailyMetric.ID
}

/// A card in Settings that other pages lead to.
enum SettingsTarget: Hashable {
    case sync, integrations, notifications
}
