import SwiftUI

struct MarketView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    /// Round 6: Add Ticker open/draft state lives in UIState (owned by RootView), not local @State, so live polling
    /// refreshes and posture swaps never reset it.
    @EnvironmentObject private var ui: UIState
    @State private var route: TickerRoute?
    /// Round 10: ONE chart-mode control (1-up | 2-up | 4-up); 1-up = the single interactive chart.
    @State private var splitCount: SplitChartCount = .one

    /// Core (SPY, QQQ, VIX) first, then watchlist customs, then anything else the market feed returned.
    private var symbols: [String] {
        let base = MarketWatchlist.chips(watchlist: store.watchlist, core: store.coreSymbols, marketSymbols: store.marketOrdered.map(\.symbol))
        // Round 7: a symbol picked from Quick Search / History (NVDA, AMD, PLTR, BTC-USD...) is always selectable.
        if let n = layout.nav.symbol.flatMap(WatchlistSymbol.normalize), !base.contains(n) { return base + [n] }
        return base
    }
    /// The persisted chip if still present, otherwise SPY (never VIX by default).
    private var selectedSymbol: String? {
        if let p = layout.nav.symbol?.uppercased(), symbols.contains(p) { return p }
        return MarketSymbols.selected(store.snapshot.indicators, persisted: nil)?.symbol.uppercased() ?? symbols.first
    }
    private var selected: MarketIndicators? {
        guard let s = selectedSymbol else { return nil }
        return store.snapshot.indicators.first { $0.symbol.uppercased() == s }
    }
    private var optionStrategies: [OptionStrategyView] {
        store.exposure.options
    }

    /// Round 10: unified chart-mode segmented control (no competing "Single chart" button).
    private var splitToggle: some View {
        HStack(spacing: 8) {
            Picker("Chart mode", selection: $splitCount.animation(.easeInOut(duration: 0.2))) {
                ForEach(SplitChartCount.allCases) { c in Text(c.label).tag(c) }
            }
            .pickerStyle(.segmented).fixedSize()
            .accessibilityIdentifier("alena.market.splitViewToggle")
            Spacer(minLength: 0)
            DemoTag(isDemo: store.isDemo)
        }
    }

    var body: some View {
        TabScroll(tab: .market) {
            MarketInternalsStripView(compact: layout.posture == .compact).scrollPlace("internals")
            tickerBar.scrollPlace("picker")
            splitToggle.scrollPlace("splitToggle")
            if splitCount != .one { MultiChartSplitView(count: splitCount).scrollPlace("splitView") }
            if let i = selected {
                headerCard(i).scrollPlace("header")
                HStack(spacing: 8) { OptionsChainLauncher(symbol: i.symbol); Spacer(minLength: 0); AmbientOpenButton() }.scrollPlace("optionsChain")
                MarketChartView(symbol: i.symbol, compact: layout.posture == .tabletop || layout.posture == .compact).scrollPlace("chart-\(i.symbol)")
                AdaptiveGrid {
                    vwap(i); orb(i); ema(i); rvol(i); atr(i)
                    dayRange(i); volume(i); rsi(i); macd(i); trend(i)
                }.scrollPlace("indicators")
                // Round 10: standalone Key Levels card spans the full width instead of a lone half-width cell.
                levels(i).scrollPlace("keyLevels")
            } else if let s = selectedSymbol {
                // Round 7: any custom ticker still gets a live price, its own chart and its options chain; the
                // watcher's indicator grid simply joins once it publishes this symbol.
                customHeader(s).scrollPlace("header")
                HStack(spacing: 8) { OptionsChainLauncher(symbol: s); Spacer(minLength: 0); AmbientOpenButton() }.scrollPlace("optionsChain")
                MarketChartView(symbol: s, compact: layout.posture == .tabletop || layout.posture == .compact).scrollPlace("chart-\(s)")
            } else {
                EmptyState(icon: "chart.xyaxis.line", title: "No market data yet",
                           detail: "Indicators appear once the first snapshot arrives.").scrollPlace("empty")
            }
            CatalystCalendarView(limit: layout.posture == .compact ? 4 : 6).scrollPlace("catalystCalendar")
            optionsSection.scrollPlace("options")
            SectionTitle(text: "Open shares", trailing: "read-only").scrollPlace("positions-title")
            let equities = store.exposure.equities
            if let warning = store.exposure.warning {
                Text(warning).foregroundStyle(Alena.amber).scrollPlace("positions-warning")
            }
            if equities.isEmpty && store.exposure.complete {
                EmptyState(icon: "eye", title: "No open shares").scrollPlace("positions-empty")
            } else {
                AdaptivePairGrid(items: equities, columns: layout.posture == .landscape ? 2 : min(layout.posture.columns, 2)) { PositionCard(position: $0).scrollPlace("share-\($0.id)") }
                    .scrollPlace("positions")
            }
        }
        .tickerDetailSheet($route)
    }

    private func customHeader(_ s: String) -> some View {
        let px = store.quotePrice(s)
        let spark = store.sparkline(s)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(s).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.text).lineLimit(1).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.price(px)).font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .priceTickFlash(px, enabled: MarketSession.at(Date()).isTrading)
                if px != nil { QuoteAgeLabel(time: store.quoteTime(s)) }
            }
            Spacer(minLength: 0)
            if let c = spark?.changePct {
                Text(Fmt.signedPct(c)).font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit())
                    .foregroundStyle(pnlColor(c)).lineLimit(1).fixedSize()
            }
        }
        .alenaCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.market.customHeader.\(s)")
        .task(id: s) {
            _ = await store.loadMarketBars(symbol: s, range: .oneDay)
            await store.loadSparklines(for: [s])
        }
    }

    // MARK: Ticker chips + add

    private var tickerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                InsetHScroll {
                    ForEach(symbols, id: \.self) { sym in chip(sym) }
                }
                .accessibilityIdentifier("alena.market.symbol")
                // Pinned outside the chip scroller so it never clips at the right edge.
                AddTickerToggle(isOpen: $ui.addingTicker, idPrefix: "alena.market")
            }
            AddTickerBar(isOpen: $ui.addingTicker, text: $ui.newTicker, idPrefix: "alena.market") { sym in
                layout.nav.symbol = sym
                await store.recordTickerViewed(sym)
            }
        }
    }

    private func chip(_ sym: String) -> some View {
        let isSel = sym == selectedSymbol
        let removable = !store.isCoreSymbol(sym) && store.watchlist.contains(sym)
        return HStack(spacing: 4) {
            Button { layout.nav.symbol = sym; Task { await store.recordTickerViewed(sym) } } label: {
                Text(sym).font(.subheadline.weight(.semibold).monospaced()).lineLimit(1)
                    .foregroundStyle(isSel ? Color.black : Alena.text)
                    .padding(.leading, 12).padding(.trailing, removable ? 2 : 12).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.market.chip.\(sym)")
            .contextMenu {
                Button { route = TickerRoute(sym) } label: { Label("Open \(sym) details", systemImage: "info.circle") }
            }
            if removable {
                Button { Task { await store.removeWatchlistSymbol(sym) } } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                        .foregroundStyle(isSel ? Color.black.opacity(0.7) : Alena.textMuted)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(sym)")
                .accessibilityIdentifier("alena.market.remove.\(sym)")
            }
        }
        .background(Capsule().fill(isSel ? Alena.cyan : Alena.cardRaised))
        .accessibilityIdentifier("alena.market.chip.\(sym)")
    }

    // MARK: Header + indicators

    private func headerCard(_ i: MarketIndicators) -> some View {
        let quote = store.quoteSnapshot(i.symbol)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Button { route = TickerRoute(i.symbol) } label: {
                        HStack(spacing: 6) {
                            Text(i.symbol).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                            Image(systemName: "info.circle").font(.headline).foregroundStyle(Alena.cyan)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.market.detail.\(i.symbol)")
                    .accessibilityLabel("Open \(i.symbol) details")
                    if i.symbol.uppercased() == "VIX" {
                        InfoPopoverButton(topicID: "vix")
                    }
                }
                ConfluenceBadgeView(symbol: i.symbol, result: store.confluence(for: i.symbol, focus: store.snapshot.focus.items.first { $0.symbol == i.symbol }))
                    .lineLimit(1).minimumScaleFactor(0.6)
                QuoteAgeLabel(time: quote?.updatedAt)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(Fmt.price(quote?.price)).font(.system(size: 28, weight: .semibold, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .priceTickFlash(quote?.price, enabled: MarketSession.at(Date()).isTrading)
                Text("\(Fmt.signedPrice(quote?.resolvedChange))  \(Fmt.signedPct(quote?.resolvedChangePct))")
                    .font(.system(.subheadline, design: .monospaced).monospacedDigit())
                    .foregroundStyle(quote?.resolvedChange.map(pnlColor) ?? Alena.textDim).lineLimit(1).minimumScaleFactor(0.6)
                Badge(text: i.regime.label, color: regimeColor(i.regime))
            }
        }
        .alenaCard()
    }

    private func regimeColor(_ r: MarketRegime) -> Color {
        switch r { case .trendUp: return Alena.green; case .trendDown: return Alena.red; case .range: return Alena.cyan; case .volatile: return Alena.amber }
    }

    private func vwap(_ i: MarketIndicators) -> some View {
        let valid = (i.vwapValue ?? 0) > 0 && i.price > 0
        return indicator("VWAP", valid ? Fmt.price(i.vwapValue) : "—", valid ? (i.aboveVWAP ? "Above" : "Below") : "—",
                         valid ? (i.aboveVWAP ? Alena.green : Alena.red) : Alena.textDim, topicID: "vwap")
    }
    private func orb(_ i: MarketIndicators) -> some View {
        let valid = (i.orbLowValue ?? 0) > 0 && (i.orbHighValue ?? 0) > 0 && i.price > 0
        let (t, c): (String, Color) = {
            guard valid else { return ("—", Alena.textDim) }
            switch i.openingRange { case .aboveRange: return ("Breakout up", Alena.green); case .belowRange: return ("Breakdown", Alena.red); case .insideRange: return ("Inside", Alena.amber) }
        }()
        return indicator("ORB", valid ? "\(Fmt.price(i.orbLowValue)) – \(Fmt.price(i.orbHighValue))" : "—", t, c, topicID: "orb")
    }
    private func ema(_ i: MarketIndicators) -> some View {
        let valid = (i.ema9Value ?? 0) > 0 && (i.ema20Value ?? 0) > 0
        return indicator("EMA 9 / 20", valid ? "\(Fmt.price(i.ema9Value)) / \(Fmt.price(i.ema20Value))" : "—",
                         valid ? (i.emaBullish ? "Bullish" : "Bearish") : "—",
                         valid ? (i.emaBullish ? Alena.green : Alena.red) : Alena.textDim, topicID: "ema")
    }
    private func rvol(_ i: MarketIndicators) -> some View {
        let text = AlenaUIFormat.rvol(i.rvolValue)
        let tag = text == "—" ? "Off-Hours" : (i.rvolElevated ? "Elevated" : "Normal")
        let color = text == "—" ? Alena.textDim : (i.rvolElevated ? Alena.amber : Alena.textMuted)
        return indicator("RVOL", text, tag, color, topicID: "rvol")
    }
    private func atr(_ i: MarketIndicators) -> some View {
        let valid = (i.atrValue ?? 0) > 0 && i.price > 0
        return indicator("ATR", valid ? Fmt.price(i.atr) : "—", valid ? "\(Fmt.percent(i.atr / max(i.price, 1))) of price" : "—", valid ? Alena.cyan : Alena.textDim, topicID: "atr")
    }
    private func dayRange(_ i: MarketIndicators) -> some View {
        indicator("Day Low / High", "\(Fmt.price(i.dayLow)) – \(Fmt.price(i.dayHigh))",
                  i.dayChange == nil ? "—" : (i.dayChange! >= 0 ? "Up day" : "Down day"),
                  i.dayChange.map(pnlColor) ?? Alena.textDim)
    }
    private func volume(_ i: MarketIndicators) -> some View {
        let text = AlenaUIFormat.volume(i.volume)
        return indicator("Volume", text, text == "—" ? "Off-Hours" : "Session", text == "—" ? Alena.textDim : Alena.textMuted)
    }
    private func rsi(_ i: MarketIndicators) -> some View {
        let (t, c): (String, Color) = {
            guard let r = i.rsi14 else { return ("—", Alena.textDim) }
            if r >= 70 { return ("Overbought", Alena.red) }
            if r <= 30 { return ("Oversold", Alena.green) }
            return ("Neutral", Alena.cyan)
        }()
        return indicator("RSI 14", Fmt.number(i.rsi14), t, c, topicID: "rsi")
    }
    private func macd(_ i: MarketIndicators) -> some View {
        let m = i.macd
        let hist = m?.histogram
        return indicator("MACD L / S / H",
                         "\(Fmt.number(m?.line, digits: 2)) / \(Fmt.number(m?.signal, digits: 2)) / \(Fmt.number(hist, digits: 2))",
                         hist.map { $0 >= 0 ? "Bullish" : "Bearish" } ?? "—", hist.map(pnlColor) ?? Alena.textDim, topicID: "macd")
    }
    private func trend(_ i: MarketIndicators) -> some View {
        let (t, c): (String, Color) = {
            guard let s = i.trendStrength else { return ("—", Alena.textDim) }
            return s >= 25 ? ("Trending", Alena.green) : ("Weak", Alena.amber)
        }()
        return indicator("Trend Strength", Fmt.number(i.trendStrength), t, c)
    }
    private func levels(_ i: MarketIndicators) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Key Levels").font(.caption.weight(.semibold)).textCase(.uppercase).tracking(1).foregroundStyle(Alena.textMuted)
            MetricRow(label: "Resistance", value: Fmt.levels(i.keyLevels?.resistance), color: Alena.red)
            MetricRow(label: "Support", value: Fmt.levels(i.keyLevels?.support), color: Alena.green)
        }
        .alenaCard()
    }

    private func indicator(_ name: String, _ value: String, _ tag: String, _ color: Color, topicID: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(name).font(.caption.weight(.semibold)).textCase(.uppercase).tracking(1).foregroundStyle(Alena.textMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                if let topicID { InfoPopoverButton(topicID: topicID) }
            }
            Text(value).font(.system(.title3, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(value == "—" ? Alena.textDim : Alena.text)
                .minimumScaleFactor(0.5).lineLimit(1)
            Badge(text: tag, color: color)
        }
        .alenaCard()
    }

    // MARK: Options

    @ViewBuilder private var optionsSection: some View {
        let all = optionStrategies
        let sel = selectedSymbol
        let forSel = all.filter { $0.underlying.uppercased() == sel }
        let shown = forSel.isEmpty ? all : forSel
        if !all.isEmpty {
            SectionTitle(text: forSel.isEmpty ? "All open options" : MarketCopy.optionsHeading(symbol: sel ?? ""), trailing: "\(shown.count) active")
            AdaptivePairGrid(items: shown, columns: layout.posture == .landscape ? 2 : min(layout.posture.columns, 2)) { OptionStrategyCard(strategy: $0).scrollPlace("option-\($0.id)") }
        }
    }
}

