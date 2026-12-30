import Foundation

public enum DefaultCatalog {
    public static let engineeringID = "engineering"
    public static let designID = "design"
    public static let writingID = "writing"
    public static let researchID = "research"
    public static let planningID = "planning"
    public static let meetingsID = "meetings"
    /// Work that fits no other category: what "Work" in Needs review files under.
    public static let otherWorkID = "other-work"
    public static let communicationID = "communication"
    public static let utilitiesID = "utilities"
    /// Entertainment and social apps: Leisure, or Distraction inside a work block. The id predates the rename.
    public static let entertainmentID = "distraction"
    /// Leisure that happened inside a work block.
    public static let distractionID = "off-task"
    public static let breakID = "break"
    public static let uncategorizedID = "uncategorized"

    public static let categories: [CategoryDescriptor] = [
        CategoryDescriptor(
            id: engineeringID,
            name: "Engineering",
            symbol: "chevron.left.forwardslash.chevron.right",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 0,
            isSystem: true
        ),
        CategoryDescriptor(
            id: designID,
            name: "Design",
            symbol: "paintbrush",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 1,
            isSystem: true
        ),
        CategoryDescriptor(
            id: writingID,
            name: "Writing & Docs",
            symbol: "doc.text",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 2,
            isSystem: true
        ),
        CategoryDescriptor(
            id: researchID,
            name: "Learning & Reading",
            symbol: "book",
            colorHex: "#3FB8E8",
            kind: .learning,
            sortOrder: 3,
            isSystem: true
        ),
        CategoryDescriptor(
            id: planningID,
            name: "Planning & Ops",
            symbol: "checklist",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 4,
            isSystem: true
        ),
        CategoryDescriptor(
            id: meetingsID,
            name: "Meetings",
            symbol: "video",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 5,
            isSystem: true
        ),
        CategoryDescriptor(
            id: otherWorkID,
            name: "Other Work",
            symbol: "briefcase",
            colorHex: "#2E80E0",
            kind: .work,
            sortOrder: 6,
            isSystem: true
        ),
        CategoryDescriptor(
            id: communicationID,
            name: "Communication",
            symbol: "bubble.left.and.bubble.right",
            colorHex: "#808080",
            kind: .neutral,
            sortOrder: 7,
            isSystem: true
        ),
        CategoryDescriptor(
            id: utilitiesID,
            name: "System & Utilities",
            symbol: "gearshape",
            colorHex: "#808080",
            kind: .neutral,
            sortOrder: 8,
            isSystem: true
        ),
        CategoryDescriptor(
            id: entertainmentID,
            name: "Entertainment & Social",
            symbol: "play.rectangle",
            colorHex: "#38C04A",
            kind: .leisure,
            sortOrder: 9,
            isSystem: true
        ),
        CategoryDescriptor(
            id: distractionID,
            name: "Distraction",
            symbol: "exclamationmark.circle",
            colorHex: "#EC5A2A",
            kind: .distraction,
            sortOrder: 10,
            isSystem: true
        ),
        CategoryDescriptor(
            id: breakID,
            name: "Rest",
            symbol: "cup.and.saucer",
            colorHex: "#38C04A",
            kind: .neutral,
            sortOrder: 11,
            isSystem: true
        ),
        CategoryDescriptor(
            id: uncategorizedID,
            name: "Uncategorized",
            symbol: "questionmark.circle",
            colorHex: "#808080",
            kind: .neutral,
            sortOrder: 12,
            isSystem: true
        )
    ]

    /// What a browser counts as on a site no rule knows: it could be anything, so it waits in Needs review instead
    /// of counting as Learning (as it did before 15 December 2026).
    public static let browserRuleIDs: Set<String> = ["rule-app-search", "rule-app-safari", "rule-app-arc", "rule-app-chrome", "rule-app-brave"]
    /// Rules added on the same day.
    public static let addedRuleIDs: Set<String> = ["rule-app-notifications", "rule-app-securityagent"]

