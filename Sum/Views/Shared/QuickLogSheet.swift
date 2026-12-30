import SwiftUI
import SumCore

public struct QuickLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    public let categories: [CategoryDescriptor]

    @State private var appName: String = ""
    @State private var domain: String = ""
    @State private var minutes: Double = 30
    @State private var selectedCategoryID: String = DefaultCatalog.engineeringID
    @State private var selectedDeviceKind: DeviceKind = DeviceIdentity.currentKind
    @State private var endDate: Date = Date()
    @State private var isFocusSession: Bool = true

    public init(categories: [CategoryDescriptor]) {
        self.categories = categories
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Activity") {
                    TextField("App or Activity (e.g. Safari, Kindle, Figma)", text: $appName)
                    TextField("Website Domain (optional, e.g. github.com)", text: $domain)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif

                    Picker("Category", selection: $selectedCategoryID) {
                        ForEach(categories) { cat in
                            Label(cat.name, systemImage: cat.symbol)
                                .tag(cat.id)
                        }
                    }

                    Picker("Device", selection: $selectedDeviceKind) {
                        ForEach(DeviceKind.allCases) { kind in
                            Label(kind.displayName, systemImage: kind.symbolName)
                                .tag(kind)
                        }
                    }
                }

                Section("Timing") {
                    HStack {
                        Text("Duration")
                        Spacer()
                        Text(DurationFormatting.compact(minutes * 60))
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .contentTransition(.numericText(value: minutes))
                            .animation(SumMotion.snappy, value: minutes)
                    }
                    Slider(value: $minutes, in: 5...240, step: 5)

                    DatePicker("Ended At", selection: $endDate)
                    Toggle("Count as Focus Session", isOn: $isFocusSession)
                }
            }
            .formStyle(.grouped)
            .hidesTouchScrollBars()
            .navigationTitle("Log Activity")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        // Close first; the write follows once the sheet is on its way out.
                        let record = makeRecord()
                        dismiss()
                        if let record {
                            afterFrame { SumStore.shared.upsertSession(record) }
                        }
                    }
                    .disabled(appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 380)
        #endif
    }

    private func makeRecord() -> ActivityRecord? {
        let trimmedApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedApp.isEmpty else { return nil }
        let start = endDate.addingTimeInterval(-minutes * 60)
        let resolvedDomain = DomainExtractor.normalizeDomain(domain)
        let useCurrentDevice = selectedDeviceKind == DeviceIdentity.currentKind

        return ActivityRecord(
            deviceID: useCurrentDevice ? DeviceIdentity.currentID : "manual-\(selectedDeviceKind.rawValue)",
            deviceName: useCurrentDevice ? DeviceIdentity.currentName : selectedDeviceKind.displayName,
            deviceKind: selectedDeviceKind,
            bundleID: "manual.\(trimmedApp.lowercased().replacingOccurrences(of: " ", with: "."))",
            appName: trimmedApp,
            domain: resolvedDomain,
            categoryID: selectedCategoryID,
            startDate: start,
            endDate: endDate,
            source: .manual,
            isFocusSession: isFocusSession
        )
    }
}
