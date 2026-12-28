#if canImport(SwiftUI)
import SwiftUI

/// Compact horizontal pulse bar: regime badge + VIX / 10Y / DXY / sector ETF % pills (thinkorswim-style).
/// Macro gauges tint inversely (VIX up = red); sectors tint green when up.
struct MarketInternalsStripView: View {
    @EnvironmentObject private var store: MissionControlStore
    var compact: Bool = false

    private var internals: MarketInternalsResponse { store.marketInternals }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                regimeBadge
                InfoPopoverButton(topicID: "internals")
                if internals.items.isEmpty {
                    Text("Internals loading…").font(.caption).foregroundStyle(Alena.textDim).padding(.horizontal, 8)
                } else {
                    ForEach(internals.items) { item in
                        pill(item)
                        if item.label.uppercased() == "VIX" {
                            InfoPopoverButton(topicID: "vix")
                        }
                    }
                }
            }
            .padding(.horizontal, 2).padding(.vertical, 2)
        }
        .frame(minHeight: compact ? 34 : 40)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market-internals-strip")
        .task(id: store.isDemo) { await store.fetchMarketInternals() }
    }

    private var regimeColor: Color {
        switch internals.regime { case .riskOn: return Alena.green; case .mixed: return Alena.amber; case .riskOff: return Alena.red }
    }

    private var regimeBadge: some View {
        HStack(spacing: 5) {
            Circle().fill(regimeColor).frame(width: 7, height: 7)
            Text(internals.regime.rawValue).font(.system(size: 12, weight: .bold, design: .rounded))
        }
        .foregroundStyle(regimeColor)
        .padding(.horizontal, 10).frame(minHeight: compact ? 30 : 34)
        .background(Capsule().fill(regimeColor.opacity(0.16)))
        .overlay(Capsule().stroke(regimeColor.opacity(0.5), lineWidth: 1))
        .accessibilityIdentifier("market-internals-regime")
        .accessibilityLabel("Market regime \(internals.regime.rawValue)")
    }

    private func pill(_ i: MarketInternalItem) -> some View {
        let c: Color = i.isFavorable.map { $0 ? Alena.green : Alena.red } ?? Alena.textMuted
        return HStack(spacing: 5) {
            Text(i.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Alena.textMuted)
                .accessibilityHidden(true)
            if !compact, let p = i.price {
                Text(Fmt.price(p)).font(.system(size: 11, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                    .accessibilityHidden(true)
            }
            Text(Fmt.signedPct(i.changePct)).font(.system(size: 11, weight: .bold, design: .monospaced).monospacedDigit()).foregroundStyle(c)
                .accessibilityHidden(true)
        }
        .lineLimit(1)
        .padding(.horizontal, 9).frame(minHeight: compact ? 30 : 34)
        .background(Capsule().fill(Alena.cardRaised))
        .overlay(Capsule().stroke(c.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(i.label), \(Fmt.signedPct(i.changePct))")
        .accessibilityIdentifier("market-internals-\(i.label)")
    }
}
#endif
