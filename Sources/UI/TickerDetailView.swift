import SwiftUI

/// Identifiable wrapper so any view can present the ticker page with `.sheet(item:)`.
struct TickerRoute: Identifiable, Hashable {
    let symbol: String
    var id: String { symbol }
    init(_ s: String) { symbol = s.uppercased() }
}

extension View {
    /// Presents `TickerDetailView` whenever `route` becomes non-nil.
    func tickerDetailSheet(_ route: Binding<TickerRoute?>) -> some View { modifier(TickerDetailSheet(route: route)) }
}

private struct TickerDetailSheet: ViewModifier {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var ui: UIState
    @Binding var route: TickerRoute?
    func body(content: Content) -> some View {
        content.sheet(item: $route) { r in
            NavigationStack {
                TickerDetailView(symbol: r.symbol)
                    .navigationTitle(r.symbol)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { route = nil }.accessibilityIdentifier("ticker.detail.done")
                        }
                    }
            }
            .environmentObject(store).environmentObject(layout).environmentObject(ui)
            .preferredColorScheme(.dark)
        }
    }
}

/// Tappable ticker pill used by briefs, focus and watchlist rows.
struct TickerChip: View {
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(symbol).font(.subheadline.weight(.semibold).monospaced())
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
            }
            .foregroundStyle(Alena.cyan).lineLimit(1)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(Capsule().fill(Alena.cyan.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ticker.chip.\(symbol)")
        .accessibilityLabel("Open \(symbol) details")
    }
}

