import Foundation

/// Actionable daily feedback synthesized from a single day's `BriefReport` and `BriefKPIs`, written in Bevel's
/// concise continuous-prose format:
/// - `headline`: crisp 3–6 word summary title
/// - `previewParagraph`: one single focused paragraph containing the minimum useful facts & next move to change the day
/// - `expandedParagraphs`: 1–2 continuation paragraphs in the same continuous prose style with deeper supporting data
public struct DailyCoachSummary: Sendable, Hashable {
    public enum Action: String, Sendable, Hashable {
        case openRules
        case openFocusGoal
    }

    public struct Insight: Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        public var symbol: String
        public var tone: InsightTone
        public var badge: String?
        public var action: Action?

        public init(
            id: String,
            title: String,
            detail: String,
            symbol: String,
            tone: InsightTone,
            badge: String? = nil,
            action: Action? = nil
        ) {
            self.id = id
            self.title = title
            self.detail = detail
            self.symbol = symbol
            self.tone = tone
            self.badge = badge
            self.action = action
        }
    }

    public var statusTag: String
    public var headline: String
    /// Single concise paragraph shown in the closed card — the minimum useful context to steer the day.
    public var previewParagraph: String
    /// Continuation paragraphs revealed when expanding the card, matching the same continuous prose flow.
    public var expandedParagraphs: [String]
    /// Timestamp displayed quietly at the bottom-left of the card on Today (`nil` on completed past days).
    public var timestamp: Date?
    public var summary: String { previewParagraph }
    public var tone: InsightTone
    public var primaryInsights: [Insight]
    public var secondaryInsights: [Insight]

    public init(
        statusTag: String,
        headline: String,
        previewParagraph: String,
        expandedParagraphs: [String] = [],
        timestamp: Date? = nil,
        tone: InsightTone,
        primaryInsights: [Insight] = [],
        secondaryInsights: [Insight] = []
    ) {
        self.statusTag = statusTag
        self.headline = headline
        self.previewParagraph = previewParagraph
        self.expandedParagraphs = expandedParagraphs
        self.timestamp = timestamp
        self.tone = tone
        self.primaryInsights = primaryInsights
        self.secondaryInsights = secondaryInsights
    }

    /// Evaluates a single-day Overview report against the user's daily goal and 30-day normal ranges.
    public static func evaluate(
        report: BriefReport,
        kpis: BriefKPIs?,
        goals: FocusGoals,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> DailyCoachSummary {
        let dayScore = report.dayScores.first
        let isToday = calendar.isDate(report.interval.start, inSameDayAs: now)
        let stamp: Date? = isToday ? now : nil
        let goalSeconds = dayScore?.score?.goal ?? goals.goal(on: report.interval.start, calendar: calendar).seconds
        let goalText = DurationFormatting.compact(goalSeconds)

        // 1. Before full tracking began
        if let dayScore, dayScore.isEarly {
            return DailyCoachSummary(
                statusTag: "Partial History",
                headline: "Before full tracking",
                previewParagraph: "Tracked time from this day is shown below, though Focus Score and daily coaching begin once all of your devices were tracking together.",
                expandedParagraphs: [],
                timestamp: stamp,
                tone: .neutral
            )
        }

        // 2. Inactive / rest day
        if let dayScore, !dayScore.isWorkday {
            let focus = dayScore.day.focus
            let score = dayScore.score?.value
            if focus >= 1800, let score {
                let extra = focus >= 3600
                    ? ["You've logged \(DurationFormatting.compact(focus)) of focused work today — if you want this effort counted toward your 7-day average and normal range, switch Today from Inactive to Active in the top right."]
                    : []
                return DailyCoachSummary(
                    statusTag: "Rest Day",
                    headline: "Bonus focus on a rest day",
                    previewParagraph: "You've logged \(DurationFormatting.compact(focus)) of focus (score \(score)) on an inactive day. It stays off your averages and baseline, so keep things as light or steady as you want.",
                    expandedParagraphs: extra,
                    timestamp: stamp,
                    tone: .positive
                )
            }
            return DailyCoachSummary(
                statusTag: "Rest Day",
                headline: isToday ? "Rest day, recharge freely" : "Inactive rest day",
                previewParagraph: isToday
                    ? "Today is marked Inactive, so it stays out of your 7-day averages and normal range. Step away guilt-free — any work you do still gets tracked without pulling your metrics down."
                    : "This day was marked Inactive and stayed out of your averages and baseline.",
                expandedParagraphs: [],
                timestamp: stamp,
                tone: .neutral
            )
        }

        // 3. No tracked focus yet
        guard let dayScore, let score = dayScore.score else {
            let firstLift = projectedScoreForFirstBlock(goal: goalSeconds)
            return DailyCoachSummary(
                statusTag: isToday ? "Fresh Start" : "No Activity",
                headline: isToday ? "Clean slate, ready to build" : "No activity tracked",
                previewParagraph: isToday
                    ? "Your daily target is \(goalText). Starting with one uninterrupted 45m deep-work block immediately puts \(firstLift) points on the board and sets the tone for the day."
                    : "No screen activity or off-screen focus entries were recorded on this day.",
                expandedParagraphs: isToday
                    ? ["Unbroken stretches of 20 minutes or more earn up to 40 bonus depth points on top of raw focus time, so protecting your first block pays off far more than scattered short sessions."]
                    : [],
                timestamp: stamp,
                tone: .neutral,
                primaryInsights: isToday ? [
                    Insight(
                        id: "first-block-lever",
                        title: "Start with a 45m deep stretch",
                        detail: "Unbroken blocks of 20m+ earn up to 40 bonus depth points.",
                        symbol: "bolt.fill",
                        tone: .positive,
                        badge: "+\(firstLift) pts"
                    )
                ] : []
            )
        }

        let day = dayScore.day
        let currentValue = score.value
        let focusText = DurationFormatting.compact(day.focus)
        let remainingFocus = max(0, score.goal - day.focus)
        let distractionPts = Int(score.distractionCost.rounded())
        let leisurePts = Int(score.leisureCost.rounded())
        let deepPct = Int((day.deepShare * 100).rounded())
        let topDistraction = report.apps.first { $0.app.category.kind == .distraction }?.app
        let topLeisure = report.apps.first { $0.app.category.kind == .leisure }?.app

        // Compute structured levers (for unit tests + prose synthesis)
        var levers: [Insight] = []
        let blockSeconds: TimeInterval = min(max(25 * 60, remainingFocus), 45 * 60)
        let nextBlockLift = (isToday && remainingFocus >= 10 * 60)
            ? projectedLift(day: day, addDeep: blockSeconds, goal: score.goal)
            : 0

        if nextBlockLift > 0 {
            let blockLabel = DurationFormatting.compact(blockSeconds)
            levers.append(Insight(
                id: "next-block-lift",
                title: "One \(blockLabel) deep block lifts you to \(currentValue + nextBlockLift)",
                detail: "\(DurationFormatting.compact(remainingFocus)) remaining to reach your \(goalText) target.",
                symbol: "arrow.up.right.circle.fill",
                tone: .positive,
                badge: "+\(nextBlockLift) pts"
            ))
        }

        if distractionPts >= 5 || day.interruptions >= 3 {
            let culprit = topDistraction?.appName
            levers.append(Insight(
                id: "distraction-lever",
                title: culprit.map { "\($0) is draining your score" } ?? "Distractions broke your focus",
                detail: "\(DurationFormatting.compact(day.distraction)) of distraction across \(day.interruptions) interruptions cost −\(distractionPts) pts.",
                symbol: "exclamationmark.triangle.fill",
                tone: .warning,
                badge: distractionPts > 0 ? "−\(distractionPts) pts" : "\(day.interruptions)×",
                action: .openRules
            ))
        }

        // Synthesize Bevel-style headline, single preview paragraph, and continuation paragraphs
        let (statusTag, headline, previewParagraph, tone) = buildBevelPreview(
            isToday: isToday,
            currentValue: currentValue,
            day: day,
            score: score,
            focusText: focusText,
            goalText: goalText,
            remainingFocus: remainingFocus,
            blockSeconds: blockSeconds,
            nextBlockLift: nextBlockLift,
            distractionPts: distractionPts,
            leisurePts: leisurePts,
            deepPct: deepPct,
            topDistraction: topDistraction,
            topLeisure: topLeisure,
            kpis: kpis,
            now: now,
            calendar: calendar
        )

        let expandedParagraphs = buildExpandedParagraphs(
            isToday: isToday,
            day: day,
            score: score,
            focusText: focusText,
            goalText: goalText,
            remainingFocus: remainingFocus,
            distractionPts: distractionPts,
            leisurePts: leisurePts,
            deepPct: deepPct,
            topDistraction: topDistraction,
            topLeisure: topLeisure,
            report: report,
            kpis: kpis,
            now: now,
            calendar: calendar
        )

        return DailyCoachSummary(
            statusTag: statusTag,
            headline: headline,
            previewParagraph: previewParagraph,
            expandedParagraphs: expandedParagraphs,
            timestamp: stamp,
            tone: tone,
            primaryInsights: levers,
            secondaryInsights: report.insights.map(Self.mapped)
        )
    }

    // MARK: - Bevel-Style Continuous Prose Synthesis

    private static func buildBevelPreview(
        isToday: Bool,
        currentValue: Int,
        day: FocusDay,
        score: FocusScore,
        focusText: String,
        goalText: String,
        remainingFocus: TimeInterval,
        blockSeconds: TimeInterval,
        nextBlockLift: Int,
        distractionPts: Int,
        leisurePts: Int,
        deepPct: Int,
        topDistraction: AppBreakdown?,
        topLeisure: AppBreakdown?,
        kpis: BriefKPIs?,
        now: Date,
        calendar: Calendar
    ) -> (tag: String, headline: String, paragraph: String, tone: InsightTone) {
        let scoreStatus = kpis?[.focusScore]?.status

        if isToday {
            // Goal already reached & high score
            if remainingFocus == 0 && currentValue >= 80 {
                let extra = max(0, day.focus - score.goal)
                let extraPhrase = extra >= 15 * 60 ? " (\(DurationFormatting.compact(extra)) past your \(goalText) goal)" : ""
                let dragNote = (distractionPts + leisurePts >= 4)
                    ? " Off-task time has cost −\(distractionPts + leisurePts) pts, so keeping distractions muted now locks in an optimal finish."
                    : " Depth is strong at \(deepPct)% — protect the rest of the day from interruptions to lock in this score."
                return (
                    "Goal Hit",
                    "Target hit, strong execution",
                    "Your Focus Score is \(currentValue) with \(focusText) of focus\(extraPhrase).\(dragNote)",
                    .positive
                )
            }

            // Distraction is the main drag today
            if distractionPts >= 8 {
                let culprit = topDistraction.map { "\($0.appName) and " } ?? ""
                let liftSentence = nextBlockLift > 0
                    ? " Silencing off-task apps for one \(DurationFormatting.compact(blockSeconds)) deep block next moves you to \(currentValue + nextBlockLift)."
                    : " Blocking distractions for the rest of the day protects your remaining stretches."
                return (
                    "High Distraction",
                    "Distractions are pulling today down",
                    "You've logged \(focusText) of focus, but \(culprit)\(day.interruptions) work interruption\(day.interruptions == 1 ? "" : "s") cost −\(distractionPts) pts, holding your score at \(currentValue).\(liftSentence)",
                    .warning
                )
            }

            // Strong pace / ahead of normal
            if scoreStatus == .above || currentValue >= 70 {
                let nextStep = remainingFocus >= 10 * 60
                    ? " Just \(DurationFormatting.compact(remainingFocus)) more hits your \(goalText) target\(nextBlockLift > 0 ? " — one \(DurationFormatting.compact(blockSeconds)) deep stretch lifts you to \(currentValue + nextBlockLift)" : "")."
                    : " You're right at your \(goalText) goal — keep focus steady and avoid late-day interruptions."
                return (
                    "Strong Pace",
                    "Strong momentum, steady depth",
                    "You've logged \(focusText) of your \(goalText) goal at \(deepPct)% deep work, putting today's score at \(currentValue).\(nextStep)",
                    .positive
                )
            }

            // Building / morning / mid-day runway
            let hour = calendar.component(.hour, from: now)
            let headline = hour < 13
                ? "Good runway left today"
                : (currentValue < 45 ? "Time to lock in a deep block" : "Steady progress, room to climb")
            let dragClause: String = {
                if leisurePts >= 4, let app = topLeisure {
                    return " \(app.appName) leisure has cost −\(leisurePts) pts so far."
                } else if leisurePts >= 4 {
                    return " Leisure time has cost −\(leisurePts) pts so far."
                } else if day.focus >= 40 * 60 && day.deepShare < 0.55 {
                    return " Only \(deepPct)% of your focus has been in 20m+ deep stretches."
                } else if day.focus >= 45 * 60 && day.deepShare >= 0.72 {
                    return " Your focus quality is strong at \(deepPct)% deep work."
                }
                return ""
            }()
            let actionClause: String = {
                if nextBlockLift > 0 {
                    return " One uninterrupted \(DurationFormatting.compact(blockSeconds)) deep block next lifts your score to \(currentValue + nextBlockLift), with \(DurationFormatting.compact(remainingFocus)) left to reach \(goalText)."
                }
                return " Keep your next sessions unbroken to build depth and push toward \(goalText)."
            }()
            return (
                hour < 13 ? "Building" : (currentValue < 45 ? "Needs Focus" : "On Track"),
                headline,
                "You've completed \(focusText) of your \(goalText) goal so far, putting today's Focus Score at \(currentValue).\(dragClause)\(actionClause)",
                currentValue < 45 && hour >= 14 ? .warning : .neutral
            )
        } else {
            // Completed past day
            if currentValue >= 80 {
                let drag = distractionPts + leisurePts >= 5
                    ? " even with −\(distractionPts + leisurePts) pts from off-task time"
                    : " with very little off-task drag"
                return (
                    "Optimal Day",
                    "Strong day, high depth",
                    "You finished at \(currentValue)/100 with \(focusText) of focus against your \(goalText) goal and \(deepPct)% deep work\(drag). Repeatable execution.",
                    .positive
                )
            }
            if distractionPts >= 8 {
                let culprit = topDistraction.map { " (led by \($0.appName))" } ?? ""
                return (
                    "Interrupted",
                    "Distractions cut into focus",
                    "You put in \(focusText) of focus at \(deepPct)% depth, but \(day.interruptions) interruption\(day.interruptions == 1 ? "" : "s")\(culprit) cost −\(distractionPts) pts and pulled the day down to \(currentValue)/100.",
                    .warning
                )
            }
            if remainingFocus >= 45 * 60 {
                let leisureNote = leisurePts >= 5
                    ? " Leisure also cost −\(leisurePts) pts\(topLeisure.map { " (\($0.appName))" } ?? "")."
                    : ""
                return (
                    "Light Day",
                    "Lighter output, short of goal",
                    "You finished \(DurationFormatting.compact(remainingFocus)) short of your \(goalText) target with \(focusText) focused (\(deepPct)% deep) for a score of \(currentValue)/100.\(leisureNote)",
                    currentValue < 45 ? .warning : .neutral
                )
            }
            let dragNote = leisurePts + distractionPts >= 5
                ? " Off-task time trimmed −\(leisurePts + distractionPts) pts from the final score."
                : " Depth stayed at \(deepPct)% across your sessions."
            return (
                "Solid Day",
                "Steady day, close to target",
                "You logged \(focusText) against your \(goalText) goal and closed the day at \(currentValue)/100.\(dragNote)",
                .neutral
            )
        }
    }

    private static func buildExpandedParagraphs(
        isToday: Bool,
        day: FocusDay,
        score: FocusScore,
        focusText: String,
        goalText: String,
        remainingFocus: TimeInterval,
        distractionPts: Int,
        leisurePts: Int,
        deepPct: Int,
        topDistraction: AppBreakdown?,
        topLeisure: AppBreakdown?,
        report: BriefReport,
        kpis: BriefKPIs?,
        now: Date,
        calendar: Calendar
    ) -> [String] {
        var paragraphs: [String] = []

        // Paragraph 1: Pace vs 30-day normal + Depth & Leisure/Distraction math
        var p1Sentences: [String] = []

        if let focusKPI = kpis?[.focusTime], let focusVal = focusKPI.value, let normalRange = focusKPI.range {
            if focusVal > normalRange.upperBound + 10 * 60 {
                let ahead = DurationFormatting.compact(focusVal - normalRange.upperBound)
                p1Sentences.append(isToday
                    ? "You're \(ahead) ahead of your usual 30-day range for this time of day."
                    : "Your focus beat your typical 30-day upper range (\(DurationFormatting.compact(normalRange.upperBound))) by \(ahead).")
            } else if focusVal + 20 * 60 < normalRange.lowerBound && (!isToday || calendar.component(.hour, from: now) >= 11) {
                let behind = DurationFormatting.compact(normalRange.lowerBound - focusVal)
                p1Sentences.append(isToday
                    ? "You're currently \(behind) behind your usual 30-day pace at this hour."
                    : "You finished \(behind) below your usual 30-day floor (\(DurationFormatting.compact(normalRange.lowerBound))).")
            } else {
                p1Sentences.append(isToday
                    ? "Your pace sits right inside your normal 30-day range for this hour (\(DurationFormatting.compact(normalRange.lowerBound)) – \(DurationFormatting.compact(normalRange.upperBound)))."
                    : "Your focus landed inside your normal 30-day range (\(DurationFormatting.compact(normalRange.lowerBound)) – \(DurationFormatting.compact(normalRange.upperBound))).")
            }
        }

        if day.focus >= 40 * 60 {
            if day.deepShare < 0.55 {
                let lift = projectedFullDepthLift(day: day, goal: score.goal)
                p1Sentences.append("Focus has been somewhat fragmented at \(deepPct)% deep — batching work into unbroken 20m+ blocks is worth up to +\(max(1, lift)) extra depth points.")
            } else if day.longest >= 35 * 60 {
                p1Sentences.append("Depth is solid at \(deepPct)% (\(DurationFormatting.compact(day.deep)) in 20m+ blocks), led by an unbroken stretch of \(DurationFormatting.compact(day.longest)).")
            }
        }

        if leisurePts >= 4 {
            let source = topLeisure.map { " (mainly \($0.appName))" } ?? ""
            let offsetNote: String
            if score.cancelledLeisure >= 60 {
                offsetNote = " Extra deep work already cancelled \(DurationFormatting.compact(score.cancelledLeisure)) of that penalty."
            } else if isToday {
                offsetNote = " Each hour of deep work past your \(goalText) goal cancels 30m of leisure."
            } else {
                offsetNote = ""
            }
            p1Sentences.append("Leisure totaled \(DurationFormatting.compact(day.leisure))\(source), costing −\(leisurePts) pts.\(offsetNote)")
        } else if distractionPts >= 4 {
            let source = topDistraction.map { " (mostly \($0.appName))" } ?? ""
            p1Sentences.append("Distractions during work totaled \(DurationFormatting.compact(day.distraction))\(source) across \(day.interruptions) interruption\(day.interruptions == 1 ? "" : "s"), costing −\(distractionPts) pts including refocus overhead.")
        }

        if !p1Sentences.isEmpty {
            paragraphs.append(p1Sentences.joined(separator: " "))
        }

        // Paragraph 2: Rhythm, Peak Window & Device Balance
        var p2Sentences: [String] = []
        if let peak = report.insights.first(where: { $0.id == "peak-focus-window" }), let window = peak.metricHighlight {
            p2Sentences.append("Your sharpest focus window was \(window) — protecting that stretch is your highest-leverage habit.")
        }
        if let switchesKPI = kpis?[.contextSwitches], let rate = switchesKPI.value, rate >= 18 {
            p2Sentences.append("App switching averaged \(Int(rate.rounded()))/hr; parking messages in fixed check-in windows makes long deep stretches easier.")
        } else if report.devices.count >= 2, let lead = report.devices.first {
            let leadPct = Int((lead.share * 100).rounded())
            let others = report.devices.dropFirst().map { "\($0.kind.displayName) (\(Int(($0.share * 100).rounded()))%)" }.joined(separator: " and ")
            p2Sentences.append("Across devices, \(lead.kind.displayName) carried \(leadPct)% of tracked time alongside \(others).")
        }
        if !p2Sentences.isEmpty {
            paragraphs.append(p2Sentences.joined(separator: " "))
        }

        return paragraphs
    }

    private static func projectedScoreForFirstBlock(goal: TimeInterval) -> Int {
        let block: TimeInterval = 45 * 60
        let simulated = FocusDay(focus: block, deep: block, leisure: 0, distraction: 0, interruptions: 0)
        return FocusScore(simulated, goal: goal).value
    }

    private static func projectedLift(day: FocusDay, addDeep: TimeInterval, goal: TimeInterval) -> Int {
        let nowScore = FocusScore(day, goal: goal).value
        let next = FocusDay(
            focus: day.focus + addDeep,
            deep: day.deep + addDeep,
            leisure: day.leisure,
            distraction: day.distraction,
            interruptions: day.interruptions
        )
        return max(0, FocusScore(next, goal: goal).value - nowScore)
    }

    private static func projectedFullDepthLift(day: FocusDay, goal: TimeInterval) -> Int {
        let nowScore = FocusScore(day, goal: goal).value
        let deeper = FocusDay(
            focus: day.focus,
            deep: day.focus * 0.85,
            leisure: day.leisure,
            distraction: day.distraction,
            interruptions: day.interruptions
        )
        return max(0, FocusScore(deeper, goal: goal).value - nowScore)
    }

    private static func mapped(_ insight: ProductivityInsight) -> Insight {
        Insight(
            id: insight.id,
            title: insight.title,
            detail: insight.detail,
            symbol: insight.symbol,
            tone: insight.tone,
            badge: insight.metricHighlight
        )
    }
}
