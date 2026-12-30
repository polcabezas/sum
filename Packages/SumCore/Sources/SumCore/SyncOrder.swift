import Foundation

public extension Date {
    /// Cut to whole seconds, as dates travel between devices. Sessions are stored so too: a device that kept the
    /// fractions of its own would add up to slightly different numbers than the others.
    var wholeSecond: Date { Date(timeIntervalSinceReferenceDate: timeIntervalSinceReferenceDate.rounded(.down)) }
}

/// Which of two copies of a session every device keeps, whatever order they arrive in: the one edited last, to the
/// second. Within the same second, the copy its own device sent, or for focus entries (which every device sends)
/// the one with the higher key.
public enum SyncOrder {
    public static func replaces(
        incoming: Date, incomingKey: String, isFromOwner: Bool,
        existing: Date, existingKey: @autoclosure () -> String,
        isEntry: Bool
    ) -> Bool {
        let new = incoming.wholeSecond, old = existing.wholeSecond
        if new != old { return new > old }
        let key = existingKey()
        guard incomingKey != key else { return false }
        return isEntry ? incomingKey > key : isFromOwner
    }
}
