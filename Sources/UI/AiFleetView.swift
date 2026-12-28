#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Round 8: AI accounts fleet (quota, spend, metadata-only sync, mobile re-auth).
struct AiFleetView: View {
    @ObservedObject var store: MissionControlStore
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            if let fleet = store.aiFleet {
                bestLane(fleet)
                spendStrip(fleet.spendSummary)
                syncRow
                if let reauth = store.activeReauth { ReauthCard(store: store, session: reauth) }
                ForEach(fleet.accounts) { AiAccountCard(store: store, account: $0, thresholds: fleet.alertThresholds) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: "AI Fleet")
                    Text(store.aiFleetError ?? "Waiting for /api/ai-fleet…").font(.footnote).foregroundStyle(Alena.textMuted)
                }
                .alenaCard()
                syncRow
            }
        }
        .onReceive(timer) { _ in if store.syncCooldownRemaining > 0 { store.tickSyncCooldown() } }
        .task { if store.aiFleet == nil { await store.refreshRound8() } }
    }

    private func bestLane(_ f: AiFleetResponse) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill").foregroundStyle(f.bestAvailableLane == nil ? Alena.amber : Alena.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Best Available Lane").font(.caption).textCase(.uppercase).foregroundStyle(Alena.textDim)
                Text(f.bestAvailableLane?.displayName ?? "No healthy lane").font(.headline).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let r = f.bestAvailableLane?.reason {
                    Text(r).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .alenaCard(tint: f.bestAvailableLane == nil ? Alena.amber : Alena.green)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.aifleet.bestLane")
    }

    private func spendStrip(_ s: AiSpendSummary) -> some View {
        HStack(spacing: 8) {
            cell("AI Spend · Monthly", AiFleetFormatting.usd(s.totalAiMonthUsd), Alena.text)
            cell("Trading P&L · Monthly", s.tradingPnlMonthUsd.map(AiFleetFormatting.usd) ?? "—",
                 (s.tradingPnlMonthUsd ?? 0) >= 0 ? Alena.green : Alena.red)
            cell("Net after AI · Monthly", s.netAfterAiUsd.map(AiFleetFormatting.usd) ?? "—",
                 (s.netAfterAiUsd ?? 0) >= 0 ? Alena.green : Alena.red)
        }
        .alenaCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.aifleet.spend")
    }

    private func cell(_ k: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var syncRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Metadata-only sync").font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
                if let e = store.aiFleetError, store.aiFleet != nil {
                    Text(e).font(.caption2).foregroundStyle(Alena.amber).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button { Task { await store.triggerAiFleetSync() } } label: {
                Text(AiFleetFormatting.cooldownLabel(store.syncCooldownRemaining))
                    .font(.subheadline.weight(.semibold).monospacedDigit()).frame(minWidth: 110, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .disabled(store.syncCooldownRemaining > 0)
            .accessibilityIdentifier("alena.aifleet.syncNow")
        }
        .alenaCard()
    }
}

struct AiAccountCard: View {
    @ObservedObject var store: MissionControlStore
    let account: AiFleetAccount
    let thresholds: AiFleetAlertThresholds

    static func color(_ s: AiAccountStatus) -> Color {
        switch s { case .ok: return Alena.green; case .low: return Alena.amber; case .needsReauth: return Alena.red
        case .stale: return Alena.amber; case .unknown: return Alena.textDim }
    }

    var body: some View {
        let now = Date()
        let status = AiFleetLogic.effectiveStatus(account, now: now, thresholds: thresholds)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.displayName).font(.headline).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                    Text(account.models.joined(separator: " · ")).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
                }
                Spacer(minLength: 6)
                Badge(text: status.displayLabel, color: Self.color(status), filled: status == .needsReauth)
                    .accessibilityIdentifier("alena.aifleet.status.\(account.accountId)")
            }
            quota(status)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AiFleetFormatting.resetCountdown(from: account.nextResetAt, now: now))
                        .font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1)
                    Text(AiFleetFormatting.relativeSync(from: account.lastSyncedAt, now: now))
                        .font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1)
                }
                Spacer(minLength: 4)
                sparkline
            }
            if status == .needsReauth || account.status == .needsReauth {
                Button { Task { await store.startReauth(for: account.accountId) } } label: {
                    Label("Re-auth on iPhone", systemImage: "key.fill").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).tint(Alena.red)
                .accessibilityIdentifier("alena.aifleet.reauth.\(account.accountId)")
            }
        }
        .alenaCard(tint: status == .ok ? nil : Self.color(status))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.aifleet.card.\(account.accountId)")
    }

    @ViewBuilder private func quota(_ status: AiAccountStatus) -> some View {
        if let pct = account.remainingPct {
            VStack(spacing: 4) {
                HStack {
                    Text(account.primaryWindow.map { "\($0) remaining" } ?? "Remaining").font(.caption).foregroundStyle(Alena.textMuted)
                    Spacer()
                    Text("\(Int(pct.rounded()))%").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Alena.text)
                }
                Meter(value: pct / 100, color: pct < thresholds.primaryLaneMinPct ? Alena.red : (pct < 40 ? Alena.amber : Alena.green))
            }
        } else if let b = account.balanceUsd {
            HStack { Text("Balance").font(.caption).foregroundStyle(Alena.textMuted); Spacer()
                Text(AiFleetFormatting.usd(b)).font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(b < thresholds.deepseekMinUsd ? Alena.red : Alena.text) }
        } else if let c = account.creditsRemaining {
            HStack { Text("Credits").font(.caption).foregroundStyle(Alena.textMuted); Spacer()
                Text(AiFleetFormatting.credits(c)).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Alena.text) }
        } else {
            Text(account.detail ?? "Quota unavailable").font(.caption).foregroundStyle(Alena.textDim)
        }
    }

    private var sparkline: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(account.sparklineBars.enumerated()), id: \.offset) { _, v in
                RoundedRectangle(cornerRadius: 1).fill(Alena.cyan.opacity(v > 0 ? 0.85 : 0.25))
                    .frame(width: 5, height: max(2, 22 * v))
            }
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("7-day usage")
        .accessibilityIdentifier("alena.aifleet.sparkline.\(account.accountId)")
    }
}

