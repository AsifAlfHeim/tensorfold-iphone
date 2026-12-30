import SwiftUI

/// Instant "what-if" underlying move: -5%...+5% slider plus ±0.5 / ±1 / ±2% presets, recalculating projected P&L and
/// the % impact on the position and on account equity. Delta-1 linear projection (options pass delta × 100).
struct WhatIfSliderView: View {
    let symbol: String
    let underlying: Double
    let quantity: Double
    var isLong: Bool = true
    var delta: Double = 1
    var multiplier: Double = 1
    var positionValue: Double? = nil
    let accountEquity: Double
    /// Optional exact repricer (options payoff); otherwise a linear delta × multiplier projection.
    var pnlAtPrice: ((Double) -> Double)? = nil
    @State private var move: Double = 0

    var body: some View {
        let r: WhatIfResult = {
            if let f = pnlAtPrice {
                return WhatIfEngine.project(movePct: move, underlying: underlying, basis: positionValue ?? 0, accountEquity: accountEquity, pnlAt: f)
            }
            return WhatIfEngine.project(movePct: move, underlying: underlying, quantity: quantity, isLong: isLong,
                                        positionValue: positionValue, delta: delta, multiplier: multiplier, accountEquity: accountEquity)
        }()
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("What-if \(symbol)").font(.caption.weight(.bold)).foregroundStyle(Alena.textMuted).textCase(.uppercase).lineLimit(1)
                Spacer(minLength: 4)
                Text(String(format: "%+.2f%% → %@", r.movePct, Fmt.price(r.projectedPrice)))
                    .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            }
            Slider(value: $move, in: WhatIfEngine.range, step: 0.1)
                .tint(pnlColor(r.pnlUsd))
                .accessibilityLabel("What-if move percent")
                .accessibilityValue(String(format: "%+.1f percent", move))
                .accessibilityIdentifier("alena.whatif.slider")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(WhatIfEngine.presets, id: \.self) { p in
                        Button { move = p } label: {
                            Text(String(format: "%+.1f%%", p)).font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(move == p ? Color.black : (p > 0 ? Alena.green : Alena.red))
                                .padding(.horizontal, 8).frame(minHeight: 30)
                                .background(Capsule().fill(move == p ? (p > 0 ? Alena.green : Alena.red) : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.whatif.preset.\(String(format: "%+.1f", p))")
                    }
                    Button { move = 0 } label: {
                        Text("Reset").font(.caption2.weight(.bold)).foregroundStyle(Alena.textMuted)
                            .padding(.horizontal, 8).frame(minHeight: 30).background(Capsule().fill(Alena.cardRaised))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.whatif.reset")
                }
            }
            HStack(spacing: 12) {
                stat("P&L", alenaMoney(r.pnlUsd), pnlColor(r.pnlUsd)).accessibilityIdentifier("alena.whatif.pnl")
                stat("Position", String(format: "%+.2f%%", r.positionPct), pnlColor(r.positionPct))
                stat("Account", String(format: "%+.2f%%", r.accountPct), pnlColor(r.accountPct))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised.opacity(0.6)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.whatif.card")
    }

    private func stat(_ k: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption2).foregroundStyle(Alena.textDim).textCase(.uppercase)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Disclosure row that expands a what-if slider + pre-flight badge on an open position card.
struct PositionWhatIfDisclosure: View {
    @EnvironmentObject private var store: MissionControlStore
    let position: PositionMonitor
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let report = PreFlightReport.forPosition(position, account: store.portfolio.account, risk: store.currentRisk) {
                    PreFlightBadgeView(report: report)
                } else {
                    Text("Pre-flight unavailable · risk unknown or unlimited").font(.caption).foregroundStyle(Alena.amber)
                }
                Spacer(minLength: 0)
                Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                    Label("What-if", systemImage: open ? "chevron.up" : "slider.horizontal.3").font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.cyan).frame(minHeight: 30)
                }
                .buttonStyle(.plain).accessibilityIdentifier("alena.whatif.expand.\(position.symbol)")
            }
            if open {
                if position.isOption, let u = store.livePrice(position.underlying ?? position.symbol) {
                    // Options: project on the underlying with an ATM-ish 0.5 delta × 100 multiplier.
                    WhatIfSliderView(symbol: position.underlying ?? position.symbol, underlying: u, quantity: position.quantity,
                                     isLong: position.side == .long, delta: 0.5, multiplier: 100,
                                     positionValue: abs(position.last * position.quantity * 100),
                                     accountEquity: store.portfolio.account?.totalEquity ?? 0)
                } else {
                    WhatIfSliderView(symbol: position.symbol, underlying: position.last, quantity: position.quantity, isLong: position.side == .long,
                                     accountEquity: store.portfolio.account?.totalEquity ?? 0)
                }
            }
        }
    }
}
