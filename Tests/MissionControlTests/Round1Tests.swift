import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

private struct StubService: MissionControlService {
    var error: Error?
    func heartbeats() async throws -> [MachineHeartbeat] { [] }
    func market() async throws -> [MarketIndicators] { [] }
    func positions() async throws -> [PositionMonitor] { [] }
    func shadow() async throws -> [ShadowStrategy] { [] }
    func catalysts() async throws -> [NewsHeadline] { [] }
    func packets() async throws -> [EventPacket] { [] }
    func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: true, message: "", sentAt: t0) }
    func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse {
        if let error { throw error }
        return MarketBarsResponse(symbol: symbol, range: range, bars: [MarketBar(ts: t0, open: 1, high: 2, low: 0.5, close: 1.5)])
    }
    func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse {
        if let error { throw error }
        return PortfolioHistoryResponse(range: range, accountMask: "0642", points: [PortfolioHistoryPoint(id: "1", recordedAt: t0, totalEquity: 254.09)])
    }
    func decisions(symbol: String?, action: DecisionAction?, limit: Int) async throws -> DecisionsResponse {
        if let error { throw error }
        return DecisionsResponse(decisions: [])
    }
}

final class Round1Tests: XCTestCase {
    private func dec<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testDecodesMarketBars() throws {
        let r = try dec(MarketBarsResponse.self, """
        {"symbol":"spy","range":"1d","timeframe":"5m","source":"yahoo",
         "overlays":{"orb_high":"612.5","orb_low":609.1,"support":[608],"resistance":[615,618],
                     "position":{"entry":611.2,"target":616,"stop":609.4,"side":"long","strategy_name":"ORB"}},
         "stats":{"price":612.4,"day_change":1.2,"day_change_pct":0.2,"day_high":613,"day_low":609,"rvol":1.4,"atr":3.1,"vwap":611.9,"ema9":612,"ema20":611.5,"rsi14":55.2},
         "bars":[{"ts":"2026-12-24T14:35:00.000Z","open":"611","high":612,"low":610.5,"close":611.8,"volume":"120000","vwap":611.4,"ema9":null,"ema20":null,"rsi14":null},
                 {"ts":"2026-12-24T14:30:00Z","open":610,"high":611,"low":609.5,"close":611,"volume":90000}]}
        """)
        XCTAssertEqual(r.symbol, "SPY"); XCTAssertEqual(r.range, .oneDay); XCTAssertEqual(r.source, "yahoo")
        XCTAssertEqual(r.bars.count, 2); XCTAssertLessThan(r.bars[0].ts, r.bars[1].ts)
        XCTAssertEqual(r.bars[1].open, 611); XCTAssertEqual(r.bars[1].volume, 120000); XCTAssertNil(r.bars[1].ema9)
        XCTAssertEqual(r.overlays.orbHigh, 612.5); XCTAssertEqual(r.overlays.resistance, [615, 618])
        XCTAssertEqual(r.overlays.position?.strategyName, "ORB"); XCTAssertEqual(r.stats.rsi14, 55.2)
        XCTAssertEqual(r.rangeChange, 611.8 - 610, accuracy: 1e-9)
        XCTAssertEqual(r.bar(nearest: r.bars[1].ts.addingTimeInterval(10))?.close, 611.8)
    }

