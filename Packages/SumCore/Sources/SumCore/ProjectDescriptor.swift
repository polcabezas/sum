import Foundation

/// A personal project that focus entries belong to (Toggl's projects). Projects sync between devices like
/// categories: by ID, and the newest edit wins.
public struct ProjectDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var colorHex: String
    /// Archived projects keep their history but are no longer offered when starting a timer.
    public var isArchived: Bool
    /// When true, starting a timer on this project enables off-screen tracking automatically (e.g., Reading).
    public var defaultsOffScreen: Bool
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        colorHex: String,
        isArchived: Bool = false,
        defaultsOffScreen: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.isArchived = isArchived
        self.defaultsOffScreen = defaultsOffScreen
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, colorHex, isArchived, defaultsOffScreen, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        defaultsOffScreen = try c.decodeIfPresent(Bool.self, forKey: .defaultsOffScreen) ?? false
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// Twelve colours that sit with the app's accents: saturated mid-tones that read on light and dark cards.
    public static let palette: [String] = [
        "#2E80E0", "#EC5A2A", "#38C04A", "#8B5CF6",
        "#F2A92C", "#3FB8E8", "#E0457B", "#14B8A6",
        "#6366F1", "#B7791F", "#84CC16", "#64748B",
    ]

    /// The colour for a new project: the first one no active project uses yet, else the next round of the palette.
    public static func nextColor(after existing: [ProjectDescriptor]) -> String {
        let active = existing.filter { !$0.isArchived }
        let used = Set(active.map { $0.colorHex.uppercased() })
        return palette.first { !used.contains($0.uppercased()) } ?? palette[active.count % palette.count]
    }

    /// Trimmed and single-spaced; nil when nothing is left.
    public static func cleanName(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// The remote projects to save here: those this device hasn't seen, and newer edits of those it has.
    /// When two devices edited the same project, the newest edit wins.
    public static func changes(from remote: [ProjectDescriptor], comparedTo local: [ProjectDescriptor]) -> [ProjectDescriptor] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })
        var newest: [String: ProjectDescriptor] = [:]
        for project in remote where project.updatedAt > (newest[project.id]?.updatedAt ?? .distantPast) {
            newest[project.id] = project
        }
        return newest.values
            .filter { project in localByID[project.id].map { project.updatedAt > $0.updatedAt } ?? true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
