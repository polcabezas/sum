import Foundation

/// How long a session runs: until stopped (the default, like Toggl), For a length, or Until a time.
public struct FocusLength: Equatable, Sendable {
    public enum Mode: Hashable, Sendable {
        case open
        case length
        case until
    }

    public var mode: Mode = .open
    public var minutes = 60
    public var isCustom = false
    /// The moment it ends, day included: fixed when it's picked, so once it has passed it is over. Kept as a clock
    /// time alone, 13:00 left from the morning meant 13:00 tomorrow by the afternoon, and locked blocking until then.
    public private(set) var until: Date

    public static let presets = [15, 30, 60, 120, 240]

    public init(now: Date = Date()) {
        until = Self.suggestedEnd(after: now)
    }

    /// About an hour from now, on a five-minute mark.
    private static func suggestedEnd(after now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.up) * 300 + 3600)
    }

    /// Picks the next time the clock shows `clockTime`: later today, or tomorrow if that has passed.
    public mutating func setUntil(_ clockTime: Date, now: Date = Date(), calendar: Calendar = .current) {
        until = Self.nextOccurrence(of: clockTime, after: now, calendar: calendar)
    }

    /// Drops an Until time that has passed: back to no end, with a fresh time to pick from.
    public mutating func refresh(now: Date = Date()) {
        guard until <= now else { return }
        if mode == .until { mode = .open }
        until = Self.suggestedEnd(after: now)
    }

    /// When a session started at `now` would end; nil when it runs until stopped, or its Until time has passed.
    public func end(after now: Date) -> Date? {
        switch mode {
        case .open: return nil
        case .length: return now.addingTimeInterval(TimeInterval(minutes) * 60)
        case .until: return until > now ? until : nil
        }
    }

    public func isOpenEnded(now: Date = Date()) -> Bool { end(after: now) == nil }

    /// The chip's label: "No end", "1h", "Until 17:00", "Until tomorrow 13:00".
    public func label(now: Date = Date()) -> String {
        guard let end = end(after: now) else { return "No end" }
        return mode == .length ? DurationFormatting.compact(TimeInterval(minutes) * 60) : "Until \(EndTime.text(end, now: now))"
    }

    /// The next time after `now` with `clockTime`'s hour and minute.
    public static func nextOccurrence(of clockTime: Date, after now: Date, calendar: Calendar = .current) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: clockTime)
        let today = calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: now) ?? now
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }
}

/// When something ends, in words: the time alone today, with its day otherwise.
public enum EndTime {
    /// "17:30", "tomorrow 13:00", "Fri 13:00".
    public static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "tomorrow \(time)" }
        return "\(date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated))) \(time)"
    }
}
