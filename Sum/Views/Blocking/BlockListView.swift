#if os(macOS)
import AppKit
import SwiftUI

/// Apps and websites blocked while a focus session runs, and the browser extension that blocks sites before they load.
struct BlockListView: View {
    private var blocker: Blocker { .shared }
    @State private var newDomain = ""

    var body: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 8) {
                SectionEyebrow(
                    "Blocked during focus",
                    trailing: blocker.isActive ? "Can't remove during a block" : "\(blocker.list.apps.count + blocker.list.domains.count)"
                )
                ForEach(blocker.list.apps, id: \.self) { app in
                    row(Blocker.displayName(app), bundleID: app, domain: nil) {
                        blocker.remove(app: app)
                    }
                }
                ForEach(blocker.list.domains, id: \.self) { domain in
                    row(domain, bundleID: "", domain: domain) {
                        blocker.remove(domain: domain)
                    }
                }
                HStack {
                    Menu("Add app") {
                        ForEach(runningApps, id: \.bundleID) { app in
                            Button(app.name) { withAnimation(SumMotion.snappy) { blocker.addApp(app.bundleID) } }
                        }
                    }
                    .fixedSize()
                    TextField("Add website, e.g. youtube.com", text: $newDomain)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addDomain)
                    Button("Add", action: addDomain)
                        .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.top, 4)

                Divider().padding(.vertical, 6)
                extensionRow
            }
        }
    }

    /// The extension blocks a site before it loads, in browsers where sum. can't redirect tabs (Search).
    private var extensionRow: some View {
        let connected = BrowserBridge.shared.connected
        let names = BrowserTabInspector.shared.installedBrowsers().filter { connected.contains($0.bundleID) }.map(\.name)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "puzzlepiece.extension")
                .foregroundStyle(names.isEmpty ? Color.secondary : SumTheme.positive)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(names.isEmpty ? "Browser extension" : "Extension connected in \(names.formatted(.list(type: .and)))")
                    .font(SumType.body)
                Text("Blocks sites before they load. Load the folder in your browser's extension settings (Arc and Chrome: Developer mode › Load unpacked). Without it, sum. closes blocked tabs.")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Show Extension") { BrowserBridge.shared.revealExtension() }
                .buttonStyle(.bordered)
        }
    }

    private func row(_ title: String, bundleID: String, domain: String?, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            ActivityIconView(
                appName: title,
                bundleID: bundleID,
                domain: domain,
                isWebsite: domain != nil,
                fallbackSymbol: domain == nil ? "app" : "globe",
                fallbackColor: .secondary,
                size: 20
            )
            Text(title)
                .font(SumType.body)
            Spacer()
            Button {
                withAnimation(SumMotion.snappy) { remove() }
            } label: {
                Image(systemName: "minus.circle")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sumRow)
            .foregroundStyle(.secondary)
            .disabled(blocker.isActive)
            .help(blocker.isActive ? "Nothing comes off the list during a block" : "Stop blocking \(title)")
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private func addDomain() {
        withAnimation(SumMotion.snappy) { blocker.addDomain(newDomain) }
        newDomain = ""
    }

    private var runningApps: [(bundleID: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
#endif