/// Rich ticker page: header + watchlist toggle, chart, day stats, open positions (+ payoff), news and shadow stats.
struct TickerDetailView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    let symbol: String
    @State private var loading = false
    @State private var place = ScrollPlaceTracker()

    private var sym: String { symbol.uppercased() }
    private var detail: TickerDetailResponse? { store.tickerDetail(sym) }
    private var snap: TickerSnapshot? { store.quoteSnapshot(sym) }
    private var isCore: Bool { detail?.isCore ?? store.isCoreSymbol(sym) }
    private var inWatchlist: Bool { store.watchlist.contains(sym) || (detail?.inWatchlist ?? false) }
    private var positions: [PositionMonitor] {
        guard !store.portfolioDenied else { return [] }
        let rows = store.exposure.positions.filter { ($0.underlying ?? $0.symbol).uppercased() == sym }
        if !rows.isEmpty || store.portfolio.isLive { return rows }
        return detail?.positions ?? []
    }

    var body: some View {
        GeometryReader { viewport in
            let wide = layout.posture == .landscape || layout.posture == .tabletop
            let pair = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                            : AnyLayout(VStackLayout(spacing: 14))
            let compact = layout.posture == .compact || layout.posture == .tabletop
            ScrollView {
                VStack(spacing: 14) {
                    header.scrollPlace("detail-header")
                    pair {
                        MarketChartView(symbol: sym, compact: compact)
                            .frame(maxWidth: .infinity).scrollPlace("detail-chart")
                        statsCard.frame(maxWidth: wide ? 380 : .infinity).scrollPlace("detail-stats")
                    }
                    ForEach(positions.filter { $0.side == .long }) { p in
                        if let hm = p.houseMoney() {
                            HouseMoneyCardView(symbol: p.symbol, base: hm).scrollPlace("scale-\(p.id)")
                        } else if p.scaledOut == true || p.initialCostRecovered == true {
                            HouseMoneyCardView(symbol: p.symbol, runnerPosition: p).scrollPlace("runner-\(p.id)")
                        }
                    }
                    HStack { OptionsChainLauncher(symbol: sym); Spacer(minLength: 0) }.scrollPlace("detail-chain")
                    positionsSection.scrollPlace("detail-positions")
                    pair {
                        newsSection.scrollPlace("detail-news")
                        shadowSection.scrollPlace("detail-shadow")
                    }
                }
                .background(ScrollContainerProbe(tracker: place))
                .padding(.horizontal, layout.posture == .compact ? 16 : 22).padding(.vertical, 12)
            }
            .coordinateSpace(name: ScrollPlaceFrames.space)
            .onPreferenceChange(ScrollPlaceFrames.self) { frames in
                place.observe(frames: frames, size: viewport.size, posture: layout.posture)
            }
            .refreshable { await store.loadTickerDetail(symbol: sym) }
        }
        .background(Alena.bg)
        .task(id: sym) { loading = true; await store.loadTickerDetail(symbol: sym); loading = false }
        .accessibilityIdentifier("ticker.detail.view")
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(sym).font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if sym == "VIX" { InfoPopoverButton(topicID: "vix") }
                if isCore { Badge(text: "Core", color: Alena.violet) }
                ConfluenceBadgeView(symbol: sym, result: store.confluence(for: sym, focus: store.snapshot.focus.items.first { $0.symbol == sym }))
                if loading { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                watchButton
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(snap?.price.map(Fmt.price) ?? "—")
                    .font(.system(size: 30, weight: .semibold, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("ticker.detail.price")
                changePill
                Spacer(minLength: 0)
            }
            if snap?.price != nil { QuoteAgeLabel(time: snap?.updatedAt) }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ticker.detail.header")
    }

    @ViewBuilder private var changePill: some View {
        let ch = snap?.resolvedChange, pct = snap?.resolvedChangePct
        let color = (ch ?? pct).map(pnlColor) ?? Alena.textMuted
        Text(ch == nil && pct == nil ? "—" :
             "\(ch.map { String(format: "%+.2f", $0) } ?? "—") (\(pct.map { String(format: "%+.2f%%", $0) } ?? "—"))")
            .font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit())
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.16)))
            .accessibilityIdentifier("ticker.detail.change")
    }

    @ViewBuilder private var watchButton: some View {
        if isCore {
            Label("Core", systemImage: "lock.fill").font(.subheadline.weight(.semibold))
                .foregroundStyle(Alena.textDim).padding(.horizontal, 12).frame(minHeight: 44)
                .background(Capsule().stroke(Alena.hairline, lineWidth: 1))
                .accessibilityIdentifier("ticker.detail.watchlist")
                .accessibilityLabel("Core ticker, always on watchlist")
        } else {
            Button {
                Task {
                    if inWatchlist { await store.removeWatchlistSymbol(sym) } else { await store.addWatchlistSymbol(sym) }
                    await store.loadTickerDetail(symbol: sym)
                }
            } label: {
                Label(inWatchlist ? "Remove" : "Watch", systemImage: inWatchlist ? "star.slash" : "star.fill")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(inWatchlist ? Alena.textMuted : Color.black)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Capsule().fill(inWatchlist ? Alena.cardRaised : Alena.cyan))
            }
            .buttonStyle(.plain)
            .disabled(store.watchlistBusy)
            .accessibilityIdentifier("ticker.detail.watchlist")
        }
    }

    // MARK: Stats

    private var statsCard: some View {
        let s = snap
        let rows: [(String, String, String?)] = [
            ("Open", Fmt.price(s?.open), nil), ("Prev Close", Fmt.price(s?.prevClose), nil),
            ("Day High", Fmt.price(s?.dayHigh), nil), ("Day Low", Fmt.price(s?.dayLow), nil),
            ("Volume", AlenaUIFormat.volume(s?.volume), nil), ("RVOL", AlenaUIFormat.rvol(s?.rvol), "rvol"),
            ("ATR", (s?.atr ?? 0) > 0 ? Fmt.price(s?.atr) : "—", "atr"), ("RSI-14", Fmt.number(s?.rsi14), "rsi"),
            ("MACD", s?.macd.map { String(format: "%+.2f", $0) } ?? "—", "macd"), ("Trend", Fmt.number(s?.trendStrength, digits: 0), nil),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Day stats")
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<(rows.count + 1) / 2, id: \.self) { r in
                    GridRow {
                        statCell(rows[r * 2])
                        if r * 2 + 1 < rows.count { statCell(rows[r * 2 + 1]) }
                    }
                }
            }
            if let lv = s?.keyLevels, !lv.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(lv) { Badge(text: "\($0.label) \(Fmt.price($0.price))", color: Alena.amber) }
                    }
                }
            }
        }
        .alenaCard()
        .accessibilityIdentifier("ticker.detail.stats")
    }

    private func statCell(_ r: (String, String, String?)) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(r.0).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                Spacer(minLength: 0)
                if let topic = r.2 { InfoPopoverButton(topicID: topic) }
            }
            Text(r.1).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                .foregroundStyle(r.1 == "—" ? Alena.textDim : Alena.text).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
    }

    static func compactVolume(_ v: Double) -> String {
        switch v {
        case 1e9...: return String(format: "%.2fB", v / 1e9)
        case 1e6...: return String(format: "%.1fM", v / 1e6)
        case 1e3...: return String(format: "%.0fK", v / 1e3)
        default: return String(format: "%.0f", v)
        }
    }

    // MARK: Positions

    @ViewBuilder private var positionsSection: some View {
        let rows = positions
        let now = Date()
        let options = rows.compactMap { $0.strategy(at: now) }
        let equities = rows.filter { !$0.isOption }
        if !options.isEmpty || !equities.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Open positions", trailing: "\(options.count + equities.count) active")
                if let warning = store.exposure.warning {
                    Text(warning).font(.caption).foregroundStyle(Alena.amber)
                }
                ForEach(equities) { PositionCard(position: $0).scrollPlace("share-\($0.id)") }
                ForEach(options) { OptionStrategyCard(strategy: $0).scrollPlace("option-\($0.id)") }
                ForEach(options.filter { $0.valuationError == nil }) { o in
                    GreeksMeterView(title: o.strategyName, underlying: o.underlying, legs: o.legs)
                        .scrollPlace("greeks-\(o.id)")
                }
                if !options.isEmpty { OptionsPayoffView(positions: options).scrollPlace("detail-payoff") }
            }
            .accessibilityIdentifier("ticker.detail.positions")
        }
    }

    // MARK: News

    private var newsSection: some View {
        let news = detail?.news ?? []
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "News & DeepSeek impact", trailing: news.isEmpty ? nil : "\(news.count)")
            if news.isEmpty {
                EmptyState(icon: "newspaper", title: "No linked news for \(sym)",
                           detail: "Breaking headlines and predicted impact appear here when the watcher tags this ticker.")
            } else {
                ForEach(news) { n in newsRow(n) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ticker.detail.news")
    }

    private func newsRow(_ n: TickerNewsItem) -> some View {
        let color: Color = n.sentiment == "bullish" ? Alena.green : (n.sentiment == "bearish" ? Alena.red : Alena.textMuted)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Badge(text: n.sentiment ?? "neutral", color: color)
                if let s = n.impactScore { Badge(text: "Impact \(Int((s <= 1 ? s * 100 : s).rounded()))", color: Alena.amber) }
                Spacer(minLength: 0)
                if let d = n.publishedAt { Text(d.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim) }
            }
            if let u = n.url, let url = URL(string: u) {
                Link(destination: url) { Text(n.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).multilineTextAlignment(.leading) }
            } else {
                Text(n.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
            }
            if let p = n.predictedImpact, !p.isEmpty {
                Label(p, systemImage: "brain").font(.caption).foregroundStyle(Alena.cyan)
            }
            if let s = n.source { Text(s).font(.caption2).foregroundStyle(Alena.textDim) }
        }
        .alenaCard(tint: color == Alena.textMuted ? nil : color)
    }

    // MARK: Shadow

    private var shadowSection: some View {
        let sh = detail?.shadow
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Shadow performance", trailing: sh.map { "\($0.totalTrades) trades" })
            if let sh, !sh.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        MetricRow(label: "Total P&L", value: Fmt.money(sh.totalPnL), color: pnlColor(sh.totalPnL))
                    }
                    MetricRow(label: "Win rate", value: sh.winRatePct.map { String(format: "%.0f%%", $0) } ?? "—")
                    Divider().overlay(Alena.hairline)
                    ForEach(sh.strategies) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(AlenaUIFormat.humanize(s.strategy)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1)
                                if let st = s.status { Badge(text: st, color: st == "active" ? Alena.green : Alena.amber) }
                                Spacer(minLength: 6)
                                Text(Fmt.money(s.totalPnL)).font(.system(.subheadline, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(pnlColor(s.totalPnL))
                            }
                            Text("\(s.trades) trades · \(s.wins)W/\(s.losses)L · WR \(s.winRatePct.map { String(format: "%.0f%%", $0) } ?? "—") · PF \(Fmt.number(s.profitFactor, digits: 2))")
                                .font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted)
                        }
                    }
                }
                .alenaCard(tint: Alena.violet)
            } else {
                EmptyState(icon: "moon.stars", title: "No shadow trades on \(sym)",
                           detail: "Shadow runner stats appear once a strategy has paper-traded this ticker.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ticker.detail.shadow")
    }
}