/// One option contract or multi-leg strategy: legs, net debit/credit, DTE, target/stop, live P&L. Read-only.
struct OptionStrategyCard: View {
    let strategy: OptionStrategyView

    var body: some View {
        let s = strategy
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(s.underlying).font(.headline).foregroundStyle(Alena.text).lineLimit(1)
                Badge(text: s.isMultiLeg ? "Multi-leg" : "Option", color: Alena.violet)
                Spacer(minLength: 8)
                Text(Fmt.money(s.livePnL)).font(.system(.headline, design: .monospaced).monospacedDigit())
                    .foregroundStyle(s.livePnL.map(pnlColor) ?? Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(AlenaUIFormat.humanize(s.strategyName)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.textMuted).lineLimit(2)
            if s.livePnL != nil || s.legs.contains(where: { $0.markPrice != nil }) { QuoteAgeLabel(time: s.markAt) }
            if let issue = s.valuationError { Text(issue).font(.caption).foregroundStyle(Alena.amber) }
            ForEach(Array(s.legs.enumerated()), id: \.offset) { _, leg in
                HStack(spacing: 6) {
                    Text(leg.summary).foregroundStyle(leg.isBuy ? Alena.green : Alena.red).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                    Text("\(Fmt.price(leg.entryPrice)) → \(Fmt.price(leg.markPrice))").foregroundStyle(Alena.textMuted)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .font(.system(.caption, design: .monospaced).monospacedDigit())
            }
            MetricRow(label: "Net", value: Fmt.netDebitCredit(s.netDebitCredit, type: s.netType))
            MetricRow(label: "Qty / DTE", value: "\(Fmt.number(s.quantity, digits: 0)) / \(s.dte.map { "\($0)d" } ?? Fmt.missing)")
            HStack {
                Text("Stop \(Fmt.price(s.stopLoss))").foregroundStyle(Alena.red)
                Spacer()
                Text("Target \(Fmt.price(s.targetPrice))").foregroundStyle(Alena.green)
            }
            .font(.system(.caption, design: .monospaced).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .alenaCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.options.\(s.id)")
    }
}

struct PositionCard: View {
    let position: PositionMonitor

    var body: some View {
        let p = position
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(p.symbol).font(.headline).foregroundStyle(Alena.text).lineLimit(1)
                Badge(text: p.side.rawValue, color: p.side == .long ? Alena.green : Alena.red)
                Spacer(minLength: 8)
                Text(Fmt.money(p.reportedPnL)).font(.system(.headline, design: .monospaced).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(p.reportedPnL.map(pnlColor) ?? Alena.textDim)
            }
            if p.lastIsLive || p.reportedPnL != nil { QuoteAgeLabel(time: p.markAt) }
            VStack(spacing: 4) {
                if p.stop != nil && p.target != nil {
                    Meter(value: p.lastIsLive ? p.progress : 0, color: !p.lastIsLive ? Alena.textDim : (p.progress > 0.5 ? Alena.green : (p.progress < 0.2 ? Alena.red : Alena.amber)))
                }
                HStack {
                    Text("Stop \(Fmt.price(p.stop))").foregroundStyle(Alena.red)
                    Spacer()
                    Text(p.lastIsLive ? Fmt.price(p.last) : "—").foregroundStyle(p.lastIsLive ? Alena.text : Alena.textDim)
                    Spacer()
                    Text("Target \(Fmt.price(p.target))").foregroundStyle(Alena.green)
                }
                .font(.system(.caption, design: .monospaced).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            MetricRow(label: "To target", value: p.lastIsLive ? (Fmt.price(p.distanceToTarget) + (p.targetHit ? "  HIT" : "")) : "—")
            MetricRow(label: "To stop", value: p.lastIsLive ? (Fmt.price(p.distanceToStop) + (p.stopHit ? "  HIT" : "")) : "—")
            let knownRisk = p.lastIsLive && (p.initialRiskUSD ?? 0) > 0
            MetricRow(label: "R multiple", value: knownRisk ? String(format: "%+.2fR", p.rMultiple) : "—",
                      color: knownRisk ? pnlColor(p.rMultiple) : Alena.textDim)
            Label("Monitor only", systemImage: "eye").font(.caption).foregroundStyle(Alena.textDim)
        }
        .alenaCard()
    }
}
