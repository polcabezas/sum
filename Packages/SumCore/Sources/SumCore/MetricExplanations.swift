import Foundation

// Plain words for each daily metric's detail page: how the day's value is worked out and how to read it. What is
// particular to a metric is written out per metric below, from its `value` closure and the `DayTally` fields it
// reads. The device line, the zones' bounds, the building line and the normal range come from the metric's own
// properties and the constants the builder uses, so they stay true when those change.

/// What a daily metric measures and how to read it.
public struct MetricExplanation: Sendable, Hashable {
    /// A labelled line. `tone` is set when the line names a status or a change: its dot takes that colour.
    public struct Line: Sendable, Hashable, Identifiable {
        public var id: String { label }
        public let label: String
        public let text: String
        public let tone: MetricTone?

        public init(_ label: String, _ text: String, tone: MetricTone? = nil) {
            self.label = label
            self.text = text
            self.tone = tone
        }
    }

    /// One fixed zone: where it starts and ends, and what a day in it means.
    public struct Zone: Sendable, Hashable, Identifiable {
        public var id: String { zone.name }
        public let zone: MetricZone
        /// "Under 45", "45 – 70", "70 and over".
        public let range: String
        public let text: String
    }

    public let metric: DailyMetric.ID
    /// How the day's value is worked out.
    public let measures: String
    /// Which devices count, the rules and thresholds, then what a day without a value means.
    public let details: [Line]
    /// The direction the words describe: always the metric's own (the tests hold them together).
    public let direction: MetricDirection
    /// "Higher is better", "Later is better", "Neither is better".
    public let directionTitle: String
    public let directionReason: String
    /// "Above normal" and "Below normal", for this metric.
    public let statuses: [Line]
    /// What a rise or fall in Trends analysis means: Better and Worse, or one line when neither is better.
    public let trends: [Line]
    /// Poorest first; empty when the metric has none.
    public let zones: [Zone]
    /// What "Building your range · N more days" means.
    public let building: Line
    /// The normal range, and weekly and monthly points, briefly.
    public let background: [Line]
}

extension DailyMetric {
    /// What this metric measures and how to read it (with the default focus goal).
    public var explanation: MetricExplanation {
        Self.explanations[id] ?? MetricExplanation(self)
    }

    /// What this metric measures and how to read it, reflecting the user's current daily focus goal (`goalHours`).
    public func explanation(goalHours: Double) -> MetricExplanation {
        guard id == .focusScore else { return explanation }
        return MetricExplanation(self, goalHours: goalHours)
    }

    /// Worked out once: 22 short entries of text.
    private static let explanations: [ID: MetricExplanation] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, MetricExplanation($0)) }
    )
}

// MARK: - Assembly

extension MetricExplanation {
    init(_ metric: DailyMetric, goalHours: Double = FocusGoals.defaultHours, window: Int = MetricBaseline.defaultWindow, minimumHistory: Int = MetricBaseline.defaultMinimumHistory) {
        let copy = MetricCopy.of(metric.id, goalHours: goalHours)
        let direction = copy.direction
        self.metric = metric.id
        measures = copy.measures
        details = [Line("Devices", Self.devices(metric.devices))] + copy.rules + [Line("No data", copy.noData)]
        self.direction = direction
        directionTitle = Self.title(direction, unit: metric.unit)
        directionReason = copy.why
        statuses = [
            Line(MetricStatus.above.title, copy.above, tone: MetricStatus.above.tone(for: direction)),
            Line(MetricStatus.below.title, copy.below, tone: MetricStatus.below.tone(for: direction)),
        ]
        switch copy.trend {
        case .better(let better, let worse):
            trends = [Line("Better", better, tone: .good), Line("Worse", worse, tone: .bad)]
        case .neither(let text):
            trends = [Line("Up or down", text, tone: .neutral)]
        }
        let sorted = metric.zones.sorted { $0.lowerBound < $1.lowerBound }
        zones = sorted.enumerated().map { index, zone in
            let next = index + 1 < sorted.count ? sorted[index + 1].lowerBound : nil
            let range: String
            if let next, index == 0 || !zone.lowerBound.isFinite {
                range = "Under \(metric.unit.format(next))"
            } else if let next {
                range = "\(metric.unit.format(zone.lowerBound)) – \(metric.unit.format(next))"
            } else {
                range = "\(metric.unit.format(zone.lowerBound)) and over"
            }
            return Zone(zone: zone, range: range, text: copy.zones[zone.name] ?? "")
        }
        building = Line(
            "Building your range · N more days",
            "Your range needs \(minimumHistory) \(copy.valueDays) in the \(window) days before. Until then the status is grey, and N is how many more it needs. A long break can bring it back.",
            tone: .neutral
        )
        background = [
            Line("Normal range", "Your own typical days, not a target: the middle half of your values over the \(window) days before, from the 25th to the 75th percentile. It needs \(minimumHistory) days with a value; today joins once it's over."),
            Line("Active and inactive days", "The strip under the chart: green days count, grey days are only shown. Inactive days stay out of averages, trends and your normal range."),
            Line("Weeks and months", "Each point is the average of its days with a value, judged against the average of their ranges."),
        ]
    }

