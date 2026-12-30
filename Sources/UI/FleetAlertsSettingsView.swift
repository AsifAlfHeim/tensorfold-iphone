#if canImport(SwiftUI)
import SwiftUI

// MARK: - 1. FleetAlertsView

/// Fleet Alerts triage view with severity filters, Acknowledge, 1h Snooze, Unsnooze, and per-alert settings.
struct FleetAlertsView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator

    @State private var severityFilter: FleetAlertSeverity? = nil
    @State private var showResolved: Bool = true
    @State private var expandedAlertKey: String? = nil
    @State private var busyAlertKey: String? = nil

    private var filteredAlerts: [FleetAlertItem] {
        fm.snapshot.alerts.filter { alert in
            if let sev = severityFilter, alert.severity != sev { return false }
            if !showResolved && alert.state != .active { return false }
            return true
        }
    }

    var body: some View {
        Group {
            switch layout.posture {
            case .landscape:
                landscapeLayout
            case .tabletop:
                tabletopLayout
            case .portrait:
                portraitLayout
            case .compact:
                compactLayout
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.alerts")
    }

    private var compactLayout: some View {
        VStack(spacing: 12) {
            filterHeaderCard
            alertsList(columns: 1)
        }
    }

    private var portraitLayout: some View {
        VStack(spacing: 12) {
            filterHeaderCard
            alertsList(columns: 2)
        }
    }

    private var landscapeLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            alertsList(columns: 1)
                .frame(maxWidth: .infinity)
            VStack(spacing: 12) {
                filterHeaderCard
                alertStatsCard
            }
            .frame(width: 320)
        }
    }

    private var tabletopLayout: some View {
        VStack(spacing: 10) {
            alertsList(columns: 2)
                .accessibilityIdentifier("alena.fm.alerts.tabletop.top")
            Rectangle().fill(Alena.hairline).frame(height: 1)
            filterHeaderCard
                .accessibilityIdentifier("alena.fm.alerts.tabletop.bottom")
        }
    }

    private var filterHeaderCard: some View {
        let activeCount = fm.snapshot.alerts.filter { $0.state == .active }.count
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Fleet Alerts", trailing: "\(activeCount) active")
            InsetHScroll(spacing: 6) {
                severityChip("All", severity: nil)
                severityChip("Critical", severity: .critical)
                severityChip("Warning", severity: .warning)
                severityChip("Info", severity: .info)
            }
            Toggle(isOn: $showResolved) {
                Text("Show acknowledged & snoozed")
                    .font(.caption)
                    .foregroundStyle(Alena.textMuted)
            }
            .tint(Alena.cyan)
            .accessibilityIdentifier("alena.fm.alerts.showResolved")
        }
        .alenaCard()
    }

    private var alertStatsCard: some View {
        let active = fm.snapshot.alerts.filter { $0.state == .active }.count
        let acked = fm.snapshot.alerts.filter { $0.state == .acknowledged }.count
        let snoozed = fm.snapshot.alerts.filter { $0.state == .snoozed }.count
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Triage Summary")
            MetricRow(label: "Active", value: "\(active)", color: active > 0 ? Alena.red : Alena.green)
            MetricRow(label: "Acknowledged", value: "\(acked)", color: Alena.cyan)
            MetricRow(label: "Snoozed", value: "\(snoozed)", color: Alena.amber)
            MetricRow(label: "Default Snooze", value: "\(fm.snapshot.settings.snoozeDefaultMinutes)m", color: Alena.textMuted)
        }
        .alenaCard()
    }

    private func severityChip(_ title: String, severity: FleetAlertSeverity?) -> some View {
        let sel = severityFilter == severity
        let color = severity.map(severityColor) ?? Alena.cyan
        return Button { severityFilter = severity } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(sel ? Color.black : Alena.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Capsule().fill(sel ? color : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.alerts.filter.\(severity?.rawValue ?? "all")")
    }

    @ViewBuilder
    private func alertsList(columns: Int) -> some View {
        if filteredAlerts.isEmpty {
            EmptyState(icon: "checkmark.shield", title: "No alerts to show", detail: "Everything matches nominal thresholds.")
        } else {
            AdaptivePairGrid(items: filteredAlerts, columns: columns) { alert in
                alertCard(alert)
            }
        }
    }

    private func alertCard(_ alert: FleetAlertItem) -> some View {
        let color = severityColor(alert.severity)
        let isExpanded = expandedAlertKey == alert.key
        let isBusy = busyAlertKey == alert.key
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Badge(text: alert.severity.rawValue, color: color, filled: alert.severity == .critical && alert.state == .active)
                Text(alert.source)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Alena.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Badge(text: alert.state.rawValue, color: stateColor(alert.state))
            }

            Text(alert.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Alena.text)
            Text(alert.message)
                .font(.footnote)
                .foregroundStyle(Alena.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Raised \(alert.createdAt.shortClock)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Alena.textDim)
                if let until = alert.snoozedUntil, alert.state == .snoozed {
                    Text("· Snoozed until \(until.shortClock)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.amber)
                }
                Spacer()
            }

            // Action row: Acknowledge, 1h Snooze, Unsnooze, Per-alert Settings
            HStack(spacing: 6) {
                if alert.state != .acknowledged {
                    triageButton(title: "Acknowledge", icon: "checkmark", color: Alena.green, busy: isBusy) {
                        await runTriage(alert.key, action: "acknowledge")
                    }
                    .accessibilityIdentifier("alena.fm.alerts.ack.\(alert.key)")
                }

                if alert.state == .snoozed {
                    triageButton(title: "Unsnooze", icon: "bell.fill", color: Alena.cyan, busy: isBusy) {
                        await runTriage(alert.key, action: "unsnooze")
                    }
                    .accessibilityIdentifier("alena.fm.alerts.unsnooze.\(alert.key)")
                } else {
                    triageButton(title: "1h Snooze", icon: "moon.zzz.fill", color: Alena.amber, busy: isBusy) {
                        await runTriage(alert.key, action: "snooze")
                    }
                    .accessibilityIdentifier("alena.fm.alerts.snooze.\(alert.key)")
                }

                Button {
                    expandedAlertKey = isExpanded ? nil : alert.key
                } label: {
                    Image(systemName: isExpanded ? "slider.horizontal.3" : "ellipsis.circle")
                        .foregroundStyle(Alena.textMuted)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.cardRaised))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Per-alert settings")
                .accessibilityIdentifier("alena.fm.alerts.settings.\(alert.key)")
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle().fill(Alena.hairline).frame(height: 1)
                    Text("Per-Alert Settings")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.textMuted)
                    MetricRow(label: "Alert Key", value: alert.key, color: Alena.textDim)
                    MetricRow(label: "Default Snooze", value: "\(fm.snapshot.settings.snoozeDefaultMinutes) min")
                    Button {
                        fm.selectedSection = .settings
                    } label: {
                        Label("Adjust Thresholds in Fleet Settings", systemImage: "gearshape")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Alena.cyan)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
        }
        .alenaCard(tint: alert.state == .active ? color : nil)
        .opacity(alert.state == .acknowledged ? 0.78 : 1.0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.alerts.card.\(alert.key)")
    }

    private func triageButton(title: String, icon: String, color: Color, busy: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.16)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func runTriage(_ key: String, action: String) async {
        busyAlertKey = key
        await fm.triageAlert(key: key, action: action)
        busyAlertKey = nil
    }

    private func severityColor(_ s: FleetAlertSeverity) -> Color {
        switch s {
        case .critical: return Alena.red
        case .warning: return Alena.amber
        case .info: return Alena.cyan
        }
    }

    private func stateColor(_ st: FleetAlertState) -> Color {
        switch st {
        case .active: return Alena.red
        case .acknowledged: return Alena.green
        case .snoozed: return Alena.amber
        }
    }
}

