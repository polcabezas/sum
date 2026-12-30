import SwiftUI
import SumCore

/// "YouTube · Learning": an app or site the entry uses for learning. Clicking it takes it off.
struct LearningTag: View {
    let name: String
    /// Without "· Learning", where several sit side by side.
    var short = false
    var compact = false
    var flat = false
    /// Why it stays blocked, when it was added after the block began.
    var isStillBlocked = false
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            ChipLabel(selected: true, compact: compact, flat: flat) {
                Image(systemName: "book.fill")
                    .font(SumType.micro)
                    .foregroundStyle(CategoryKind.learning.tintColor)
                Text(short ? name : "\(name) · Learning")
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(SumTheme.faint)
            }
            .fixedSize()
        }
        .buttonStyle(.sumPress)
        .hoverTip { Text(tip) }
        .accessibilityLabel("\(name) counts as Learning")
        .accessibilityHint("Removes it from this entry")
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    private var tip: String {
        isStillBlocked
            ? "\(name) counts as Learning in this entry, but stays blocked: it was added after blocking began. Click to remove"
            : "\(name) counts as Learning in this entry. Click to remove"
    }
}

/// An entry's learning apps with a menu to add one, for editing entries.
struct LearningAppsEditor: View {
    @Binding var names: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(names, id: \.self) { name in
                LearningTag(name: name, short: names.count > 1) { names.removeAll { $0 == name } }
            }
            Menu {
                ForEach(FocusComposer.shared.apps.matches("", excluding: names, limit: 12), id: \.self) { name in
                    Button(name) { names.append(name) }
                }
            } label: {
                ChipLabel {
                    Image(systemName: "book")
                    Text(names.isEmpty ? "Learning app" : "Add")
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.sumPress)
            .fixedSize()
            .hoverTip { Text("An app or site used for learning here, such as YouTube: it counts as Learning, not Distraction") }
        }
        .onAppear { FocusComposer.shared.refreshIndex() }
    }
}
