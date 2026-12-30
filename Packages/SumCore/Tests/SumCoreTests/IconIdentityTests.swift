import Testing
@testable import SumCore

@Suite("Icon identity")
struct IconIdentityTests {
    private func app(_ name: String, _ bundleID: String = "") -> IconIdentity? {
        IconIdentity(appName: name, bundleID: bundleID, domain: nil, isWebsite: false)
    }

    @Test("One app has one icon whichever device logged it", arguments: [
        ("Telegram", "shortcut.telegram", "Telegram", "ru.keepcoder.Telegram"),
        ("\u{200E}WhatsApp", "shortcut.\u{200E}whatsapp", "WhatsApp", "net.whatsapp.WhatsApp"),
        ("Safari", "com.apple.mobilesafari", "Safari", "com.apple.Safari"),
        ("Chrome", "shortcut.chrome", "Google Chrome", "com.google.Chrome"),
        ("sum.", "shortcut.sum.", "sum.", "com.polcabezas.sum"),
        ("toggl  track", "shortcut.toggl.track", "Toggl Track", "com.toggl.daneel"),
    ])
    func sameApp(phoneName: String, phoneID: String, macName: String, macID: String) {
        #expect(app(phoneName, phoneID) != nil)
        #expect(app(phoneName, phoneID) == app(macName, macID))
    }

    @Test func differentThingsStayApart() {
        #expect(app("Notion") != app("Notion Calendar"))
        let site = IconIdentity(appName: "Safari", bundleID: "", domain: "www.YouTube.com", isWebsite: true)
        #expect(site?.key == "web-youtube.com")
        #expect(site != app("YouTube"))
        // A browser row keeps the browser's icon whatever site it was on.
        #expect(IconIdentity(appName: "Safari", bundleID: "", domain: "github.com", isWebsite: false) == app("Safari"))
    }

    @Test func focusEntriesHaveNone() {
        #expect(app("Deep Work", "io.sum.focus") == nil)
        #expect(app(" ", "") == nil)
        #expect(app("", "com.example.app")?.key == "app-com.example.app")
    }

    @Test func aMacFindsItUnderEitherName() {
        #expect(app("Chrome")?.macNames == ["google chrome", "chrome"])
    }

    @Test("App Store results only count when they are the app")
    func storeMatch() {
        #expect(app("Bevel")?.storeMatch(in: ["Athlytic", "Bevel: AI Health Coach"]) == 1)
        #expect(app("Takt")?.storeMatch(in: ["takt community", "Takt - Time Tracking", "Takt"]) == 2)
        #expect(app("Intervals Companion")?.storeMatch(in: ["Intervals.icu Companion", "Cadence"]) == 0)
        #expect(app("Search")?.storeMatch(in: ["Search Ads", "Smart Search & Web Browser"]) == nil)
        #expect(app("cmux")?.storeMatch(in: []) == nil)
    }
}
