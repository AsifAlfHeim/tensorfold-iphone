#if canImport(SwiftUI)
import SwiftUI

/// House-Money Scale-Out tracker: trim N units at the target price to recover the full cost basis,
/// leaving the rest as risk-free runners. Read-only guidance: nothing here places an order.
struct HouseMoneyCardView: View {
    let symbol: String
    let base: HouseMoneyScaleOut
    var title: String = "House-Money Scale-Out"
    @State private var trim: Int?

    private var calc: HouseMoneyScaleOut { trim.map { base.withTrim($0) } ?? base }
    private var unit: String { base.isOption ? "contract" : "share" }

    var body: some View {
        let c = calc
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionTitle(text: title, trailing: "\(symbol) · \(c.quantity) \(unit)s")
                if c.isRiskFreeRunner { riskFreeBadge }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trim \(c.trimQty) @").font(.caption).foregroundStyle(Alena.textDim)
                    Text(Fmt.price(c.trimTargetPrice))
                        .font(.system(size: 26, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(c.targetReached ? Alena.green : Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityIdentifier("house-money-target")
                }
                Spacer(minLength: 4)
                Stepper(value: Binding(get: { calc.trimQty }, set: { trim = HouseMoneyScaleOut.clampTrim($0, qty: base.quantity) }),
                        in: 1...max(1, base.quantity - 1)) {
                    Text("\(c.trimQty) / \(c.quantity)").font(.system(.subheadline, design: .monospaced).weight(.bold)).foregroundStyle(Alena.cyan)
                }
                .fixedSize()
                .accessibilityIdentifier("house-money-trim-stepper")
            }
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Alena.cardRaised)
                        Capsule().fill(c.isRiskFreeRunner || c.targetReached ? Alena.green : Alena.cyan)
                            .frame(width: max(4, g.size.width * c.progressPct))
                    }
                }
                .frame(height: 8)
                .accessibilityIdentifier("house-money-progress")
                HStack {
                    Text("Cost-basis recovery \(Int((c.progressPct * 100).rounded()))%").font(.caption2).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("Basis \(Fmt.money(c.totalCostBasis))").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                }
            }
            HStack(spacing: 0) {
                stat("Entry", Fmt.price(abs(c.avgEntry)), Alena.text)
                stat("Mark", Fmt.price(c.markPrice), c.markPrice.map { pnlColor($0 - abs(c.avgEntry)) } ?? Alena.textDim)
                stat("Runners", "\(c.remainingRunners)", Alena.violet)
                if let t = c.contractsTrimmed, t > 0 { stat("Trimmed", "\(t)", Alena.amber) }
            }
        }
        .alenaCard(tint: c.isRiskFreeRunner ? Alena.green : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("house-money-tracker")
    }

    private var riskFreeBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.shield.fill")
            Text("Risk-Free Runner")
        }
        .font(.system(size: 11, weight: .bold, design: .rounded))
        .foregroundStyle(Color.black)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Color(red: 0.063, green: 0.725, blue: 0.506)))  // emerald #10B981
        .fixedSize()
        .accessibilityIdentifier("house-money-risk-free-badge")
    }

    private func stat(_ k: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(v).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
