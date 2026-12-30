import SumCore
import SwiftUI

// MARK: - Reusable SwiftUI Icon Badge

public struct ActivityIconView: View {
    public let appName: String
    public let bundleID: String
    public var domain: String?
    public var isWebsite: Bool = false
    public var fallbackSymbol: String = "app.fill"
    public var fallbackColor: Color = Color(hex: "#808080")
    public var size: CGFloat = 24

    @State private var loadedImage: SumPlatformImage?
    /// What `loadedImage` is of: it stays up while a better picture of the same thing loads.
    @State private var loadedIdentity: IconIdentity?
    /// True once the icon has loaded or is known to be missing: until then a quiet placeholder shows.
    @State private var settled: Bool

    public init(
        appName: String,
        bundleID: String,
        domain: String? = nil,
        isWebsite: Bool = false,
        fallbackSymbol: String = "app.fill",
        fallbackColor: Color = Color(hex: "#808080"),
        size: CGFloat = 24
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.domain = domain
        self.isWebsite = isWebsite
        self.fallbackSymbol = fallbackSymbol
        self.fallbackColor = fallbackColor
        self.size = size
        let store = ActivityIconStore.shared
        let cached = store.cachedImage(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite)
        _loadedImage = State(initialValue: cached)
        _loadedIdentity = State(initialValue: IconIdentity(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite))
        _settled = State(initialValue: cached != nil
            || store.isKnownMiss(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite))
    }

    private var taskKey: String {
        "\(isWebsite)|\(appName)|\(bundleID)|\(domain ?? "")|\(ActivityIconStore.shared.revision)"
    }

    private var shape: RoundedRectangle { .sum(size * 0.24) }

    public var body: some View {
        ZStack {
            if let img = loadedImage {
                platformImageView(img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(isWebsite ? size * 0.14 : 0)
                    .background(shape.fill(isWebsite ? SumTheme.subtleFill : Color.clear))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(SumTheme.hairline, lineWidth: isWebsite ? 0.75 : 0.4))
                    .transition(.opacity)
            } else if settled {
                ZStack {
                    shape.fill(fallbackColor.opacity(0.14))
                    Image(systemName: isWebsite ? "globe" : fallbackSymbol)
                        .font(Font.custom("Helvetica Neue", size: size * 0.48).weight(.semibold))
                        .foregroundStyle(fallbackColor)
                }
                .transition(.opacity)
            } else {
                // Static on purpose: no shimmer, so a long list of loading icons costs nothing.
                shape.fill(SumTheme.subtleFill)
            }
        }
        .frame(width: size, height: size)
        .task(id: taskKey) {
            let store = ActivityIconStore.shared
            let identity = IconIdentity(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite)
            let isSame = identity == loadedIdentity
            loadedIdentity = identity
            if let cached = store.cachedImage(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite) {
                loadedImage = cached
                settled = true
                return
            }
            if !isSame { loadedImage = nil }
            settled = loadedImage != nil || store.isKnownMiss(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite)
            guard !settled || loadedImage != nil else { return }
            let fetched = await store.loadImage(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                loadedImage = fetched ?? loadedImage
                settled = true
            }
        }
    }

    private func platformImageView(_ img: SumPlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: img)
        #else
        Image(uiImage: img)
        #endif
    }
}
