import SumCore
import SwiftData
import SwiftUI

#if os(macOS)
/// Where this Mac's reading of Apple's screen log stands, and the one thing only a person can do for it.
struct ScreenLogStatusView: View {
    private var reader: ScreenLogReader { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Exact iPhone & iPad Times")
                        .font(SumType.headline)
                    Text(explanation)
                        .font(SumType.caption)
                        .foregroundStyle(reader.status == .unreadable ? AnyShapeStyle(SumTheme.negative) : AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if reader.status == .needsAccess {
                    Button("Open Settings") { reader.openAccessSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            ForEach(reader.devices) { device in
                HStack {
                    Text(device.name)
                        .font(SumType.caption.weight(.semibold))
                    Spacer()
                    Text("Exact up to \(device.until.formatted(.dateTime.weekday().day().month().hour().minute()))")
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var explanation: String {
        switch reader.status {
        case .starting: "Looking for Apple's log of your devices on this Mac."
        case .needsAccess: "Turn on sum. in System Settings › Privacy & Security › Full Disk Access. It's used only for Apple's log of which apps were on screen."
        case .unreadable: "Apple's log on this Mac can't be read any more, so times from Shortcuts are used as they are."
        case .empty: "Apple's log on this Mac has nothing from your iPhone or iPad yet. Times from Shortcuts are used meanwhile."
        case .reading: "Apple's log arrives in batches. Times from Shortcuts stand in until it does, then are replaced."
        }
    }
}
#endif

/// On the iPhone and iPad: up to when its own times are exact.
struct ExactUntilLabel: View {
    @Query private var latest: [ActivitySessionModel]

    init() {
        let device = DeviceIdentity.currentID
        let source = SessionSource.iosScreenTime.rawValue
        var newest = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.deviceID == device && $0.sourceRaw == source && $0.isSampleData == false },
            sortBy: [SortDescriptor(\.endDate, order: .reverse)]
        )
        newest.fetchLimit = 1
        _latest = Query(newest)
    }

    var body: some View {
        if let last = latest.first {
            Label("Exact up to \(last.endDate.formatted(.dateTime.weekday().day().month().hour().minute())), from Apple's log on your Mac. Later times are live estimates.", systemImage: "checkmark.seal")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
        }
    }
}
