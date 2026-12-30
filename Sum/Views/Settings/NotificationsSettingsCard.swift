import SwiftUI
import SumCore
import UserNotifications

/// Dedicated Notifications & iOS Live Activity detail view for the Settings screen.
/// Laid out as a spacious stack of individual Bevel-inspired cards rather than a single outer wrapper.
struct NotificationsSettingsCard: View {
    var highlightTopCard: Bool = false

    @State private var settings = NotificationSettingsStore.shared
    @State private var manager = NotificationManager.shared
    #if os(iOS)
    @State private var liveActivity = LiveActivityManager.shared
    #endif
    @State private var sentTestFeedback = false
    @State private var testFeedbackTask: Task<Void, Never>?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            // Top controls: permission status, master switch, and iOS Live Activity.
            VStack(alignment: .leading, spacing: 10) {
                permissionBannerCard
                    .arrivalGlow(highlightTopCard)
                masterToggleCard
                #if os(iOS)
                liveActivityCard
                #endif
            }

            if settings.preferences.isEnabled {
                section(title: "Timer & Off-Screen", activeCount: timerActiveCount, totalCount: 4) {
                    timerCards
                }

                section(title: "Sessions & Schedule", activeCount: scheduleActiveCount, totalCount: 6) {
                    scheduleCards
                }

                section(title: "Daily & Review", activeCount: dailyActiveCount, totalCount: 3) {
                    dailyCards
                }

                footerRow
            }
        }
        .animation(SumMotion.snappy, value: settings.preferences.isEnabled)
        .task {
            await manager.refreshAuthorizationStatus()
            #if os(iOS)
            liveActivity.refreshAuthorization()
            #endif
        }
        .onDisappear {
            testFeedbackTask?.cancel()
            testFeedbackTask = nil
        }
    }

    // MARK: - Top Cards

    private var permissionBannerCard: some View {
        SumCard(padding: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    permissionBannerStatus
                    Spacer(minLength: 8)
                    permissionBannerAction
                }
                VStack(alignment: .leading, spacing: 10) {
                    permissionBannerStatus
                    HStack {
                        Spacer()
                        permissionBannerAction
                    }
                }
            }
        }
    }

    private var permissionBannerStatus: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(SumType.headline)
                Text(statusDetail)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var permissionBannerAction: some View {
        switch manager.authorizationStatus {
        case .notDetermined:
            Button("Enable") {
                Task { _ = await manager.requestAuthorization() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        case .denied:
            Button("System Settings") {
                manager.openSystemSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        default:
            Button {
                manager.sendTestNotification()
                testFeedbackTask?.cancel()
                withAnimation(SumMotion.snappy) { sentTestFeedback = true }
                testFeedbackTask = Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    withAnimation(SumMotion.snappy) { sentTestFeedback = false }
                }
            } label: {
                if sentTestFeedback {
                    Label("Sent", systemImage: "checkmark")
                        .foregroundStyle(SumTheme.positive)
                } else {
                    Text("Send Test")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!settings.preferences.isEnabled)
        }
    }

    private var masterToggleCard: some View {
        SumCard(padding: 16) {
            toggleHeader(
                title: "Allow sum. notifications",
                subtitle: "All alerts run locally on this device — no remote push server needed.",
                isOn: binding(\.isEnabled)
            )
            .onChange(of: settings.preferences.isEnabled) { _, on in
                if on, manager.authorizationStatus == .notDetermined {
                    Task { _ = await manager.requestAuthorization() }
                }
            }
        }
    }

    #if os(iOS)
    private var liveActivityCard: some View {
        SumCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Lock Screen Live Activity")
                                .font(SumType.headline)
                            if liveActivity.isLive {
                                Text("LIVE")
                                    .font(SumType.micro.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule(style: .continuous).fill(SumTheme.positive.opacity(0.16)))
                                    .foregroundStyle(SumTheme.positive)
                            }
                        }
                        Text("Shows your active timer, task, and Stop button on the Lock Screen & Dynamic Island while a session runs.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Toggle("Lock Screen Live Activity", isOn: binding(\.liveActivityEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(SumTheme.positive)
                        .accessibilityHint("Shows your active timer, task, and Stop button on the Lock Screen and Dynamic Island.")
                }

                if settings.preferences.liveActivityEnabled && !liveActivity.areActivitiesEnabled {
                    Divider().opacity(0.45)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            liveActivityWarningLabel
                            Spacer(minLength: 8)
                            openSettingsButton
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            liveActivityWarningLabel
                            HStack {
                                Spacer()
                                openSettingsButton
                            }
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle.sum(SumTheme.innerRadius(outer: SumTheme.cornerRadius, inset: 6))
                            .fill(Color.orange.opacity(0.10))
                    )
                }
            }
            .animation(SumMotion.snappy, value: settings.preferences.liveActivityEnabled)
        }
    }

    private var liveActivityWarningLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(SumType.caption)
                .accessibilityHidden(true)
            Text("Live Activities are disabled for sum. in iOS Settings.")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var openSettingsButton: some View {
        Button("Open Settings") { manager.openSystemSettings() }
            .buttonStyle(.bordered)
            .controlSize(.mini)
    }
    #endif

    private var statusColor: Color {
        switch manager.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return settings.preferences.isEnabled ? SumTheme.positive : .secondary
        case .denied:
            return SumTheme.negative
        default:
            return .orange
        }
    }

    private var statusTitle: String {
        switch manager.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return settings.preferences.isEnabled ? "Notifications active" : "Notifications paused"
        case .denied:
            return "Notifications turned off in System Settings"
        default:
            return "Turn on notifications"
        }
    }

    private var statusDetail: String {
        switch manager.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "Customise each alert type and timing below."
        case .denied:
            return "Allow notifications for sum. in System Settings to receive reminders and timer check-ins."
        default:
            return "Get nudges for forgotten timers, off-screen check-ins, planned sessions, and daily wrap-ups."
        }
    }

    // MARK: - Section Container

    private func section<Content: View>(
        title: String,
        activeCount: Int,
        totalCount: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(SumType.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(activeCount)/\(totalCount)")
                    .font(SumType.micro.weight(.semibold).monospacedDigit())
                    .foregroundStyle(activeCount > 0 ? .secondary : SumTheme.faint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                    .accessibilityLabel("\(activeCount) of \(totalCount) enabled")
                Spacer()
            }
            .padding(.horizontal, 6)

            LazyVStack(spacing: 10) {
                content()
            }
        }
        .transition(.opacity)
    }

    // MARK: - 1. Timer & Off-Screen

    private var timerActiveCount: Int {
        let p = settings.preferences
        return [
            p.forgottenTimerEnabled,
            p.offScreenCheckInEnabled,
            p.bedtimeCheckEnabled,
            p.offTaskMobileAlertEnabled
        ].filter { $0 }.count
    }

    @ViewBuilder
    private var timerCards: some View {
        notificationCard(
            emoji: "⏱️",
            title: "Forgotten timer nudge",
            subtitle: "Alerts when a normal screen-work timer runs with no activity or while your Mac is away.",
            isOn: binding(\.forgottenTimerEnabled)
        ) {
            pickerRow(label: "Notify after") {
                Picker("Notify after", selection: binding(\.forgottenTimerHours)) {
                    ForEach(NotificationPreferences.forgottenHourChoices, id: \.self) { hours in
                        Text(NotificationPreferences.hoursLabel(hours)).tag(hours)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        notificationCard(
            emoji: "📖",
            title: "Off-screen check-in",
            subtitle: "Gentle check-in for open-ended Off-screen entries (reading, paper, whiteboard).",
            isOn: binding(\.offScreenCheckInEnabled)
        ) {
            pickerRow(label: "Check in every") {
                Picker("Check in every", selection: binding(\.offScreenCheckInHours)) {
                    ForEach(NotificationPreferences.offScreenHourChoices, id: \.self) { hours in
                        Text(NotificationPreferences.hoursLabel(hours)).tag(hours)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        notificationCard(
            emoji: "🌙",
            title: "Pre-bedtime timer check",
            subtitle: "Reminds you to wrap up any open-ended timer still running late at night.",
            isOn: binding(\.bedtimeCheckEnabled)
        ) {
            timePickerRow(label: "Schedule", minuteOfDay: binding(\.bedtimeMinute))
        }

        notificationCard(
            emoji: "📱",
            title: "Off-task mobile alert",
            subtitle: "Nudges when your Mac is away ≥ 45m and ≥ 20m of leisure apps are tracked on iPhone/iPad.",
            isOn: binding(\.offTaskMobileAlertEnabled)
        )
    }

    // MARK: - 2. Sessions & Schedule

    private var scheduleActiveCount: Int {
        let p = settings.preferences
        return [
            p.sessionEndingSoonEnabled,
            p.sessionEndedEnabled,
            p.plannedReminderEnabled,
            p.plannedStartedEnabled,
            p.scheduledBlockReminderEnabled,
            p.blockingLiftedEnabled
        ].filter { $0 }.count
    }

    @ViewBuilder
    private var scheduleCards: some View {
        notificationCard(
            emoji: "⏳",
            title: "Session ending soon",
            subtitle: "Heads-up before a timed session or tracked commitment finishes.",
            isOn: binding(\.sessionEndingSoonEnabled)
        ) {
            pickerRow(label: "Notify before end") {
                Picker("Notify before end", selection: binding(\.sessionEndingSoonMinutes)) {
                    ForEach(NotificationPreferences.endingSoonMinuteChoices, id: \.self) { mins in
                        Text("\(mins) min").tag(mins)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        notificationCard(
            emoji: "✅",
            title: "Session completed",
            subtitle: "Confirms when a timed focus session ends and is saved.",
            isOn: binding(\.sessionEndedEnabled)
        )

        notificationCard(
            emoji: "📅",
            title: "Planned session reminder",
            subtitle: "Advance notice before a planned Calendar entry starts.",
            isOn: binding(\.plannedReminderEnabled)
        ) {
            pickerRow(label: "Notify before start") {
                Picker("Notify before start", selection: binding(\.plannedReminderMinutes)) {
                    ForEach(NotificationPreferences.leadTimeMinuteChoices, id: \.self) { mins in
                        Text(mins == 60 ? "1 hour" : "\(mins) min").tag(mins)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        notificationCard(
            emoji: "🚀",
            title: "Planned session started",
            subtitle: "Lets you know when a planned Calendar block begins.",
            isOn: binding(\.plannedStartedEnabled)
        )

        notificationCard(
            emoji: "🛡️",
            title: "Scheduled block reminder",
            subtitle: "Advance notice before a repeating focus blocking schedule kicks in.",
            isOn: binding(\.scheduledBlockReminderEnabled)
        ) {
            pickerRow(label: "Notify before block") {
                Picker("Notify before block", selection: binding(\.scheduledBlockReminderMinutes)) {
                    ForEach(NotificationPreferences.leadTimeMinuteChoices.filter { $0 <= 30 }, id: \.self) { mins in
                        Text("\(mins) min").tag(mins)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        notificationCard(
            emoji: "🔓",
            title: "Blocking lifted",
            subtitle: "Notifies when a committed focus block ends and apps/sites open again.",
            isOn: binding(\.blockingLiftedEnabled)
        )
    }

    // MARK: - 3. Daily & Review

    private var dailyActiveCount: Int {
        let p = settings.preferences
        return [
            p.focusGoalReachedEnabled,
            p.endOfDayReviewEnabled,
            p.needsReviewEnabled
        ].filter { $0 }.count
    }

    @ViewBuilder
    private var dailyCards: some View {
        notificationCard(
            emoji: "🎯",
            title: "Daily focus goal reached",
            subtitle: "One-time celebration when your focus hits today’s target.",
            isOn: binding(\.focusGoalReachedEnabled)
        )

        notificationCard(
            emoji: "🌅",
            title: "End-of-day wrap-up",
            subtitle: "Daily summary prompt with your focus total and Focus Score.",
            isOn: binding(\.endOfDayReviewEnabled)
        ) {
            timePickerRow(label: "Schedule", minuteOfDay: binding(\.endOfDayReviewMinute))
        }

        notificationCard(
            emoji: "🗂️",
            title: "Unreviewed apps reminder",
            subtitle: "Reminds you to categorize unknown apps/sites so your score stays accurate.",
            isOn: binding(\.needsReviewEnabled)
        ) {
            VStack(spacing: 10) {
                timePickerRow(label: "Schedule", minuteOfDay: binding(\.needsReviewMinute))
                Divider().opacity(0.3)
                pickerRow(label: "Minimum apps") {
                    Picker("Minimum apps", selection: binding(\.needsReviewMinApps)) {
                        ForEach(NotificationPreferences.needsReviewCountChoices, id: \.self) { count in
                            Text("\(count)+").tag(count)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Footer

    private var footerRow: some View {
        HStack(spacing: 12) {
            if manager.isAuthorized {
                Text("\(manager.pendingCount) scheduled on this device")
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(SumTheme.faint)
            }
            Spacer()
            Button("Reset defaults") {
                withAnimation(SumMotion.snappy) {
                    settings.resetToDefaults()
                }
            }
            .buttonStyle(.borderless)
            .font(SumType.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .transition(.opacity)
    }

    // MARK: - Card & Row Builders

    private func notificationCard(
        emoji: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        SumCard(padding: 16) {
            toggleHeader(emoji: emoji, title: title, subtitle: subtitle, isOn: isOn)
        }
    }

    private func notificationCard<Detail: View>(
        emoji: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        SumCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                toggleHeader(emoji: emoji, title: title, subtitle: subtitle, isOn: isOn)

                if isOn.wrappedValue {
                    VStack(alignment: .leading, spacing: 10) {
                        Divider().opacity(0.45)
                        detail()
                    }
                    .transition(.opacity)
                }
            }
            .animation(SumMotion.snappy, value: isOn.wrappedValue)
        }
    }

    private func toggleHeader(
        emoji: String? = nil,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let emoji {
                        Text(emoji)
                            .font(.system(size: 14))
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(SumType.headline)
                }
                Text(subtitle)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(SumTheme.positive)
                #if os(macOS)
                .controlSize(.small)
                #endif
                .accessibilityHint(subtitle)
        }
    }

    private func pickerRow<Control: View>(
        label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(SumType.body.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 28)
    }

    private func timePickerRow(label: String, minuteOfDay: Binding<Int>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(SumType.body.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            DatePicker(
                label,
                selection: clockDateBinding(minuteOfDay),
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            #if os(macOS)
            .datePickerStyle(.field)
            #else
            .datePickerStyle(.compact)
            #endif
        }
        .frame(minHeight: 28)
    }

    // MARK: - Bindings

    private func binding<T>(_ keyPath: WritableKeyPath<NotificationPreferences, T>) -> Binding<T> {
        Binding(
            get: { settings.preferences[keyPath: keyPath] },
            set: { settings.preferences[keyPath: keyPath] = $0 }
        )
    }

    private func clockDateBinding(_ minuteOfDay: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                let comps = NotificationPreferences.clockComponents(minuteOfDay: minuteOfDay.wrappedValue)
                return Calendar.current.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0, second: 0, of: Date()) ?? Date()
            },
            set: { newDate in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                minuteOfDay.wrappedValue = max(0, min(1439, minutes))
            }
        )
    }
}