// MARK: - 2. FleetSettingsView

/// Fleet Manager Settings: relay URL, controls toggle, lane feed URL/interval, account tap action,
/// desk dimming/burn-in prefs, and alert thresholds.
struct FleetSettingsView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator

    @State private var draft: FleetManagerSettings
    @State private var isSaving: Bool = false
    @State private var savedBanner: String? = nil

    init(fm: FleetManagerViewModel) {
        self.fm = fm
        _draft = State(initialValue: fm.snapshot.settings)
    }

    var body: some View {
        Group {
            if layout.posture == .tabletop {
                VStack(spacing: 10) {
                    settingsGrid(columns: 2)
                        .accessibilityIdentifier("alena.fm.settings.tabletop.top")
                    Rectangle().fill(Alena.hairline).frame(height: 1)
                    saveBar
                        .accessibilityIdentifier("alena.fm.settings.tabletop.bottom")
                }
            } else {
                VStack(spacing: 12) {
                    settingsGrid(columns: layout.posture == .compact ? 1 : 2)
                    saveBar
                }
            }
        }
        .monospacedDigit()
        .onChange(of: fm.snapshot.settings) { _, updated in
            draft = updated
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.settings")
    }

    private func settingsGrid(columns: Int) -> some View {
        AdaptivePairGrid(items: [0, 1, 2, 3, 4], columns: columns) { idx in
            switch idx {
            case 0: relayCard
            case 1: laneFeedCard
            case 2: accountTapCard
            case 3: deskModePrefsCard
            default: alertThresholdsCard
            }
        }
    }

    private var relayCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Relay & Controls", trailing: draft.relayTokenSet ? "TOKEN SET" : "NO TOKEN")
            VStack(alignment: .leading, spacing: 4) {
                Text("Relay URL").font(.caption).foregroundStyle(Alena.textMuted)
                TextField("https://relay.example.com", text: $draft.relayURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .alenaField()
                    .accessibilityIdentifier("alena.fm.settings.relayURL")
            }
            Toggle(isOn: $draft.controlsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable Remote Lane Controls").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                    Text("Allow Pause, Resume, and Restart commands over the relay.").font(.caption2).foregroundStyle(Alena.textDim)
                }
            }
            .tint(Alena.cyan)
            .accessibilityIdentifier("alena.fm.settings.controlsEnabled")
        }
        .alenaCard()
    }

    private var laneFeedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Lane Feed Stream")
            VStack(alignment: .leading, spacing: 4) {
                Text("Lane Feed URL").font(.caption).foregroundStyle(Alena.textMuted)
                TextField("https://relay.example.com/api/lanes/feed", text: $draft.laneFeedURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .alenaField()
                    .accessibilityIdentifier("alena.fm.settings.laneFeedURL")
            }
            Stepper(value: $draft.laneFeedPollSec, in: 2...120, step: 1) {
                MetricRow(label: "Poll Interval", value: "\(draft.laneFeedPollSec)s", color: Alena.cyan)
            }
            .accessibilityIdentifier("alena.fm.settings.laneFeedPollSec")
        }
        .alenaCard()
    }

    private var accountTapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Account Tap Action")
            Text("Choose what happens when tapping an AI account pacer link.")
                .font(.caption)
                .foregroundStyle(Alena.textMuted)
            HStack(spacing: 4) {
                ForEach(AccountTapBehavior.allCases, id: \.rawValue) { behavior in
                    let sel = draft.accountTapAction == behavior
                    Button {
                        draft.accountTapAction = behavior
                    } label: {
                        Text(tapBehaviorLabel(behavior))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sel ? Color.black : Alena.text)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(sel ? Alena.cyan : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.fm.settings.tapAction.\(behavior.rawValue)")
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        }
        .alenaCard()
    }

    private var deskModePrefsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Desk Mode Display")
            Toggle(isOn: $draft.deskNightDimming) {
                Text("Automatic Night Dimming").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
            }
            .tint(Alena.cyan)
            .accessibilityIdentifier("alena.fm.settings.deskNightDimming")

            if draft.deskNightDimming {
                Stepper(value: $draft.deskDimStartHour, in: 0...23) {
                    MetricRow(label: "Dim Start Hour", value: String(format: "%02d:00", draft.deskDimStartHour))
                }
                Stepper(value: $draft.deskDimEndHour, in: 0...23) {
                    MetricRow(label: "Dim End Hour", value: String(format: "%02d:00", draft.deskDimEndHour))
                }
            }

            Toggle(isOn: $draft.deskBurnInShift) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("OLED Burn-In Pixel Shift").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                    Text("Subtly drifts Starship Desk UI on periodic intervals.").font(.caption2).foregroundStyle(Alena.textDim)
                }
            }
            .tint(Alena.violet)
            .accessibilityIdentifier("alena.fm.settings.deskBurnInShift")
        }
        .alenaCard()
    }

    private var alertThresholdsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Alert Thresholds")
            Toggle(isOn: $draft.muteOptionalStandby) {
                Text("Mute Optional Standby (PROLED)").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
            }
            .tint(Alena.cyan)
            .accessibilityIdentifier("alena.fm.settings.muteOptionalStandby")

            Stepper(value: $draft.lowCreditThresholdUSD, in: 1...250, step: 5) {
                MetricRow(label: "Low Credit Alert", value: String(format: "$%.0f", draft.lowCreditThresholdUSD), color: Alena.amber)
            }

            Stepper(value: $draft.highPaceThresholdPct, in: 1...100, step: 5) {
                MetricRow(label: "High Pace Alert", value: String(format: "%.0f%%", draft.highPaceThresholdPct), color: Alena.red)
            }

            Stepper(value: $draft.snoozeDefaultMinutes, in: 15...480, step: 15) {
                MetricRow(label: "Default Snooze", value: "\(draft.snoozeDefaultMinutes) min", color: Alena.cyan)
            }
        }
        .alenaCard()
    }

    private var saveBar: some View {
        HStack(spacing: 10) {
            if let msg = savedBanner {
                Label(msg, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Alena.green)
            }
            Spacer(minLength: 4)
            Button {
                draft = fm.snapshot.settings
                savedBanner = "Reverted"
            } label: {
                Text("Reset")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Alena.textMuted)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 42)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.fm.settings.reset")

            Button {
                isSaving = true
                Task {
                    let saved = await fm.saveSettings(draft)
                    isSaving = false
                    savedBanner = saved ? "Settings saved" : "Unsaved · \(fm.statusMessage ?? "Try again")"
                }
            } label: {
                HStack(spacing: 6) {
                    if isSaving { ProgressView().tint(.black) }
                    Text(isSaving ? "Saving…" : "Save Settings")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(Color.black)
                .padding(.horizontal, 18)
                .frame(minHeight: 42)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cyan))
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityIdentifier("alena.fm.settings.save")
        }
        .alenaCard()
    }

    private func tapBehaviorLabel(_ b: AccountTapBehavior) -> String {
        switch b {
        case .details: return "Details"
        case .usageURL: return "Usage URL"
        case .preferApp: return "Prefer App"
        }
    }
}
#endif
