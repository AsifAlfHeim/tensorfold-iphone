import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var endpoint = ""
    @State private var apiKey = ""
    @State private var loaded = false

    var body: some View {
        TabScroll(tab: .settings) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Data source")
                Picker("Mode", selection: $store.settings.mode) {
                    Text("Demo").tag(DataMode.demo)
                    Text("Live").tag(DataMode.live)
                }.pickerStyle(.segmented)
                if store.settings.mode == .live && !store.settings.usesLive {
                    Label("Live needs a URL; showing demo data until you add one.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Alena.amber)
                }
            }.alenaCard().id("mode")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Mission Control server")
                field("https://your-app.vercel.app", text: $endpoint)
                SecureField("API key (stored in Keychain)", text: $apiKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).foregroundStyle(Alena.text)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
                Button("Save & connect") {
                    store.setAPIKey(apiKey)
                    store.settings.endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await store.refresh()
                        await store.syncDeviceRegistrationIfNeeded()
                    }
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Alena.cyan)
                Text("Plain public HTTPS. No VPN or Tailscale needed, so it works on any Wi-Fi.")
                    .font(.caption).foregroundStyle(Alena.textDim)
            }.alenaCard().id("server")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Refresh")
                Picker("Interval", selection: $store.settings.refreshSeconds) {
                    ForEach(MissionControlSettings.refreshChoices, id: \.self) { Text("\(Int($0))s").tag($0) }
                }.pickerStyle(.segmented)
                Text("Pull down on any screen to refresh now.").font(.caption).foregroundStyle(Alena.textDim)
            }.alenaCard().id("refresh")

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Alerts")
                HStack(spacing: 8) {
                    Circle()
                        .fill(pushDotColor)
                        .frame(width: 8, height: 8)
                    Text(store.pushState.label)
                        .font(.footnote)
                        .foregroundStyle(Alena.text)
                }
                if store.pushState.needsPermissionPrompt {
                    Button {
                        AlenaPushBridge.shared.requestAuthorization(store: store)
                    } label: {
                        pushActionLabel("Enable Push Notifications")
                    }.buttonStyle(.plain)
                }
                if store.pushState == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        pushActionLabel("Open iOS Settings")
                    }.buttonStyle(.plain)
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
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .foregroundStyle(.black)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cyan))
                }.buttonStyle(.plain).disabled(store.isSendingAlert)
                if let s = store.alertStatus {
                    Text(s).font(.footnote).foregroundStyle(s.hasPrefix("Failed") || s.hasPrefix("Not") ? Alena.red : Alena.green)
                }
            }.alenaCard().id("alerts")

            Text("Alena").font(.caption).foregroundStyle(Alena.textDim).id("about")
        }
        .onAppear { if !loaded { apiKey = store.apiKey; endpoint = store.settings.endpoint; loaded = true } }
    }

    private var retryPushButton: some View {
        Button {
            AlenaPushBridge.shared.requestAuthorization(store: store)
            Task { await store.syncDeviceRegistrationIfNeeded() }
        } label: {
            pushActionLabel("Retry Push Registration")
        }.buttonStyle(.plain)
    }

    /// Outlined pill whose whole area is tappable (a plain stroke leaves the interior hit-test transparent).
    private func pushActionLabel(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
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
        TextField(placeholder, text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            .padding(12).foregroundStyle(Alena.text)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
    }
}
