#if os(iOS)
import ActivityKit
import Foundation

/// Live Activity attributes shared between the main `Sum` iOS app and `SumWidgets` extension.
/// Passes all display state directly through ActivityKit (no App Groups required — works on Free Personal Team).
public struct FocusActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var taskName: String
        public var projectName: String?
        public var projectColorHex: String?
        public var entryStart: Date
        public var endDate: Date?
        /// True when the timer itself stops automatically at `endDate` (timed session); false for planned sessions
        /// whose entry continues running past `endDate` until stopped.
        public var stopsAtEnd: Bool
        public var isOffScreen: Bool
        public var isBlocking: Bool
        public var isLocked: Bool
        public var needsCheckIn: Bool

        public init(
            taskName: String,
            projectName: String? = nil,
            projectColorHex: String? = nil,
            entryStart: Date,
            endDate: Date? = nil,
            stopsAtEnd: Bool = false,
            isOffScreen: Bool = false,
            isBlocking: Bool = false,
            isLocked: Bool = false,
            needsCheckIn: Bool = false
        ) {
            self.taskName = taskName
            self.projectName = projectName
            self.projectColorHex = projectColorHex
            self.entryStart = entryStart
            self.endDate = endDate
            self.stopsAtEnd = stopsAtEnd
            self.isOffScreen = isOffScreen
            self.isBlocking = isBlocking
            self.isLocked = isLocked
            self.needsCheckIn = needsCheckIn
        }
    }

    public var sessionID: String
    public var startedAt: Date

    public init(sessionID: String, startedAt: Date) {
        self.sessionID = sessionID
        self.startedAt = startedAt
    }
}
#endif