    /// "Higher is better", or "Later is better" for a time of day.
    static func title(_ direction: MetricDirection, unit: MetricUnit) -> String {
        let timeOfDay: Bool
        if case .timeOfDay = unit { timeOfDay = true } else { timeOfDay = false }
        switch direction {
        case .higherIsBetter: return timeOfDay ? "Later is better" : "Higher is better"
        case .lowerIsBetter: return timeOfDay ? "Earlier is better" : "Lower is better"
        case .neutral: return "Neither is better"
        }
    }

    /// Which devices' records the metric reads, and where it shows.
    static func devices(_ devices: MetricDevices) -> String {
        let kinds = DeviceKind.allCases.filter { devices.kinds.contains($0) }
        let names = kinds.map(\.displayName)
        if devices.crossDevice {
            if let only = kinds.first, kinds.count == 1 {
                return "The \(only.displayName) against all your devices, so it shows under All devices only."
            }
            return "\(list(names)) together, so it shows under All devices only."
        }
        if let single = devices.single { return "\(single.displayName) only." }
        return "Every device you track: \(list(names)). With one device picked, only its time counts."
    }

    /// "Mac, iPhone and iPad".
    static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "20 minutes", "45 seconds", "1 hour", "4h 30m".
    static func spoken(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return total == 1 ? "1 second" : "\(total) seconds" }
        if total % 3600 == 0 { return total == 3600 ? "1 hour" : "\(total / 3600) hours" }
        if total > 3600 { return DurationFormatting.compact(TimeInterval(total)) }
        let minutes = total / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

// MARK: - Words per metric

/// The words particular to one metric, read off its `value` closure in `DailyMetric.all`.
struct MetricCopy {
    enum Trend {
        /// What a better change and a worse one mean.
        case better(String, worse: String)
        /// Neither direction is better: what up and down mean.
        case neither(String)
    }

    /// Which way the words say is better; must be the metric's own.
    var direction: MetricDirection
    var measures: String
    /// Thresholds and what counts, as labelled lines.
    var rules: [MetricExplanation.Line] = []
    var noData: String
    /// The days with a value, to finish "Your range needs 14 …": "days you used the Mac".
    var valueDays: String
    var why: String
    var above: String
    var below: String
    var trend: Trend
    /// What a day in each fixed zone means, by zone name. Bounds are added from the zones themselves.
    var zones: [String: String] = [:]

    // The builder's thresholds, spelled out.
    private static let deep = MetricExplanation.spoken(AnalyticsEngine.deepWorkMinimumDuration)
    private static let deepShort = DurationFormatting.compact(AnalyticsEngine.deepWorkMinimumDuration)
    private static let bridge = MetricExplanation.spoken(AnalyticsEngine.focusBridgeTolerance)
    private static let switchWindow = MetricExplanation.spoken(AnalyticsAccumulator.switchWindow)
    private static let phoneGap = MetricExplanation.spoken(DailyMetricsBuilder.phoneSessionGap)
    private static let detour = MetricExplanation.spoken(FocusAttention.detourLimit)
    private static let focusRule = MetricExplanation.Line("Counts as focus", "Whatever your rules put in Work or Learning. Finder, Settings and unknown apps join it for up to \(detour) in a row during an entry, or between two pieces of work without one.")
    private static let besideRule = MetricExplanation.Line("Beside entertainment", "Work on a Mac with Netflix or Instagram on another device is distraction, not focus. Duolingo on the iPhone during Netflix is leisure.")
    private static let unbroken = MetricExplanation.Line("Unbroken", "Switching between work apps never breaks a stretch. Up to \(detour) of messages or system apps doesn't either; entertainment, or a gap, does after \(bridge).")
    private static let macFocus = MetricExplanation.Line("Focus", "Work or Learning, or anything while a focus session runs.")

