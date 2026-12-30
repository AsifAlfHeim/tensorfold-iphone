import SwiftUI

/// Robinhood MCP portfolio & trade hub. Read-only: nothing here places or changes an order.
/// Until the MCP pushes an account snapshot, the screen shows a single "awaiting sync" card and no numbers.
struct PortfolioView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    @EnvironmentObject private var ui: UIState

    var body: some View {
        let hub = store.portfolio
        let exposure = store.exposure
        let positions = exposure.positions
        let equities = exposure.equities
        let options = exposure.options
        let hasExposure = !equities.isEmpty || !options.isEmpty
        let scaleOuts = positions.filter { p in
            p.side == .long && (p.houseMoney() != nil || p.scaledOut == true || p.initialCostRecovered == true)
        }
        let pane = layout.nav.portfolioPane
        VStack(spacing: 0) {
            if let account = hub.account, store.currentRisk == nil, store.portfolioError == nil {
                Text("Risk unavailable · " + (account.updatedAt.map { "Last sync " + $0.formatted() } ?? "Unknown sync time"))
                    .font(.caption).foregroundStyle(Alena.amber)
            }
            if let error = store.portfolioError {
                Text("\(error) · \(hub.account?.updatedAt.map { "Last sync " + $0.formatted() } ?? "Sync unavailable")")
                    .font(.caption).foregroundStyle(Alena.amber)
                Button("Retry") { Task { await store.refresh() } }
            }
            if !store.portfolioDenied {
                // Round 10: Live | Analytics | Journal pinned above scroll so switching never requires scrolling back up.
                // Selection lives in LayoutCoordinator.nav (persisted, above posture switch) so Duo fold/rotation preserves it.
                paneSwitcher(pane)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .id("portfolioPanes")
                TabScroll(tab: .portfolio) {
                    // Round 7: user-ordered, user-hideable sections (Settings > Dashboard Sections), filtered per sub-view.
                    ForEach(store.displayPreferences.visibleSections.filter { $0.portfolioPanes.contains(pane) }) { sec in
                        section(sec, pane: pane, hub: hub, equities: equities, options: options, hasExposure: hasExposure, scaleOuts: scaleOuts)
                    }
                }
            }
        }
    }

    private func paneSwitcher(_ pane: PortfolioPane) -> some View {
        HStack(spacing: 6) {
            ForEach(PortfolioPane.allCases) { p in
                Button { layout.nav.portfolioPane = p } label: {
                    Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(pane == p ? Color.black : Alena.text)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(pane == p ? Alena.cyan : Alena.cardRaised))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(p.title) portfolio view")
                .accessibilityAddTraits(pane == p ? .isSelected : [])
                .accessibilityIdentifier(p.accessibilityID)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Alena.card))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.subtabs")
    }

    @ViewBuilder
    private func section(_ sec: DashboardSectionID, pane: PortfolioPane, hub: PortfolioHub, equities: [PositionMonitor], options: [OptionStrategyView],
                         hasExposure: Bool, scaleOuts: [PositionMonitor]) -> some View {
        switch sec {
        case .workGlance:
            // 3-Second Work Glance hero: Balance + Open P&L + Daily Risk Remaining + 3:20 PM ET Hard-Flat countdown.
            workGlanceHero(hub: hub, equities: equities, options: options, hasExposure: hasExposure).scrollPlace("workGlance")
            if pane == .live, hub.isLive {
                if let pnl = store.exposure.tradePnL(in: hub) {
                    GrokBotPnLCard(pnl: pnl).scrollPlace("grokBotPnl")
                } else {
                    Text("Trade P&L unavailable until holdings and marks are complete.")
                        .font(.footnote).foregroundStyle(Alena.amber).scrollPlace("grokBotPnl")
                }
            }
            // Round 10: ONE authoritative daily risk display (25% floor + 0DTE-only closeout).
            if let account = hub.account {
                AuthoritativeRiskView(account: account, meters: store.currentRisk, exposure: store.exposure)
                    .scrollPlace("authoritativeRisk")
            }
        case .liveRisk:
            // Live positions & risk bar: includes ALL open positions (options, spreads, and equities).
            liveRiskBar(equities: equities, options: options, hub: hub).scrollPlace("live")
            // Round 9: per-position 5-point pre-flight badge + expandable what-if move slider.
            if !store.exposure.positions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Pre-flight & what-if", trailing: "\(store.exposure.positions.count) open")
                    ForEach(store.exposure.positions) { p in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.symbol).font(.subheadline.weight(.bold)).foregroundStyle(Alena.text)
                            PositionWhatIfDisclosure(position: p).scrollPlace("preflight-\(p.id)")
                        }
                    }
                }
                .alenaCard().scrollPlace("whatIf")
            }
        case .options:
            if !options.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Options & strategies", trailing: "\(options.count) active")
                    AdaptivePairGrid(items: options, columns: min(layout.posture.columns, 2)) { OptionStrategyCard(strategy: $0).scrollPlace("option-\($0.id)") }
                }
                .accessibilityIdentifier("alena.portfolio.options").scrollPlace("options")

                AdaptivePairGrid(items: options, columns: min(layout.posture.columns, 2)) { o in
                    if let issue = o.valuationError {
                        Text(issue).font(.caption).foregroundStyle(Alena.amber)
                    } else {
                        GreeksMeterView(title: o.strategyName, underlying: o.underlying, legs: o.legs)
                    }
                }.scrollPlace("greeks")
            }
        case .houseMoney:
            if !scaleOuts.isEmpty {
                AdaptivePairGrid(items: scaleOuts, columns: min(layout.posture.columns, 2)) { p in
                    if let hm = p.houseMoney() {
                        HouseMoneyCardView(symbol: p.symbol, base: hm)
                    } else {
                        HouseMoneyCardView(symbol: p.symbol, runnerPosition: p)
                    }
                }.scrollPlace("houseMoney")
            }
        case .account:
            if hub.isLive, let account = hub.account {
                if pane == .analytics { analyticsPane(hub: hub, account: account) }
                else { journalPane(hub: hub, hasExposure: hasExposure) }
            } else if store.portfolioError == nil && store.lastSuccessAt != nil {
                awaitingSync.scrollPlace("awaiting")
            }
        case .payoff: OptionsPayoffView(positions: options).scrollPlace("payoff")
        case .calendar: PortfolioCalendarView().scrollPlace("pnlCalendar")
        case .dailyControl: DailyControlPanelView().scrollPlace("dailyControl")
        case .briefs: DailyBriefsView().scrollPlace("dailyBriefs")
        }
    }

    // MARK: Analytics & Journal sub-views

    @ViewBuilder
    private func analyticsPane(hub: PortfolioHub, account: PortfolioAccount) -> some View {
        let cols = min(layout.posture.columns, 2)
        EquityCurveView(compact: layout.posture == .tabletop || layout.posture == .compact).scrollPlace("equity")
        AdaptiveGrid(columns: cols) {
            accountCard(account)
            if let risk = store.currentRisk { riskCard(risk) }
        }.scrollPlace("overview")
        if let ladder = store.preservationLadder { RiskPreservationLadderView(state: ladder).scrollPlace("ladder") }
        let growthLayout = cols > 1 ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                                    : AnyLayout(VStackLayout(spacing: 12))
        growthLayout {
            GrowthMilestoneView().scrollPlace("growth")
            WeeklyScorecardView().scrollPlace("weeklyScorecard")
        }.scrollPlace("round9Growth")
        AnalyticsBreakdownView().scrollPlace("analytics")
        scorecard(hub.predictionScorecard).scrollPlace("scorecard")
    }

    @ViewBuilder
    private func journalPane(hub: PortfolioHub, hasExposure: Bool) -> some View {
        // Desk Blotter is always full width (never squeezed beside the recap).
        DeskBlotterView(limit: layout.posture == .compact ? 6 : 10).scrollPlace("blotter")
        TradeRecapCardView().scrollPlace("round9Recap")
        sessionRecap(hub: hub, hasExposure: hasExposure).scrollPlace("recap")
        // Trade lifecycle & decisions: one row per trade (feed + reasoning + feedback), decisions log beneath.
        tradeFeed(hub.trades).scrollPlace("trades")
        DecisionLogView().scrollPlace("decisions")
        StrategyScorecardView().scrollPlace("strategyScorecard")
        let rvs = hub.realVsShadow
        AdaptivePairGrid(items: Array(0..<(rvs == nil ? 2 : 3)), columns: min(layout.posture.columns, 2)) { i in
            switch i {
            case 0: strategyStats(hub.trades)
            case 1: strategyCatalog(hub.strategies)
            default: if let rvs { realVsShadowCard(rvs) }
            }
        }.scrollPlace("strategies")
    }

    // MARK: 3-Second Work Glance Hero

    private func workGlanceHero(hub: PortfolioHub, equities: [PositionMonitor], options: [OptionStrategyView], hasExposure: Bool) -> some View {
        let exposure = store.exposure
        let openPnL = store.currentRisk == nil ? nil : exposure.openPnL
        let risk = store.currentRisk
        let riskRemaining = risk.map { max(0, $0.dailyLossCapUSD - $0.dailyDrawdownUSD) }
        let riskColor: Color = {
            guard let r = risk else { return Alena.textDim }
            if r.lossCapBreached { return Alena.red }
            if r.dailyLossUsedPct >= 75 { return Alena.amber }
            return Alena.green
        }()
        let tint: Color? = (risk?.lossCapBreached == true) ? Alena.red : nil

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Work glance")
                InfoPopoverButton(topicID: "risk_daily_loss_cap", label: "Risk rules")
                    .accessibilityLabel("Help: Daily loss limit and 0DTE closeout")
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                glanceTile(
                    label: "Open P&L",
                    value: alenaMoney(openPnL),
                    sub: exposure.warning ?? (hasExposure ? "\(equities.count) eq · \(options.count) opt" : "No open exposure"),
                    color: openPnL.map(pnlColor) ?? Alena.textDim,
                    tick: openPnL
                )
                glanceTile(
                    label: "Daily Risk Left",
                    value: riskRemaining.map(Self.usd) ?? "—",
                    sub: risk.map { r in
                        r.lossCapBreached ? "LOSS CAP HIT" : TradeCountCopy.text(count: r.dailyTradesCount)
                    } ?? "Risk unavailable",
                    color: riskColor
                )
                // Round 10: the countdown lives only in the authoritative risk display (one clock source).
                let floor = risk.flatMap { meters in
                    hub.account.map { DailyRiskDisplay(dayStartEquity: $0.totalEquity - $0.dayPnL, netPnLUSD: $0.dayPnL, meters: meters) }
                }
                glanceTile(
                    label: "To Floor",
                    value: floor.map { DailyRiskDisplay.usd($0.distanceToFloorUSD) } ?? "—",
                    sub: floor.map { "Floor \(DailyRiskDisplay.usd($0.hardFloorUSD))" } ?? "Risk unavailable",
                    color: floor.map { $0.breached ? Alena.red : ($0.usedFraction >= 0.75 ? Alena.amber : Alena.green) } ?? Alena.textDim
                )
                glanceTile(
                    label: "Balance",
                    value: hub.account.map { Self.usd($0.totalEquity) } ?? "—",
                    sub: hub.account.map { "BP \(Self.usd($0.buyingPower))" } ?? "Awaiting sync",
                    color: Alena.text
                )
            }
        }
        .alenaCard(tint: tint)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.glance")
    }

    private func glanceTile(label: String, value: String, sub: String, color: Color, tick: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .monospaced).monospacedDigit())
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
                .priceTickFlash(tick, enabled: tick != nil)
            Text(sub).font(.caption2.monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: Self.glanceTileHeight, maxHeight: Self.glanceTileHeight, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
    }

    /// Round 6: every 2x2 Work Glance tile is the same height, so the grid is never ragged.
    static let glanceTileHeight: CGFloat = 72

    // MARK: Live positions & risk bar

    private func liveRiskBar(equities: [PositionMonitor], options: [OptionStrategyView], hub: PortfolioHub) -> some View {
        let totalCount = equities.count + options.count
        let hasOpen = totalCount > 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                SectionTitle(text: "Open positions & risk", trailing: hasOpen ? "\(totalCount) open" : nil)
            }
            if let warning = store.exposure.warning {
                Text(warning).font(.footnote).foregroundStyle(Alena.amber)
            }
            if !hasOpen && store.exposure.complete {
                Text("Flat: no open positions.").font(.footnote).foregroundStyle(Alena.textDim)
                    .accessibilityIdentifier("alena.portfolio.flat")
            } else {
                if !options.isEmpty {
                    HStack(spacing: 6) {
                        Badge(text: "\(options.count) option \(options.count == 1 ? "strategy" : "strategies") open", color: Alena.violet)
                        if !equities.isEmpty {
                            Badge(text: "\(equities.count) \(equities.count == 1 ? "equity" : "equities")", color: Alena.cyan)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if !equities.isEmpty {
                    AdaptivePairGrid(items: equities, columns: min(layout.posture.columns, 2)) { LivePositionRow(position: $0, overnightEligible: true).scrollPlace("share-\($0.id)") }
                }
            }
        }
        .alenaCard()
        .accessibilityIdentifier("alena.portfolio.live")
    }

    // MARK: Session recap & rule adherence

    private func sessionRecap(hub: PortfolioHub, hasExposure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Session recap & rules")
                InfoPopoverButton(topicID: "risk_hard_flat")
            }
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let status = FlatCloseoutClock.status(at: ctx.date)
                let exposure = store.exposure
                AlenaFlowLayout(spacing: 6) {
                    if exposure.zeroDTECount > 0 {
                        Badge(text: "\(exposure.zeroDTECount) expiring today", color: status == .flatWindow ? Alena.red : Alena.amber)
                    } else if !exposure.expiryCoverageKnown {
                        Badge(text: "Expiry coverage unknown", color: Alena.amber)
                    } else {
                        Badge(text: hasExposure ? "No 0DTE open" : "Flat", color: Alena.green)
                    }
                    if let r = store.currentRisk {
                        Badge(text: r.noDailyTradeCap ? TradeCountCopy.text(count: r.dailyTradesCount) : r.tradesBadgeText, color: r.tradesExhausted ? Alena.amber : Alena.cyan)
                        Badge(text: r.lossCapBreached ? "Loss cap hit" : "Loss cap OK", color: r.lossCapBreached ? Alena.red : Alena.green)
                    }
                }
            }
            if let r = store.currentRisk {
                meter("Daily loss-cap headroom (\(Self.pct(r.dailyLossCapPct)))",
                      "\(Self.usd(max(0, r.dailyLossCapUSD - r.dailyDrawdownUSD))) left", 1 - r.dailyLossUsedPct / 100,
                      r.lossCapBreached ? Alena.red : (r.dailyLossUsedPct >= 75 ? Alena.amber : Alena.green))
                if r.noDailyTradeCap {
                    MetricRow(label: TradeCountCopy.text(count: r.dailyTradesCount), value: "")
                } else {
                    meter("Trade-count headroom", "\(max(0, r.dailyTradesLimit - r.dailyTradesCount)) left",
                          1 - Double(r.dailyTradesCount) / Double(r.dailyTradesLimit), r.tradesExhausted ? Alena.red : Alena.cyan)
                }
                let l = r.preservationLadder
                Text("Preservation ladder: \(Self.usd(l.currentEquity)) → $1,000 → $5,000")
                    .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                    .fixedSize(horizontal: false, vertical: true)
                Meter(value: l.progressTo5000Pct / 100, color: Alena.violet)
            } else {
                Text("Risk meters appear once the MCP reports them.").font(.footnote).foregroundStyle(Alena.textDim)
            }
        }
        .alenaCard()
        .accessibilityIdentifier("alena.portfolio.recap")
    }

    // MARK: Per-strategy stats

    private func strategyStats(_ trades: [PortfolioTrade]) -> some View {
        let stats = TradeFeed.stats(trades)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Per-strategy results")
            if stats.isEmpty { Text("No closed trades yet").font(.footnote).foregroundStyle(Alena.textDim) }
            ForEach(stats) { s in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(AlenaUIFormat.humanize(s.strategy)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                        Text(StrategySampleCopy.text(closed: s.closed, winRatePct: s.winRatePct))
                            .font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted)
                    }
                    Spacer(minLength: 8)
                    Text(Fmt.money(s.netPnL)).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                        .foregroundStyle(pnlColor(s.netPnL)).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .alenaCard()
    }

    // MARK: Unsynced

    private var awaitingSync: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Robinhood MCP")
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.title2).foregroundStyle(Alena.amber)
                Text("Awaiting live Robinhood MCP sync").font(.headline).foregroundStyle(Alena.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Account, risk meters, trade log and scorecard appear once the MCP posts its first snapshot to Mission Control.")
                .font(.footnote).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
        }
        .alenaCard(tint: Alena.amber)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.portfolio.awaiting")
    }

    // MARK: Account

    private func accountCard(_ a: PortfolioAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SectionTitle(text: "Account \(a.maskedDisplay)", trailing: a.updatedAt?.shortClock)
                DemoTag(isDemo: store.isDemo)
            }
            Text(Self.usd(a.totalEquity)).font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.6)
            MetricRow(label: "Cash", value: Self.usd(a.cash))
            MetricRow(label: "Buying power", value: Self.usd(a.buyingPower))
            if store.currentRisk != nil {
                MetricRow(label: "Today realized", value: Fmt.money(a.dayRealizedPnL), color: pnlColor(a.dayRealizedPnL))
                MetricRow(label: "Today unrealized", value: Fmt.money(a.dayUnrealizedPnL), color: pnlColor(a.dayUnrealizedPnL))
            }
            let exposure = store.exposure
            MetricRow(label: "Open positions", value: exposure.complete ? "\(exposure.positions.count)" : "Unconfirmed")
        }
        .alenaCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Risk & preservation

    private func riskCard(_ r: PortfolioRiskMeters) -> some View {
        let l = r.preservationLadder
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Risk & preservation")
                InfoPopoverButton(topicID: "risk_preservation_ladder")
            }
            MetricRow(label: "Buying power", value: store.portfolio.account.map { Self.usd($0.buyingPower) } ?? "—")
            Text("No per-trade cap · full buying power across multiple positions").font(.caption2).foregroundStyle(Alena.textDim)
                .fixedSize(horizontal: false, vertical: true)
            meter("Daily loss cap \(Self.pct(r.dailyLossCapPct))",
                  "\(Self.usd(r.dailyDrawdownUSD)) / \(Self.usd(r.dailyLossCapUSD))", r.dailyLossUsedPct / 100,
                  r.lossCapBreached ? Alena.red : (r.dailyLossUsedPct >= 75 ? Alena.amber : Alena.green))
            if r.noDailyTradeCap {
                MetricRow(label: TradeCountCopy.text(count: r.dailyTradesCount), value: "")
            } else {
                meter("Trades today", "\(r.dailyTradesCount)/\(r.dailyTradesLimit)", Double(r.dailyTradesCount) / Double(r.dailyTradesLimit),
                      r.tradesExhausted ? Alena.red : Alena.cyan)
            }
            Rectangle().fill(Alena.hairline).frame(height: 1)
            HStack {
                Text("Preservation ladder").font(.caption).foregroundStyle(Alena.textMuted)
                Spacer(minLength: 8)
                Badge(text: l.tierName, color: l.tier == 0 ? Alena.amber : Alena.green)
            }
            Text("\(Self.usd(l.currentEquity)) → $1,000 milestone → $5,000 preservation milestone")
                .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                .fixedSize(horizontal: false, vertical: true)
            meter("To $1,000", Self.pct(l.progressTo1000Pct), l.progressTo1000Pct / 100, Alena.cyan)
            meter("To $5,000", Self.pct(l.progressTo5000Pct), l.progressTo5000Pct / 100, Alena.violet)
        }
        .alenaCard(tint: r.lossCapBreached ? Alena.red : nil)
    }

    // MARK: Trade log

    private func tradeFeed(_ all: [PortfolioTrade]) -> some View {
        let filter = TradeFeed.Filter(rawValue: ui.tradeFilter.rawValue) ?? .all
        let strategies = TradeFeed.strategies(all)
        let strategy = ui.tradeStrategy.flatMap { strategies.contains($0) ? $0 : nil }
        // Round 10: one lifecycle row per trade id (no duplicate rows for the same trade).
        let trades = TradeLifecycle.group(trades: TradeFeed.filtered(all, filter, strategy: strategy)).compactMap(\.trade)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Trade lifecycle & decisions", trailing: "\(trades.count) trades")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(TradeFeedFilter.allCases) { f in
                        pill(f.title, selected: ui.tradeFilter == f) { ui.tradeFilter = f }
                            .accessibilityIdentifier("alena.portfolio.filter.\(f.rawValue)")
                    }
                    if !strategies.isEmpty {
                        Rectangle().fill(Alena.hairline).frame(width: 1, height: 24)
                        ForEach(strategies, id: \.self) { name in
                            pill(AlenaUIFormat.humanize(name), selected: strategy == name) { ui.tradeStrategy = strategy == name ? nil : name }
                        }
                    }
                }
            }
            if trades.isEmpty {
                Text(all.isEmpty ? "No trades recorded today" : "No trades match this filter").font(.footnote).foregroundStyle(Alena.textDim)
            }
            ForEach(trades) { t in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(t.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        if let side = t.side { Badge(text: side, color: side == "short" ? Alena.red : Alena.green) }
                        Badge(text: t.normalizedOutcome, color: outcomeColor(t.normalizedOutcome))
                        Spacer(minLength: 8)
                        if let p = t.pnl {
                            Text(Fmt.money(p)).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                                .foregroundStyle(pnlColor(p)).lineLimit(1)
                        } else {
                            Text("—").font(.subheadline).foregroundStyle(Alena.textDim)
                        }
                    }
                    Text(tradeDetail(t)).font(.system(.caption, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Alena.textMuted).lineLimit(2).minimumScaleFactor(0.8)
                    if let n = t.notes, !n.isEmpty {
                        Text(n).font(.caption).foregroundStyle(Alena.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                    if let tp = t.thoughtProcess { ThoughtProcessCard(thought: tp, idSuffix: ".\(t.id)") }
                    FeedbackInlineView(targetType: .trade, targetID: t.id, symbol: t.symbol)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .contain)
                .scrollPlace("trade-\(t.id)")
            }
        }
        .alenaCard()
    }

    private func tradeDetail(_ t: PortfolioTrade) -> String {
        var parts: [String] = []
        let isOpt = (t.strategy?.lowercased().contains("option") == true)
            || (t.strategy?.lowercased().contains("spread") == true)
            || (t.strategy?.lowercased().contains("call") == true)
            || (t.strategy?.lowercased().contains("put") == true)
            || (t.strategy?.lowercased().contains("condor") == true)
        if let q = t.qty {
            let unit = isOpt ? "ct" : "sh"
            parts.append("\(q == q.rounded() ? String(Int(q)) : String(format: "%.2f", q)) \(unit)")
        }
        if let e = t.entryPrice {
            let exitText = t.exitPrice.map { " → \(Fmt.price($0))" } ?? (t.closedAt == nil ? " → open" : "")
            parts.append(Fmt.price(e) + exitText)
        }
        if let s = t.strategy { parts.append(AlenaUIFormat.humanize(s)) }
        if let d = t.dayType { parts.append(AlenaUIFormat.humanize(d)) }
        if let c = t.closedAt ?? t.openedAt { parts.append(AlenaUIFormat.etTime(c)) }
        return parts.joined(separator: " · ")
    }

    private func outcomeColor(_ o: String) -> Color {
        switch o { case "win": return Alena.green; case "loss": return Alena.red; case "open": return Alena.cyan; default: return Alena.textMuted }
    }

    // MARK: Strategies

    private func strategyCatalog(_ list: [PortfolioStrategy]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Strategy catalog")
            if list.isEmpty { Text("No strategies registered").font(.footnote).foregroundStyle(Alena.textDim) }
            ForEach(list) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(s.active ? Alena.text : Alena.textDim)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        if !s.active { Badge(text: "inactive", color: Alena.textDim) }
                        Spacer(minLength: 8)
                        Text(s.weightPct.map { Self.pct($0) } ?? "—")
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                    }
                    HStack(spacing: 2) {
                        if let r = s.rating {
                            ForEach(1...5, id: \.self) { i in
                                Image(systemName: i <= r ? "star.fill" : "star").font(.caption2)
                                    .foregroundStyle(i <= r ? Alena.amber : Alena.textDim)
                            }
                        } else {
                            Text("Unrated").font(.caption2).foregroundStyle(Alena.textDim)
                        }
                    }
                    .accessibilityLabel(s.rating.map { "\($0) of 5 stars" } ?? "Unrated")
                    if let w = s.weightPct { Meter(value: w / 100, color: s.active ? Alena.cyan : Alena.textDim) }
                }
            }
        }
        .alenaCard()
    }

    // MARK: Real vs shadow

    private func realVsShadowCard(_ c: RealVsShadowComparison) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Real vs. shadow P&L")
            HStack(alignment: .top, spacing: 12) {
                column("Real", Fmt.money(c.real.closedPnL), c.real.closedPnL,
                       ["\(c.real.closedTrades) closed", c.real.winRatePct.map { "\(Self.pct($0)) win" } ?? "win rate —"])
                Rectangle().fill(Alena.hairline).frame(width: 1)
                column("Shadow", Fmt.money(c.shadow.totalPnL), c.shadow.totalPnL,
                       ["\(c.shadow.closedTrades) closed", "\(c.shadow.strategies) strategies"])
            }
            MetricRow(label: "Real − shadow", value: Fmt.money(c.deltaPnL), color: pnlColor(c.deltaPnL))
        }
        .alenaCard()
    }

    private func column(_ title: String, _ value: String, _ v: Double, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(value).font(.system(.title3, design: .monospaced).weight(.bold).monospacedDigit()).foregroundStyle(pnlColor(v))
                .lineLimit(1).minimumScaleFactor(0.6)
            ForEach(lines, id: \.self) { Text($0).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Prediction scorecard

    private func scorecard(_ rows: [PredictionScoreItem]) -> some View {
        let graded = rows.filter { !$0.isPending }
        let hits = graded.filter { $0.directionHit == true }.count
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Prediction scorecard",
                         trailing: graded.isEmpty ? nil : "\(hits)/\(graded.count) hit")
            if rows.isEmpty { Text("No scored catalysts yet").font(.footnote).foregroundStyle(Alena.textDim) }
            ForEach(rows) { r in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.headline).font(.subheadline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
                        Text(scoreDetail(r)).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 8)
                    Badge(text: r.label, color: r.isPending ? Alena.textMuted : (r.directionHit == true ? Alena.green : Alena.red))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .alenaCard()
    }

    private func scoreDetail(_ r: PredictionScoreItem) -> String {
        var parts: [String] = []
        if let s = r.symbol { parts.append(s) }
        if let p = r.predictedMovePct { parts.append(String(format: "pred %+.2f%%", p)) }
        if let a = r.actualMovePct, !r.isPending { parts.append(String(format: "actual %+.2f%%", a)) }
        if let b = r.scoredBy { parts.append(AlenaUIFormat.humanize(b)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Helpers

    private func pill(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.caption.weight(.semibold)).lineLimit(1)
                .foregroundStyle(selected ? Color.black : Alena.text)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Capsule().fill(selected ? Alena.cyan : Alena.cardRaised))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func meter(_ name: String, _ text: String, _ v: Double, _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1); Spacer(minLength: 8)
                Text(text).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.7) }
            Meter(value: v, color: c)
        }
    }

    static func usdOrDash(_ v: Double?) -> String { v.map(usd) ?? "—" }

    static func usd(_ v: Double) -> String {
        Fmt.currency(v, signed: false)
    }

    static func pct(_ v: Double) -> String {
        v == v.rounded() ? "\(Int(v))%" : String(format: "%.1f%%", v)
    }
}

