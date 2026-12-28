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
                thetaMeter(g)
                let cols = layout.posture == .compact ? 2 : 4
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
                    cell("Delta", String(format: "%+.1f", g.delta), "alena.greeks.delta")
                    cell("Gamma", String(format: "%+.3f", g.gamma), "alena.greeks.gamma")
                    cell("Vega", Fmt.money(g.vega), "alena.greeks.vega")
                    cell("Theta / day", Fmt.money(g.thetaPerDay), "alena.greeks.thetaDay", thetaColor(g))
                }
                Text("IV \(String(format: "%.1f%%", g.ivUsed * 100)) · \(String(format: "%.1f", g.dteDays)) DTE · per position (x100)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("Waiting for a live \(underlying) price to compute Greeks.").font(.footnote).foregroundStyle(Alena.textDim)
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
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                Text("\(Fmt.money(g.thetaPerHour))/hr").font(.system(.title3, design: .monospaced).weight(.semibold).monospacedDigit())
                    .foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("alena.greeks.thetaHour")
            }
            Meter(value: fill, color: c)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.greeks.theta.\(g.thetaDirection.rawValue)")
    }

    private func cell(_ k: String, _ v: String, _ id: String, _ c: Color = Alena.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.6)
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
