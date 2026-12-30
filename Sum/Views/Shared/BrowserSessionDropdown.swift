import SwiftUI
import SumCore

public enum BrowserClassifier {
    private static let browserBundleIDs: Set<String> = [
        "com.officecommun.search",
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.apple.mobilesafari",
        "company.thebrowser.browser",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "com.kagi.kagimacOS".lowercased(),
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "org.mozilla.firefox"
    ]

    public static func isBrowser(bundleID: String, appName: String) -> Bool {
        let lowerBundle = bundleID.lowercased()
        if browserBundleIDs.contains(lowerBundle) { return true }
        let lowerName = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowerName == "search"
            || lowerName == "safari"
            || lowerName == "arc"
            || lowerName == "orion"
            || lowerName.contains("chrome")
            || lowerName.contains("brave")
            || lowerName.contains("firefox")
            || lowerName.contains("edge")
            || lowerName.contains("vivaldi")
            || lowerName.contains("opera")
    }
}

/// Reusable indented chronological timeline of websites visited inside a browser app, with favicons.
public struct BrowserWebsiteTimelineDropdown: View {
    public let visits: [ActivityRecord]
    public let categoryMap: [String: CategoryDescriptor]
    public var showDate: Bool = false
    public var onSelectVisit: ((ActivityRecord) -> Void)? = nil

    public init(
        visits: [ActivityRecord],
        categoryMap: [String: CategoryDescriptor],
        showDate: Bool = false,
        onSelectVisit: ((ActivityRecord) -> Void)? = nil
    ) {
        self.visits = visits
        self.categoryMap = categoryMap
        self.showDate = showDate
        self.onSelectVisit = onSelectVisit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if visits.isEmpty {
                Text("No individual website domains recorded for this browser yet. Approve Automation in Settings on Mac to capture every tab.")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(Array(visits.enumerated()), id: \.element.id) { index, visit in
                    let cat = categoryMap[visit.categoryID]
                    let domain = visit.domain?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hasDomain = (domain?.isEmpty == false)
                    let displaySite = hasDomain
                        ? domain!
                        : ((visit.windowTitle?.isEmpty == false) ? visit.windowTitle! : "Tab URL unavailable (check Automation)")

                    Button {
                        onSelectVisit?(visit)
                    } label: {
                        HStack(spacing: 9) {
                            // Subtle vertical timeline connector dot
                            VStack(spacing: 2) {
                                Text(visit.startDate, format: showDate ? .dateTime.month(.abbreviated).day().hour().minute() : .dateTime.hour().minute())
                                    .font(SumType.micro.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if !showDate {
                                    Text(visit.endDate, format: .dateTime.hour().minute())
                                        .font(SumType.micro.monospacedDigit())
                                        .foregroundStyle(SumTheme.faint)
                                }
                            }
                            .frame(width: showDate ? 86 : 42, alignment: .trailing)

                            ActivityIconView(
                                appName: displaySite,
                                bundleID: visit.bundleID,
                                domain: domain,
                                isWebsite: domain?.isEmpty == false,
                                fallbackSymbol: "globe",
                                fallbackColor: Color(hex: cat?.colorHex ?? "#808080"),
                                size: 20
                            )

                            VStack(alignment: .leading, spacing: 1) {
                                Text(displaySite)
                                    .font(SumType.caption.weight(.semibold))
                                    .lineLimit(1)
                                if let title = visit.windowTitle, !title.isEmpty, title.lowercased() != displaySite.lowercased() {
                                    Text(title)
                                        .font(SumType.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 6)

                            VStack(alignment: .trailing, spacing: 1) {
                                Text(DurationFormatting.compact(visit.duration))
                                    .font(SumType.caption.weight(.semibold).monospacedDigit())
                                if let cat {
                                    Text(cat.name)
                                        .font(SumType.micro.weight(.medium))
                                        .foregroundStyle(Color(hex: cat.colorHex))
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .background(RoundedRectangle.sum(8).fill(SumTheme.subtleFill))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.sumRow)
                    .disabled(onSelectVisit == nil)
                }
            }
        }
        .padding(.leading, 18)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

/// The emerald dot that marks the session being tracked live: a solid dot in a soft halo.
/// It stays still on purpose: a looping symbol effect made SwiftUI redraw the whole window every frame
/// (about half a core) for as long as it was on screen.
public struct LiveDot: View {
    public init() {}

    public var body: some View {
        ZStack {
            Circle()
                .fill(SumTheme.positive.opacity(0.22))
            Circle()
                .fill(SumTheme.positive)
                .frame(width: 8, height: 8)
        }
        .frame(width: 16, height: 16)
    }
}
