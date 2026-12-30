import Foundation

public enum DataExporter {
    public struct ExportEnvelope: Codable, Sendable {
        public var schemaVersion: Int
        public var exportedAt: Date
        public var categories: [CategoryDescriptor]
        public var rules: [CategorizationRuleDescriptor]
        public var sessions: [ActivityRecord]

        public init(
            schemaVersion: Int = 1,
            exportedAt: Date = .now,
            categories: [CategoryDescriptor],
            rules: [CategorizationRuleDescriptor],
            sessions: [ActivityRecord]
        ) {
            self.schemaVersion = schemaVersion
            self.exportedAt = exportedAt
            self.categories = categories
            self.rules = rules
            self.sessions = sessions
        }
    }

    public static func csv(
        records: [ActivityRecord],
        categories: [CategoryDescriptor]
    ) -> String {
        let categoryMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = [
            "id,start_date,end_date,duration_seconds,device_kind,device_name,app_name,bundle_id,domain,window_title,category,category_kind,source,is_focus_session"
        ]
        lines.reserveCapacity(records.count + 1)

        for r in records.sorted(by: { $0.startDate < $1.startDate }) {
            let cat = categoryMap[r.categoryID]
            let fields: [String] = [
                r.id,
                iso.string(from: r.startDate),
                iso.string(from: r.endDate),
                String(Int(r.duration.rounded())),
                r.deviceKind.rawValue,
                r.deviceName,
                r.appName,
                r.bundleID,
                r.domain ?? "",
                r.windowTitle ?? "",
                cat?.name ?? r.categoryID,
                cat?.kind.rawValue ?? CategoryKind.neutral.rawValue,
                r.source.rawValue,
                r.isFocusSession ? "true" : "false"
            ]
            lines.append(fields.map(escapeCSV).joined(separator: ","))
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func json(
        records: [ActivityRecord],
        categories: [CategoryDescriptor],
        rules: [CategorizationRuleDescriptor],
        exportedAt: Date = .now
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let envelope = ExportEnvelope(
            exportedAt: exportedAt,
            categories: categories,
            rules: rules,
            sessions: records.sorted { $0.startDate < $1.startDate }
        )
        return try encoder.encode(envelope)
    }

    public static func decodeJSON(_ data: Data) throws -> ExportEnvelope {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ExportEnvelope.self, from: data)
    }

    private static func escapeCSV(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }
}
