import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

final class Round9Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }
    /// ET wall-clock date.
    private func et(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }
    private func pt(_ i: Int, _ day: Double, _ eq: Double) -> PortfolioHistoryPoint {
        PortfolioHistoryPoint(id: "p\(i)", recordedAt: now.addingTimeInterval(day * 86_400), totalEquity: eq)
    }

    // MARK: Cashflows

    func testDecodesCashflowsResponseWithStringNumbers() throws {
        let r = try decode(CashflowsResponse.self, """
        {"cashflows":[{"id":7,"occurred_at":"2026-12-20T15:00:00Z","amount":"100","flow_type":"deposit","note":"Top-up","created_at":"2026-12-20T15:00:01Z"},
                      {"id":"8","occurred_at":"2026-12-22T15:00:00Z","amount":25,"flow_type":"withdrawal"}],
         "summary":{"net_cashflow_usd":75,"total_deposits_usd":100,"total_withdrawals_usd":25,"count":2}}
        """)
        XCTAssertEqual(r.cashflows.count, 2)
        XCTAssertEqual(r.cashflows[0].id, "8")      // newest first
        XCTAssertEqual(r.cashflows[1].id, "7")
        XCTAssertEqual(r.cashflows[0].signedAmount, -25)
        XCTAssertEqual(r.cashflows[1].note, "Top-up")
        XCTAssertEqual(r.summary.netCashflowUsd, 75); XCTAssertEqual(r.summary.count, 2)
    }

    func testCashflowSummaryComputedWhenMissingAndNegativeAmountInfersWithdrawal() throws {
        let r = try decode(CashflowsResponse.self, #"{"cashflows":[{"id":1,"occurred_at":"2026-12-20T15:00:00Z","cash_flow":-40}]}"#)
        XCTAssertEqual(r.cashflows[0].flowType, .withdrawal)
        XCTAssertEqual(r.cashflows[0].amount, 40)
        XCTAssertEqual(r.summary.totalWithdrawalsUsd, 40); XCTAssertEqual(r.summary.netCashflowUsd, -40)
    }

    func testCashflowMutationDecoding() throws {
        let post = try decode(CashflowMutationResult.self, #"{"ok":true,"cashflow":{"id":9,"occurred_at":"2026-12-20T15:00:00Z","amount":50,"flow_type":"deposit"},"summary":{"net_cashflow_usd":50,"count":1}}"#)
        XCTAssertTrue(post.ok); XCTAssertEqual(post.cashflow?.amount, 50); XCTAssertEqual(post.summary?.count, 1)
        let del = try decode(CashflowMutationResult.self, #"{"ok":true,"deleted_id":9,"summary":{"net_cashflow_usd":0,"count":0}}"#)
        XCTAssertEqual(del.deletedId, "9")
    }

    func testCreateRequestEncodesSnakeCaseAndPositiveAmount() throws {
        let d = try MissionControlCoding.encoder().encode(CashflowCreateRequest(amount: -80, flowType: .withdrawal, note: "x"))
        let o = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual(o["amount"] as? Double, 80); XCTAssertEqual(o["flow_type"] as? String, "withdrawal")
        XCTAssertNil(o["occurred_at"])
    }

    func testDepositIsNotTradingGain() {
        let pts = [pt(0, -3, 500), pt(1, -2, 510), pt(2, -1, 610), pt(3, 0, 620)]
        let flows = [PortfolioCashflow(id: "d", occurredAt: now.addingTimeInterval(-1.5 * 86_400), amount: 100, flowType: .deposit)]
        let s = CashflowMath.summary(points: pts, cashflows: flows)
        XCTAssertEqual(s.rawChangeUsd, 120, accuracy: 1e-9)
        XCTAssertEqual(s.tradingPnlUsd, 20, accuracy: 1e-9)
        XCTAssertEqual(s.netCashflowUsd, 100)
        XCTAssertEqual(s.rawReturnPct, 24, accuracy: 1e-9)
        // TWR: 510/500 * (610-100)/510 * 620/610
        let twr = (510.0 / 500) * (510.0 / 510) * (620.0 / 610) - 1
        XCTAssertEqual(s.tradingReturnPct, twr * 100, accuracy: 1e-9)
        XCTAssertEqual(s.highWaterMarkUsd, 620, accuracy: 1e-9)
        XCTAssertEqual(s.drawdownFromHwmPct, 0)
    }

    func testTradingHeadlineMatchesLinkedChartAfterLateCashflow() throws {
        for (type, end) in [(CashflowType.deposit, 210.0), (.withdrawal, 10.0)] {
            let points = [pt(0, -2, 100), pt(1, -1, 110), pt(2, 0, end)]
            let flows = [PortfolioCashflow(id: "f", occurredAt: now.addingTimeInterval(-43_200), amount: 100, flowType: type)]
            let summary = CashflowMath.summary(points: points, cashflows: flows)
            let endpoint = try XCTUnwrap(CashflowMath.tradingSeries(points: points, cashflows: flows).last)
            XCTAssertEqual(summary.tradingReturnPct, endpoint.tradingReturnPct, accuracy: 1e-9)
            XCTAssertEqual(summary.tradingReturnPct, 10, accuracy: 1e-9)
        }
    }

    func testWithdrawalIsNotTradingLossAndFlowsOutsideWindowIgnored() {
        let pts = [pt(0, -2, 600), pt(1, -1, 550), pt(2, 0, 560)]
        let flows = [PortfolioCashflow(id: "w", occurredAt: now.addingTimeInterval(-1.2 * 86_400), amount: 50, flowType: .withdrawal),
                     PortfolioCashflow(id: "old", occurredAt: now.addingTimeInterval(-30 * 86_400), amount: 999, flowType: .deposit)]
        let s = CashflowMath.summary(points: pts, cashflows: flows)
        XCTAssertEqual(s.tradingPnlUsd, 10, accuracy: 1e-9)
        XCTAssertEqual(s.netCashflowUsd, -50)
        XCTAssertGreaterThan(s.tradingReturnPct, 0)
    }

    func testHighWaterMarkAndDrawdown() {
        let pts = [pt(0, -2, 500), pt(1, -1, 700), pt(2, 0, 630)]
        let s = CashflowMath.summary(points: pts, cashflows: [])
        XCTAssertEqual(s.highWaterMarkUsd, 700)
        XCTAssertEqual(s.drawdownFromHwmPct, -10, accuracy: 1e-9)
        XCTAssertEqual(CashflowMath.drawdownPct(current: 800, hwm: 700), 0)
        XCTAssertEqual(CashflowMath.summary(points: [], cashflows: []), CashflowAdjustedSummary())
    }

    func testTradingSeriesMatchesPointCount() {
        let pts = [pt(0, -1, 500), pt(1, 0, 505)]
        let s = CashflowMath.tradingSeries(points: pts, cashflows: [])
        XCTAssertEqual(s.count, 2); XCTAssertEqual(s[0].tradingReturnPct, 0); XCTAssertEqual(s[1].tradingReturnPct, 1, accuracy: 1e-9)
        XCTAssertEqual(CashflowMath.tradingSeries(points: [pt(0, 0, 1)], cashflows: []).count, 1)
    }

    func testHistoryExtrasDecodeAdditively() throws {
        let json = """
        {"range":"all","points":[{"recorded_at":"2026-12-20T15:00:00Z","total_equity":500}],
         "cashflows":[{"id":1,"occurred_at":"2026-12-20T15:00:00Z","amount":100,"flow_type":"deposit"}],
         "cashflow_summary":{"net_cashflow_usd":100,"trading_pnl_usd":"12.5","trading_return_pct":2.1,"high_water_mark_usd":640,"drawdown_from_hwm_pct":-1.2}}
        """
        let h = try decode(PortfolioHistoryResponse.self, json)
        XCTAssertEqual(h.points.count, 1)
        let x = try decode(PortfolioHistoryCashflowExtras.self, json)
        XCTAssertEqual(x.cashflows.count, 1)
        XCTAssertEqual(x.cashflowSummary?.tradingPnlUsd, 12.5)
        XCTAssertEqual(x.cashflowSummary?.highWaterMarkUsd, 640)
        XCTAssertNil(try decode(PortfolioHistoryCashflowExtras.self, "{}").cashflowSummary)
    }

    func testEquityDisplayModeLabels() {
        XCTAssertEqual(EquityDisplayMode.allCases.map(\.label), ["Raw Equity", "Trading Return %"])
    }

    // MARK: Client

    func testClientCashflowEndpoints() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { req in
            switch req.httpMethod {
            case "POST": return (201, Data(#"{"ok":true,"cashflow":{"id":3,"occurred_at":"2026-12-20T15:00:00Z","amount":100,"flow_type":"deposit"},"summary":{"net_cashflow_usd":100,"count":1}}"#.utf8))
            case "DELETE": return (200, Data(#"{"ok":true,"deleted_id":"3","summary":{"net_cashflow_usd":0,"count":0}}"#.utf8))
            default: return (200, Data(#"{"cashflows":[],"summary":{"net_cashflow_usd":0,"count":0}}"#.utf8))
            }
        }
        let c = try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session())
        _ = try await c.fetchCashflows()
        let p = try await c.createCashflow(CashflowCreateRequest(amount: 100, flowType: .deposit, note: "n"))
        XCTAssertEqual(p.cashflow?.id, "3")
        let d = try await c.deleteCashflow(id: "3")
        XCTAssertEqual(d.deletedId, "3")
        let hits = StubProtocol.seen.filter { $0.url?.path == "/api/portfolio/cashflows" }
        XCTAssertEqual(hits.map { $0.httpMethod ?? "" }, ["GET", "POST", "DELETE"])
        let body = try JSONSerialization.jsonObject(with: hits[1].httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["flow_type"] as? String, "deposit")
        XCTAssertEqual(URLComponents(url: hits[2].url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "3")
    }

    func testClientBlotterAndScorecardQueries() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { req in
            if req.url?.path == "/api/blotter" {
                return (200, Data(#"{"category":"trades","counts":{"all":3,"trades":1},"events":[{"id":"e","timestamp":"2026-12-20T15:00:00Z","category":"trades","severity":"success","title":"Filled","detail":"","source":"desk","pnl_usd":"4.5"}]}"#.utf8))
            }
            return (200, Data(#"{"ok":true,"scorecard":{"week_start":"2026-12-21","week_end":"2026-12-25","label":"W","trade_count":4,"win_count":3}}"#.utf8))
        }
        let c = try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session())
        let b = try await c.fetchBlotter(category: .trades, limit: 60)
        XCTAssertEqual(b.events.first?.pnlUsd, 4.5); XCTAssertEqual(b.count(for: .all), 3)
        let q = URLComponents(url: StubProtocol.seen[0].url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(q.first { $0.name == "category" }?.value, "trades"); XCTAssertEqual(q.first { $0.name == "limit" }?.value, "60")
        let s = try await c.generateWeeklyScorecard(week: "2026-12-21")
        XCTAssertEqual(s.weekStart, "2026-12-21"); XCTAssertEqual(s.winRatePct, 75)
        XCTAssertEqual(StubProtocol.seen.last?.httpMethod, "POST")
    }

    // MARK: Blotter

    func testBlotterDecodingTolerance() throws {
        let r = try decode(BlotterResponse.self, """
        {"generated_at":"2026-12-28T15:00:00Z","category":"all","events":[
          {"id":1,"timestamp":"2026-12-28T14:00:00Z","category":"signal","severity":"warning","title":"A"},
          {"id":2,"timestamp":"2026-12-28T14:30:00Z","category":"weird","severity":"error","title":"B","symbol":"SPY"}]}
        """)
        XCTAssertEqual(r.events.map(\.id), ["2", "1"])
        XCTAssertEqual(r.events[0].category, .system); XCTAssertEqual(r.events[0].severity, .critical)
        XCTAssertEqual(r.events[1].category, .signals); XCTAssertEqual(r.events[1].severity, .warn)
        XCTAssertEqual(r.count(for: .all), 2); XCTAssertEqual(r.count(for: .signals), 1)
        XCTAssertEqual(r.filtered(.system).count, 1)
    }

    func testDemoBlotterCoversAllCategoriesAndFilters() {
        let all = DemoRound9.blotter(now: now)
        for c in BlotterCategory.allCases { XCTAssertGreaterThan(all.count(for: c), 0, c.rawValue) }
        let trades = DemoRound9.blotter(now: now, category: .trades)
        XCTAssertTrue(trades.events.allSatisfy { $0.category == .trades })
        XCTAssertEqual(trades.count(for: .all), all.events.count)
        XCTAssertEqual(DemoRound9.blotter(now: now, limit: 3).events.count, 3)
        XCTAssertEqual(zip(all.events, all.events.dropFirst()).allSatisfy { $0.timestamp >= $1.timestamp }, true)
    }

    // MARK: Weekly scorecard

    func testWeeklyScorecardDecoding() throws {
        let s = try decode(WeeklyScorecard.self, """
        {"week_start":"2026-12-21","week_end":"2026-12-27","label":"Week of Dec 21","available_weeks":["2026-12-21","2026-12-14"],
         "trading_pnl_usd":"42.5","trading_return_pct":6.1,"net_cashflow_usd":100,"start_equity_usd":700,"end_equity_usd":842.5,
         "trade_count":8,"win_count":5,"loss_count":3,"win_rate_pct":62.5,
         "best_strategy":{"name":"ORB","pnl_usd":50,"win_rate_pct":80,"trades":5},"worst_strategy":null,
         "live_vs_shadow":{"live_pnl_usd":42.5,"shadow_pnl_usd":50,"delta_usd":-7.5},
         "ai_spend":{"total_usd":5.2,"by_provider":[{"provider":"deepseek","spend_usd":"3.2"},{"provider":"openai","spend_usd":2}]},
         "summary_note":"Good"}
        """)
        XCTAssertEqual(s.tradingPnlUsd, 42.5); XCTAssertEqual(s.availableWeeks.count, 2)
        XCTAssertEqual(s.bestStrategy?.trades, 5); XCTAssertNil(s.worstStrategy)
        XCTAssertEqual(s.liveShadowDeltaUsd, -7.5); XCTAssertEqual(s.aiSpendTotalUsd, 5.2)
        XCTAssertEqual(s.aiSpendByProvider.first?.spendUsd, 3.2); XCTAssertEqual(s.summaryNote, "Good")
        XCTAssertFalse(s.isEmpty); XCTAssertTrue(WeeklyScorecard.empty.isEmpty)
    }

    func testWeekStartIsMondayET() {
        XCTAssertEqual(WeeklyScorecard.weekStart(for: et(2026, 12, 27, 21, 0)), "2026-12-21")   // Sunday night
        XCTAssertEqual(WeeklyScorecard.weekStart(for: et(2026, 12, 28, 9, 0)), "2026-12-28")
    }

    func testDemoScorecardWeeksAndSelection() {
        let d = DemoRound9.weeklyScorecard(now: now, week: nil)
        XCTAssertEqual(d.availableWeeks.count, 4); XCTAssertEqual(d.weekStart, d.availableWeeks[0])
        let prev = DemoRound9.weeklyScorecard(now: now, week: d.availableWeeks[1])
        XCTAssertEqual(prev.weekStart, d.availableWeeks[1]); XCTAssertLessThan(prev.tradingPnlUsd, 0)
        XCTAssertEqual(DemoRound9.weeklyScorecard(now: now, week: "1999-01-04").weekStart, d.availableWeeks[0])
        XCTAssertEqual(d.liveShadowDeltaUsd, d.livePnlUsd - d.shadowPnlUsd, accuracy: 1e-9)
        XCTAssertEqual(d.aiSpendTotalUsd, 5.20, accuracy: 1e-9)
    }

    // MARK: Expected move

    func testExpectedMoveSourcesPriority() {
        let s = ExpectedMoveEngine.compute(symbol: "spy", reference: 600, atmIV: 0.2, straddle: 6, vix: 16)!
        XCTAssertEqual(s.source, .straddle); XCTAssertEqual(s.moveUsd, 5.1, accuracy: 1e-9)
        let iv = ExpectedMoveEngine.compute(symbol: "SPY", reference: 600, atmIV: 15.874)!
        XCTAssertEqual(iv.source, .atmIV); XCTAssertEqual(iv.moveUsd, 600 * 0.15874 / 252.0.squareRoot(), accuracy: 1e-9)
        let v = ExpectedMoveEngine.compute(symbol: "QQQ", reference: 500, vix: 16)!
        XCTAssertEqual(v.source, .vix); XCTAssertEqual(v.moveUsd, 500 * 0.16 * 1.25 / 252.0.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(v.source.tag, "VIX 1σ")
        let hv = ExpectedMoveEngine.compute(symbol: "SPY", reference: 100, closes: [100, 101, 100, 102, 101])!
        XCTAssertEqual(hv.source, .historical); XCTAssertEqual(hv.source.tag, "Est. HV")
        XCTAssertNil(ExpectedMoveEngine.compute(symbol: "SPY", reference: 100))
        XCTAssertNil(ExpectedMoveEngine.compute(symbol: "SPY", reference: 0, atmIV: 0.2))
    }

    func testExpectedMoveBandsAndLabel() {
        let m = ExpectedMove(symbol: "SPY", reference: 600, moveUsd: 6, source: .atmIV)
        XCTAssertEqual(m.upper, 606); XCTAssertEqual(m.lower, 594); XCTAssertEqual(m.movePct, 1)
        XCTAssertEqual(m.label, "±$6.00 (±1.00%)")
        XCTAssertNil(ExpectedMoveEngine.realizedDailyVol([1, 2]))
    }

    // MARK: What-if

    func testWhatIfLongShortAndClamp() {
        let r = WhatIfEngine.project(movePct: 1, underlying: 600, quantity: 2, accountEquity: 1200)
        XCTAssertEqual(r.pnlUsd, 12, accuracy: 1e-9); XCTAssertEqual(r.projectedPrice, 606, accuracy: 1e-9)
        XCTAssertEqual(r.positionPct, 1, accuracy: 1e-9); XCTAssertEqual(r.accountPct, 1, accuracy: 1e-9)
        let s = WhatIfEngine.project(movePct: 1, underlying: 600, quantity: 2, isLong: false, accountEquity: 1200)
        XCTAssertEqual(s.pnlUsd, -12, accuracy: 1e-9)
        XCTAssertEqual(WhatIfEngine.project(movePct: 9, underlying: 100, quantity: 1, accountEquity: 0).movePct, 5)
        XCTAssertEqual(WhatIfEngine.project(movePct: 9, underlying: 100, quantity: 1, accountEquity: 0).accountPct, 0)
        let opt = WhatIfEngine.project(movePct: -0.5, underlying: 600, quantity: 1, positionValue: 142, delta: 0.5, multiplier: 100, accountEquity: 700)
        XCTAssertEqual(opt.pnlUsd, -150, accuracy: 1e-9)
        XCTAssertEqual(WhatIfEngine.presets, [-2, -1, -0.5, 0.5, 1, 2])
    }

    func testWhatIfFromPosition() {
        let p = PositionMonitor(id: "o", symbol: "SPY", side: .short, quantity: 3, entry: 100, last: 100, target: 95, stop: 102)
        XCTAssertEqual(WhatIfEngine.project(p, movePct: -2, accountEquity: 600).pnlUsd, 6, accuracy: 1e-9)
    }

    // MARK: Pre-flight

    func testPreFlightAllPassInPrime() {
        let r = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 10, accountEquity: 700, now: et(2026, 12, 28, 10, 30),
                                                        spreadPct: 2, buyingPower: 300, costUsd: 142))
        XCTAssertEqual(r.checks.count, 5); XCTAssertEqual(r.overall, .pass); XCTAssertEqual(r.summary, "5/5")
        XCTAssertEqual(r.checks.map(\.kind), PreFlightCheckKind.allCases)
    }

    func testPreFlightFailuresAndWarnings() {
        let r = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 30, accountEquity: 700, dayPnlUsd: -40, now: et(2026, 12, 28, 15, 30),
                                                        spreadPct: nil, dayTradesUsed: 3, buyingPower: 100, costUsd: 50, dteDays: 0))
        let m = Dictionary(uniqueKeysWithValues: r.checks.map { ($0.kind, $0.status) })
        XCTAssertEqual(m[.riskSizing], .pass)          // Dec 28: no per-trade cap; $50 cost within $100 BP
        XCTAssertEqual(m[.dailyLoss], .pass)           // 40 / 740 = 5.4% vs 25% cap
        XCTAssertEqual(m[.sessionWindow], .fail)       // closeout for an expiring option
        XCTAssertEqual(m[.spreadLiquidity], .warn)
        XCTAssertEqual(m[.pdtBuyingPower], .pass)      // Dec 28: no daily trade-count cap
        XCTAssertEqual(r.overall, .fail)
        let mid = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 16, accountEquity: 700, dayPnlUsd: -26, now: et(2026, 12, 28, 12, 0),
                                                          spreadPct: 5, dayTradesUsed: 2, buyingPower: 300, costUsd: 50))
        let mm = Dictionary(uniqueKeysWithValues: mid.checks.map { ($0.kind, $0.status) })
        XCTAssertEqual(mm[.sessionWindow], .warn); XCTAssertEqual(mm[.spreadLiquidity], .warn)
        XCTAssertEqual(mm[.riskSizing], .pass); XCTAssertEqual(mm[.pdtBuyingPower], .pass)
        XCTAssertEqual(PreFlightCheckKind.sessionWindow.title, "Session Window")
    }

    // MARK: Session phase

    func testSessionPhasesET() {
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 3, 59)), .closed)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 4, 0)), .preMarket)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 9, 30)), .openDrive)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 10, 15)), .prime)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 13, 0)), .midday)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 15, 20)), .closeout)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 16, 5)), .afterHours)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 28, 20, 0)), .closed)
        XCTAssertEqual(SessionPhaseEngine.phase(at: et(2026, 12, 26, 11, 0)), .closed)   // Saturday
        XCTAssertEqual(SessionPhase.timeline.map(\.label), ["Pre-Market", "Open Drive", "Prime", "Midday", "3:20 PM Closeout", "After-Hours"])
    }

    func testSessionCountdownAndProgress() {
        let s = SessionPhaseEngine.state(at: et(2026, 12, 28, 9, 45))
        XCTAssertEqual(s.phase, .openDrive); XCTAssertEqual(s.next, .prime)
        XCTAssertEqual(s.progress, 0.5, accuracy: 1e-9); XCTAssertEqual(s.secondsToNext, 900); XCTAssertEqual(s.countdownLabel, "15:00")
        let c = SessionPhaseEngine.state(at: et(2026, 12, 28, 15, 0))
        XCTAssertEqual(c.next, .closeout); XCTAssertEqual(c.secondsToNext, 1200)
        let fri = SessionPhaseEngine.state(at: et(2027, 1, 1, 21, 0))       // Friday night -> Monday 4 AM
        XCTAssertEqual(fri.phase, .closed); XCTAssertEqual(fri.next, .preMarket)
        XCTAssertEqual(fri.secondsToNext, (3 + 24 + 24 + 4) * 3600 + 0 - 0 + 0, "Fri 21:00 → Mon 04:00 = 55h")
        XCTAssertEqual(fri.countdownLabel, "55h 00m")
        let early = SessionPhaseEngine.state(at: et(2026, 12, 28, 3, 0))
        XCTAssertEqual(early.secondsToNext, 3600)
    }

    // MARK: Milestones

    func testMilestoneLadder() {
        let l = MilestoneLadder(equity: 742.18, highWaterMark: 780)
        XCTAssertEqual(l.reached, [254, 500]); XCTAssertEqual(l.next, 1_000)
        XCTAssertEqual(l.distanceToNext ?? 0, 257.82, accuracy: 1e-9)
        XCTAssertEqual(l.drawdownFromHwmPct, (742.18 - 780) / 780 * 100, accuracy: 1e-9)
        XCTAssertFalse(l.isAtHighWaterMark)
        XCTAssertEqual(l.ladderProgress, (1 + 242.18 / 500) / 4, accuracy: 1e-9)
        let top = MilestoneLadder(equity: 6_000, highWaterMark: 10)
        XCTAssertNil(top.next); XCTAssertEqual(top.ladderProgress, 1); XCTAssertTrue(top.isAtHighWaterMark); XCTAssertEqual(top.highWaterMark, 6_000)
        XCTAssertEqual(MilestoneLadder(equity: 100, highWaterMark: 100).ladderProgress, 0)
    }

    // MARK: Recap

    func testTradeRecapMasking() {
        let t = ShadowTrade(id: "t", symbol: "SPY", side: .long, entry: 1.40, exit: 2.10, pnl: 70, closedAt: now)
        let r = TradeRecap.from(t, strategy: "ORB", riskUsd: 35)
        XCTAssertEqual(r.returnPct, 50, accuracy: 1e-9); XCTAssertEqual(r.rMultiple ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(r.amountLabel(masked: false), "+$70.00"); XCTAssertEqual(r.amountLabel(masked: true), "$•••")
        XCTAssertFalse(r.amountLabel(masked: true).contains("70"))
        XCTAssertEqual(r.returnLabel, "+50.00%"); XCTAssertEqual(r.rLabel, "+2.00R"); XCTAssertEqual(r.outcomeLabel, "WIN")
        let loss = TradeRecap.from(ShadowTrade(id: "s", symbol: "QQQ", side: .short, entry: 100, exit: 101, pnl: -1, closedAt: now), strategy: "F")
        XCTAssertEqual(loss.returnPct, -1, accuracy: 1e-9); XCTAssertEqual(loss.rLabel, "—"); XCTAssertEqual(loss.outcomeLabel, "LOSS")
        XCTAssertEqual(loss.amountLabel(masked: false), "-$1.00")
    }

    // MARK: Split layout

    func testSplitLayoutPerPosture() {
        XCTAssertTrue(SplitChartLayout.grid(requested: .four, posture: .compact) == (1, 2))
        XCTAssertTrue(SplitChartLayout.grid(requested: .two, posture: .portrait) == (1, 2))
        XCTAssertTrue(SplitChartLayout.grid(requested: .two, posture: .landscape) == (2, 1))
        XCTAssertTrue(SplitChartLayout.grid(requested: .four, posture: .tabletop) == (2, 2))
        XCTAssertEqual(SplitChartLayout.effectiveCount(requested: .one, posture: .landscape), 1)
        for p in DuoPosture.allCases { XCTAssertLessThanOrEqual(SplitChartLayout.effectiveCount(requested: .four, posture: p), p == .compact ? 2 : 4) }
    }

    func testNearestBarForSyncedCrosshair() {
        let bars = (0..<5).map { MarketBar(ts: now.addingTimeInterval(Double($0) * 60), open: 1, high: 1, low: 1, close: Double($0)) }
        XCTAssertEqual(SplitChartLayout.nearest(bars, to: now.addingTimeInterval(130))?.close, 2)
        XCTAssertNil(SplitChartLayout.nearest([], to: now))
    }

    // MARK: Store

    @MainActor
    func testStoreRound9DemoFlow() async throws {
        let demo = DemoMissionControlService(clock: { self.now })
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore(),
                                        clock: { self.now }, makeService: { _, _ in demo })
        await store.refresh()
        XCTAssertEqual(store.cashflows.cashflows.count, 2)
        XCTAssertFalse(store.blotter.events.isEmpty)
        XCTAssertEqual(store.weeklyScorecard.availableWeeks.count, 4)
        await store.loadPortfolioHistory(range: .all)
        let adj = store.cashflowAdjusted
        XCTAssertEqual(adj.netCashflowUsd, 75, accuracy: 1e-9)
        XCTAssertEqual(adj.tradingPnlUsd, adj.rawChangeUsd - 75, accuracy: 1e-9)
        XCTAssertEqual(store.tradingSeries.count, store.portfolioHistory.points.count)

        let ok1 = await store.addCashflow(amount: 50, type: .deposit, note: "test"); XCTAssertTrue(ok1)
        XCTAssertEqual(store.cashflows.cashflows.count, 3); XCTAssertEqual(store.cashflows.summary.netCashflowUsd, 125)
        let ok2 = await store.addCashflow(amount: 0, type: .deposit); XCTAssertFalse(ok2)
        XCTAssertNotNil(store.cashflowError)
        let id = store.cashflows.cashflows.first { $0.note == "test" }!.id
        let ok3 = await store.deleteCashflow(id: id); XCTAssertTrue(ok3)
        XCTAssertEqual(store.cashflows.cashflows.count, 2); XCTAssertNil(store.cashflowError)

        await store.loadBlotter(category: .alerts)
        XCTAssertEqual(store.blotterCategory, .alerts)
        XCTAssertTrue(store.blotter.events.allSatisfy { $0.category == .alerts })
        let w = store.weeklyScorecard.availableWeeks[2]
        await store.loadWeeklyScorecard(week: w)
        XCTAssertEqual(store.weeklyScorecard.weekStart, w)
        let ok4 = await store.generateWeeklyScorecard(week: w); XCTAssertTrue(ok4)
    }

    @MainActor
    func testStoreRound9SoftFailsOnOlderServer() async {
        StubProtocol.handler = { _ in (404, Data()) }
        var s = MissionControlSettings.default; s.mode = .live; s.endpoint = "https://mc.example.com"
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore(),
                                        clock: { self.now },
                                        makeService: { _, _ in try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session()) })
        store.settings = s
        await store.refreshRound9()
        XCTAssertTrue(store.cashflows.cashflows.isEmpty); XCTAssertTrue(store.blotter.events.isEmpty)
        XCTAssertTrue(store.weeklyScorecard.isEmpty)
        let ok5 = await store.addCashflow(amount: 10, type: .deposit); XCTAssertFalse(ok5)
        XCTAssertNotNil(store.cashflowError)
    }

    // MARK: Extra helpers

    func testWhatIfExactRepricer() {
        let r = WhatIfEngine.project(movePct: 2, underlying: 100, basis: 50, accountEquity: 1000) { p in max(0, p - 100) * 100 }
        XCTAssertEqual(r.projectedPrice, 102, accuracy: 1e-9); XCTAssertEqual(r.pnlUsd, 200, accuracy: 1e-9)
        XCTAssertEqual(r.positionPct, 400, accuracy: 1e-9); XCTAssertEqual(r.accountPct, 20, accuracy: 1e-9)
    }

    func testRecapFromPortfolioTrade() {
        let t = PortfolioTrade(id: "t", symbol: "SPY", strategy: "ORB", side: "short", entryPrice: 100, exitPrice: 98, pnl: 20, closedAt: now)
        let r = TradeRecap.from(t)!
        XCTAssertEqual(r.returnPct, 2, accuracy: 1e-9); XCTAssertEqual(r.strategy, "ORB"); XCTAssertNil(r.rMultiple)
        XCTAssertNil(TradeRecap.from(PortfolioTrade(id: "o", symbol: "SPY")))
    }

    @MainActor
    func testStoreExpectedMoveOnlySpyQqq() async {
        let demo = DemoMissionControlService(clock: { self.now })
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore(),
                                        clock: { self.now }, makeService: { _, _ in demo })
        await store.refresh()
        await store.loadMarketBars(symbol: "SPY", range: .oneDay)
        let m = store.expectedMove(for: "spy")
        XCTAssertNotNil(m); XCTAssertGreaterThan(m?.moveUsd ?? 0, 0)
        XCTAssertNil(store.expectedMove(for: "NVDA"))
    }
}
