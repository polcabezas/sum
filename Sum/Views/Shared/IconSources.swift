import CoreGraphics
import Foundation
import ImageIO
import SumCore
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#endif

/// Draws every icon the same way whatever it came from: a square PNG, filled edge to edge. Mac icons come with a
/// transparent margin and a shadow that App Store ones don't have, so those are cut off.
enum IconDrawing {
    static let pixels = 192

    static func png(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // A favicon file can hold several sizes: the largest.
        let images = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
        return images.max { $0.width < $1.width }.flatMap(png(from:))
    }

    static func isImage(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
    }

    static func png(from image: CGImage) -> Data? {
        guard let content = contentBounds(of: image), let canvas = canvas(pixels, pixels) else { return nil }
        // Fit, never stretch: favicons are not always square.
        let scale = CGFloat(pixels) / max(content.width, content.height)
        canvas.interpolationQuality = .high
        canvas.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
        canvas.scaleBy(x: scale, y: scale)
        canvas.draw(image, in: CGRect(x: -content.midX, y: -content.midY, width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let drawn = canvas.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, drawn, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// The part that isn't transparent or shadow, in the image's pixels from its bottom left; nil when it is empty.
    private static func contentBounds(of image: CGImage) -> CGRect? {
        let width = min(image.width, 512), height = min(image.height, 512)
        guard let context = canvas(width, height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            let row = y * context.bytesPerRow
            for x in 0..<width where bytes[row + x * 4 + 3] > 140 {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return nil }
        let sx = CGFloat(image.width) / CGFloat(width), sy = CGFloat(image.height) / CGFloat(height)
        // Rows in memory run from the top.
        return CGRect(x: CGFloat(left) * sx, y: CGFloat(height - 1 - bottom) * sy,
                      width: CGFloat(right - left + 1) * sx, height: CGFloat(bottom - top + 1) * sy)
    }

    private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

#if os(macOS)
/// The icons of the apps on this Mac, always in their light version whatever the Mac's own icon style.
enum InstalledIcons {
    static func png(for identity: IconIdentity, bundleID: String) -> Data? {
        guard identity.site == nil, let url = location(of: identity, bundleID: bundleID) else { return nil }
        return icon(at: url).flatMap(IconDrawing.png(from:))
    }

    private static func location(of identity: IconIdentity, bundleID: String) -> URL? {
        if !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return url }
        // Logged on an iPhone or iPad: the app of the same name here. Read from the folder, since a name there can
        // carry invisible marks too.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications"] {
            let apps = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter { $0.hasSuffix(".app") }.sorted() ?? []
            for name in apps {
                let here = IconIdentity(appName: String(name.dropLast(4)), bundleID: "", domain: nil, isWebsite: false)
                if here == identity { return URL(fileURLWithPath: "\(folder)/\(name)") }
            }
        }
        return nil
    }

    /// The app's static `.icns`, so Clear, Dark and Tinted icon styles never show; else the system's, drawn light.
    private static func icon(at url: URL) -> CGImage? {
        if let bundle = Bundle(url: url), let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            let name = file.hasSuffix(".icns") ? String(file.dropLast(5)) : file
            if let icns = bundle.url(forResource: name, withExtension: "icns"), let image = NSImage(contentsOf: icns), let drawn = draw(image) {
                return drawn
            }
        }
        return draw(NSWorkspace.shared.icon(forFile: url.path))
    }

    private static func draw(_ image: NSImage) -> CGImage? {
        var drawn: CGImage?
        let make = {
            var rect = CGRect(x: 0, y: 0, width: 512, height: 512)
            drawn = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        if let light = NSAppearance(named: .aqua) { light.performAsCurrentDrawingAppearance(make) } else { make() }
        return drawn
    }
}
#endif

/// Icons found online: an app's from the App Store, a site's favicon.
enum OnlineIcons {
    static func data(for identity: IconIdentity, bundleID: String) async -> Data? {
        if let site = identity.site { return await favicon(of: site) }
        var ids = storeIDs[identity.appName].map { [$0] } ?? []
        let madeUp = ["manual.", "shortcut.", "logged.", "ios.", "io.sum."]
        let isReal = bundleID.contains(".") && !madeUp.contains(where: bundleID.hasPrefix)
        if isReal, !ids.contains(bundleID) { ids.append(bundleID) }
        for id in ids {
            if let data = await artwork("lookup", [URLQueryItem(name: "bundleId", value: id)], choose: { $0.isEmpty ? nil : 0 }) { return data }
        }
        if let site = desktopSites[identity.appName], let data = await favicon(of: site) { return data }
        // An app known by its own ID that the App Store doesn't have: one found by name there would be another app.
        // Its icon comes from a Mac that has it.
        guard !isReal, identity.appName.count >= 3 else { return nil }
        // This country's App Store first: some apps are only there.
        let countries = [Locale.current.region?.identifier, "US"].compactMap { $0 }
        for country in NSOrderedSet(array: countries).array as? [String] ?? ["US"] {
            let query = [URLQueryItem(name: "term", value: identity.appName), URLQueryItem(name: "entity", value: "software"),
                         URLQueryItem(name: "limit", value: "5"), URLQueryItem(name: "country", value: country)]
            if let data = await artwork("search", query, choose: identity.storeMatch) { return data }
        }
        return nil
    }

    /// The App Store's titles for bundle IDs, this country's store first. nil when it can't be reached.
    static func storeNames(for bundleIDs: [String]) async -> [String: String]? {
        var names: [String: String] = [:]
        let countries = NSOrderedSet(array: [Locale.current.region?.identifier, "US"].compactMap { $0 }).array as? [String] ?? ["US"]
        for country in countries {
            let missing = bundleIDs.filter { names[$0] == nil }
            for from in stride(from: 0, to: missing.count, by: 40) {
                let ids = missing[from..<min(missing.count, from + 40)].joined(separator: ",")
                var components = URLComponents(string: "https://itunes.apple.com/lookup")
                components?.queryItems = [URLQueryItem(name: "bundleId", value: ids), URLQueryItem(name: "country", value: country), URLQueryItem(name: "limit", value: "200")]
                guard let url = components?.url, let json = await get(url), let found = try? JSONDecoder().decode(Results.self, from: json) else { return nil }
                for item in found.results {
                    if let id = item.bundleId, let name = item.trackName, names[id] == nil { names[id] = name }
                }
            }
        }
        return names
    }

    private struct Results: Decodable {
        struct Item: Decodable {
            var bundleId: String?
            var artworkUrl512: String?
            var artworkUrl100: String?
            var trackName: String?
        }
        var results: [Item]
    }

    private static func artwork(_ path: String, _ query: [URLQueryItem], choose: ([String]) -> Int?) async -> Data? {
        var components = URLComponents(string: "https://itunes.apple.com/\(path)")
        components?.queryItems = query
        guard let url = components?.url, let json = await get(url), let found = try? JSONDecoder().decode(Results.self, from: json),
              let index = choose(found.results.map { $0.trackName ?? "" }),
              let image = (found.results[index].artworkUrl512 ?? found.results[index].artworkUrl100).flatMap(URL.init(string:)) else { return nil }
        return await get(image)
    }

    private static func favicon(of site: String) async -> Data? {
        guard site.contains("."), !site.contains("localhost"),
              let encoded = site.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) else { return nil }
        for address in ["https://www.google.com/s2/favicons?domain=\(encoded)&sz=128", "https://icons.duckduckgo.com/ip3/\(encoded).ico"] {
            if let url = URL(string: address), let data = await get(url), data.count > 100, IconDrawing.isImage(data) { return data }
        }
        return nil
    }

    private static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 6)
        request.setValue("sum/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    /// App Store bundle IDs of well-known apps, by `IconIdentity.appName`: a search by name could find another app.
    private static let storeIDs: [String: String] = [
        "arc": "company.thebrowser.ArcMobile2",
        "books": "com.apple.iBooks",
        "brave": "com.brave.ios.browser",
        "calculator": "com.apple.calculator",
        "calendar": "com.apple.mobilecal",
        "chatgpt": "com.openai.chat",
        "claude": "com.anthropic.claude",
        "clock": "com.apple.mobiletimer",
        "craft": "com.lukilabs.lukiapp",
        "discord": "com.hammerandchisel.discord",
        "duolingo": "com.duolingo.DuolingoMobile",
        "fantastical": "com.flexibits.fantastical2.iphone",
        "figma": "com.figma.mirror",
        "files": "com.apple.DocumentsApp",
        "firefox": "org.mozilla.ios.Firefox",
        "fitness": "com.apple.Fitness",
        "freeform": "com.apple.freeform",
        "github": "com.github.stormcrow",
        "gmail": "com.google.Gmail",
        "goodnotes": "com.goodnotesapp.x",
        "google chrome": "com.google.chrome.ios",
        "google gemini": "com.google.Gemini",
        "health": "com.apple.Health",
        "ia writer": "pro.writer.ios",
        "instagram": "com.burbn.instagram",
        "keynote": "com.apple.Keynote",
        "kindle": "com.amazon.Lassen",
        "linear": "com.linear.ios",
        "mail": "com.apple.mobilemail",
        "maps": "com.apple.Maps",
        "messages": "com.apple.MobileSMS",
        "microsoft teams": "com.microsoft.skype.teams",
        "music": "com.apple.Music",
        "netflix": "com.netflix.Netflix",
        "notes": "com.apple.mobilenotes",
        "notion": "notion.id",
        "numbers": "com.apple.Numbers",
        "obsidian": "md.obsidian",
        "pages": "com.apple.Pages",
        "perplexity": "ai.perplexity.app",
        "podcasts": "com.apple.podcasts",
        "procreate": "si.video.Procreate",
        "readwise reader": "io.readwise.read",
        "reddit": "com.reddit.Reddit",
        "reminders": "com.apple.reminders",
        "safari": "com.apple.mobilesafari",
        "slack": "com.tinyspeck.chatlyio",
        "spotify": "com.spotify.client",
        "telegram": "ph.telegra.Telegraph",
        "things": "com.culturedcode.ThingsiPhone",
        "tiktok": "com.zhiliaoapp.musically",
        "tv": "com.apple.tv",
        "whatsapp": "net.whatsapp.WhatsApp",
        "working copy": "com.appliedphasor.working-copy",
        "x": "com.atebits.Tweetie2",
        "youtube": "com.google.ios.youtube",
        "zoom": "us.zoom.videomeetings",
    ]

    /// The sites of apps that are only on the Mac, for when no Mac has shared the icon yet.
    private static let desktopSites: [String: String] = [
        "blender": "blender.org",
        "cursor": "cursor.com",
        "ghostty": "ghostty.org",
        "github desktop": "github.com",
        "iterm2": "iterm2.com",
        "lm studio": "lmstudio.ai",
        "pixelmator": "pixelmator.com",
        "search": "officecommun.com",
        "sketch": "sketch.com",
        "tableplus": "tableplus.com",
        "tailscale": "tailscale.com",
        "visual studio code": "code.visualstudio.com",
        "warp": "warp.dev",
        "xcode": "developer.apple.com",
        "zed": "zed.dev",
    ]
}
