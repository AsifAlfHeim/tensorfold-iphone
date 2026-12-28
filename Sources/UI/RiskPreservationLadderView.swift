#if canImport(SwiftUI)
import SwiftUI

/// Daily guardrail bar (25% daily equity loss cap, trades today, buying power) + preservation ladder track
/// ($0 -> now -> $1,000 milestone -> $5,000 preservation milestone). Shows only real synced numbers.
struct RiskPreservationLadderView: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    let state: PreservationLadderState

    var body: some View {
        let s = state
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: "Preservation ladder", trailing: AlenaUIFormat.humanize(s.tier.name))
                InfoPopoverButton(topicID: "risk_preservation_ladder")
            }
            if layout.posture == .compact {
                VStack(alignment: .leading, spacing: 12) {
                    guardrails(s)
                    ladder(s)
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    guardrails(s).frame(maxWidth: .infinity, alignment: .leading)
                    ladder(s).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(s.rules, id: \.self) { r in
                    HStack(spacing: 4) {
                        Label(r, systemImage: "checkmark.shield").font(.caption).foregroundStyle(Alena.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        if r.contains(AlenaFormatting.closeoutTimeText) { InfoPopoverButton(topicID: "closeout") }
                    }
                }
            }
            .accessibilityIdentifier("alena.portfolio.ladder.rules")
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .alenaCard(tint: s.lossCapBreached ? Alena.red : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.ladder")
    }

    private func guardrails(_ s: PreservationLadderState) -> some View {
        let c = s.lossCapBreached ? Alena.red : (s.dailyLossUsedFraction >= 0.75 ? Alena.amber : Alena.green)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Daily guardrails").font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).accessibilityIdentifier("alena.portfolio.ladder.losscap")
            HStack {
                Text("Daily equity-loss limit \(Int(PreservationLadderState.dailyLossCapPct))%").font(.subheadline).foregroundStyle(Alena.textMuted)
                InfoPopoverButton(topicID: "daily_loss_cap")
                Spacer(minLength: 6)
                Text("\(PortfolioView.usd(s.dailyLossUsedUSD)) / \(PortfolioView.usd(s.dailyLossCapUSD))")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(LinearGradient(colors: [Alena.green, Alena.amber, Alena.red], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, g.size.width * s.dailyLossUsedFraction))
                    ForEach([0.5, 0.75], id: \.self) { m in
                        Rectangle().fill(Color.black.opacity(0.6)).frame(width: 2).offset(x: g.size.width * m)
                    }
                }
            }
            .frame(height: 10)
            Text("\(PortfolioView.usd(s.lossCapRemainingUSD)) distance to floor (vs day-start equity)").font(.caption2).foregroundStyle(Alena.textDim)
            HStack(spacing: 6) {
                Text("Trades").font(.subheadline).foregroundStyle(Alena.textMuted)
                InfoPopoverButton(topicID: "trade_limit")
                if s.noDailyTradeCap {
                    // Compact single-line badge: never one pill per trade (limit 20 blew the card past the screen edges).
                    Spacer(minLength: 4)
                    Text(TradeCountCopy.text(count: s.dailyTradesCount))
                        .font(.system(.caption, design: .monospaced).weight(.bold).monospacedDigit())
                        .foregroundStyle(Alena.cyan)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Alena.cyan.opacity(0.14)))
                        .accessibilityIdentifier("alena.portfolio.ladder.trades.badge")
                } else {
                    // Small caps (< 10) keep pills, capped at 9 and allowed to wrap.
                    ForEach(0..<min(9, max(0, s.dailyTradesLimit)), id: \.self) { i in
                        let used = i < s.dailyTradesCount
                        Capsule().fill(used ? (s.tradesExhausted ? Alena.red : Alena.cyan) : Color.clear)
                            .overlay(Capsule().stroke(used ? Color.clear : Alena.textDim, lineWidth: 1))
                            .frame(width: 18, height: 10)
                    }
                    Spacer(minLength: 4)
                    Text("\(s.dailyTradesCount)/\(s.dailyTradesLimit)").font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit())
                        .foregroundStyle(s.tradesExhausted ? Alena.red : Alena.text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).accessibilityIdentifier("alena.portfolio.ladder.trades")
            HStack {
                MetricRow(label: "Buying power", value: store.portfolio.account.map { PortfolioView.usd($0.buyingPower) } ?? "—", color: Alena.cyan)
                InfoPopoverButton(topicID: "risk_per_trade")
            }
            Text("No per-trade cap · \(store.portfolio.account?.openPositionsCount ?? 0) open position\((store.portfolio.account?.openPositionsCount ?? 0) == 1 ? "" : "s")")
                .font(.caption2).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
        }

    }

    private func ladder(_ s: PreservationLadderState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ladder track").font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).accessibilityIdentifier("alena.portfolio.ladder.track")
                Spacer(minLength: 6)
                Badge(text: AlenaUIFormat.humanize(s.tier.name), color: s.tier == .growth ? Alena.amber : (s.tier == .tenPercent ? Alena.cyan : Alena.green), filled: true)
            }
            // Track scaled 0...5,000 (clamped) with milestone ticks.
            GeometryReader { g in
                let w = g.size.width
                let x: (Double) -> CGFloat = { CGFloat(min(1, max(0, $0 / 5000))) * w }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 8)
                    Capsule().fill(LinearGradient(colors: [Alena.amber, Alena.cyan, Alena.green], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, x(s.equity)), height: 8)
                    ForEach(s.milestones.filter { !$0.isCurrent }) { m in
                        Circle().fill(m.reached ? Alena.green : Alena.cardRaised).overlay(Circle().stroke(Alena.textDim, lineWidth: 1))
                            .frame(width: 12, height: 12).offset(x: min(w - 12, max(0, x(m.value) - 6)))
                    }
                    Circle().fill(Alena.violet).frame(width: 16, height: 16).shadow(color: Alena.violet.opacity(0.6), radius: 4)
                        .offset(x: min(w - 16, max(0, x(s.equity) - 8)))
                }
                .frame(height: 16)
            }
            .frame(height: 16)
            HStack(alignment: .top) {
                ForEach(s.milestones) { m in
                    VStack(alignment: .center, spacing: 1) {
                        Text(m.isCurrent ? PortfolioView.usd(m.value) : m.label).font(.system(.caption2, design: .monospaced).weight(.bold))
                            .foregroundStyle(m.isCurrent ? Alena.violet : (m.reached ? Alena.green : Alena.textMuted)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(AlenaUIFormat.humanize(m.riskLabel)).font(.caption2).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.6)
                        if m.value > 0 { InfoPopoverButton(topicID: "risk_per_trade") }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let n = s.nextMilestone, let d = s.distanceToNext {
                MetricRow(label: "To \(PortfolioView.usd(n))", value: "\(PortfolioView.usd(d)) away", color: Alena.amber)
                Meter(value: s.progressToNext, color: Alena.cyan)
            } else {
                Text("Preservation milestone reached: protect the base.").font(.caption).foregroundStyle(Alena.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif
