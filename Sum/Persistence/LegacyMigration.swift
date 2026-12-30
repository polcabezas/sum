import Foundation
import SwiftData

/// One-time move from the app's previous identity (Takt, bundle com.polcabezas.takt).
/// On the Mac it copies the settings (including the device ID) and the history store, then renames
/// the focus-session record IDs. iPhone and iPad can't reach the old app's sandbox, so they start fresh.
enum LegacyMigration {
    private static let oldPrefix = "io.takt."
    private static let newPrefix = "io.sum."
    private static let filesDoneKey = "io.sum.migrated.files"
    private static let recordsDoneKey = "io.sum.migrated.records"

    /// Runs before the store opens.
    static func copySettingsAndStoreIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: filesDoneKey) else { return }
        #if os(macOS)
        copyFromTakt(into: defaults)
        #endif
        defaults.set(true, forKey: filesDoneKey)
    }

    #if os(macOS)
    /// The old app's io.takt.* settings (where not already set), and its store unless sum. already has one.
    private static func copyFromTakt(into defaults: UserDefaults) {
        if let old = UserDefaults(suiteName: "com.polcabezas.takt") {
            for (key, value) in old.dictionaryRepresentation() where key.hasPrefix(oldPrefix) {
                let newKey = newPrefix + key.dropFirst(oldPrefix.count)
                if defaults.object(forKey: newKey) == nil { defaults.set(value, forKey: newKey) }
            }
        }
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              !fm.fileExists(atPath: support.appending(path: "Sum.store").path) else { return }
        for suffix in ["", "-shm", "-wal"] {
            let from = support.appending(path: "Takt.store\(suffix)")
            if fm.fileExists(atPath: from.path) {
                try? fm.copyItem(at: from, to: support.appending(path: "Sum.store\(suffix)"))
            }
        }
    }
    #endif

    /// Runs once the store is open: renames io.takt.focus / io.takt.break session IDs.
    static func renameRecordIDsIfNeeded(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: recordsDoneKey) else { return }
        let prefix = oldPrefix
        let legacy = (try? context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.bundleID.starts(with: prefix) }
        ))) ?? []
        for session in legacy {
            session.bundleID = newPrefix + session.bundleID.dropFirst(oldPrefix.count)
        }
        if (try? context.save()) != nil { defaults.set(true, forKey: recordsDoneKey) }
    }
}