/// Live ticking 3:20 PM ET hard-flat closeout countdown (America/New_York), or next-session status after hours.
struct CloseoutBanner: View {
    let hasOpenPositions: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let status = FlatCloseoutClock.status(at: ctx.date)
            let color: Color = {
                switch status {
                case .countingDown(let r): return r < 15 * 60 ? (hasOpenPositions ? Alena.red : Alena.amber) : Alena.cyan
                case .flatWindow: return hasOpenPositions ? Alena.red : Alena.green
                case .marketClosed: return Alena.textMuted
                }
            }()
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(color)
                Text(FlatCloseoutClock.label(at: ctx.date))
                    .font(.system(.footnote, design: .monospaced).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.14)))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.portfolio.closeout")
    }
}

/// One live position: entry vs last, unrealized $/%, stop→target progress, house-money scale-out marker.
struct LivePositionRow: View {
    let position: PositionMonitor
    /// Round 10: non-0DTE swings may hold past the close.
    var overnightEligible: Bool = false
    var body: some View {
        let p = position
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: ticker + dollar P&L + % — never wraps or truncates.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(p.symbol).font(.headline).foregroundStyle(Alena.text)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false).layoutPriority(2)
                Spacer(minLength: 6)
                Text(Fmt.money(p.reportedPnL))
                    .font(.system(.headline, design: .monospaced).monospacedDigit())
                    .foregroundStyle(p.reportedPnL.map(pnlColor) ?? Alena.textDim)
                    .lineLimit(1).minimumScaleFactor(0.85).fixedSize(horizontal: true, vertical: false).layoutPriority(1)
                Text(p.unrealizedPct.map { String(format: "%+.2f%%", $0) } ?? "—")
                    .font(.system(.caption, design: .monospaced).monospacedDigit())
                    .foregroundStyle(p.unrealizedPct.map(pnlColor) ?? Alena.textDim)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            // Row 2: direction / shares + compact status pills.
            HStack(spacing: 6) {
                Badge(text: p.side.rawValue, color: p.side == .long ? Alena.green : Alena.red)
                Text(p.quantity > 0 ? "\(p.quantity.formatted()) sh" : "Quantity unknown")
                    .font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1)
                if p.isHouseMoney { Badge(text: "House money", color: Alena.green, filled: true) }
                if overnightEligible { Badge(text: ZeroDTECloseout.overnightEligible, color: Alena.textMuted) }
                Spacer(minLength: 0)
            }
            HStack {
                Text("Entry \(Fmt.price(p.entry > 0 ? p.entry : nil))")
                Spacer()
                Text("Last \(p.lastIsLive ? Fmt.price(p.last) : "—")").priceTickFlash(p.lastIsLive ? p.last : nil)
            }
            .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted)
            if p.lastIsLive || p.reportedPnL != nil { QuoteAgeLabel(time: p.markAt) }
            if let stop = p.stop, let target = p.target {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: [Alena.red.opacity(0.5), Alena.amber.opacity(0.4), Alena.green.opacity(0.5)],
                                                      startPoint: .leading, endPoint: .trailing))
                        // Entry tick and 1R scale-out tick.
                        let span = (target - stop)
                        if span != 0 {
                            let entryX = min(1, max(0, (p.entry - stop) / span))
                            Rectangle().fill(Alena.text).frame(width: 2).offset(x: g.size.width * entryX - 1)
                        }
                        if p.lastIsLive {
                            Circle().fill(Alena.text).frame(width: 12, height: 12)
                                .offset(x: g.size.width * p.progress - 6)
                        }
                    }
                }
                .frame(height: 12)
                .accessibilityLabel("Progress from stop to target \(Int(p.progress * 100)) percent")
            }
            HStack {
                Text(p.stop.map { "Stop \(Fmt.price($0))" } ?? "No stop set").foregroundStyle(Alena.red)
                Spacer()
                Text(p.lastIsLive && (p.initialRiskUSD ?? 0) > 0 ? String(format: "%+.2fR", p.rMultiple) : "—").foregroundStyle(Alena.text)
                Spacer()
                Text(p.target.map { "Target \(Fmt.price($0))" } ?? "No target set").foregroundStyle(Alena.green)
            }
            .font(.system(.caption, design: .monospaced).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            if (p.initialRiskUSD ?? 0) > 0 {
                Text(p.isHouseMoney ? "≥ 1R: scale out, stop to breakeven (house money)" : "Scale-out at +1R")
                    .font(.caption2).foregroundStyle(p.isHouseMoney ? Alena.green : Alena.textDim)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
        .accessibilityElement(children: .combine)
    }
}

