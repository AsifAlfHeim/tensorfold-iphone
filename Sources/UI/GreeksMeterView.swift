#if canImport(SwiftUI)
import SwiftUI

/// Live position Greeks + hourly theta meter ("theta for / against you").
struct GreeksMeterView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    let title: String
    let underlying: String
    let legs: [OptionLeg]
    var dteDays: Double? = nil
    /// Inside another card (payoff lab): skip the outer card chrome.
    var embedded = false

    private var snapshot: LiveGreeksSnapshot? {
        guard !legs.isEmpty, let spot = store.livePrice(underlying) else { return nil }
        let vix = store.livePrice("VIX")
        return OptionsPayoffEngine.computePositionGreeks(legs: legs, underlying: spot, ivFallback: OptionIV.resolve(vix: vix), dteDays: dteDays)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Live Greeks", trailing: "\(underlying) · \(AlenaUIFormat.humanize(title))")
                InfoPopoverButton(topicID: "greeks")
            }
            if let g = snapshot {
                QuoteAgeLabel(time: store.markTime(underlying))
                thetaMeter(g)
                // Round 10: clean 2x2 grid with explicit units (no cramped 4-across columns).
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    cell("Delta", String(format: "%+.1f", g.delta), "Δ$ per $1 move", "alena.greeks.delta")
                    cell("Gamma", String(format: "%+.3f", g.gamma), "Δ change per $1", "alena.greeks.gamma")
                    cell("Vega", Fmt.money(g.vega), "per 1 IV pt", "alena.greeks.vega")
                    cell("Theta", "\(Fmt.money(g.thetaPerDay))/day", "daily theta", "alena.greeks.thetaDay", thetaColor(g))
                }
                Text("IV \(String(format: "%.1f%%", g.ivUsed * 100)) · \(String(format: "%.1f", g.dteDays)) DTE · per position (x100)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("Greeks require a valid \(underlying) price and unexpired contracts.").font(.footnote).foregroundStyle(Alena.textDim)
            }
        }
        .modifier(OptionalCard(on: !embedded))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.greeks.meter")
    }

    /// Unified semantic color: green = theta FOR you, amber = theta AGAINST you, red = guardrail breached (severe theta burn / 0DTE late burn).
    private func thetaColor(_ g: LiveGreeksSnapshot) -> Color {
        switch g.thetaDirection {
        case .for: return Alena.green
        case .against:
            let breached = g.thetaPerHour <= -25 || (g.dteDays <= 0.15 && g.thetaPerHour < -5)
            return breached ? Alena.red : Alena.amber
        case .neutral: return Alena.textMuted
        }
    }

    private func thetaMeter(_ g: LiveGreeksSnapshot) -> some View {
        let c = thetaColor(g)
        let label: String = {
            if g.thetaDirection == .for { return "Theta working FOR you" }
            if g.thetaDirection == .against {
                return c == Alena.red ? "Theta guardrail breached" : "Theta working AGAINST you"
            }
            return "Theta neutral"
        }()
        // Scale: $25/hr fills the meter.
        let fill = min(1, max(0, abs(g.thetaPerHour) / 25))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(c)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("\(Fmt.money(g.thetaPerHour))/hr").font(.system(.title3, design: .monospaced).weight(.semibold).monospacedDigit())
                    .foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("alena.greeks.thetaHour")
            }
            Meter(value: fill, color: c)
            Text("-/hr = estimated session decay · -/day = daily theta").font(.caption2).foregroundStyle(Alena.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.greeks.theta.\(g.thetaDirection.rawValue)")
    }

    private func cell(_ k: String, _ v: String, _ unit: String, _ id: String, _ c: Color = Alena.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(unit).font(.caption2).foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8).background(RoundedRectangle(cornerRadius: 10).fill(Alena.cardRaised))
        .accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }
}
struct OptionalCard: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View { if on { content.alenaCard() } else { content } }
}
#endif
