import SwiftUI
import SumCore

/// A project's colour dot. Colour is data here: the only colour in the entry bar.
struct ProjectDot: View {
    let colorHex: String?
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(colorHex.map { Color(hex: $0) } ?? Color.secondary.opacity(0.5))
            .frame(width: size, height: size)
    }
}

/// The projects to pick from, with a search field that also creates: typing a new name offers
/// "Create project …". Each project can be renamed, recoloured or archived in place.
struct ProjectPicker: View {
    let selected: String?
    /// A popover's width; nil fills the space it is given (in line, in the menu bar).
    var width: CGFloat? = 280
    let onPick: (String?) -> Void

    @State private var query = ""
    @State private var highlighted: Int?
    @State private var editing: String?
    @FocusState private var searchFocused: Bool

    private var store: FocusEntryStore { .shared }

    private enum Item: Hashable {
        case none
        case project(ProjectDescriptor)
        case create(String)
    }

    private var items: [Item] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let projects = store.activeProjects.filter { project in
            words.allSatisfy { project.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        var items: [Item] = words.isEmpty ? [.none] : []
        items += projects.map(Item.project)
        if let name = ProjectDescriptor.cleanName(query),
           !store.activeProjects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            items.append(.create(name))
        }
        return items
    }

    var body: some View {
        let items = items
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find or create a project", text: $query)
                .textFieldStyle(.plain)
                .font(SumType.body)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
                .focused($searchFocused)
                .autocorrectionDisabled()
                .onSubmit { pick(items[safe: highlighted ?? 0]) }
                .onKeyPress(.downArrow) { move(1, in: items) }
                .onKeyPress(.upArrow) { move(-1, in: items) }
                .onChange(of: query) { highlighted = nil }

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(items.enumerated()), id: \.element) { index, item in
                        row(item, index: index)
                    }
                }
            }
            .frame(maxHeight: 280)
            .hidesTouchScrollBars()
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(width == nil ? 0 : 10)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .onAppear { searchFocused = true }
        .animation(SumMotion.snappy, value: editing)
    }

    @ViewBuilder
    private func row(_ item: Item, index: Int) -> some View {
        switch item {
        case .none:
            pickRow(index: index, isSelected: selected == nil, action: { onPick(nil) }) {
                Image(systemName: "circle.slash")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 8)
                Text("No project").foregroundStyle(.secondary)
            }
        case .project(let project):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    pickRow(index: index, isSelected: selected == project.id, action: { onPick(project.id) }) {
                        ProjectDot(colorHex: project.colorHex)
                        Text(project.name).lineLimit(1)
                    }
                    Button {
                        editing = editing == project.id ? nil : project.id
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.sumRow)
                    .accessibilityLabel("Edit \(project.name)")
                }
                if editing == project.id {
                    ProjectEditor(project: project) { editing = nil }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        case .create(let name):
            pickRow(index: index, isSelected: false, action: { pick(item) }) {
                Image(systemName: "plus")
                    .font(SumType.caption.weight(.semibold))
                    .frame(width: 8)
                Text("Create project “\(name)”").lineLimit(1)
            }
        }
    }

    private func pickRow<Label: View>(index: Int, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(SumType.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .font(SumType.body)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(highlighted == index ? SumTheme.selectedFill : .clear, in: RoundedRectangle.sum(SumTheme.compactRadius - 2))
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius - 2))
        }
        .buttonStyle(.sumRow)
    }

    private func move(_ step: Int, in items: [Item]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        highlighted = min(items.count - 1, max(0, (highlighted ?? -1) + step))
        return .handled
    }

    private func pick(_ item: Item?) {
        switch item {
        case .none?: onPick(nil)
        case .project(let project)?: onPick(project.id)
        case .create(let name)?: onPick(store.createProject(named: name)?.id)
        case nil: break
        }
    }
}

/// Rename, recolour or archive a project, under its row.
private struct ProjectEditor: View {
    let project: ProjectDescriptor
    let onDone: () -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(SumType.body)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius - 2))
                .onSubmit(rename)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 6), count: 6), alignment: .leading, spacing: 6) {
                ForEach(ProjectDescriptor.palette, id: \.self) { hex in
                    Button {
                        var changed = project
                        changed.colorHex = hex
                        FocusEntryStore.shared.save(changed)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(hex == project.colorHex ? 0.7 : 0), lineWidth: 2).padding(-3))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.sumPress)
                    .accessibilityLabel("Colour \(hex)")
                    .accessibilityAddTraits(hex == project.colorHex ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
            Toggle("Default to off-screen", isOn: Binding(
                get: { project.defaultsOffScreen },
                set: { on in
                    var changed = project
                    changed.defaultsOffScreen = on
                    FocusEntryStore.shared.save(changed)
                }
            ))
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            .font(SumType.caption)
            .foregroundStyle(.secondary)
            HStack {
                Button("Archive") {
                    var changed = project
                    changed.isArchived = true
                    FocusEntryStore.shared.save(changed)
                    onDone()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                Spacer()
                Button("Done") {
                    rename()
                    onDone()
                }
                .buttonStyle(.borderless)
            }
            .font(SumType.caption)
        }
        .padding(8)
        .background(SumTheme.subtleFill.opacity(0.6), in: RoundedRectangle.sum(SumTheme.compactRadius))
        .padding(.leading, 16)
        .padding(.vertical, 4)
        .onAppear { name = project.name }
    }

    private func rename() {
        guard let clean = ProjectDescriptor.cleanName(name), clean != project.name else { return }
        var changed = project
        changed.name = clean
        FocusEntryStore.shared.save(changed)
    }
}

fileprivate extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