    static func of(_ id: DailyMetric.ID, goalHours: Double = FocusGoals.defaultHours) -> MetricCopy {
        let goalText = MetricExplanation.spoken(goalHours * 3600)
        switch id {
        case .focusScore:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "A score out of 100 for how much focused work the day held: points for focus towards your \(goalText) daily goal, less what leisure and distraction cost. It builds up through the day, so mornings start low.",
                rules: [
                    .init("Focus points · up to 100", "Your focus as a share of your \(goalText) goal (Settings), times 60 points plus up to 40 for depth: the share of that focus in stretches of \(deep) or more."),
                    .init("Leisure", "Any other entertainment and social time costs 3.5 points × hours²: 1 hour about 4 points, 2 hours 14, 3 hours 32. Each hour of deep work beyond your \(goalText) goal cancels 30 minutes of it."),
                    .init("Distraction", "Entertainment during an entry, or at the same moment as work on a Mac, costs 15 points an hour plus 5 × hours². Each interruption adds 2 minutes for refocusing."),
                    .init("Several devices", "Each minute counts once. Two Macs on one task are one focus; Netflix beside work on a Mac makes that time distraction."),
                    .init("Free", "Switching between work apps or devices, messages, up to 2 minutes in a music app, and anything away from screens."),
                    .init("Inactive days", "They show a score if you worked, but stay out of averages. Set your active weekdays in Settings, and switch a single day in the Overview."),
                ],
                noData: "Inactive days without focus, and days with nothing tracked. An active day without focus scores 0.",
                valueDays: "active days with anything tracked",
                why: "It rewards focused work, the deeper the better, and only charges for leisure once there's a lot of it.",
                above: "More focused work than usual for you, deeper, or with less to set against it.",
                below: "Less focused work than usual, more broken up, or more leisure and distraction.",
                trend: .better("Your 7-day average score rose.", worse: "Your 7-day average score fell."),
                zones: [
                    "Poor": "Little focused work, or much of it undone by leisure and distraction.",
                    "Normal": "A fair part of your \(goalText) goal, or the goal with a good deal set against it.",
                    "Optimal": "At or near your \(goalText) goal, mostly deep, with little distraction.",
                ]
            )
        case .focusTime:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Time on Work and Learning on any device, each minute once however many devices are in use.",
                rules: [focusRule, besideRule],
                noData: "Days with nothing tracked. A tracked day without Work or Learning counts as 0m.",
                valueDays: "days with anything tracked",
                why: "It's the time that moves your projects and skills forward.",
                above: "More Work and Learning than on a typical day for you.",
                below: "Less Work and Learning than usual: a lighter day, or one spent elsewhere.",
                trend: .better("Your 7-day average focus time grew.", worse: "Your 7-day average focus time shrank.")
            )
        case .focusShare:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Focus time divided by active time: the part of the time with any device in use that went to Work or Learning.",
                rules: [.init("Counts as active", "Every category, Neutral included, each minute once."), besideRule],
                noData: "Days with nothing tracked.",
                valueDays: "days with anything tracked",
                why: "A bigger share means more of your screen time went to what matters, however long the day was.",
                above: "More of the day went to Work or Learning than usual.",
                below: "More of the day went to Leisure, Distraction or Neutral time than usual.",
                trend: .better("Your 7-day average share rose.", worse: "Your 7-day average share fell."),
                zones: [
                    "Low": "Most of the day went elsewhere.",
                    "Normal": "A fair part of the day went to focus.",
                    "High": "Focus led the day.",
                ]
            )
        case .offTask:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "Entertainment and social time on any device, each minute once. Up to 2 minutes in a music app and anything you marked as not watching are left out.",
                rules: [
                    .init(CategoryKind.leisure.displayName, CategoryKind.leisure.meaning),
                    .init(CategoryKind.distraction.displayName, CategoryKind.distraction.meaning),
                ],
                noData: "Days with nothing tracked. A tracked day with neither counts as 0m.",
                valueDays: "days with anything tracked",
                why: "Less time on entertainment and distraction leaves more for focus, and for rest away from screens.",
                above: "More Leisure and Distraction than on a typical day for you.",
                below: "Less time off task than usual.",
                trend: .better("Your 7-day average off-task time shrank.", worse: "Your 7-day average off-task time grew.")
            )
        case .screenTime:
            return MetricCopy(
                direction: .neutral,
                measures: "Every tracked minute in every category, each device counted on its own: an hour on the Mac and the iPhone at once counts as two.",
                noData: "Days nothing was tracked on any device.",
                valueDays: "days with anything tracked",
                why: "A long day of deep work and a long day of scrolling look the same here. Read it with Focus share or Off-task time.",
                above: "A longer screen day than usual for you.",
                below: "A shorter screen day than usual.",
                trend: .neither("Up means more screen time on average, down less. Both stay grey.")
            )
        case .focusTimer:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Time with a focus session running: the focus timer, and entries logged or marked as focus sessions. Breaks don't count, and sessions that overlap count once.",
                noData: "Days with nothing tracked. A tracked day without a session counts as 0m.",
                valueDays: "days with anything tracked",
                why: "Starting the timer is a choice to focus; more of it means more deliberate work.",
                above: "More time under the timer than usual.",
                below: "Less time under the timer than usual.",
                trend: .better("Your 7-day average timer time grew.", worse: "Your 7-day average timer time shrank.")
            )
        case .dayStart:
            return MetricCopy(
                direction: .neutral,
                measures: "When your first tracked activity began that day.",
                rules: [.init("After midnight", "Anything after midnight counts, so a late night shows as a very early start.")],
                noData: "Days with nothing tracked.",
                valueDays: "days with anything tracked",
                why: "Early isn't better for everyone: this shows your rhythm, and you decide what suits you.",
                above: "You started later than usual.",
                below: "You started earlier than usual.",
                trend: .neither("Up means later starts on average, down earlier ones. Both stay grey.")
            )
        case .dayEnd:
            return MetricCopy(
                direction: .neutral,
                measures: "When your last tracked activity ended that day.",
                rules: [.init("Past midnight", "Time after midnight belongs to the next day, so a day that runs late shows as ending at 23:59.")],
                noData: "Days with nothing tracked.",
                valueDays: "days with anything tracked",
                why: "A late finish can be a productive evening or lost sleep; the time alone can't tell which.",
                above: "You stopped later than usual.",
                below: "You stopped earlier than usual.",
                trend: .neither("Up means later finishes on average, down earlier ones. Both stay grey.")
            )
        case .deepWork:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Focus in unbroken stretches of at least \(deep), in any mix of work apps and devices. A stretch that long counts in full; shorter ones don't count.",
                rules: [focusRule, besideRule, unbroken],
                noData: "Days with nothing tracked. A tracked day without a \(deepShort) stretch counts as 0m.",
                valueDays: "days with anything tracked",
                why: "Long, uninterrupted stretches are where hard thinking gets done.",
                above: "More time in long focus stretches than usual.",
                below: "Less time in long stretches than usual, even if you focused in shorter bursts.",
                trend: .better("Your 7-day average deep work grew.", worse: "Your 7-day average deep work shrank.")
            )
        case .longestFocus:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "The longest single stretch of focus that day, however short, in any mix of work apps and devices.",
                rules: [
                    focusRule,
                    unbroken,
                    .init("Over midnight", "A stretch ends at midnight; the next day starts a new one."),
                ],
                noData: "Days with nothing tracked. A tracked day without any focus counts as 0m.",
                valueDays: "days with anything tracked",
                why: "One long stretch shows you could settle into something and stay with it.",
                above: "You stayed with one thing longer than usual.",
                below: "Your longest stretch was shorter than usual.",
                trend: .better("Your 7-day average longest stretch grew.", worse: "Your 7-day average longest stretch shrank.")
            )
        case .contextSwitches:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "Changes of app or website on the Mac, divided by the hours the Mac was in use.",
                rules: [
                    .init("A switch", "Moving to another app, or another site in the browser, within \(switchWindow) of the last. Coming back after a longer break isn't one."),
                    .init("Hours in use", "Time the Mac was in use, counted as at least 15 minutes so a short day doesn't spike."),
                ],
                noData: "Days you didn't use the Mac.",
                valueDays: "days you used the Mac",
                why: "Every switch costs a little attention; fewer means steadier focus.",
                above: "More hopping between apps and sites than usual.",
                below: "Steadier than usual: fewer changes an hour.",
                trend: .better("Your 7-day average fell: fewer switches an hour.", worse: "Your 7-day average rose: more switches an hour.")
            )
        case .scheduleAdherence:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Of the time your schedules set aside for focus that day, the share you spent on Work or Learning on the Mac, up to 100%.",
                rules: [
                    .init("Schedules", "Your blocking schedules, such as 9:00 to 17:00 on weekdays. Overlapping blocks count once, on the day they start."),
                    .init("Counts", "Only Work or Learning on the Mac; time on the iPhone or iPad doesn't count."),
                ],
                noData: "Days with no scheduled block, or without the Mac.",
                valueDays: "days with a scheduled block and the Mac in use",
                why: "It shows how well you kept the time you planned for focus.",
                above: "You kept more of your planned time than usual.",
                below: "More of your planned time went elsewhere than usual.",
                trend: .better("Your 7-day average adherence rose.", worse: "Your 7-day average adherence fell."),
                zones: [
                    "Low": "Most of the planned time went elsewhere.",
                    "Normal": "You kept a fair part of it.",
                    "High": "You kept most of it.",
                ]
            )
        case .blockedAttempts:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "How many times the Blocker stopped something on the Mac during a block: an app it quit, a site it redirected or closed, a browser it quit, or a site the browser extension blocked.",
                rules: [.init("Days counted", "Only days a block ran or something was stopped, from the day counting began.")],
                noData: "Days without a block, so a day off doesn't read as a perfect zero. Days before counting began are unknown.",
                valueDays: "days with a block",
                why: "Each attempt is a reach for something you chose to block; fewer means the habit is fading.",
                above: "You reached for blocked apps and sites more than usual.",
                below: "Fewer reaches for blocked apps and sites than usual.",
                trend: .better("Your 7-day average fell: fewer attempts a day.", worse: "Your 7-day average rose: more attempts a day.")
            )
        case .phoneSessions:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "How many times you picked up the iPhone: each spell of use that starts after at least \(phoneGap) without it.",
                rules: [
                    .init("Shorter pauses", "Back within \(phoneGap) carries on the same session."),
                    .init("Counted on", "The day the session starts."),
                ],
                noData: "Days you didn't use the iPhone.",
                valueDays: "days you used the iPhone",
                why: "Each pickup pulls you away from what you were doing; fewer means you reached for it less.",
                above: "You picked the phone up more often than usual.",
                below: "Fewer pickups than usual.",
                trend: .better("Your 7-day average fell: fewer pickups a day.", worse: "Your 7-day average rose: more pickups a day.")
            )
        case .firstPhoneUse:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "The time you first used the iPhone that day.",
                rules: [.init("After midnight", "Use after midnight counts, so a late night makes for a very early first use.")],
                noData: "Days you didn't use the iPhone.",
                valueDays: "days you used the iPhone",
                why: "A morning that starts without the phone starts on your terms.",
                above: "You held off longer than usual.",
                below: "You reached for it earlier than usual.",
                trend: .better("Your 7-day average moved later.", worse: "Your 7-day average moved earlier.")
            )
        case .lateNightPhone:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "iPhone time between 23:00 and 05:00, counted on the evening it began: Monday's value runs to 05:00 on Tuesday.",
                noData: "Days with no iPhone use that day or night. A phone day with nothing late counts as 0m.",
                valueDays: "days you used the iPhone",
                why: "Screens late at night cut into sleep and make the next morning harder.",
                above: "More late-night phone time than usual.",
                below: "Less late-night phone time than usual.",
                trend: .better("Your 7-day average late-night time shrank.", worse: "Your 7-day average late-night time grew.")
            )
        case .phoneEntertainment:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "Time on the iPhone in your Leisure and Distraction categories: social apps, video, games and the like.",
                rules: [.init("Counts", "Whatever your rules put in Leisure or Distraction.")],
                noData: "Days you didn't use the iPhone. A phone day without any counts as 0m.",
                valueDays: "days you used the iPhone",
                why: "These apps are made to keep you scrolling; less is time back.",
                above: "More social and entertainment time on the phone than usual.",
                below: "Less social and entertainment time on the phone than usual.",
                trend: .better("Your 7-day average time on these apps shrank.", worse: "Your 7-day average time on these apps grew.")
            )
        case .iPadLearning:
            return MetricCopy(
                direction: .higherIsBetter,
                measures: "Time on the iPad in your Learning category: courses, reading, docs and talks.",
                rules: [.init("Counts", "Learning only; Work on the iPad isn't included.")],
                noData: "Days you didn't use the iPad. An iPad day without Learning counts as 0m.",
                valueDays: "days you used the iPad",
                why: "It's time spent deliberately getting better at something.",
                above: "More learning on the iPad than usual.",
                below: "Less learning on the iPad than usual.",
                trend: .better("Your 7-day average learning time grew.", worse: "Your 7-day average learning time shrank.")
            )
        case .iPadEvening:
            return MetricCopy(
                direction: .neutral,
                measures: "iPad time from 21:00 to midnight.",
                rules: [.init("After midnight", "Not counted as evening, for this day or the next.")],
                noData: "Days you didn't use the iPad. An iPad day without evening use counts as 0m.",
                valueDays: "days you used the iPad",
                why: "An evening of reading and one of streaming look the same here, so more isn't better or worse.",
                above: "More evening iPad time than usual.",
                below: "Less evening iPad time than usual.",
                trend: .neither("Up means more evening use on average, down less. Both stay grey.")
            )
        case .phoneDuringFocus:
            return MetricCopy(
                direction: .lowerIsBetter,
                measures: "iPhone and iPad time while the Mac was in focus. Time on both at once counts once.",
                rules: [.init("Mac in focus", "Work or Learning on the Mac, or a focus session running there. Breaks don't count.")],
                noData: "Days the Mac was never in focus.",
                valueDays: "days the Mac was in focus",
                why: "Reaching for another screen mid-focus breaks the stretch you were in.",
                above: "More phone or tablet time during focus than usual.",
                below: "Less phone or tablet time during focus than usual.",
                trend: .better("Your 7-day average time on other screens shrank.", worse: "Your 7-day average time on other screens grew.")
            )
        case .iPhoneShare:
            return MetricCopy(
                direction: .neutral,
                measures: "The iPhone's part of the day's screen time: iPhone time divided by all tracked time across devices.",
                noData: "Days you didn't use the iPhone.",
                valueDays: "days you used the iPhone",
                why: "It shows where your screen time goes. Whether more phone is a problem depends on what you did on it.",
                above: "The iPhone took a bigger part of the day than usual.",
                below: "The iPhone took a smaller part of the day than usual.",
                trend: .neither("Up means the iPhone took a bigger part on average, down a smaller one. Both stay grey.")
            )
        case .iPadShare:
            return MetricCopy(
                direction: .neutral,
                measures: "The iPad's part of the day's screen time: iPad time divided by all tracked time across devices.",
                noData: "Days you didn't use the iPad.",
                valueDays: "days you used the iPad",
                why: "The iPad can be for reading or for streaming, so a bigger part isn't good or bad by itself.",
                above: "The iPad took a bigger part of the day than usual.",
                below: "The iPad took a smaller part of the day than usual.",
                trend: .neither("Up means the iPad took a bigger part on average, down a smaller one. Both stay grey.")
            )
        }
    }
}
