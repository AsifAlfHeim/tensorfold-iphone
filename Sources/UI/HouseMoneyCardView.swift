#if canImport(SwiftUI)
import SwiftUI

/// House-Money Scale-Out tracker: trim N units at the target price to recover the full cost basis,
/// leaving the rest as risk-free runners. Read-only guidance: nothing here places an order.
struct HouseMoneyCardView: View {
    let symbol: String
    private let base: HouseMoneyScaleOut?
    private let runnerFallback: RunnerState?
    var title: String = "House-Money"
    @State private var trim: Int?

    struct RunnerState {
        let quantity: Int
        let avgEntry: Double
        let markPrice: Double?
        let isOption: Bool
        let scaledOut: Bool
        let initialCostRecovered: Bool
        let contractsTrimmed: Int?
        var multiplier: Double { isOption ? 100 : 1 }
        var totalCostBasis: Double { abs(avgEntry) * Double(max(1, quantity)) * multiplier }
    }

    init(symbol: String, base: HouseMoneyScaleOut, title: String = "House-Money") {
        self.symbol = symbol
        self.base = base
        self.runnerFallback = nil
        self.title = title
    }

    /// Supports 1-contract Risk-Free Runners or Partial Trims when `HouseMoneyScaleOut.init?` returns nil for qty == 1.
    init(symbol: String, runnerPosition p: PositionMonitor, title: String = "House-Money") {
        self.symbol = symbol
        self.base = nil
        self.runnerFallback = RunnerState(
            quantity: max(1, Int(abs(p.quantity))),
            avgEntry: p.isOption ? (p.netDebitCredit ?? p.entry) : p.entry,
            markPrice: p.lastIsLive ? p.last : nil,
            isOption: p.isOption,
            scaledOut: p.scaledOut ?? false,
            initialCostRecovered: p.initialCostRecovered ?? false,
            contractsTrimmed: p.contractsTrimmed
        )
        self.title = title
    }

    private var calc: HouseMoneyScaleOut? {
        guard let base else { return nil }
        return trim.map { base.withTrim($0) } ?? base
    }

    private var quantity: Int { calc?.quantity ?? runnerFallback?.quantity ?? 1 }
    private var isOption: Bool { calc?.isOption ?? runnerFallback?.isOption ?? false }
    private var avgEntry: Double { calc?.avgEntry ?? runnerFallback?.avgEntry ?? 0 }
    private var markPrice: Double? { calc?.markPrice ?? runnerFallback?.markPrice }
    private var scaledOut: Bool { calc?.scaledOut ?? runnerFallback?.scaledOut ?? false }
    private var initialCostRecovered: Bool { calc?.initialCostRecovered ?? runnerFallback?.initialCostRecovered ?? false }
    private var contractsTrimmed: Int? { calc?.contractsTrimmed ?? runnerFallback?.contractsTrimmed }
    private var totalCostBasis: Double { calc?.totalCostBasis ?? runnerFallback?.totalCostBasis ?? 0 }
    private var unit: String { isOption ? "contract" : "share" }
    private var unitPlural: String { quantity == 1 ? unit : "\(unit)s" }

    /// Strict Risk-Free Runner: requires verified cost recovery (`initialCostRecovered`).
    private var isVerifiedRiskFreeRunner: Bool { initialCostRecovered }
    /// Partial trim where original capital is still exposed.
    private var isPartialTrim: Bool { scaledOut && !initialCostRecovered }

    private var progressPct: Double {
        if isVerifiedRiskFreeRunner { return 1 }
        if let c = calc {
            guard let mark = c.markPrice else { return 0 }
            let entry = abs(c.avgEntry), target = c.trimTargetPrice
            guard target > entry else { return mark >= target ? 1 : 0 }
            return min(1, max(0, (mark - entry) / (target - entry)))
        }
        return isPartialTrim ? 0.5 : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: title, trailing: "\(symbol) · \(quantity) \(unitPlural)")
                InfoPopoverButton(topicID: "risk_house_money")
            }
            // Round 10: supporting subtitle so the card's job is clear at a glance.
            Text(isVerifiedRiskFreeRunner ? "Cost-basis recovery · remaining capital at risk: $0"
                 : "Cost-basis recovery · remaining capital at risk \(Fmt.money(max(0, totalCostBasis * (1 - progressPct))))")
                .font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("house-money-subtitle")
            if isVerifiedRiskFreeRunner || isPartialTrim {
                HStack(spacing: 6) {
                    if isVerifiedRiskFreeRunner { riskFreeBadge }
                    if isPartialTrim { partialTrimBadge }
                    Spacer(minLength: 0)
                }
            }
            if let c = calc, quantity >= 2 {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((contractsTrimmed ?? 0) > 0 ? "Proposed next trim \(c.trimQty) @" : "Proposed trim \(c.trimQty) @")
                            .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                        Text(Fmt.price(c.trimTargetPrice))
                            .font(.system(size: 26, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(c.targetReached ? Alena.green : Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                            .accessibilityIdentifier("house-money-target")
                    }
                    Spacer(minLength: 4)
                    Stepper(value: Binding(get: { c.trimQty }, set: { trim = HouseMoneyScaleOut.clampTrim($0, qty: c.quantity) }),
                            in: 1...max(1, c.quantity - 1)) {
                        Text("\(c.trimQty) / \(c.quantity)").font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit()).foregroundStyle(Alena.cyan)
                    }
                    .fixedSize()
                    .accessibilityIdentifier("house-money-trim-stepper")
                }
            } else {
                Text(isVerifiedRiskFreeRunner
                     ? "1 \(unit) runner remaining · initial cost basis recovered"
                     : "1 \(unit) remaining after partial trim · capital still at risk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isVerifiedRiskFreeRunner ? Alena.green : Alena.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("house-money-target")
            }
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Alena.cardRaised)
                        Capsule().fill(isVerifiedRiskFreeRunner || (calc?.targetReached ?? false) ? Alena.green : (isPartialTrim ? Alena.amber : Alena.cyan))
                            .frame(width: max(4, g.size.width * progressPct))
                    }
                }
                .frame(height: 8)
                .accessibilityIdentifier("house-money-progress")
                HStack {
                    Text("Cost-basis recovery \(Int((progressPct * 100).rounded()))%").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("Basis \(Fmt.money(totalCostBasis))").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                }
            }
            HStack(spacing: 0) {
                stat("Entry", Fmt.price(abs(avgEntry)), Alena.text)
                stat("Mark", Fmt.price(markPrice), markPrice.map { pnlColor($0 - abs(avgEntry)) } ?? Alena.textDim)
                stat("Runners", "\(calc?.remainingRunners ?? quantity)", Alena.violet)
                if let t = contractsTrimmed, t > 0 { stat("Executed trim", "\(t)", Alena.amber) }
            }
        }
        .alenaCard(tint: isVerifiedRiskFreeRunner ? Alena.green : (isPartialTrim ? Alena.amber : nil))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("house-money-tracker")
    }

    private var riskFreeBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.shield.fill")
            Text("Risk-Free Runner")
        }
        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.black)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Color(red: 0.063, green: 0.725, blue: 0.506)))  // emerald #10B981
        .fixedSize()
        .accessibilityIdentifier("house-money-risk-free-badge")
    }

    private var partialTrimBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "scissors")
            Text("Partial Trim")
        }
        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.black)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Alena.amber))
        .fixedSize()
        .accessibilityIdentifier("house-money-partial-trim-badge")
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
