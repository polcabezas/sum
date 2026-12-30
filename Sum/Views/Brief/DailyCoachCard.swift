import SwiftUI
import SumCore

/// Bevel-style Daily Insight card in a true native Liquid Glass container (`.glassEffect(.clear)`):
/// - Closed state: bold headline, one single concise continuous paragraph (with subtle trailing fade when more
///   context is available), muted timestamp at bottom-left, and circular native Liquid Glass expand button at bottom-right.
/// - Expanded state: reveals the full text plus continuation paragraphs in the exact same continuous prose format.
struct DailyCoachCard: View {
    let summary: DailyCoachSummary

    @State private var expanded = false

    private let outerRadius: CGFloat = 24
    private let cardPadding: CGFloat = 20

    private var hasMore: Bool {
        !summary.expandedParagraphs.isEmpty || summary.previewParagraph.count > 165
    }

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: 12) {
                cardBody
            }
        } else {
            cardBody
        }
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summary.headline)
                .font(Font.custom("Helvetica Neue", size: 19, relativeTo: .title3).weight(.bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    Text(summary.previewParagraph)
                        .font(Font.custom("Helvetica Neue", size: 15, relativeTo: .body))
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(Array(summary.expandedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(Font.custom("Helvetica Neue", size: 15, relativeTo: .body))
                            .foregroundStyle(.primary.opacity(0.76))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity)
            } else {
                Text(summary.previewParagraph)
                    .font(Font.custom("Helvetica Neue", size: 15, relativeTo: .body))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineSpacing(4)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .mask(collapsedFadeMask)
            }

            HStack(alignment: .center) {
                if let timestamp = summary.timestamp {
                    Text(timestamp.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(SumTheme.faint)
                } else {
                    Text("Daily summary")
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.faint)
                }

                Spacer(minLength: 12)

                if hasMore {
                    Button {
                        withAnimation(SumMotion.smooth) { expanded.toggle() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "arrow.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                            .sumGlassCircle(clear: false, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Collapse daily feedback" : "Expand daily feedback")
                }
            }
            .padding(.top, 4)
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle.sum(outerRadius))
        .onTapGesture {
            guard hasMore else { return }
            withAnimation(SumMotion.smooth) { expanded.toggle() }
        }
        .sumGlassSurface(radius: outerRadius, clear: true, interactive: false)
        .onChange(of: summary.headline) {
            expanded = false
        }
    }

    /// Replicates Bevel's soft trailing fade on the last visible line when the card has expandable text.
    @ViewBuilder
    private var collapsedFadeMask: some View {
        if hasMore {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.52),
                        .init(color: .black.opacity(0.18), location: 0.92),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 22)
            }
        } else {
            Color.black
        }
    }
}
