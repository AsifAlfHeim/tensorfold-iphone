#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Options-implied daily 1σ expected-move tag: `±$X.XX (±Y.YY%)` with an honest source chip (ATM IV / VIX 1σ / Est. HV).
struct ExpectedMoveTag: View {
    let move: ExpectedMove
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.and.down").font(.caption2.weight(.bold))
            Text("Expected move · To close · \(move.label) · 1σ").font(.caption.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(move.source.tag).font(.system(size: 9, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 2)
                .background(Capsule().fill(Alena.violet.opacity(0.2))).fixedSize()
        }
        .foregroundStyle(Alena.violet)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Expected move \(move.label), source \(move.source.tag)")
        .accessibilityIdentifier("alena.chart.expectedMove")
    }
}

/// 1 / 2 / 4-up live chart grid with a synced crosshair across panes. Compact (closed Duo) caps at 2 stacked panes.
struct MultiChartSplitView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    /// Round 10: driven by MarketView's single chart-mode control.
    var count: SplitChartCount = .two
    @State private var selected: String?
    @State private var symbols: [String] = SplitChartLayout.defaultSymbols
    @State private var crosshair: Date?

    var body: some View {
        let grid = SplitChartLayout.grid(requested: count, posture: layout.posture)
        let shown = Array(symbols.prefix(grid.columns * grid.rows))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Split view · 1D · 5m", trailing: crosshair.map { "⌖ \($0.formatted(date: .omitted, time: .shortened))" })
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: grid.columns), spacing: 8) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, s in
                    SplitChartPane(symbol: s, crosshair: $crosshair, height: paneHeight(grid), isActive: selected == s) { new in symbols[i] = new }
                        .simultaneousGesture(TapGesture().onEnded { selected = s })
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.splitView")
    }

    private func paneHeight(_ g: (columns: Int, rows: Int)) -> CGFloat {
        switch layout.posture { case .compact: return 130; case .tabletop: return g.rows > 1 ? 110 : 150; default: return g.rows > 1 ? 140 : 180 }
    }
}

struct SplitChartPane: View {
    @EnvironmentObject private var store: MissionControlStore
    let symbol: String
    @Binding var crosshair: Date?
    let height: CGFloat
    var isActive: Bool = false
    let onPick: (String) -> Void

    var body: some View {
        let bars = store.bars(for: symbol, range: .oneDay)?.bars ?? []
        let bar = crosshair.flatMap { SplitChartLayout.nearest(bars, to: $0) } ?? bars.last
        let em = store.expectedMove(for: symbol, reference: bars.first?.open)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(["SPY", "QQQ", "IWM", "NVDA", "AAPL", "TSLA", "AMD"], id: \.self) { s in Button(s) { onPick(s) } }
                } label: {
                    Text(symbol).font(.caption.weight(.heavy)).foregroundStyle(Alena.cyan).frame(minHeight: 28)
                }
                .accessibilityIdentifier("alena.market.splitView.pick.\(symbol)")
                if let pct = MarketCopy.sessionPct(open: bars.first?.open, last: bars.last?.close) {
                    Text(pct).font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle((bars.last?.close ?? 0) >= (bars.first?.open ?? 0) ? Alena.green : Alena.red).lineLimit(1)
                        .accessibilityIdentifier("alena.market.splitView.pct.\(symbol)")
                }
                Spacer(minLength: 2)
                Text(bar.map { Fmt.price($0.close) } ?? "—").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Alena.text)
                    .lineLimit(1).accessibilityIdentifier("alena.market.splitView.readout.\(symbol)")
            }
            if let em { ExpectedMoveTag(move: em) }
            #if canImport(Charts)
            if bars.count > 1 {
                let lo = min(bars.map(\.low).min() ?? 0, em?.lower ?? .greatestFiniteMagnitude)
                let hi = max(bars.map(\.high).max() ?? 1, em?.upper ?? -.greatestFiniteMagnitude)
                let pad = max((hi - lo) * 0.05, 0.01)
                let color = (bars.last?.close ?? 0) >= (bars.first?.open ?? 0) ? Alena.green : Alena.red
                Chart {
                    ForEach(bars) { b in
                        LineMark(x: .value("Time", b.ts), y: .value("Price", b.close)).foregroundStyle(color).interpolationMethod(.monotone)
                    }
                    if let em {
                        RuleMark(y: .value("1σ high", em.upper)).foregroundStyle(Alena.violet.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        RuleMark(y: .value("1σ low", em.lower)).foregroundStyle(Alena.violet.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    if let b = bar, crosshair != nil {
                        RuleMark(x: .value("Crosshair", b.ts)).foregroundStyle(Alena.textMuted.opacity(0.8))
                        PointMark(x: .value("Time", b.ts), y: .value("Price", b.close)).foregroundStyle(Alena.text).symbolSize(24)
                    }
                }
                .chartYScale(domain: (lo - pad)...(hi + pad))
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .chartOverlay { proxy in
                    GeometryReader { g in
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { v in
                                    guard let plot = proxy.plotFrame else { return }
                                    let x = v.location.x - g[plot].origin.x
                                    if let d: Date = proxy.value(atX: x) { crosshair = d }
                                }
                                .onEnded { _ in crosshair = nil })
                    }
                }
                .frame(height: height)
            } else {
                ProgressView().tint(Alena.cyan).frame(maxWidth: .infinity, minHeight: height)
            }
            #endif
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isActive ? Alena.cyan : Color.clear, lineWidth: 1.5))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.splitView.pane.\(symbol)")
        .task(id: "\(symbol)|\(store.isDemo)") { _ = await store.loadMarketBars(symbol: symbol, range: .oneDay) }
    }
}
#endif
