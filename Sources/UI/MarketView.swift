import SwiftUI

struct MarketView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    private var symbols: [String] { store.snapshot.indicators.map(\.symbol) }
    private var selected: MarketIndicators? {
        store.snapshot.indicators.first { $0.symbol == layout.nav.symbol } ?? store.snapshot.indicators.first
    }

    var body: some View {
        TabScroll(tab: .market) {
            if !symbols.isEmpty {
                Picker("Symbol", selection: Binding(get: { selected?.symbol ?? "" }, set: { layout.nav.symbol = $0 })) {
                    ForEach(symbols, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented).id("picker")
            }
            if let i = selected {
                headerCard(i).id("header")
                AdaptiveGrid {
                    vwap(i); orb(i); ema(i); rvol(i); atr(i)
                }.id("indicators")
            } else {
                Text("No market data yet").foregroundStyle(Alena.textMuted).alenaCard().id("empty")
            }
            SectionTitle(text: "Positions", trailing: "read-only").id("positions-title")
            AdaptiveGrid {
                ForEach(store.snapshot.positions) { PositionCard(position: $0) }
            }.id("positions")
        }
    }

    private func headerCard(_ i: MarketIndicators) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(i.symbol).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                Text("as of \(i.asOf.shortClock)").font(.caption).foregroundStyle(Alena.textDim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(Fmt.price(i.price)).font(.system(size: 28, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.text)
                Badge(text: i.regime.label, color: regimeColor(i.regime))
            }
        }
        .alenaCard()
    }

    private func regimeColor(_ r: MarketRegime) -> Color {
        switch r { case .trendUp: return Alena.green; case .trendDown: return Alena.red; case .range: return Alena.cyan; case .volatile: return Alena.amber }
    }

    private func vwap(_ i: MarketIndicators) -> some View {
        indicator("VWAP", Fmt.price(i.vwap), i.aboveVWAP ? "Above" : "Below", i.aboveVWAP ? Alena.green : Alena.red)
    }
    private func orb(_ i: MarketIndicators) -> some View {
        let (t, c): (String, Color) = {
            switch i.openingRange { case .aboveRange: return ("Breakout up", Alena.green); case .belowRange: return ("Breakdown", Alena.red); case .insideRange: return ("Inside", Alena.amber) }
        }()
        return indicator("ORB", "\(Fmt.price(i.orbLow)) – \(Fmt.price(i.orbHigh))", t, c)
    }
    private func ema(_ i: MarketIndicators) -> some View {
        indicator("EMA 9 / 20", "\(Fmt.price(i.ema9)) / \(Fmt.price(i.ema20))", i.emaBullish ? "Bullish" : "Bearish", i.emaBullish ? Alena.green : Alena.red)
    }
    private func rvol(_ i: MarketIndicators) -> some View {
        indicator("RVOL", String(format: "%.2fx", i.rvol), i.rvolElevated ? "Elevated" : "Normal", i.rvolElevated ? Alena.amber : Alena.textMuted)
    }
    private func atr(_ i: MarketIndicators) -> some View {
        indicator("ATR", Fmt.price(i.atr), "\(Fmt.percent(i.atr / max(i.price, 1))) of price", Alena.cyan)
    }

    private func indicator(_ name: String, _ value: String, _ tag: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.caption.weight(.semibold)).textCase(.uppercase).tracking(1).foregroundStyle(Alena.textMuted)
            Text(value).font(.system(.title3, design: .monospaced).weight(.semibold)).foregroundStyle(Alena.text)
                .minimumScaleFactor(0.7).lineLimit(1)
            Badge(text: tag, color: color)
        }
        .alenaCard()
    }
}

struct PositionCard: View {
    let position: PositionMonitor

    var body: some View {
        let p = position
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(p.symbol).font(.headline).foregroundStyle(Alena.text)
                Badge(text: p.side.rawValue, color: p.side == .long ? Alena.green : Alena.red)
                Spacer()
                Text(Fmt.money(p.unrealizedPnL)).font(.system(.headline, design: .monospaced)).foregroundStyle(pnlColor(p.unrealizedPnL))
            }
            VStack(spacing: 4) {
                Meter(value: p.progress, color: p.progress > 0.5 ? Alena.green : (p.progress < 0.2 ? Alena.red : Alena.amber))
                HStack {
                    Text("Stop \(Fmt.price(p.stop))").foregroundStyle(Alena.red)
                    Spacer()
                    Text(Fmt.price(p.last)).foregroundStyle(Alena.text)
                    Spacer()
                    Text("Target \(Fmt.price(p.target))").foregroundStyle(Alena.green)
                }.font(.system(.caption, design: .monospaced))
            }
            MetricRow(label: "To target", value: Fmt.price(p.distanceToTarget) + (p.targetHit ? "  HIT" : ""))
            MetricRow(label: "To stop", value: Fmt.price(p.distanceToStop) + (p.stopHit ? "  HIT" : ""))
            MetricRow(label: "R multiple", value: String(format: "%+.2fR", p.rMultiple), color: pnlColor(p.rMultiple))
            Label("Monitor only", systemImage: "eye").font(.caption).foregroundStyle(Alena.textDim)
        }
        .alenaCard()
    }
}
