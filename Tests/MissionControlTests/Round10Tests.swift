import XCTest
@testable import MissionControl

final class Round10Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func et(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    // MARK: 1. Demo / Live identity

    func testDemoNeverReadsLive() {
        let l = HeaderIdentity.label(isDemo: true, lastUpdate: now.addingTimeInterval(-8), now: now)
        XCTAssertEqual(l, "DEMO · Updated 8s ago")
        XCTAssertFalse(l.contains("LIVE"))
        XCTAssertEqual(HeaderIdentity.identity(isDemo: true), .demo)
    }

    func testLiveFreshAndStale() {
        XCTAssertEqual(HeaderIdentity.label(isDemo: false, lastUpdate: now.addingTimeInterval(-8), now: now), "LIVE · Updated 8s ago")
        XCTAssertEqual(HeaderIdentity.label(isDemo: false, lastUpdate: now.addingTimeInterval(-125), now: now), "LIVE · Stale 2m")
        XCTAssertEqual(HeaderIdentity.freshness(lastUpdate: nil, now: now), "Awaiting data")
        XCTAssertTrue(HeaderIdentity.isStale(lastUpdate: nil, now: now))
        XCTAssertFalse(HeaderIdentity.isStale(lastUpdate: now, now: now))
    }

    func testTradeCountHasNoDenominator() {
        XCTAssertEqual(TradeCountCopy.text(count: 3), "Trades today: 3")
        let s = PreservationLadderState.compute(equity: 250, dailyLossUSD: 0, tradesCount: 1, tradesLimit: 0)
        XCTAssertEqual(s.tradesBadgeText, "Trades today: 1")
        XCTAssertFalse(s.tradesBadgeText.contains("/"))
        XCTAssertFalse(s.rules.joined().contains("Max 2"))
    }

    func testDemoFixturesHaveNoLegacyTradeCap() {
        let s = PreservationLadderState.compute(equity: 250, dailyLossUSD: 0, tradesCount: 2, tradesLimit: 0)
        XCTAssertTrue(s.noDailyTradeCap)
        XCTAssertFalse(s.tradesExhausted)
    }

    // MARK: 3. Authoritative daily risk

    func testDailyRiskFloorAndDistance() {
        let r = DailyRiskDisplay(dayStartEquity: 1000, netPnLUSD: -100)
        XCTAssertEqual(r.dailyLossLimitUSD, 250)
        XCTAssertEqual(r.hardFloorUSD, 750)
        XCTAssertEqual(r.currentEquity, 900)
        XCTAssertEqual(r.distanceToFloorUSD, 150)
        XCTAssertEqual(r.usedFraction, 0.4, accuracy: 1e-9)
        XCTAssertFalse(r.breached)
        let hit = DailyRiskDisplay(dayStartEquity: 1000, netPnLUSD: -260)
        XCTAssertTrue(hit.breached)
        XCTAssertEqual(hit.distanceToFloorUSD, 0)
        XCTAssertEqual(hit.usedFraction, 1)
    }

    func testDailyRiskRoundsToCentsFromOneSource() {
        let r = DailyRiskDisplay(dayStartEquity: 253.537, netPnLUSD: 0)
        XCTAssertEqual(r.dayStartEquity, 253.54)
        XCTAssertEqual(r.dailyLossLimitUSD, 63.38)
        XCTAssertEqual(DailyRiskDisplay.usd(-4.5), "-$4.50")
    }

    func testStressLossIsSeparateFromDailyLoss() {
        let r = DailyRiskDisplay(dayStartEquity: 1000, netPnLUSD: 50, stressLossUSD: -210)
        XCTAssertEqual(r.usedFraction, 0)              // stress loss never counts as realized
        XCTAssertEqual(r.stressLossUSD, 210)
        XCTAssertEqual(r.stressToBufferRatio!, 210.0 / 300.0, accuracy: 1e-9)
        XCTAssertEqual(r.stressLabel, "Open-position stress loss · $210.00 · 0.7× daily buffer")
        XCTAssertNil(DailyRiskDisplay(dayStartEquity: 1000, netPnLUSD: 0).stressLabel)
        XCTAssertTrue(DailyRiskDisplay.preferenceHelper.contains("25% daily equity-loss limit remains fixed"))
    }

    // MARK: 3. 0DTE-only closeout

    func testZeroDTECloseoutDue() {
        let t = et(2026, 12, 28, 12, 32)   // Monday
        XCTAssertEqual(ZeroDTECloseout.title(at: t, zeroDTECount: 2), "0DTE Closeout · 2h 48m")
        XCTAssertEqual(ZeroDTECloseout.detail(at: t, zeroDTECount: 2), "2 0DTE due by 3:20 PM ET")
    }

    func testZeroDTECloseoutNoneDueAndClosed() {
        let t = et(2026, 12, 28, 12, 32)
        XCTAssertEqual(ZeroDTECloseout.title(at: t, zeroDTECount: 0), "0DTE Closeout · None due today")
        XCTAssertNil(ZeroDTECloseout.detail(at: t, zeroDTECount: 0))
        XCTAssertEqual(ZeroDTECloseout.state(at: et(2026, 12, 28, 15, 30), zeroDTECount: 1), .pastDeadline(count: 1))
        XCTAssertEqual(ZeroDTECloseout.state(at: et(2026, 12, 27, 12, 0), zeroDTECount: 1), .marketClosed)  // Sunday
        XCTAssertEqual(ZeroDTECloseout.compact(45), "45s")
        XCTAssertEqual(ZeroDTECloseout.compact(14 * 60 + 5), "14m")
    }

    // MARK: 4. Portfolio sub-views persist across posture changes

    @MainActor func testPortfolioPanePersistsAcrossPostureAndRoundTrips() throws {
        let lc = LayoutCoordinator()
        lc.nav.portfolioPane = .journal
        lc.update(size: CGSize(width: 951, height: 669))
        lc.update(size: CGSize(width: 466, height: 678))
        XCTAssertEqual(lc.nav.portfolioPane, .journal)
        let d = try JSONEncoder().encode(lc.nav)
        XCTAssertEqual(try JSONDecoder().decode(NavigationState.self, from: d).portfolioPane, .journal)
    }

    func testLegacyNavStateDefaultsToLivePane() throws {
        let s = try JSONDecoder().decode(NavigationState.self, from: Data(#"{"tab":"portfolio","focusPane":"news"}"#.utf8))
        XCTAssertEqual(s.portfolioPane, .live)
        XCTAssertEqual(PortfolioPane.analytics.accessibilityID, "portfolio.subtab.analytics")
    }

    func testEverySectionMapsToAPane() {
        for s in DashboardSectionID.allCases { XCTAssertFalse(s.portfolioPanes.isEmpty, s.rawValue) }
        XCTAssertEqual(DashboardSectionID.workGlance.portfolioPanes, [.live])
        XCTAssertEqual(DashboardSectionID.calendar.portfolioPanes, [.analytics])
        XCTAssertEqual(DashboardSectionID.account.portfolioPanes, [.analytics, .journal])
    }

    func testTradeLifecycleDedupesById() {
        let t = PortfolioTrade(id: "t1", symbol: "SPY")
        var dup = t; dup.notes = "Trimmed at 1R"
        let g = TradeLifecycle.group(trades: [t, dup, PortfolioTrade(id: "t2", symbol: "QQQ")],
                                     extraNotes: [("t1", "Trimmed at 1R"), ("t1", "Stop to BE"), ("zz", "orphan")])
        XCTAssertEqual(g.map(\.id), ["t1", "t2"])
        XCTAssertEqual(g[0].notes, ["Trimmed at 1R", "Stop to BE"])
    }

    func testStrategySampleLeadsWithCount() {
        XCTAssertEqual(StrategySampleCopy.text(closed: 1, winRatePct: 100), "1 closed · 100% win (small sample)")
        XCTAssertEqual(StrategySampleCopy.text(closed: 12, winRatePct: 58.3), "12 closed · 58% win")
    }

    // MARK: 5. Market copy

    func testMarketCopy() {
        XCTAssertEqual(MarketCopy.confidence(58), "Confidence 58")
        XCTAssertEqual(MarketCopy.confidence(140), "Confidence 100")
        XCTAssertEqual(MarketCopy.expectedMove(horizon: "To close", source: "HV estimate", amount: 4.2, price: 600),
                       "Expected move · To close · HV estimate · ±$4.20 (0.70%) · 1σ")
        XCTAssertTrue(MarketCopy.needsDualPriceLabels(quote: 601.10, lastClose: 600.95))
        XCTAssertFalse(MarketCopy.needsDualPriceLabels(quote: 601.10, lastClose: 601.10))
        XCTAssertEqual(MarketCopy.optionsHeading(symbol: "SPY"), "SPY Options")
        XCTAssertEqual(MarketCopy.sessionPct(open: 100, last: 100.5), "+0.50%")
        XCTAssertNil(MarketCopy.sessionPct(open: nil, last: 1))
        XCTAssertEqual(ChartLayer.defaults, [.vwap, .position, .nearestLevel])
        XCTAssertEqual(ChartSplitMode.allCases.map(\.title), ["1-up", "2-up", "4-up"])
    }

    // MARK: 6. Lone-card full width

    func testPairGridRows() {
        XCTAssertEqual(PairGridLayout.rows(count: 3, columns: 2), [[0, 1], [2]])
        XCTAssertTrue(PairGridLayout.spansFullWidth(row: [2], columns: 2))
        XCTAssertFalse(PairGridLayout.spansFullWidth(row: [0, 1], columns: 2))
        XCTAssertFalse(PairGridLayout.spansFullWidth(row: [0], columns: 1))
        XCTAssertEqual(PairGridLayout.rows(count: 0, columns: 2), [])
        XCTAssertGreaterThanOrEqual(Double(LayoutMetrics.bottomClearance), 96)
        XCTAssertGreaterThanOrEqual(Round10Layout.bottomScrollClearance, 96)
    }

    // MARK: 7. Equity auto-scaling

    func testEquityAxisIgnoresDistantMilestones() {
        let d = EquityAxis.domain(values: [240, 250, 260], padding: 0.1)
        XCTAssertEqual(d.lowerBound, 238, accuracy: 1e-9)
        XCTAssertEqual(d.upperBound, 262, accuracy: 1e-9)
        XCTAssertFalse(d.contains(5000))
        let flat = EquityAxis.domain(values: [250, 250])
        XCTAssertTrue(flat.lowerBound < 250 && flat.upperBound > 250)
        XCTAssertEqual(EquityAxis.domain(values: []), 0...1)
        let p = EquityAxis.milestoneProgress(current: 250, milestone: 1000)
        XCTAssertEqual(p.fraction, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.label, "$250 of $1000 · 25%")
    }

    // MARK: 8. Severity, failover copy, labels

    func testHealthSeverityCapsNonTradingPillars() {
        XCTAssertEqual(HealthImpact.cappedLevel(pillarID: "ai", level: .red), .amber)
        XCTAssertEqual(HealthImpact.cappedLevel(pillarID: "robinhood", level: .red), .red)
        XCTAssertEqual(HealthImpact.cappedLevel(pillarID: "watchers", level: .red), .red)
        XCTAssertEqual(HealthImpact.cappedLevel(pillarID: "ai", level: .green), .green)
    }

    func testChainSummaryIsHumanReadableAndRawChainUnchanged() {
        let hb = [MachineHeartbeat(id: .studio, lastBeat: now, cpuPercent: 1, ramPercent: 1),
                  MachineHeartbeat(id: .rogster, lastBeat: now, cpuPercent: 1, ramPercent: 1, gamingMode: true),
                  MachineHeartbeat(id: .proled, lastBeat: now, cpuPercent: 1, ramPercent: 1)]
        let s = FailoverResolver.resolve(hb, now: now)
        XCTAssertEqual(s.chainDescription, "Studio * -> ROGSTER [GAMING.flag] -> PROLED")
        XCTAssertEqual(s.chainSummary, "Active: Studio · Backup: PROLED · ROGSTER paused (gaming)")
        XCTAssertFalse(s.chainSummary.contains("GAMING.flag"))
    }

    func testNewsAndHistoryLabels() {
        XCTAssertEqual(NewsHitCopy.text(windowMinutes: 15, movePct: -0.64, samples: 12), "15m · Underlying -0.64% · n=12")
        XCTAssertEqual(NewsHitCopy.text(windowMinutes: 60, movePct: nil, samples: nil), "60m · Underlying —")
        XCTAssertEqual(RecentPriceCopy.label(isOptionStrategy: false, netPrice: 10), "Last")
        XCTAssertEqual(RecentPriceCopy.label(isOptionStrategy: true, netPrice: -1.2), "Credit")
        XCTAssertEqual(RecentPriceCopy.label(isOptionStrategy: true, netPrice: 1.2), "Debit")
        XCTAssertEqual(RecentPriceCopy.label(isOptionStrategy: true, netPrice: nil), "Mark")
    }
}
