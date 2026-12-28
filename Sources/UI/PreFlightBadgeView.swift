import SwiftUI

/// Compact 5-point guardrail badge (pass / warn / fail). Tap to expand all five checks.
struct PreFlightBadgeView: View {
    let report: PreFlightReport
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checklist").font(.caption2.weight(.bold))
                    Text("Pre-flight \(report.summary)").font(.caption2.weight(.bold)).lineLimit(1)
                    HStack(spacing: 2) { ForEach(report.checks) { c in Circle().fill(Self.color(c.status)).frame(width: 6, height: 6) } }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Self.color(report.overall))
                .padding(.horizontal, 8).frame(minHeight: 28)
                .background(Capsule().fill(Self.color(report.overall).opacity(0.14)))
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pre-flight \(report.passCount) of \(report.checks.count) checks pass")
            .accessibilityIdentifier("alena.preflight.badge")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(report.checks) { c in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: Self.icon(c.status)).font(.caption).foregroundStyle(Self.color(c.status))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.kind.title).font(.caption.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(2)
                                Text(c.detail).font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(2)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("alena.preflight.check.\(c.kind.rawValue)")
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Alena.cardRaised))
                .accessibilityIdentifier("alena.preflight.details")
            }
        }
    }

    static func color(_ s: PreFlightStatus) -> Color { s == .pass ? Alena.green : s == .warn ? Alena.amber : Alena.red }
    static func icon(_ s: PreFlightStatus) -> String {
        s == .pass ? "checkmark.circle.fill" : s == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"
    }
}

extension PreFlightReport {
    /// Builds the report for an open position from the live hub (risk limits + buying power) and the ET clock.
    static func forPosition(_ p: PositionMonitor, hub: PortfolioHub, now: Date = Date()) -> PreFlightReport {
        let equity = hub.account?.totalEquity ?? 0
        let bp = hub.account?.buyingPower ?? 0
        let risk = abs(p.entry - p.stop) * p.quantity * (p.isOption ? 100 : 1)
        return PreFlightEngine.evaluate(PreFlightInput(riskUsd: risk, accountEquity: equity, dayPnlUsd: -(hub.risk?.dailyDrawdownUSD ?? 0),
                                                       now: now, spreadPct: nil, dayTradesUsed: hub.risk?.dailyTradesCount ?? 0,
                                                       buyingPower: bp, costUsd: 0, dteDays: p.dte.map(Double.init) ?? (p.isOption ? 0 : nil)))
    }
}
