#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Overlay toggles for the interactive market chart.
enum ChartOverlay: String, CaseIterable, Identifiable {
    case vwap = "VWAP", ema9 = "EMA 9", ema20 = "EMA 20", orb = "ORB", levels = "S/R", position = "Position"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .vwap: return Alena.violet; case .ema9: return Alena.amber; case .ema20: return Alena.cyan
        case .orb: return Alena.cyan; case .levels: return Alena.textMuted; case .position: return Alena.text
        }
    }
}

/// Robinhood-style line chart with thinkorswim overlays, scrub readout, range pills and a Volume / RSI sub-pane.
struct MarketChartView: View {
    @EnvironmentObject private var store: MissionControlStore
    let symbol: String
    var compact: Bool = false
    @State private var range: ChartRange = .oneDay
    /// Round 10: uncluttered default (Price + VWAP + active position Entry/Stop/Target). ORB / EMAs / S/R sit behind Layers.
    @State private var overlays: Set<ChartOverlay> = [.vwap, .position]
    @State private var showLayers = false
    @State private var showSubPane = true
    @State private var scrubbed: MarketBar?
    /// Round 7: true once a load for the current symbol/range has failed (shows Retry instead of an endless spinner).
    @State private var loadFailed = false
    @State private var haptics = HapticScrubController()
    @State private var showMarkers = true
    @State private var selectedMarker: TradeReplayMarker?
    /// Explicit replay markers (e.g. a calendar day drill-down); nil = derive from portfolio trades.
    var replayMarkers: [TradeReplayMarker]? = nil

    /// Entry / trim / exit markers on the 5m (1D) tape only.
    private var markers: [TradeReplayMarker] {
        guard range == .oneDay else { return [] }
        if let replayMarkers { return replayMarkers }
        let live = TradeReplayMarker.markers(for: store.portfolio.trades, symbol: symbol)
        if store.isDemo && symbol.uppercased() == "SPY" { return DemoMissionControlService.demoReplayMarkers() }
        return live
    }

