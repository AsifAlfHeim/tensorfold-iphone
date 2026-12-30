import SwiftUI

/// Milestone ladder ($254 → $500 → $1,000 → $2,500 → $5,000) with the current equity marker, a cashflow-aware
/// High-Water Mark badge, drawdown from HWM and the distance to the next rung.
struct GrowthMilestoneView: View {
    @EnvironmentObject private var store: MissionControlStore

    var body: some View {
        let equity = store.portfolio.account?.totalEquity ?? store.portfolioHistory.points.last?.totalEquity ?? 0
        let adj = store.cashflowAdjusted
        let ladder = MilestoneLadder(equity: equity, highWaterMark: adj.highWaterMarkUsd)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Growth milestones")
                if store.canAdjustHistory {
                    Text(ladder.isAtHighWaterMark ? "AT HWM" : "HWM \(Fmt.currency(ladder.highWaterMark, signed: false, cents: false))")
                        .font(.caption2.weight(.heavy)).foregroundStyle(ladder.isAtHighWaterMark ? Color.black : Alena.amber)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(ladder.isAtHighWaterMark ? Alena.green : Alena.amber.opacity(0.16)))
                        .fixedSize().accessibilityIdentifier("alena.milestones.hwm")
                }
            }
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Alena.cardRaised).frame(height: 8)
                    Capsule().fill(LinearGradient(colors: [Alena.cyan, Alena.green], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, w * ladder.ladderProgress), height: 8)
                    ForEach(Array(ladder.rungs.enumerated()), id: \.offset) { i, r in
                        Circle().fill(equity >= r ? Alena.green : Alena.card)
                            .overlay(Circle().strokeBorder(equity >= r ? Alena.green : Alena.textDim, lineWidth: 1.5))
                            .frame(width: 12, height: 12)
                            .offset(x: min(w - 12, max(0, w * CGFloat(i) / CGFloat(max(1, ladder.rungs.count - 1)) - 6)))
                    }
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10)).foregroundStyle(Alena.text)
                        .offset(x: min(w - 10, max(0, w * ladder.ladderProgress - 5)), y: -12)
                }
            }
            .frame(height: 24)
            HStack(spacing: 0) {
                ForEach(ladder.rungs, id: \.self) { r in
                    Text(Fmt.currency(r, signed: false, cents: false)).font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(equity >= r ? Alena.green : Alena.textDim).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 12) {
                MetricRow(label: "Equity", value: Fmt.currency(equity, signed: false, cents: true))
            }
            if store.canAdjustHistory {
            MetricRow(label: "Drawdown from HWM", value: String(format: "%.2f%%", ladder.drawdownFromHwmPct),
                      color: ladder.drawdownFromHwmPct < 0 ? Alena.red : Alena.green)
                .accessibilityIdentifier("alena.milestones.drawdown")
            }
            MetricRow(label: ladder.next.map { "To \(Fmt.currency($0, signed: false, cents: false))" } ?? "Ladder complete",
                      value: ladder.distanceToNext.map { Fmt.currency($0, signed: false, cents: true) } ?? "—", color: Alena.cyan)
                .accessibilityIdentifier("alena.milestones.next")
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.milestones.card")
    }
}
