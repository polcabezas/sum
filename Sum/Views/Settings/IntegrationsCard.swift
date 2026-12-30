import SwiftUI
import SumCore

/// Settings › Integrations: the Google accounts connected on this device, each with its calendars turned on or off
/// (on ones appear in the Calendar tab's sidebar, which shows or hides them), and what reaches Google.
///
/// The rule it states: each account has a calendar of sum.'s own, "sum.", where every planned session is written and
/// every event is tracked. Every other calendar is read-only context.
struct IntegrationsCard: View {
    @State private var confirmingDisconnect: String?

    private var google: GoogleCalendarService { .shared }

    var body: some View {
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Integrations", trailing: google.accounts.isEmpty ? nil : "\(google.accounts.count) connected")

                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "calendar")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(google.isConfigured ? Color.primary : Color.secondary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Accounts")
                            .font(SumType.headline)
                        Text("sum. keeps its own calendar, \u{201C}sum.\u{201D}, in each account: planned sessions are written there, and anything you add to it in Google is tracked. Other calendars are read-only context; turn on the ones to show in Calendar.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        Task { await google.connect() }
                    } label: {
                        if google.isConnecting {
                            InlineLoader()
                        } else {
                            Label(google.accounts.isEmpty ? "Connect" : "Add", systemImage: "plus")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!google.isConfigured || google.isConnecting)
                }

                if !google.isConfigured {
                    notConfigured
                }

                if let problem = google.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(google.accounts) { account in
                    Divider().opacity(0.45)
                    accountSection(account)
                }

                if !google.accounts.isEmpty {
                    Divider().opacity(0.45)
                    choices
                }
            }
        }
        .task {
            // Calendar names and colours change rarely: read again only when older than a few hours.
            await google.refreshCalendarsIfStale()
        }
    }

    /// No OAuth client ID in this build yet: where it goes.
    private var notConfigured: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Not configured yet", systemImage: "wrench.and.screwdriver")
                .font(SumType.caption.weight(.semibold))
            Text("This build has no Google OAuth client ID. Create one in Google Cloud Console (see docs/google-calendar-setup.md), put it in Config/Google.xcconfig, and build again.")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
    }

    private func accountSection(_ account: GoogleAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Beside the name where there's room, under it on iPhone.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    accountName(account)
                    Spacer(minLength: 8)
                    accountButtons(account).fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    accountName(account)
                    accountButtons(account).fixedSize()
                }
            }

            if account.needsReconnect {
                Text("Google signed sum. out of this account (in a Testing project that happens every 7 days). Reconnect to keep its calendars in step.")
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            } else if account.needsUpgrade == true {
                HStack(alignment: .firstTextBaseline) {
                    Text("Connected before sum. kept its own calendar. Reconnect to let sum. make \u{201C}sum.\u{201D} in this account.")
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Reconnect") { Task { await google.connect() } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(google.isConnecting)
                }
            } else {
                sumCalendarRow(account)
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Calendars")
                    Text("On").gridColumnAlignment(.center)
                }
                .font(SumType.micro.weight(.semibold))
                .foregroundStyle(SumTheme.faint)
                ForEach(account.contextCalendars) { calendar in
                    calendarRow(account.ref(calendar), calendar)
                }
            }
        }
    }

    private func accountName(_ account: GoogleAccount) -> some View {
        HStack(spacing: 10) {
            AccountAvatar(account: account, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name ?? account.email)
                    .font(SumType.headline)
                    .lineLimit(1)
                if account.name != nil {
                    Text(account.email)
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func accountButtons(_ account: GoogleAccount) -> some View {
        HStack(spacing: 10) {
            if account.needsReconnect {
                Button("Reconnect") { Task { await google.connect() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(google.isConnecting)
            } else {
                Button {
                    Task { await google.refreshCalendars(account.email) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .hoverTip { Text("Read the calendar list again") }
                .accessibilityLabel("Refresh calendars")
            }
            Button(confirmingDisconnect == account.email ? "Disconnect?" : "Disconnect", role: .destructive) {
                if confirmingDisconnect == account.email {
                    confirmingDisconnect = nil
                    Task { await google.disconnect(account.email) }
                } else {
                    confirmingDisconnect = account.email
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .hoverTip { Text("Revokes sum.'s access and removes it from this device. Planned sessions stay in sum.") }
        }
    }

    /// sum.'s own calendar in the account, and (with more than one account) whether new sessions go to it.
    @ViewBuilder
    private func sumCalendarRow(_ account: GoogleAccount) -> some View {
        if let own = account.sumCalendar {
            let isTarget = google.calendarForNewSessions == account.ref(own)
            HStack(spacing: 8) {
                Swatch(colorHex: own.colorHex, filled: true)
                Text(own.name)
                    .font(SumType.body.weight(.semibold))
                Text("sum.'s calendar: everything here is tracked")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if google.writableCalendars.count > 1 && google.preferences.newSessions == .sumCalendar {
                    Button {
                        google.defaultCalendar = account.ref(own)
                    } label: {
                        Label(isTarget ? "New sessions go here" : "Send new sessions here", systemImage: isTarget ? "largecircle.fill.circle" : "circle")
                            .font(SumType.caption)
                            .foregroundStyle(isTarget ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.sumPress)
                    .accessibilityAddTraits(isTarget ? .isSelected : [])
                }
            }
        } else {
            HStack(spacing: 8) {
                InlineLoader()
                Text("Making the \u{201C}sum.\u{201D} calendar…")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
            .task { await google.ensureSumCalendar(account.email) }
        }
    }

    /// What reaches Google, and how.
    private var choices: some View {
        @Bindable var google = google
        return VStack(alignment: .leading, spacing: 10) {
            choice("New planned sessions", selection: $google.preferences.newSessions, [
                (.sumCalendar, "In \u{201C}sum.\u{201D}"), (.onlyInSum, "Only in sum."),
            ])
            choice("What reaches Google", selection: $google.preferences.reach, [
                (.planned, "Planned sessions"), (.plannedAndEntries, "Sessions and all entries"), (.nothing, "Nothing"),
            ])
            choice("After a session", selection: $google.preferences.afterRun, [
                (.markResult, "Keep the plan, mark the result"), (.rewrite, "Rewrite with what ran"),
            ])
            choice("Missed sessions", selection: $google.preferences.missed, [
                (.mark, "Mark as missed"), (.leave, "Leave as planned"), (.delete, "Delete"),
            ])
            Text("A session counts as done when your entries cover 80% of it, partial from 10%, and missed below that. Entries with the same project (or task) within 5 minutes of it count too.")
                .font(SumType.caption)
                .foregroundStyle(SumTheme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice<Value: Hashable>(_ title: String, selection: Binding<Value>, _ options: [(Value, String)]) -> some View {
        let label = Text(title).font(SumType.body)
        let picker = Picker(title, selection: selection) {
            ForEach(options, id: \.0) { option in
                Text(option.1).tag(option.0)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        // Side by side when they fit; on iPhone a long option goes under its title.
        return ViewThatFits(in: .horizontal) {
            HStack {
                label.fixedSize()
                Spacer(minLength: 12)
                picker
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                picker
            }
        }
    }

    /// On: the Calendar tab loads it and its sidebar lists it (to show or hide). Off: sum. doesn't read it.
    private func calendarRow(_ ref: CalendarRef, _ calendar: GoogleCalendarEntry) -> some View {
        let enabled = google.isEnabled(ref)
        return GridRow {
            HStack(spacing: 8) {
                Swatch(colorHex: calendar.colorHex, filled: enabled)
                Text(calendar.name)
                    .font(SumType.body)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(enabled ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Use \(calendar.name) in sum.", isOn: Binding { enabled } set: { google.setEnabled(ref, $0) })
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}