    private var data: MarketBarsResponse? { store.bars(for: symbol, range: range) }
    /// Round 9: daily 1σ cone (SPY/QQQ only) anchored on the session open of the 1D tape.
    private var expectedMove: ExpectedMove? {
        store.expectedMove(for: symbol, reference: store.bars(for: symbol, range: .oneDay)?.bars.first?.open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            readout
            if let d = data, let optPos = optionScalePosition(d) {
                optionPositionPills(optPos)
            }
            // Keep replay chips above the plot so they stay on screen in the folded Duo viewport.
            if range == .oneDay { TradeMarkerStrip(markers: markers, show: $showMarkers, selected: $selectedMarker) }
            if let em = expectedMove { ExpectedMoveTag(move: em) }
            chartArea
            HStack(spacing: 8) {
                rangePills
                Button { withAnimation(.easeInOut(duration: 0.15)) { showLayers.toggle() } } label: {
                    Label("Layers", systemImage: "square.3.layers.3d").font(.caption.weight(.semibold))
                        .foregroundStyle(showLayers ? Color.black : Alena.text)
                        .padding(.horizontal, 10).frame(minHeight: 32)
                        .background(Capsule().fill(showLayers ? Alena.cyan : Alena.cardRaised))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .accessibilityLabel("Chart layers, \(overlays.count) on")
                .accessibilityIdentifier("alena.market.layers")
            }
            if showLayers { overlayChips }
            if let d = data { statStrip(d) }
            PriceAlertsSection(symbol: symbol, levels: alertLevels, current: data?.bars.last?.close)
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.chart")
        .task(id: "\(symbol)|\(range.rawValue)|\(store.isDemo)|\(store.lastSuccessAt?.timeIntervalSince1970 ?? 0)") {
            let ok = await store.loadMarketBars(symbol: symbol, range: range)
            loadFailed = !ok && data == nil
        }
    }

    /// True when `price` is on the same scale as the underlying stock bars (±15%), filtering out option premiums (e.g. $1.40 on $600 SPY).
    private func isUnderlyingScale(_ price: Double, barLo: Double, barHi: Double) -> Bool {
        guard price.isFinite, price > 0, barLo > 0, barHi >= barLo else { return false }
        return price >= barLo * 0.85 && price <= barHi * 1.15
    }

    /// Returns the position overlay when its prices are option-premium scale (off the underlying stock Y-axis).
    private func optionScalePosition(_ d: MarketBarsResponse) -> MarketBarPositionOverlay? {
        guard let p = d.overlays.position, !d.bars.isEmpty else { return nil }
        let barLo = d.bars.map(\.low).min() ?? 0
        let barHi = d.bars.map(\.high).max() ?? 0
        let onScale = isUnderlyingScale(p.entry, barLo: barLo, barHi: barHi)
            && isUnderlyingScale(p.stop, barLo: barLo, barHi: barHi)
            && isUnderlyingScale(p.target, barLo: barLo, barHi: barHi)
        return onScale ? nil : p
    }

    private func optionPositionPills(_ p: MarketBarPositionOverlay) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Badge(text: AlenaUIFormat.humanize(p.strategyName ?? "Option levels"), color: Alena.violet)
                optionLevelPill("Entry", Fmt.price(p.entry), Alena.text)
                optionLevelPill("Stop", Fmt.price(p.stop), Alena.red)
                optionLevelPill("Target", Fmt.price(p.target), Alena.green)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.chart.optionLevels")
    }

    private func optionLevelPill(_ k: String, _ v: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(v).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Alena.cardRaised))
    }

    /// Quick-tap alert levels from the live overlays.
    private var alertLevels: [AlertLevel] {
        let o = data?.overlays
        return [AlertLevel(label: "VWAP", price: data?.bars.last?.vwap), AlertLevel(label: "ORB High", price: o?.orbHigh),
                AlertLevel(label: "ORB Low", price: o?.orbLow), AlertLevel(label: "Support", price: o?.support.first),
                AlertLevel(label: "Resistance", price: o?.resistance.first)]
    }

    /// Active alerts close enough to the visible range to draw (±4%).
    private func chartAlerts(_ d: MarketBarsResponse) -> [PriceAlert] {
        let lo = d.bars.map(\.low).min() ?? 0, hi = d.bars.map(\.high).max() ?? 0
        return store.priceAlerts(for: symbol).filter { $0.active && $0.targetPrice >= lo * 0.96 && $0.targetPrice <= hi * 1.04 }
    }

    // MARK: Readout

    private var readout: some View {
        let d = data
        let bar = scrubbed ?? d?.bars.last
        let base: Double? = {
            if range == .oneDay, let px = d?.stats.price, let ch = d?.stats.dayChange {
                let prev = px - ch
                if prev > 0 { return prev }
            }
            return d?.bars.first?.open
        }()
        let delta: Double? = (bar != nil && base != nil) ? (bar!.close - base!) : nil
        let pct: Double? = (delta != nil && (base ?? 0) > 0) ? (delta! / base! * 100) : nil
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.price(bar?.close)).font(.system(size: compact ? 24 : 30, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                if let delta, let pct {
                    Text("\(Fmt.signedPrice(delta)) (\(Fmt.signedPct(pct)))").font(.system(.subheadline, design: .monospaced).monospacedDigit())
                        .foregroundStyle(pnlColor(delta)).lineLimit(1).minimumScaleFactor(0.6)
                } else {
                    Text("—").font(.system(.subheadline, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Alena.textDim)
                }
                Spacer(minLength: 0)
            }
            if let b = bar {
                let quote = d?.stats.price
                if scrubbed == nil, MarketCopy.needsDualPriceLabels(quote: quote, lastClose: b.close), let q = quote {
                    Text("Last candle close \(Fmt.price(b.close)) · \(AlenaUIFormat.etTime(b.ts))  ·  Last quote \(Fmt.price(q))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("alena.market.chart.priceLabels")
                } else {
                    Text(scrubbed == nil ? "Last candle close · \(AlenaUIFormat.etTime(b.ts))" : AlenaUIFormat.etTime(b.ts))
                        .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                }
                if scrubbed != nil {
                    Text("O \(Fmt.price(b.open))  H \(Fmt.price(b.high))  L \(Fmt.price(b.low))  C \(Fmt.price(b.close))")
                        .font(.system(.caption2, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.6)
                }
                Text("VWAP \(Fmt.price(b.vwap))  EMA9 \(Fmt.price(b.ema9))  EMA20 \(Fmt.price(b.ema20))  RSI \(Fmt.number(b.rsi14))")
                    .font(.system(.caption2, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("alena.market.chart.readout")
            }
        }
    }

    // MARK: Chart

    @ViewBuilder private var chartArea: some View {
        if let d = data, !d.bars.isEmpty {
            #if canImport(Charts)
            VStack(spacing: 4) {
                priceChart(d).frame(height: compact ? 170 : 230)
                if !d.sessionBands.isEmpty { sessionLegend(d) }
                if showSubPane { subPane(d).padding(.top, 6) }
            }
            #else
            Text("Charts unavailable").foregroundStyle(Alena.textDim)
            #endif
        } else if loadFailed {
            VStack(spacing: 8) {
                Image(systemName: "chart.line.downtrend.xyaxis").font(.title2).foregroundStyle(Alena.textDim)
                Text("\(symbol.uppercased()) chart unavailable right now").font(.footnote.weight(.semibold)).foregroundStyle(Alena.textMuted)
                    .lineLimit(2).multilineTextAlignment(.center)
                Button {
                    loadFailed = false
                    Task { let ok = await store.loadMarketBars(symbol: symbol, range: range); loadFailed = !ok && data == nil }
                } label: {
                    Text("Retry").font(.subheadline.weight(.bold)).foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(minHeight: 36).background(Capsule().fill(Alena.cyan))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.market.chart.retry")
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 170 : 230)
        } else {
            ZStack { ProgressView().tint(Alena.cyan) }.frame(maxWidth: .infinity, minHeight: compact ? 170 : 230)
        }
    }

    /// Compact PRE · RTH · AH · OVN swatch legend; wraps via flow layout so it never overflows 466pt Duo closed.
    private func sessionLegend(_ d: MarketBarsResponse) -> some View {
        let present = Set(d.bars.map(\.resolvedSession))
        let items: [(String, MarketSession)] = [("PRE", .pre), ("RTH", .regular), ("AH", .post), ("OVN", .overnight)]
        return AlenaFlowLayout(spacing: 10) {
            ForEach(items.filter { present.contains($0.1) }, id: \.0) { label, s in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(s == .regular ? Alena.hairline : Self.sessionColor(s).opacity(0.35))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(s == .regular ? Alena.textDim : Self.sessionColor(s), lineWidth: 0.5))
                        .frame(width: 10, height: 8)
                    Text(label).font(.system(size: 9, weight: .heavy, design: .rounded)).tracking(0.6)
                        .foregroundStyle(s == .regular ? Alena.textMuted : Self.sessionColor(s)).lineLimit(1).fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Session legend")
        .accessibilityIdentifier("alena.market.chart.legend")
    }

    #if canImport(Charts)
    static func markerSymbol(_ k: TradeMarkerKind) -> BasicChartSymbolShape {
        switch k { case .entry: return .triangle; case .trim: return .diamond; case .exit: return .square }
    }

    /// Markers that fall inside the loaded 5m window AND are on the underlying stock price scale.
    private func visibleMarkers(_ d: MarketBarsResponse) -> [TradeReplayMarker] {
        guard let f = d.bars.first?.ts, let l = d.bars.last?.ts else { return [] }
        let barLo = d.bars.map(\.low).min() ?? 0, barHi = d.bars.map(\.high).max() ?? 1
        return markers.filter {
            $0.timestamp >= f.addingTimeInterval(-300)
                && $0.timestamp <= l.addingTimeInterval(300)
                && isUnderlyingScale($0.price, barLo: barLo, barHi: barHi)
        }
    }

    private func yDomain(_ d: MarketBarsResponse) -> ClosedRange<Double> {
        let barLo = d.bars.map(\.low).min() ?? 0, barHi = d.bars.map(\.high).max() ?? 1
        var lo = barLo, hi = barHi
        if showMarkers {
            for m in visibleMarkers(d) where isUnderlyingScale(m.price, barLo: barLo, barHi: barHi) {
                lo = min(lo, m.price); hi = max(hi, m.price)
            }
        }
        if overlays.contains(.position), let p = d.overlays.position {
            if isUnderlyingScale(p.entry, barLo: barLo, barHi: barHi) { lo = min(lo, p.entry); hi = max(hi, p.entry) }
            if isUnderlyingScale(p.stop, barLo: barLo, barHi: barHi) { lo = min(lo, p.stop); hi = max(hi, p.stop) }
            if isUnderlyingScale(p.target, barLo: barLo, barHi: barHi) { lo = min(lo, p.target); hi = max(hi, p.target) }
        }
        for a in chartAlerts(d) where isUnderlyingScale(a.targetPrice, barLo: barLo, barHi: barHi) {
            lo = min(lo, a.targetPrice); hi = max(hi, a.targetPrice)
        }
        if range == .oneDay, let em = expectedMove, em.lower > barLo * 0.95, em.upper < barHi * 1.05 {
            lo = min(lo, em.lower); hi = max(hi, em.upper)
        }
        let pad = max((hi - lo) * 0.06, 0.01)
        return (lo - pad)...(hi + pad)
    }

    private func priceChart(_ d: MarketBarsResponse) -> some View {
        let up = d.rangeChange >= 0
        let line = up ? Alena.green : Alena.red
        let dom = yDomain(d)
        let barLo = d.bars.map(\.low).min() ?? 0, barHi = d.bars.map(\.high).max() ?? 1
        return Chart {
            // Round 6: extended-hours / overnight session bands, distinct from regular hours.
            ForEach(d.sessionBands) { band in
                RectangleMark(xStart: .value("Session start", band.start), xEnd: .value("Session end", band.end),
                              yStart: .value("Lo", dom.lowerBound), yEnd: .value("Hi", dom.upperBound))
                    .foregroundStyle(Self.sessionColor(band.session).opacity(0.10))
                    .annotation(position: .overlay, alignment: .topLeading, spacing: 2) {
                        if let t = band.session.chartTag {
                            Text(t).font(.system(size: 9, weight: .heavy, design: .rounded)).tracking(0.8)
                                .foregroundStyle(Self.sessionColor(band.session)).padding(.leading, 3).padding(.top, 2)
                                .accessibilityIdentifier("alena.market.chart.session.\(band.session.rawValue)")
                        }
                    }
            }
            ForEach(d.flatDeadlines, id: \.self) { t in
                RuleMark(x: .value("Flat \(ExchangeSession(t).cutoff)", t))
                    .foregroundStyle(Alena.amber.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .center, spacing: 0) {
                        Text(ExchangeSession(t).shortTime).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(Alena.amber)
                    }
            }
            if overlays.contains(.orb), let h = d.overlays.orbHigh, let l = d.overlays.orbLow, let f = d.bars.first, let e = d.bars.last {
                RectangleMark(xStart: .value("Start", f.ts), xEnd: .value("End", e.ts), yStart: .value("ORB low", l), yEnd: .value("ORB high", h))
                    .foregroundStyle(Alena.cyan.opacity(0.08))
                RuleMark(y: .value("ORB High", h)).foregroundStyle(Alena.cyan.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) { tag("ORB H \(Fmt.price(h))", Alena.cyan) }
                RuleMark(y: .value("ORB Low", l)).foregroundStyle(Alena.cyan.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .bottom, alignment: .trailing) { tag("ORB L \(Fmt.price(l))", Alena.cyan) }
            }
            if range == .oneDay, let em = expectedMove, em.upper <= dom.upperBound + (dom.upperBound - dom.lowerBound), em.lower >= dom.lowerBound - (dom.upperBound - dom.lowerBound) {
                RuleMark(y: .value("1σ high", em.upper)).foregroundStyle(Alena.violet.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                    .annotation(position: .top, alignment: .leading) { tag("+1σ \(Fmt.price(em.upper))", Alena.violet) }
                RuleMark(y: .value("1σ low", em.lower)).foregroundStyle(Alena.violet.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                    .annotation(position: .bottom, alignment: .leading) { tag("-1σ \(Fmt.price(em.lower))", Alena.violet) }
            }
            ForEach(d.bars) { b in
                AreaMark(x: .value("Time", b.ts), yStart: .value("Base", dom.lowerBound), yEnd: .value("Close", b.close))
                    .foregroundStyle(LinearGradient(colors: [line.opacity(0.25), line.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", b.ts), y: .value("Price", b.close), series: .value("S", "Price"))
                    .foregroundStyle(line).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
                if overlays.contains(.vwap), let v = b.vwap {
                    LineMark(x: .value("Time", b.ts), y: .value("VWAP", v), series: .value("S", "VWAP"))
                        .foregroundStyle(ChartOverlay.vwap.color).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
                if overlays.contains(.ema9), let v = b.ema9 {
                    LineMark(x: .value("Time", b.ts), y: .value("EMA9", v), series: .value("S", "EMA9"))
                        .foregroundStyle(ChartOverlay.ema9.color).lineStyle(StrokeStyle(lineWidth: 1.2))
                }
                if overlays.contains(.ema20), let v = b.ema20 {
                    LineMark(x: .value("Time", b.ts), y: .value("EMA20", v), series: .value("S", "EMA20"))
                        .foregroundStyle(ChartOverlay.ema20.color).lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }
            if overlays.contains(.levels) {
                ForEach(Array(d.overlays.support.enumerated()), id: \.offset) { _, s in
                    RuleMark(y: .value("Support", s)).foregroundStyle(Alena.green.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                }
                ForEach(Array(d.overlays.resistance.enumerated()), id: \.offset) { _, r in
                    RuleMark(y: .value("Resistance", r)).foregroundStyle(Alena.red.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                }
            }
            if overlays.contains(.position), let p = d.overlays.position,
               isUnderlyingScale(p.entry, barLo: barLo, barHi: barHi) {
                RuleMark(y: .value("Entry", p.entry)).foregroundStyle(Alena.text.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                    .annotation(position: .top, alignment: .leading) { tag("Entry \(Fmt.price(p.entry))", Alena.text) }
                if isUnderlyingScale(p.target, barLo: barLo, barHi: barHi) {
                    RuleMark(y: .value("Target", p.target)).foregroundStyle(Alena.green).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                        .annotation(position: .top, alignment: .leading) { tag("Target \(Fmt.price(p.target))", Alena.green) }
                }
                if isUnderlyingScale(p.stop, barLo: barLo, barHi: barHi) {
                    RuleMark(y: .value("Stop", p.stop)).foregroundStyle(Alena.red).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                        .annotation(position: .bottom, alignment: .leading) { tag("Stop \(Fmt.price(p.stop))", Alena.red) }
                }
            }
            ForEach(chartAlerts(d)) { a in
                RuleMark(y: .value("Alert", a.targetPrice)).foregroundStyle(Alena.amber).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
                    .annotation(position: .top, alignment: .trailing) { tag("Alert · \(a.label ?? "Level") \(Fmt.price(a.targetPrice))", Alena.amber) }
            }
            if showMarkers {
                ForEach(visibleMarkers(d)) { m in
                    PointMark(x: .value("Time", m.timestamp), y: .value("Fill", m.price))
                        .foregroundStyle(m.kind.color).symbolSize(selectedMarker?.id == m.id ? 140 : 80)
                        .symbol(Self.markerSymbol(m.kind))
                        .annotation(position: m.kind == .entry ? .bottom : .top) {
                            if selectedMarker?.id == m.id { tag("\(m.label) \(Fmt.price(m.price))\(m.pnl.map { " · " + Fmt.money($0) } ?? "")", m.kind.color) }
                        }
                }
            }
            if let s = scrubbed {
                RuleMark(x: .value("Scrub", s.ts)).foregroundStyle(Alena.textMuted).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Scrub", s.ts), y: .value("Price", s.close)).foregroundStyle(line).symbolSize(60)
            }
        }
        .chartYScale(domain: dom)
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Alena.hairline); AxisValueLabel().foregroundStyle(Alena.textDim) } }
        .chartOverlay { proxy in scrubLayer(proxy, d) }
        .accessibilityIdentifier("alena.market.chart.price")
    }

    static func sessionColor(_ s: MarketSession) -> Color {
        switch s { case .pre: return Alena.cyan; case .post: return Alena.amber; case .overnight: return Alena.violet; default: return Alena.textDim }
    }

    /// Round 6: volume and RSI live in two separate panes below the price chart (no shared y-space).
    private func subPane(_ d: MarketBarsResponse) -> some View {
        VStack(spacing: 6) {
            volumePane(d).frame(height: 56)
            rsiPane(d).frame(height: 56)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.chart.subpane")
    }

    private func volumePane(_ d: MarketBarsResponse) -> some View {
        let maxVol = d.bars.map(\.volume).max() ?? 1
        return Chart {
            ForEach(d.bars) { b in
                BarMark(x: .value("Time", b.ts), y: .value("Volume", b.volume / max(maxVol, 1) * 100))
                    .foregroundStyle((b.change >= 0 ? Alena.green : Alena.red).opacity(b.resolvedSession.isExtended ? 0.2 : 0.4))
            }
            if let s = scrubbed { RuleMark(x: .value("Scrub", s.ts)).foregroundStyle(Alena.textMuted) }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .overlay(alignment: .topLeading) { Text("Volume").font(.caption2).foregroundStyle(Alena.textDim).padding(.leading, 2) }
        .chartOverlay { proxy in scrubLayer(proxy, d) }
        .accessibilityIdentifier("alena.market.chart.volume")
    }

    private func rsiPane(_ d: MarketBarsResponse) -> some View {
        Chart {
            ForEach(d.bars) { b in
                if let r = b.rsi14 {
                    LineMark(x: .value("Time", b.ts), y: .value("RSI", r), series: .value("S", "RSI"))
                        .foregroundStyle(Alena.violet).lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }
            RuleMark(y: .value("70", 70)).foregroundStyle(Alena.red.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            RuleMark(y: .value("30", 30)).foregroundStyle(Alena.green.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            if let s = scrubbed { RuleMark(x: .value("Scrub", s.ts)).foregroundStyle(Alena.textMuted) }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .trailing, values: [30, 70]) { _ in AxisValueLabel().foregroundStyle(Alena.textDim) } }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                Text("RSI (14)").font(.caption2).foregroundStyle(Alena.textDim)
                InfoPopoverButton(topicID: "rsi")
            }
            .padding(.leading, 2)
        }
        .chartOverlay { proxy in scrubLayer(proxy, d) }
        .accessibilityIdentifier("alena.market.chart.rsi")
    }

    private func scrubLayer(_ proxy: ChartProxy, _ d: MarketBarsResponse) -> some View {
        GeometryReader { geo in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        // Vertical drags belong to the tab scroll view so content below the chart stays reachable.
                        guard abs(v.translation.width) >= abs(v.translation.height) else { return }
                        if let frame = proxy.plotFrame {
                            let origin = geo[frame].origin
                            if let date: Date = proxy.value(atX: v.location.x - origin.x) {
                                let b = d.bar(nearest: date)
                                scrubbed = b
                                if let b { haptics.tick(b.ts) }   // Round 7: rate-limited (45ms) selection tick
                            }
                        }
                    }
                    .onEnded { _ in scrubbed = nil; haptics.end() })
        }
    }
    #endif

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(.caption2, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
            .padding(.horizontal, 4).background(Alena.bg.opacity(0.7))
    }

    // MARK: Controls

    private var rangePills: some View {
        let activeColor: Color = {
            guard let d = data, !d.bars.isEmpty else { return Alena.cyan }
            return d.rangeChange >= 0 ? Alena.green : Alena.red
        }()
        return HStack(spacing: 6) {
            ForEach(ChartRange.allCases) { r in
                Button { range = r; scrubbed = nil; loadFailed = false } label: {
                    Text(r.label).font(.subheadline.weight(.bold)).frame(minWidth: 44, minHeight: 36)
                        .foregroundStyle(range == r ? Color.black : Alena.textMuted)
                        .background(Capsule().fill(range == r ? activeColor : Color.clear))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(range == r ? .isSelected : [])
                .accessibilityIdentifier("alena.market.range.\(r.rawValue)")
            }
            Spacer(minLength: 0)
            Button { showSubPane.toggle() } label: {
                Image(systemName: showSubPane ? "chart.bar.fill" : "chart.bar").frame(width: 44, height: 44).foregroundStyle(Alena.cyan)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Toggle Volume and RSI")
            .accessibilityIdentifier("alena.market.subpane.toggle")
        }
    }

    private var overlayChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ChartOverlay.allCases) { o in
                    let on = overlays.contains(o)
                    Button { if on { overlays.remove(o) } else { overlays.insert(o) } } label: {
                        HStack(spacing: 4) {
                            Circle().fill(o.color).frame(width: 6, height: 6)
                            Text(o.rawValue).font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 10).frame(minHeight: 32)
                        .foregroundStyle(on ? Alena.text : Alena.textDim)
                        .background(Capsule().fill(on ? Alena.cardRaised : Color.clear))
                        .overlay(Capsule().stroke(on ? o.color.opacity(0.6) : Alena.hairline, lineWidth: 1))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.market.overlay.\(o.rawValue.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "/", with: ""))")
                }
            }
        }
    }

    private func statStrip(_ d: MarketBarsResponse) -> some View {
        let s = d.stats
        return HStack(spacing: 0) {
            stat("Day", "\(Fmt.signedPrice(s.dayChange)) \(Fmt.signedPct(s.dayChangePct))", s.dayChange.map(pnlColor) ?? Alena.textDim)
            stat("High / Low", "\(Fmt.price(s.dayHigh)) / \(Fmt.price(s.dayLow))", Alena.text)
            stat("RVOL", AlenaUIFormat.rvol(s.rvol), (s.rvol ?? 0) >= 1.5 ? Alena.amber : Alena.text)
            stat("ATR", Fmt.price(s.atr), Alena.text)
        }
        .accessibilityIdentifier("alena.market.statstrip")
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