    func testMarketBarsNullPositionAndRangeMapping() throws {
        let r = try dec(MarketBarsResponse.self, #"{"symbol":"QQQ","range":"5d","overlays":{"position":null,"support":[],"resistance":[]},"stats":{},"bars":[]}"#)
        XCTAssertNil(r.overlays.position); XCTAssertEqual(r.timeframe, "15m")
        XCTAssertEqual(ChartRange.oneDay.timeframe, "5m"); XCTAssertEqual(ChartRange.oneMonth.timeframe, "1d")
        XCTAssertEqual(ChartRange.allCases.map(\.label), ["1D", "5D", "1M"])
    }

    func testDecodesPortfolioHistory() throws {
        let h = try dec(PortfolioHistoryResponse.self, """
        {"range":"all","account_mask":"0642","start_equity":"254.09","end_equity":254.09,"total_return_usd":0,"total_return_pct":0,
         "milestones":[{"label":"$1,000 (10% risk tier)","value":1000,"risk_label":"10% risk"},{"label":"$5,000 (preservation tier)","value":5000,"risk_label":"2-5% preservation"}],
         "points":[{"id":1,"recorded_at":"2026-12-26 23:56:49.9+00","total_equity":"254.09","cash":"254.09","buying_power":254.09,"day_pnl":0,"total_pnl":0}]}
        """)
        XCTAssertEqual(h.range, .all); XCTAssertEqual(h.accountMask, "0642")
        XCTAssertEqual(h.points.first?.totalEquity, 254.09); XCTAssertEqual(h.points.first?.id, "1")
        XCTAssertEqual(h.milestones.map(\.value), [1000, 5000]); XCTAssertEqual(h.totalReturnUSD, 0)
        XCTAssertEqual(EquityRange.allCases.map(\.label), ["1D", "1W", "1M", "ALL"])
    }

    func testPortfolioHistoryComputesReturnWhenMissing() throws {
        let h = try dec(PortfolioHistoryResponse.self, #"{"range":"1w","points":[{"recorded_at":"2026-12-20T00:00:00Z","total_equity":200},{"recorded_at":"2026-12-21T00:00:00Z","total_equity":250}]}"#)
        XCTAssertEqual(h.totalReturnUSD, 50); XCTAssertEqual(h.totalReturnPct, 25, accuracy: 1e-9)
        XCTAssertEqual(h.milestones, PortfolioMilestone.defaults)
    }

    func testPortfolioHistoryMarksTheLastRecordedBalance() throws {
        let point = #""points":[{"recorded_at":"2026-12-20T00:00:00Z","total_equity":200}]"#
        XCTAssertTrue(try dec(PortfolioHistoryResponse.self, #"{"range":"1d","stale_fallback":true,\#(point)}"#).staleFallback)
        XCTAssertFalse(try dec(PortfolioHistoryResponse.self, #"{"range":"1d",\#(point)}"#).staleFallback)
    }

    func testDecodesDecisions() throws {
        let r = try dec(DecisionsResponse.self, """
        {"decisions":[{"id":"d1","timestamp":"2026-12-24T15:00:00Z","symbol":"spy","action":"enter","day_type":"trend","strategy":"ORB",
           "catalyst_summary":"CPI","technical_triggers":["ORB break","VWAP hold"],"risk_math":{"risk_pct":10,"risk_usd":"25.4","entry":611,"stop":609,"target":615,"reward_risk":2},
           "rationale":"Clean break","post_trade_lesson":null,"trade_id":"t1"},
          {"symbol":"TSLA","action":"skip","technical_triggers":"RVOL low","rationale":"No edge"}],
         "counts":{"all":2,"enter":1,"trim":0,"exit":0,"skip":1}}
        """)
        XCTAssertEqual(r.decisions.count, 2)
        let d = r.decisions[0]
        XCTAssertEqual(d.symbol, "SPY"); XCTAssertEqual(d.action, .enter); XCTAssertEqual(d.thought.technicalTriggers.count, 2)
        XCTAssertEqual(d.thought.riskMath.riskUSD, 25.4); XCTAssertEqual(d.thought.riskMath.rewardRisk, 2); XCTAssertEqual(d.tradeId, "t1")
        XCTAssertEqual(r.decisions[1].thought.technicalTriggers, ["RVOL low"]); XCTAssertFalse(r.decisions[1].id.isEmpty)
        XCTAssertEqual(r.counts.skip, 1); XCTAssertEqual(r.filtered(.skip).count, 1); XCTAssertEqual(r.counts.count(nil), 2)
        XCTAssertEqual(DecisionAction.allCases.map(\.rawValue), ["enter", "trim", "exit", "skip"])
    }

    func testDecisionsBareArrayAndBadActionFailsRow() throws {
        let r = try dec(DecisionsResponse.self, #"[{"symbol":"SPY","action":"exit","rationale":"done"}]"#)
        XCTAssertEqual(r.counts.exit, 1)
        XCTAssertThrowsError(try dec(TradeDecision.self, #"{"symbol":"SPY","action":"buy","rationale":"x"}"#))
    }

    func testTradeThoughtProcessAndReasoning() throws {
        let hub = try MissionControlClient.decodePortfolio(Data("""
        {"synced":true,"account":{"account_mask":"0642","total_equity":"254.09"},
         "trades":[{"id":"t1","symbol":"SPY","thought_process":{"day_type":"trend","technical_triggers":["ORB"],"rationale":"Break"}},
                   {"id":"t2","symbol":"QQQ","reasoning":{"strategy":"EMA","post_trade_lesson":"Wait"}},
                   {"id":"t3","symbol":"NVDA","reasoning":"Plain text why"},
                   {"id":"t4","symbol":"TSLA"}]}
        """.utf8))
        XCTAssertEqual(hub.account?.totalEquity, 254.09)
        XCTAssertEqual(hub.trades[0].thoughtProcess?.dayType, "trend")
        XCTAssertEqual(hub.trades[1].thoughtProcess?.postTradeLesson, "Wait")
        XCTAssertEqual(hub.trades[2].thoughtProcess?.rationale, "Plain text why")
        XCTAssertNil(hub.trades[3].thoughtProcess)
    }

    func testPositionThoughtProcess() throws {
        let p = try dec([PositionMonitor].self, #"[{"symbol":"SPY","entry":1,"reasoning":{"rationale":"why"}},{"symbol":"QQQ","entry":2}]"#)
        XCTAssertEqual(p[0].thoughtProcess?.rationale, "why"); XCTAssertNil(p[1].thoughtProcess)
    }

    func testClientRoutesAndQueries() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { req in
            switch req.url!.path {
            case "/api/market/bars": return (200, Data(#"{"symbol":"NVDA","range":"5d","bars":[]}"#.utf8))
            case "/api/portfolio/history": return (200, Data(#"{"range":"1w","points":[]}"#.utf8))
            case "/api/decisions": return (200, Data(#"{"decisions":[],"counts":{"all":0,"enter":0,"trim":0,"exit":0,"skip":0}}"#.utf8))
            default: return (404, Data())
            }
        }
        let c = try MissionControlClient(endpoint: "https://example.com", apiKey: "k", session: StubProtocol.session())
        let b = try await c.marketBars(symbol: "nvda", range: .fiveDay)
        XCTAssertEqual(b.symbol, "NVDA")
        _ = try await c.portfolioHistory(range: .oneWeek)
        _ = try await c.decisions(symbol: "spy", action: .skip, limit: 10)
        let qs = StubProtocol.seen.map { $0.url!.query ?? "" }
        XCTAssertTrue(qs[0].contains("symbol=NVDA") && qs[0].contains("range=5d"))
        XCTAssertTrue(qs[1].contains("range=1w"))
        XCTAssertTrue(qs[2].contains("limit=10") && qs[2].contains("symbol=SPY") && qs[2].contains("action=skip"))
    }

    func testDemoServiceRound1() async throws {
        let demo = DemoMissionControlService(clock: { t0 })
        for r in ChartRange.allCases {
            let b = try await demo.marketBars(symbol: "SPY", range: r)
            XCTAssertFalse(b.bars.isEmpty); XCTAssertEqual(b.range, r)
            XCTAssertNotNil(b.bars.last?.rsi14); XCTAssertNotNil(b.overlays.position)
            XCTAssertTrue(b.bars.allSatisfy { $0.high >= max($0.open, $0.close) && $0.low <= min($0.open, $0.close) })
        }
        let none = try await demo.marketBars(symbol: "TSLA", range: .oneDay)
        XCTAssertNil(none.overlays.position)
        let h = try await demo.portfolioHistory(range: .all)
        XCTAssertGreaterThan(h.points.count, 1); XCTAssertEqual(h.accountMask, "0642"); XCTAssertEqual(h.milestones.count, 2)
        let d = try await demo.decisions(symbol: nil, action: .skip, limit: 50)
        XCTAssertTrue(d.decisions.allSatisfy { $0.action == .skip }); XCTAssertEqual(d.counts.all, 5)
        let hub = try await demo.portfolio()
        XCTAssertNotNil(hub.trades.first?.thoughtProcess)
    }

    @MainActor
    func testStoreLoadsRound1State() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r1.\(UUID())")!, secrets: InMemorySecretStore(),
                                        makeService: { _, _ in StubService() })
        let ok = await store.loadMarketBars(symbol: "spy", range: .oneDay)
        XCTAssertTrue(ok); XCTAssertNotNil(store.bars(for: "SPY", range: .oneDay))
        await store.loadPortfolioHistory(range: .all)
        XCTAssertEqual(store.portfolioHistory.points.first?.totalEquity, 254.09)
        await store.loadDecisions()
        XCTAssertEqual(store.decisions.counts.all, 0); XCTAssertNil(store.chartError)
    }

    @MainActor
    func testStoreIgnoresCancellation() async {
        for err: Error in [CancellationError(), URLError(.cancelled)] {
            let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r1.\(UUID())")!, secrets: InMemorySecretStore(),
                                            makeService: { _, _ in StubService(error: err) })
            await store.loadMarketBars(symbol: "SPY", range: .oneDay)
            await store.loadPortfolioHistory(range: .all)
            await store.loadDecisions()
            XCTAssertNil(store.chartError); XCTAssertNil(store.lastError)
        }
    }

    @MainActor
    func testStoreSurfacesRealErrors() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r1.\(UUID())")!, secrets: InMemorySecretStore(),
                                        makeService: { _, _ in StubService(error: MissionControlError.http(500)) })
        let ok = await store.loadDecisions()
        XCTAssertFalse(ok); XCTAssertNotNil(store.chartError); XCTAssertNil(store.lastError)
    }

    @MainActor
    func testDemoStoreRound1EndToEnd() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r1.\(UUID())")!, secrets: InMemorySecretStore())
        XCTAssertTrue(store.isDemo)
        await store.loadMarketBars(symbol: "QQQ", range: .fiveDay)
        await store.loadPortfolioHistory(range: .oneMonth)
        await store.loadDecisions(action: .enter)
        XCTAssertFalse(store.bars(for: "QQQ", range: .fiveDay)?.bars.isEmpty ?? true)
        XCTAssertFalse(store.portfolioHistory.points.isEmpty)
        XCTAssertTrue(store.decisions.decisions.allSatisfy { $0.action == .enter })
    }
}