    public static let rules: [CategorizationRuleDescriptor] = [
        // MARK: Learning by title (beats video and social domains, so a tutorial on YouTube is Learning)
        .init(id: "rule-title-tutorial", name: "Tutorial", field: .windowTitle, matchType: .contains, pattern: "tutorial", categoryID: researchID, priority: 96),
        .init(id: "rule-title-course", name: "Course", field: .windowTitle, matchType: .contains, pattern: "course", categoryID: researchID, priority: 96),
        .init(id: "rule-title-lecture", name: "Lecture", field: .windowTitle, matchType: .contains, pattern: "lecture", categoryID: researchID, priority: 96),
        .init(id: "rule-title-lesson", name: "Lesson", field: .windowTitle, matchType: .contains, pattern: "lesson", categoryID: researchID, priority: 96),
        .init(id: "rule-title-wwdc", name: "WWDC", field: .windowTitle, matchType: .contains, pattern: "wwdc", categoryID: researchID, priority: 96),

        // MARK: Web Domain Rules (High priority so browser tabs classify accurately)
        .init(id: "rule-dom-github", name: "GitHub", field: .domain, matchType: .contains, pattern: "github.com", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-gitlab", name: "GitLab", field: .domain, matchType: .contains, pattern: "gitlab.com", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-stackoverflow", name: "Stack Overflow", field: .domain, matchType: .contains, pattern: "stackoverflow.com", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-appledev", name: "Apple Developer", field: .domain, matchType: .contains, pattern: "developer.apple.com", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-swiftorg", name: "Swift.org", field: .domain, matchType: .contains, pattern: "swift.org", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-localhost", name: "Localhost Dev", field: .domain, matchType: .contains, pattern: "localhost", categoryID: engineeringID, priority: 90),
        .init(id: "rule-dom-vercel", name: "Vercel", field: .domain, matchType: .contains, pattern: "vercel.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-supabase", name: "Supabase", field: .domain, matchType: .contains, pattern: "supabase.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-cloudflare", name: "Cloudflare", field: .domain, matchType: .contains, pattern: "cloudflare.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-aws", name: "AWS Console", field: .domain, matchType: .contains, pattern: "aws.amazon.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-stripe", name: "Stripe", field: .domain, matchType: .contains, pattern: "stripe.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-resend", name: "Resend", field: .domain, matchType: .contains, pattern: "resend.com", categoryID: engineeringID, priority: 85),
        .init(id: "rule-dom-figma", name: "Figma Web", field: .domain, matchType: .contains, pattern: "figma.com", categoryID: designID, priority: 90),
        .init(id: "rule-dom-canva", name: "Canva", field: .domain, matchType: .contains, pattern: "canva.com", categoryID: designID, priority: 88),
        .init(id: "rule-dom-miro", name: "Miro", field: .domain, matchType: .contains, pattern: "miro.com", categoryID: designID, priority: 88),
        .init(id: "rule-dom-linear", name: "Linear Web", field: .domain, matchType: .contains, pattern: "linear.app", categoryID: planningID, priority: 90),
        .init(id: "rule-dom-atlassian", name: "Jira / Atlassian", field: .domain, matchType: .contains, pattern: "atlassian.net", categoryID: planningID, priority: 88),
        .init(id: "rule-dom-airtable", name: "Airtable", field: .domain, matchType: .contains, pattern: "airtable.com", categoryID: planningID, priority: 88),
        .init(id: "rule-dom-notion", name: "Notion Web", field: .domain, matchType: .contains, pattern: "notion.so", categoryID: writingID, priority: 90),
        .init(id: "rule-dom-docs", name: "Google Docs", field: .domain, matchType: .contains, pattern: "docs.google.com", categoryID: writingID, priority: 90),
        .init(id: "rule-dom-drive", name: "Google Drive", field: .domain, matchType: .contains, pattern: "drive.google.com", categoryID: planningID, priority: 85),
        .init(id: "rule-dom-meet", name: "Google Meet", field: .domain, matchType: .contains, pattern: "meet.google.com", categoryID: meetingsID, priority: 95),
        .init(id: "rule-dom-zoom", name: "Zoom Web", field: .domain, matchType: .contains, pattern: "zoom.us", categoryID: meetingsID, priority: 95),
        .init(id: "rule-dom-loom", name: "Loom", field: .domain, matchType: .contains, pattern: "loom.com", categoryID: meetingsID, priority: 86),
        .init(id: "rule-dom-mail", name: "Gmail", field: .domain, matchType: .contains, pattern: "mail.google.com", categoryID: communicationID, priority: 85),
        .init(id: "rule-dom-calendar", name: "Google Calendar", field: .domain, matchType: .contains, pattern: "calendar.google.com", categoryID: planningID, priority: 85),
        .init(id: "rule-dom-claude", name: "Claude", field: .domain, matchType: .contains, pattern: "claude.ai", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-claudedev", name: "Claude Dev", field: .domain, matchType: .contains, pattern: "claude.dev", categoryID: engineeringID, priority: 88),
        .init(id: "rule-dom-anthropic", name: "Anthropic", field: .domain, matchType: .contains, pattern: "anthropic.com", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-chatgpt", name: "ChatGPT", field: .domain, matchType: .contains, pattern: "chatgpt.com", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-openai", name: "OpenAI", field: .domain, matchType: .contains, pattern: "openai.com", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-gemini", name: "Gemini", field: .domain, matchType: .contains, pattern: "gemini.google.com", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-perplexity", name: "Perplexity", field: .domain, matchType: .contains, pattern: "perplexity.ai", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-arxiv", name: "arXiv", field: .domain, matchType: .contains, pattern: "arxiv.org", categoryID: researchID, priority: 85),
        .init(id: "rule-dom-substack", name: "Substack", field: .domain, matchType: .contains, pattern: "substack.com", categoryID: researchID, priority: 82),
        .init(id: "rule-dom-medium", name: "Medium", field: .domain, matchType: .contains, pattern: "medium.com", categoryID: researchID, priority: 82),
        .init(id: "rule-dom-wikipedia", name: "Wikipedia", field: .domain, matchType: .contains, pattern: "wikipedia.org", categoryID: researchID, priority: 80),
        .init(id: "rule-dom-spotify", name: "Spotify Web", field: .domain, matchType: .contains, pattern: "spotify.com", categoryID: breakID, priority: 85),
        .init(id: "rule-dom-webwhatsapp", name: "WhatsApp Web", field: .domain, matchType: .contains, pattern: "web.whatsapp.com", categoryID: communicationID, priority: 85),
        .init(id: "rule-dom-slackweb", name: "Slack Web", field: .domain, matchType: .contains, pattern: "slack.com", categoryID: communicationID, priority: 85),
        .init(id: "rule-dom-discordweb", name: "Discord Web", field: .domain, matchType: .contains, pattern: "discord.com", categoryID: communicationID, priority: 85),
        .init(id: "rule-dom-linkedin", name: "LinkedIn", field: .domain, matchType: .contains, pattern: "linkedin.com", categoryID: communicationID, priority: 85),
        .init(id: "rule-dom-x", name: "X / Twitter", field: .domain, matchType: .exact, pattern: "x.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-twitter", name: "Twitter", field: .domain, matchType: .contains, pattern: "twitter.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-youtube", name: "YouTube", field: .domain, matchType: .contains, pattern: "youtube.com", categoryID: entertainmentID, priority: 92),
        .init(id: "rule-dom-reddit", name: "Reddit", field: .domain, matchType: .contains, pattern: "reddit.com", categoryID: entertainmentID, priority: 92),
        .init(id: "rule-dom-instagram", name: "Instagram Web", field: .domain, matchType: .contains, pattern: "instagram.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-tiktok", name: "TikTok", field: .domain, matchType: .contains, pattern: "tiktok.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-netflix", name: "Netflix", field: .domain, matchType: .contains, pattern: "netflix.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-primevideo", name: "Prime Video", field: .domain, matchType: .contains, pattern: "primevideo.com", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-twitch", name: "Twitch", field: .domain, matchType: .contains, pattern: "twitch.tv", categoryID: entertainmentID, priority: 95),
        .init(id: "rule-dom-hn", name: "Hacker News", field: .domain, matchType: .contains, pattern: "news.ycombinator.com", categoryID: entertainmentID, priority: 85),

        // MARK: Engineering Apps
        .init(id: "rule-app-xcode", name: "Xcode", field: .bundleID, matchType: .exact, pattern: "com.apple.dt.Xcode", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-vscode", name: "VS Code", field: .bundleID, matchType: .exact, pattern: "com.microsoft.VSCode", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-cursor", name: "Cursor", field: .appName, matchType: .contains, pattern: "Cursor", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-zed", name: "Zed", field: .appName, matchType: .exact, pattern: "Zed", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-terminal", name: "Terminal", field: .bundleID, matchType: .exact, pattern: "com.apple.Terminal", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-iterm", name: "iTerm2", field: .bundleID, matchType: .contains, pattern: "com.googlecode.iterm2", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-ghostty", name: "Ghostty", field: .appName, matchType: .contains, pattern: "Ghostty", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-warp", name: "Warp", field: .appName, matchType: .exact, pattern: "Warp", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-cmux", name: "cmux", field: .appName, matchType: .contains, pattern: "cmux", categoryID: engineeringID, priority: 70),
        .init(id: "rule-app-simulator", name: "iOS Simulator", field: .bundleID, matchType: .exact, pattern: "com.apple.iphonesimulator", categoryID: engineeringID, priority: 68),
        .init(id: "rule-app-tableplus", name: "TablePlus", field: .appName, matchType: .contains, pattern: "TablePlus", categoryID: engineeringID, priority: 68),
        .init(id: "rule-app-workingcopy", name: "Working Copy", field: .appName, matchType: .contains, pattern: "Working Copy", categoryID: engineeringID, priority: 68),

        // MARK: Design Apps
        .init(id: "rule-app-figma", name: "Figma", field: .appName, matchType: .contains, pattern: "Figma", categoryID: designID, priority: 70),
        .init(id: "rule-app-sketch", name: "Sketch", field: .appName, matchType: .exact, pattern: "Sketch", categoryID: designID, priority: 70),
        .init(id: "rule-app-procreate", name: "Procreate", field: .appName, matchType: .contains, pattern: "Procreate", categoryID: designID, priority: 70),
        .init(id: "rule-app-freeform", name: "Freeform", field: .appName, matchType: .exact, pattern: "Freeform", categoryID: designID, priority: 68),
        .init(id: "rule-app-pixelmator", name: "Pixelmator", field: .appName, matchType: .contains, pattern: "Pixelmator", categoryID: designID, priority: 68),

        // MARK: Writing & Docs
        .init(id: "rule-app-obsidian", name: "Obsidian", field: .appName, matchType: .contains, pattern: "Obsidian", categoryID: writingID, priority: 70),
        .init(id: "rule-app-notion", name: "Notion", field: .appName, matchType: .contains, pattern: "Notion", categoryID: writingID, priority: 70),
        .init(id: "rule-app-notes", name: "Apple Notes", field: .bundleID, matchType: .exact, pattern: "com.apple.Notes", categoryID: writingID, priority: 65),
        .init(id: "rule-app-mobilenotes", name: "Apple Notes (iOS)", field: .bundleID, matchType: .exact, pattern: "com.apple.mobilenotes", categoryID: writingID, priority: 65),
        .init(id: "rule-app-notes-name", name: "Notes", field: .appName, matchType: .exact, pattern: "Notes", categoryID: writingID, priority: 60),
        .init(id: "rule-app-pages", name: "Pages", field: .appName, matchType: .exact, pattern: "Pages", categoryID: writingID, priority: 65),
        .init(id: "rule-app-iawriter", name: "iA Writer", field: .appName, matchType: .contains, pattern: "iA Writer", categoryID: writingID, priority: 68),
        .init(id: "rule-app-goodnotes", name: "Goodnotes", field: .appName, matchType: .contains, pattern: "Goodnotes", categoryID: writingID, priority: 68),
        .init(id: "rule-app-craft", name: "Craft", field: .appName, matchType: .exact, pattern: "Craft", categoryID: writingID, priority: 68),

        // MARK: Research & Reading
        .init(id: "rule-app-books", name: "Apple Books", field: .appName, matchType: .exact, pattern: "Books", categoryID: researchID, priority: 65),
        .init(id: "rule-app-kindle", name: "Kindle", field: .appName, matchType: .contains, pattern: "Kindle", categoryID: researchID, priority: 68),
        .init(id: "rule-app-readwise", name: "Readwise Reader", field: .appName, matchType: .contains, pattern: "Reader", categoryID: researchID, priority: 65),
        .init(id: "rule-app-preview", name: "Preview", field: .bundleID, matchType: .exact, pattern: "com.apple.Preview", categoryID: researchID, priority: 60),
        .init(id: "rule-app-preview-name", name: "Preview (App)", field: .appName, matchType: .exact, pattern: "Preview", categoryID: researchID, priority: 60),
        .init(id: "rule-app-search", name: "Search Browser (General)", field: .bundleID, matchType: .exact, pattern: "com.officecommun.search", categoryID: uncategorizedID, priority: 20),
        .init(id: "rule-app-safari", name: "Safari (General)", field: .appName, matchType: .contains, pattern: "Safari", categoryID: uncategorizedID, priority: 20),
        .init(id: "rule-app-arc", name: "Arc (General)", field: .appName, matchType: .exact, pattern: "Arc", categoryID: uncategorizedID, priority: 20),
        .init(id: "rule-app-chrome", name: "Chrome (General)", field: .appName, matchType: .contains, pattern: "Chrome", categoryID: uncategorizedID, priority: 20),
        .init(id: "rule-app-brave", name: "Brave (General)", field: .appName, matchType: .contains, pattern: "Brave", categoryID: uncategorizedID, priority: 20),
        .init(id: "rule-app-claude", name: "Claude", field: .appName, matchType: .exact, pattern: "Claude", categoryID: researchID, priority: 68),
        .init(id: "rule-app-gemini", name: "Gemini", field: .appName, matchType: .exact, pattern: "Gemini", categoryID: researchID, priority: 68),

        // MARK: Planning & Ops
        .init(id: "rule-app-linear", name: "Linear", field: .appName, matchType: .exact, pattern: "Linear", categoryID: planningID, priority: 70),
        .init(id: "rule-app-things", name: "Things", field: .appName, matchType: .contains, pattern: "Things", categoryID: planningID, priority: 68),
        .init(id: "rule-app-reminders", name: "Reminders", field: .appName, matchType: .exact, pattern: "Reminders", categoryID: planningID, priority: 65),
        .init(id: "rule-app-calendar", name: "Calendar", field: .appName, matchType: .exact, pattern: "Calendar", categoryID: planningID, priority: 65),
        .init(id: "rule-app-fantastical", name: "Fantastical", field: .appName, matchType: .contains, pattern: "Fantastical", categoryID: planningID, priority: 65),

        // MARK: Meetings
        .init(id: "rule-app-zoom", name: "Zoom", field: .appName, matchType: .contains, pattern: "zoom.us", categoryID: meetingsID, priority: 72),
        .init(id: "rule-app-facetime", name: "FaceTime", field: .appName, matchType: .exact, pattern: "FaceTime", categoryID: meetingsID, priority: 72),
        .init(id: "rule-app-teams", name: "Microsoft Teams", field: .appName, matchType: .contains, pattern: "Teams", categoryID: meetingsID, priority: 70),

        // MARK: Communication
        .init(id: "rule-app-slack", name: "Slack", field: .appName, matchType: .contains, pattern: "Slack", categoryID: communicationID, priority: 70),
        .init(id: "rule-app-messages", name: "Messages", field: .appName, matchType: .exact, pattern: "Messages", categoryID: communicationID, priority: 68),
        .init(id: "rule-app-mail", name: "Mail", field: .appName, matchType: .exact, pattern: "Mail", categoryID: communicationID, priority: 68),
        .init(id: "rule-app-whatsapp", name: "WhatsApp", field: .appName, matchType: .contains, pattern: "WhatsApp", categoryID: communicationID, priority: 68),
        .init(id: "rule-app-telegram", name: "Telegram", field: .appName, matchType: .contains, pattern: "Telegram", categoryID: communicationID, priority: 68),
        .init(id: "rule-app-discord", name: "Discord", field: .appName, matchType: .contains, pattern: "Discord", categoryID: communicationID, priority: 68),

        // MARK: Social & Entertainment (Distraction)
        .init(id: "rule-app-instagram", name: "Instagram", field: .appName, matchType: .contains, pattern: "Instagram", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-tiktok", name: "TikTok", field: .appName, matchType: .contains, pattern: "TikTok", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-youtube", name: "YouTube", field: .appName, matchType: .contains, pattern: "YouTube", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-x", name: "X", field: .appName, matchType: .exact, pattern: "X", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-reddit", name: "Reddit", field: .appName, matchType: .contains, pattern: "Reddit", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-netflix", name: "Netflix", field: .appName, matchType: .contains, pattern: "Netflix", categoryID: entertainmentID, priority: 75),
        .init(id: "rule-app-tv", name: "Apple TV", field: .appName, matchType: .exact, pattern: "TV", categoryID: entertainmentID, priority: 70),

        // MARK: System & Utilities
        .init(id: "rule-app-finder", name: "Finder", field: .bundleID, matchType: .exact, pattern: "com.apple.finder", categoryID: utilitiesID, priority: 60),
        .init(id: "rule-app-settings", name: "System Settings", field: .appName, matchType: .contains, pattern: "Settings", categoryID: utilitiesID, priority: 60),
        .init(id: "rule-app-notifications", name: "Notifications", field: .appName, matchType: .exact, pattern: "UserNotificationCenter", categoryID: utilitiesID, priority: 60),
        .init(id: "rule-app-securityagent", name: "Password prompts", field: .appName, matchType: .exact, pattern: "SecurityAgent", categoryID: utilitiesID, priority: 60),
        .init(id: "rule-app-sum", name: "sum.", field: .appName, matchType: .exact, pattern: "sum.", categoryID: utilitiesID, priority: 60),
        .init(id: "rule-app-spotify", name: "Spotify", field: .appName, matchType: .contains, pattern: "Spotify", categoryID: breakID, priority: 60),
        .init(id: "rule-app-music", name: "Apple Music", field: .appName, matchType: .exact, pattern: "Music", categoryID: breakID, priority: 58)
    ]
}

// MARK: - Domain Extraction Helper

public enum DomainExtractor {
    private static let knownTitleDomainHints: [(keyword: String, domain: String)] = [
        ("github", "github.com"),
        ("gitlab", "gitlab.com"),
        ("stack overflow", "stackoverflow.com"),
        ("youtube", "youtube.com"),
        ("reddit", "reddit.com"),
        ("figma", "figma.com"),
        ("linear", "linear.app"),
        ("notion", "notion.so"),
        ("google docs", "docs.google.com"),
        ("google meet", "meet.google.com"),
        ("gmail", "mail.google.com"),
        ("claude", "claude.ai"),
        ("chatgpt", "chatgpt.com"),
        ("hacker news", "news.ycombinator.com"),
        ("wikipedia", "wikipedia.org"),
        ("apple developer", "developer.apple.com"),
        ("instagram", "instagram.com"),
        ("netflix", "netflix.com"),
        (" / x", "x.com"),
        ("on x:", "x.com")
    ]

    public static func normalizeDomain(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host(percentEncoded: false), !host.isEmpty {
            return stripWWW(host.lowercased())
        }
        if let url = URL(string: "https://\(trimmed)"), let host = url.host(percentEncoded: false), host.contains(".") {
            return stripWWW(host.lowercased())
        }
        return nil
    }

    public static func inferDomain(urlString: String?, windowTitle: String?) -> String? {
        if let normalized = normalizeDomain(urlString) {
            return normalized
        }
        guard let title = windowTitle?.lowercased(), !title.isEmpty else { return nil }

        // Look for explicit domain pattern inside window title (e.g. "docs.swift.org — Safari")
        let tokens = title.split { $0.isWhitespace || $0 == "—" || $0 == "-" || $0 == "|" || $0 == "(" || $0 == ")" }
        for token in tokens {
            let candidate = String(token)
            if candidate.contains("."), !candidate.hasPrefix("."), !candidate.hasSuffix(".") {
                if let host = normalizeDomain(candidate), host.split(separator: ".").last.map({ $0.count >= 2 && $0.count <= 6 && $0.allSatisfy(\.isLetter) }) == true {
                    return host
                }
            }
        }

        for hint in knownTitleDomainHints where title.contains(hint.keyword) {
            return hint.domain
        }

        return nil
    }

    private static func stripWWW(_ host: String) -> String {
        if host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }
}
