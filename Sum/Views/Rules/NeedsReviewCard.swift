import SwiftUI
import SumCore

/// An app or site no rule knows, and the time it has.
struct UnknownActivity: Identifiable, Sendable, Hashable {
    var bundleID: String
    var appName: String
    var domain: String?
    var duration: TimeInterval

    var id: String { domain ?? (bundleID.isEmpty ? appName : bundleID) }
    var name: String { domain ?? appName }
}

/// The biggest unknown apps and sites: one tap files each for good, on every device and for past sessions too.
struct NeedsReviewCard: View {
    let unknown: [UnknownActivity]
    let categories: [CategoryDescriptor]
    let isBusy: Bool
    let file: (UnknownActivity, String) -> Void

    private static let choices: [(title: String, categoryID: String, kind: CategoryKind)] = [
        ("Work", DefaultCatalog.otherWorkID, .work),
        ("Learning", DefaultCatalog.researchID, .learning),
        ("Leisure", DefaultCatalog.entertainmentID, .leisure),
        ("Neutral", DefaultCatalog.utilitiesID, .neutral),
    ]

    var body: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Needs Review", trailing: "\(unknown.count)")
                Text("Apps and sites no rule knows yet. They count as Neutral until you say what they are.")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(unknown) { item in
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            label(item)
                            Spacer(minLength: 8)
                            buttons(item)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            label(item)
                            buttons(item)
                        }
                    }
                    .transition(.opacity)
                    if item.id != unknown.last?.id { Divider().opacity(0.4) }
                }
            }
            .disabled(isBusy)
        }
    }

    private func label(_ item: UnknownActivity) -> some View {
        HStack(spacing: 10) {
            ActivityIconView(appName: item.appName, bundleID: item.bundleID, domain: item.domain, isWebsite: item.domain != nil,
                             fallbackSymbol: "questionmark.circle", size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(SumType.headline)
                    .lineLimit(1)
                Text(DurationFormatting.compact(item.duration))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func buttons(_ item: UnknownActivity) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.choices, id: \.categoryID) { choice in
                Button(choice.title) { file(item, choice.categoryID) }
                    .tint(choice.kind.tintColor)
                    .accessibilityLabel("File \(item.name) under \(choice.title)")
            }
            Menu {
                ForEach(categories.filter { $0.id != DefaultCatalog.uncategorizedID && $0.id != DefaultCatalog.distractionID }) { category in
                    Button(category.name, systemImage: category.symbol) { file(item, category.id) }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Other categories for \(item.name)")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(SumType.caption.weight(.medium))
    }
}
