import Foundation
import Testing
import SumCore

@Suite("Metric explanations")
struct MetricExplanationsTests {
    @Test("Every metric has its own explanation")
    func everyMetric() {
        #expect(Set(DailyMetric.all.map(\.id)) == Set(DailyMetric.ID.allCases))
        for metric in DailyMetric.all {
            let about = metric.explanation
            #expect(about.metric == metric.id)
            #expect(!about.measures.isEmpty, "\(metric.name) says what it measures")
            #expect(!about.directionReason.isEmpty, "\(metric.name) says why")
            #expect(about.details.first?.label == "Devices")
            #expect(about.details.last?.label == "No data")
            #expect(about.details.allSatisfy { !$0.label.isEmpty && !$0.text.isEmpty })
            #expect(Set(about.details.map(\.label)).count == about.details.count, "\(metric.name) has no repeated labels")
            #expect(about.statuses.map(\.label) == ["Above normal", "Below normal"])
            #expect(about.statuses.allSatisfy { !$0.text.isEmpty })
            #expect(about.trends.allSatisfy { !$0.text.isEmpty })
        }
        // Written for each metric, not one sentence repeated.
        let all = DailyMetric.all.map(\.explanation)
        #expect(Set(all.map(\.measures)).count == all.count)
        #expect(Set(all.map(\.statuses[0].text)).count == all.count)
        #expect(Set(all.map(\.statuses[1].text)).count == all.count)
        #expect(Set(all.map(\.directionReason)).count == all.count)
    }

    @Test("The stated direction is the metric's own, and colours its statuses and trends")
    func direction() {
        for metric in DailyMetric.all {
            let about = metric.explanation
            #expect(about.direction == metric.direction, "\(metric.name)")
            #expect(about.statuses[0].tone == MetricStatus.above.tone(for: metric.direction))
            #expect(about.statuses[1].tone == MetricStatus.below.tone(for: metric.direction))
            switch metric.direction {
            case .higherIsBetter:
                #expect(["Higher is better", "Later is better"].contains(about.directionTitle), "\(metric.name)")
                #expect(about.trends.map(\.label) == ["Better", "Worse"])
                #expect(about.trends.map(\.tone) == [.good, .bad])
            case .lowerIsBetter:
                #expect(["Lower is better", "Earlier is better"].contains(about.directionTitle), "\(metric.name)")
                #expect(about.trends.map(\.label) == ["Better", "Worse"])
                #expect(about.trends.map(\.tone) == [.good, .bad])
            case .neutral:
                #expect(about.directionTitle == "Neither is better")
                #expect(about.trends.count == 1)
                #expect(about.trends.first?.tone == .neutral)
            }
        }
        #expect(DailyMetric.named(.focusScore).explanation.directionTitle == "Higher is better")
        #expect(DailyMetric.named(.contextSwitches).explanation.directionTitle == "Lower is better")
        #expect(DailyMetric.named(.firstPhoneUse).explanation.directionTitle == "Later is better")
        #expect(DailyMetric.named(.screenTime).explanation.directionTitle == "Neither is better")
    }

    @Test("Metrics with fixed zones explain each one, with its bounds")
    func zones() {
        for metric in DailyMetric.all {
            let about = metric.explanation
            let zones = metric.zones.sorted { $0.lowerBound < $1.lowerBound }
            #expect(about.zones.map(\.zone) == zones, "\(metric.name)")
            #expect(about.zones.allSatisfy { !$0.text.isEmpty && !$0.range.isEmpty }, "\(metric.name)")
            for zone in zones where zone.lowerBound.isFinite {
                #expect(about.zones.contains { $0.range.contains(metric.unit.format(zone.lowerBound)) }, "\(metric.name) names \(zone.name)'s bound")
            }
        }
        #expect(DailyMetric.named(.focusScore).explanation.zones.map(\.range) == ["Under 45", "45 – 70", "70 and over"])
        #expect(DailyMetric.named(.focusShare).explanation.zones.map(\.range) == ["Under 35%", "35% – 55%", "55% and over"])
        #expect(DailyMetric.named(.screenTime).explanation.zones.isEmpty)
    }

    @Test("The device line, building line and normal range follow the metric and the constants")
    func generated() {
        let window = MetricBaseline.defaultWindow
        let minimum = MetricBaseline.defaultMinimumHistory
        for metric in DailyMetric.all {
            let about = metric.explanation
            #expect(about.building.label == "Building your range · N more days")
            #expect(about.building.tone == .neutral)
            #expect(about.building.text.contains("needs \(minimum) "))
            #expect(about.building.text.contains("in the \(window) days before"))
            #expect(about.background.map(\.label) == ["Normal range", "Active and inactive days", "Weeks and months"])
            #expect(about.background[0].text.contains("\(window) days"))
            #expect(about.background[0].text.contains("\(minimum) days"))
            let devices = about.details[0].text
            if let single = metric.devices.single {
                #expect(devices == "\(single.displayName) only.")
            } else if metric.devices.crossDevice {
                #expect(devices.contains("All devices only"))
            } else {
                #expect(devices.contains("Mac, iPhone and iPad"))
            }
        }
        let deep = DailyMetric.named(.deepWork).explanation
        #expect(deep.building.text.contains("\(minimum) days with anything tracked"))
        #expect(deep.measures.contains("20 minutes"))
        #expect(deep.details.contains { $0.text.contains("45 seconds") })
        #expect(DailyMetric.named(.contextSwitches).explanation.details.contains { $0.text.contains("10 minutes") })
        #expect(DailyMetric.named(.phoneSessions).explanation.measures.contains("5 minutes"))
        #expect(DailyMetric.named(.iPhoneShare).explanation.details[0].text.hasPrefix("The iPhone against"))

        // Focus Score explanation dynamically adopts custom target hours.
        let fiveHour = DailyMetric.named(.focusScore).explanation(goalHours: 5)
        #expect(fiveHour.measures.contains("5 hours"))
        #expect(fiveHour.details.contains { $0.text.contains("5 hours") })
        let fourHalf = DailyMetric.named(.focusScore).explanation(goalHours: 4.5)
        #expect(fourHalf.measures.contains("4h 30m"))
        #expect(fourHalf.details.contains { $0.text.contains("4h 30m") })
    }
}