/// Grok Bot Trade P&L (trades only, excludes deposits) for the Portfolio Live sub-tab.
struct GrokBotPnLCard: View {
    let pnl: GrokBotPnL

    private static func signedUSD(_ v: Double) -> String {
        let sign = v > 0 ? "+" : (v < 0 ? "-" : "")
        return sign + String(format: "$%.2f", abs(v))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    titleBlock
                    Spacer(minLength: 8)
                    total
                }
                VStack(alignment: .leading, spacing: 4) {
                    titleBlock
                    total
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { breakdown }
                VStack(alignment: .leading, spacing: 6) { breakdown }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.grokBotPnlCard")
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Grok Bot Trade P&L").font(.headline).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
            Text("Trades only · excludes deposits").font(.caption2).foregroundStyle(Alena.textMuted).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var total: some View {
        Text(Self.signedUSD(pnl.totalPnL))
            .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
            .foregroundStyle(pnlColor(pnl.totalPnL))
            .lineLimit(1).minimumScaleFactor(0.75)
            .accessibilityIdentifier("portfolio.grokBotPnlCard.total")
    }

    @ViewBuilder private var breakdown: some View {
        metric("Realized", Self.signedUSD(pnl.realizedPnL), pnlColor(pnl.realizedPnL),
               "\(pnl.closedTradesCount) closed · \(pnl.wins)W-\(pnl.losses)L")
        metric("Unrealized", Self.signedUSD(pnl.unrealizedPnL), pnlColor(pnl.unrealizedPnL), "\(pnl.openPositionsCount) open")
        if let wr = pnl.winRatePct {
            metric("Win Rate", String(format: "%.0f%%", wr), Alena.text, "closed trades")
        }
    }

    private func metric(_ label: String, _ value: String, _ color: Color, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(detail).font(.caption2).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
