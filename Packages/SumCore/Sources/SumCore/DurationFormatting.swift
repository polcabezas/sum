import Foundation

public enum DurationFormatting {
    /// Ultra-clean Rize-style compact duration: "3h 42m", "28m", "45s", "0m".
    public static func compact(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60

        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        if secs > 0 {
            return "\(secs)s"
        }
        return "0m"
    }

    /// Monospace live timer format: "01:24:09" or "24:09".
    public static func timer(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Axis-friendly decimal hours: "1.5h" or "40m".
    public static func axisLabel(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 {
            let hours = seconds / 3600
            if hours.truncatingRemainder(dividingBy: 1) < 0.05 {
                return "\(Int(hours.rounded()))h"
            }
            return String(format: "%.1fh", hours)
        }
        return "\(Int((seconds / 60).rounded()))m"
    }

    public static func percentage(_ fraction: Double) -> String {
        let pct = max(0, min(100, (fraction * 100).rounded()))
        return "\(Int(pct))%"
    }
}
