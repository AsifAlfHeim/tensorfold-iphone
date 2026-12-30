import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var theme: ThemeManager
    /// Desk Display: keep the screen awake while Alena is in front (UIApplication.isIdleTimerDisabled).
    @AppStorage("alena.deskDisplay") private var deskDisplay = false
    @State private var saved = false
    @State private var saving = false

    // Drafts live in UIState so a fold/rotation mid-typing never loses input.
    private var endpoint: Binding<String> {
        Binding(get: { ui.endpointDraft ?? store.settings.endpoint }, set: { ui.endpointDraft = $0 })
    }
    private var apiKey: Binding<String> {
        Binding(get: { ui.apiKeyDraft ?? store.apiKey }, set: { ui.apiKeyDraft = $0 })
    }

    // MARK: Round 7: density, dashboard sections, trade chimes

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Density")
            Picker("Density", selection: $store.displayPreferences.density) {
                ForEach(AlenaDensity.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).frame(minHeight: 44)
            .accessibilityIdentifier("alena.settings.density")
        }.alenaCard()
    }

    private var sectionsEditor: some View {
        let prefs = store.displayPreferences
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SectionTitle(text: "Dashboard Sections")
                Spacer(minLength: 4)
                Button("Reset Layout") { store.displayPreferences.resetLayout(); ui.toast("Layout reset") }
                    .font(.caption.weight(.semibold)).foregroundStyle(Alena.cyan).lineLimit(1).fixedSize()
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("alena.settings.sections.reset")
            }
            ForEach(Array(prefs.sectionOrder.enumerated()), id: \.element) { idx, sec in
                HStack(spacing: 6) {
                    Toggle(isOn: Binding(get: { store.displayPreferences.isVisible(sec) },
                                         set: { store.displayPreferences.setVisible(sec, $0) })) {
                        Text(sec.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .tint(Alena.green)
                    .accessibilityIdentifier("alena.settings.sections.toggle.\(sec.rawValue)")
                    arrow("chevron.up", disabled: idx == 0, id: "alena.settings.sections.up.\(sec.rawValue)") {
                        store.displayPreferences.move(sec, by: -1)
                    }
                    arrow("chevron.down", disabled: idx == prefs.sectionOrder.count - 1, id: "alena.settings.sections.down.\(sec.rawValue)") {
                        store.displayPreferences.move(sec, by: 1)
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.settings.sections")
    }

    private func arrow(_ icon: String, disabled: Bool, id: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(disabled ? Alena.textMuted : Alena.text)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.cardRaised))
        }
        .buttonStyle(.plain).disabled(disabled)
        .accessibilityIdentifier(id)
    }

    /// Round 8: active APNs / ntfy thresholds for the AI fleet (server-defined; shown read-only).
    private var aiAlertsSection: some View {
        let t = store.aiFleet?.alertThresholds ?? .default
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "AI Fleet Alerts", trailing: "APNs + ntfy")
            aiAlertRow("DeepSeek balance", "< \(AiFleetFormatting.usd(t.deepseekMinUsd))")
            aiAlertRow("Primary AI Lane", "< \(Int(t.primaryLaneMinPct.rounded()))%")
            aiAlertRow("Re-auth needed", t.reauthAlertEnabled ? "On" : "Off")
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.settings.aiAlerts")
    }

    private func aiAlertRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.footnote).foregroundStyle(Alena.text).lineLimit(1)
            Spacer(minLength: 8)
            Text(v).font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Alena.cyan).lineLimit(1)
        }
    }

    private var chimesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Trade Chimes")
            Toggle(isOn: $store.displayPreferences.tradeChimesEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Subtle chimes on open / trim / close").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("Off by default. Respects the silent switch.").font(.caption).foregroundStyle(Alena.textDim)
                }
            }
            .tint(Alena.green)
            .accessibilityIdentifier("alena.settings.tradeChimes")
            Button { TradeChimeEngine.play(.open) } label: {
                Label("Test Chime", systemImage: "bell.badge").font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(Alena.cyan).padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Capsule().fill(Alena.cardRaised))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.settings.tradeChimes.test")
        }.alenaCard()
    }

    var body: some View {
        TabScroll(tab: .settings) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Data source")
                Picker("Mode", selection: $store.settings.mode) {
                    Text("Demo").tag(DataMode.demo)
                    Text("Live").tag(DataMode.live)
                }
                .pickerStyle(.segmented).frame(minHeight: 44)
                .accessibilityIdentifier("alena.settings.demoMode")
                if store.settings.mode == .live && !store.settings.usesLive {
                    Label("Live needs a URL; showing demo data until you add one.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Alena.amber)
                }
            }.alenaCard().scrollPlace("mode")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Alena: Trade Companion server")
                field("https://alena-mission-control-asif-alf-heim.vercel.app", text: endpoint)
                    .accessibilityIdentifier("alena.settings.endpoint")
                SecureField("", text: apiKey, prompt: Text("API key (stored in Keychain)").foregroundColor(Alena.textMuted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .alenaField()
                    .accessibilityIdentifier("alena.settings.apiKey")
                if !endpoint.wrappedValue.isEmpty && !endpoint.wrappedValue.lowercased().hasPrefix("https://") {
                    Label("Use a public https:// URL.", systemImage: "lock.trianglebadge.exclamationmark")
                        .font(.footnote).foregroundStyle(Alena.amber)
                }
                Button { save() } label: {
                    HStack(spacing: 6) {
                        if saving { ProgressView().tint(.black) }
                        else { Image(systemName: saved ? "checkmark.circle.fill" : "link") }
                        Text(saving ? "Connecting…" : (saved ? (store.lastError == nil ? "Saved & connected" : "Saved · connection failed") : "Save & connect"))
                            .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.black)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(saved ? (store.lastError == nil ? Alena.green : Alena.amber) : Alena.cyan))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(saving)
                .accessibilityIdentifier("alena.settings.saveConnection")
                Text("Plain public HTTPS. No VPN or Tailscale needed, so it works on any Wi-Fi.")
                    .font(.caption).foregroundStyle(Alena.textDim)
            }.alenaCard().scrollPlace("server")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Refresh")
                Picker("Interval", selection: $store.settings.refreshSeconds) {
                    ForEach(MissionControlSettings.refreshChoices, id: \.self) { Text("\(Int($0))s").tag($0) }
                }
                .pickerStyle(.segmented).frame(minHeight: 44)
                .accessibilityIdentifier("alena.settings.refreshInterval")
                Text("Pull down on any screen to refresh now.").font(.caption).foregroundStyle(Alena.textDim)
            }.alenaCard().scrollPlace("refresh")

            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "Theme")
                ForEach(AlenaProTheme.allCases) { t in
                    let pal = AlenaPalette.forTheme(t)
                    Button { theme.theme = t } label: {
                        HStack(spacing: 10) {
                            HStack(spacing: 3) {
                                ForEach([pal.bg, pal.card, pal.cyan, pal.green, pal.red], id: \.self) { c in
                                    RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 12, height: 22)
                                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5))
                                }
                            }
                            Text(t.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            if theme.theme == t { Image(systemName: "checkmark.circle.fill").foregroundStyle(Alena.cyan) }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme.theme == t ? .isSelected : [])
                    .accessibilityIdentifier("alena.settings.theme.\(t.rawValue)")
                }
            }.alenaCard().scrollPlace("theme")

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Desk Display")
                Toggle(isOn: $deskDisplay) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep screen awake").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        Text("For a phone on a desk stand during the session.").font(.caption).foregroundStyle(Alena.textDim)
                    }
                }
                .tint(Alena.green)
                .accessibilityIdentifier("alena.settings.deskDisplay")
                .onChange(of: deskDisplay) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = deskDisplay }
                AmbientOpenButton(height: 44, showsLabel: true)
            }.alenaCard().scrollPlace("deskDisplay")

            displaySection.scrollPlace("display")
            sectionsEditor.scrollPlace("sections")
            chimesSection.scrollPlace("tradeChimes")
            aiAlertsSection.scrollPlace("aiAlerts")

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Live Activity")
                Toggle(isOn: $store.liveActivityEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live Activity").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        Text("Lock Screen & Dynamic Island P&L + 3:20 PM ET closeout countdown")
                            .font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Alena.green)
                .accessibilityIdentifier("alena.settings.liveActivityToggle")
                Text("Off by default. Turning it off ends any running Live Activity immediately. No Home Screen widgets.")
                    .font(.caption2).foregroundStyle(Alena.textDim).fixedSize(horizontal: false, vertical: true)
            }
            .alenaCard()
            .scrollPlace("liveActivity")
            .onChange(of: store.liveActivityEnabled) { _, on in
                #if canImport(ActivityKit) && os(iOS)
                Task { await AlenaLiveActivityController.shared.sync(enabled: on, position: store.snapshot.positions.first) }
                #endif
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "Reference")
                Button {
                    ui.showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { ui.openGuide() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "book.closed.fill").foregroundStyle(Alena.violet)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Playbook & Indicator Guide").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                            Text("Plain-English guide to all 11 indicators, active/shadow strategies & risk guardrails")
                                .font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Alena.textDim)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.settings.guide")
            }
            .alenaCard()
            .scrollPlace("guide")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Alerts")
                HStack(spacing: 8) {
                    Circle()
                        .fill(pushDotColor)
                        .frame(width: 8, height: 8)
                    Text(store.pushState.label)
                        .font(.footnote)
                        .foregroundStyle(Alena.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("alena.settings.pushStatus")
                if store.pushState.needsPermissionPrompt {
                    Button {
                        AlenaPushBridge.shared.requestAuthorization(store: store)
                    } label: {
                        pushActionLabel("Enable Push Notifications")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.settings.enablePush")
                }
                if store.pushState == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        pushActionLabel("Open iOS Settings")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.settings.openSystemSettings")
                }
                if case .failed = store.pushState {
                    retryPushButton
                } else if store.pushState == .awaitingToken {
                    retryPushButton
                }
                Button { Task { await store.sendTestAlert() } } label: {
                    HStack {
                        if store.isSendingAlert { ProgressView().tint(.black) }
                        Text(store.isSendingAlert ? "Sending…" : "Send Test Alert").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.black)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cyan))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(store.isSendingAlert)
                .accessibilityIdentifier("alena.settings.testAlert")
                if let s = store.alertStatus {
                    Text(s).font(.footnote).foregroundStyle(s.hasPrefix("Failed") || s.hasPrefix("Not") ? Alena.red : Alena.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("alena.settings.alertStatus")
                }
            }.alenaCard().scrollPlace("alerts")

            Text("Alena").font(.caption).foregroundStyle(Alena.textDim).scrollPlace("about")
        }
    }

    private func save() {
        store.setAPIKey(apiKey.wrappedValue)
        store.settings.endpoint = endpoint.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        ui.endpointDraft = nil; ui.apiKeyDraft = nil
        saving = true; saved = false
        Task {
            await store.refresh()
            await store.syncDeviceRegistrationIfNeeded()
            saving = false; saved = true
            ui.toast(store.lastError == nil ? "Connection saved" : "Saved · can't reach server", ok: store.lastError == nil)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            saved = false
        }
    }

    private var retryPushButton: some View {
        Button {
            AlenaPushBridge.shared.requestAuthorization(store: store)
            Task { await store.syncDeviceRegistrationIfNeeded() }
        } label: {
            pushActionLabel("Retry Push Registration")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.settings.retryPush")
    }

    /// Outlined pill whose whole area is tappable (a plain stroke leaves the interior hit-test transparent).
    private func pushActionLabel(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .foregroundStyle(Alena.cyan)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Alena.cyan.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Alena.cyan.opacity(0.6), lineWidth: 1))
            )
            .contentShape(Rectangle())
    }

    private var pushDotColor: Color {
        switch store.pushState {
        case .registered: return Alena.green
        case .denied, .failed: return Alena.red
        default: return Alena.amber
        }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundColor(Alena.textMuted))
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            .alenaField()
    }
}