/// Mobile re-auth card: device-code flow finished in Safari, collector completes login.
struct ReauthCard: View {
    @ObservedObject var store: MissionControlStore
    let session: AiReauthSession
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Re-auth \(store.aiFleet?.account(session.accountId)?.displayName ?? session.accountId)")
                    .font(.headline).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                Badge(text: session.statusLabel, color: session.isComplete ? Alena.green : Alena.amber)
            }
            if let i = session.instructions {
                Text(i).font(.footnote).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            if let u = session.verificationUrl, let url = URL(string: u) {
                Link(destination: url) { Label("Open in Safari", systemImage: "safari").font(.subheadline.weight(.semibold)) }
                    .accessibilityIdentifier("alena.aifleet.reauth.open")
            }
            if let code = session.userCode {
                HStack(spacing: 8) {
                    Text(code).font(.system(.title3, design: .monospaced).weight(.bold)).foregroundStyle(Alena.text)
                        .accessibilityIdentifier("alena.aifleet.reauth.code")
                    Spacer(minLength: 4)
                    Button(copied ? "Copied" : "Copy Code") {
                        #if canImport(UIKit)
                        UIPasteboard.general.string = code
                        #endif
                        copied = true
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("alena.aifleet.reauth.copy")
                }
            }
            Button { store.dismissReauth() } label: { Text("Done").frame(maxWidth: .infinity, minHeight: 36) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("alena.aifleet.reauth.done")
        }
        .alenaCard(tint: Alena.amber)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.aifleet.reauthSheet")
    }
}
#endif
