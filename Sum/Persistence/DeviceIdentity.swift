import Foundation
import SumCore

#if os(iOS)
import UIKit
#endif

public enum DeviceIdentity {
    private static let deviceIDKey = "io.sum.device.stableID"
    private static let customNameKey = "io.sum.device.customName"

    public static var currentID: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIDKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: deviceIDKey)
        return created
    }

    @MainActor
    public static var currentKind: DeviceKind {
        #if os(macOS)
        return .mac
        #elseif os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #else
        return .mac
        #endif
    }

    @MainActor
    public static var currentName: String {
        if let custom = UserDefaults.standard.string(forKey: customNameKey),
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return custom
        }
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #elseif os(iOS)
        let name = UIDevice.current.name
        return name.isEmpty ? currentKind.displayName : name
        #else
        return "Apple Device"
        #endif
    }

    public static func setCustomName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: customNameKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: customNameKey)
        }
    }

    public static var osVersionString: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let prefix = "macOS"
        #else
        let prefix = "iOS"
        #endif
        return "\(prefix) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}
