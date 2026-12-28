import XCTest
@testable import MissionControl

final class Round2Tests: XCTestCase {
    private func et(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }
    private func leg(_ k: Double, _ t: String, _ side: String, _ px: Double? = nil, iv: Double? = 0.2) -> OptionLeg {
        OptionLeg(strike: k, expiry: "2026-12-31", optionType: t, side: side, qty: 1, entryPrice: px, iv: iv)
    }
    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: IV decoding

    func testIVDecodingBothKeysAndBackwardCompat() throws {
        let a = try decode(OptionLeg.self, #"{"strike":600,"expiry":"2026-12-31","option_type":"call","side":"buy","qty":1,"iv":0.18}"#)
        XCTAssertEqual(a.iv, 0.18)
        let b = try decode(OptionLeg.self, #"{"strike":600,"expiry":"2026-12-31","option_type":"put","side":"sell","qty":1,"implied_volatility":"22"}"#)
        XCTAssertEqual(b.iv!, 0.22, accuracy: 1e-9)
        let c = try decode(OptionLeg.self, #"{"strike":600,"expiry":"2026-12-31","option_type":"put","side":"sell","qty":1}"#)
        XCTAssertNil(c.iv)
        let p = try decode(PortfolioOpenPosition.self, #"{"symbol":"SPY","instrument_type":"option","implied_volatility":0.3,"legs":[{"strike":600,"expiry":"2026-12-31","option_type":"call","side":"buy","qty":1}]}"#)
        XCTAssertEqual(p.details.iv, 0.3)
        let round = try MissionControlCoding.decoder().decode(OptionLeg.self, from: MissionControlCoding.encoder().encode(a))
        XCTAssertEqual(round.iv, 0.18)
        XCTAssertEqual(OptionIV.resolve(leg: nil, position: nil, vix: 16), 0.16, accuracy: 1e-12)
        XCTAssertEqual(OptionIV.resolve(), 0.20)
        XCTAssertEqual(OptionIV.resolve(leg: 0.3, vix: 16), 0.3)
    }

    // MARK: Black-Scholes

    func testBlackScholesKnownValuesAndParity() {
        XCTAssertEqual(BlackScholes.normCDF(0), 0.5, accuracy: 1e-12)
        XCTAssertEqual(BlackScholes.normCDF(1.96), 0.975, accuracy: 1e-3)
        // Hull: S=42 K=40 r=10% sigma=20% T=0.5 -> C=4.76, P=0.81
        XCTAssertEqual(BlackScholes.call(spot: 42, strike: 40, years: 0.5, vol: 0.2, rate: 0.1), 4.76, accuracy: 0.01)
        XCTAssertEqual(BlackScholes.put(spot: 42, strike: 40, years: 0.5, vol: 0.2, rate: 0.1), 0.81, accuracy: 0.01)
        let c = BlackScholes.call(spot: 600, strike: 605, years: 0.1, vol: 0.18, rate: 0.045)
        let p = BlackScholes.put(spot: 600, strike: 605, years: 0.1, vol: 0.18, rate: 0.045)
        XCTAssertEqual(c - p, 600 - 605 * exp(-0.045 * 0.1), accuracy: 1e-6)
        XCTAssertEqual(BlackScholes.call(spot: 610, strike: 600, years: 0, vol: 0.2), 10)
        XCTAssertEqual(BlackScholes.put(spot: 610, strike: 600, years: 0, vol: 0.2), 0)
        XCTAssertGreaterThan(BlackScholes.delta(spot: 600, strike: 600, years: 0.1, vol: 0.2, isCall: true), 0.5)
    }

    // MARK: Payoffs

    func testLongCallPayoff() {
        let s = OptionsStrategy(name: "Long Call", underlying: "SPY", legs: [leg(600, "call", "buy", 3)], spot: 600, dte: 5)
        XCTAssertEqual(s.expirationPnL(at: 590), -300, accuracy: 1e-9)
        XCTAssertEqual(s.expirationPnL(at: 610), 700, accuracy: 1e-9)
        let a = OptionsPayoffEngine.analyze(s)
        XCTAssertEqual(a.breakevens, [603])
        XCTAssertNil(a.maxProfit); XCTAssertEqual(a.maxLoss!, -300, accuracy: 1e-9); XCTAssertNil(a.riskRewardRatio)
        XCTAssertFalse(a.points.isEmpty)
        // T+0 above expiration value when OTM (time value left)
        XCTAssertGreaterThan(s.currentPnL(at: 598), s.expirationPnL(at: 598))
    }

    func testLongPutUnboundedNoMoreThanStrike() {
        let s = OptionsStrategy(name: "Long Put", underlying: "SPY", legs: [leg(600, "put", "buy", 2)], spot: 600, dte: 3)
        let m = OptionsPayoffEngine.extremes(s)
        XCTAssertEqual(m.maxProfit!, (600 - 2) * 100, accuracy: 1e-6)
        XCTAssertEqual(m.maxLoss!, -200, accuracy: 1e-9)
        XCTAssertEqual(OptionsPayoffEngine.breakevens(s), [598])
    }

    func testBullPutCreditSpread() {
        let s = OptionsStrategy(name: "BPS", underlying: "SPY", legs: [leg(595, "put", "sell", 2.0), leg(590, "put", "buy", 1.0)], spot: 600, dte: 5)
        XCTAssertTrue(s.isCredit); XCTAssertEqual(s.netPremiumUSD, 100, accuracy: 1e-9)
        let a = OptionsPayoffEngine.analyze(s)
        XCTAssertEqual(a.maxProfit!, 100, accuracy: 1e-9); XCTAssertEqual(a.maxLoss!, -400, accuracy: 1e-9)
        XCTAssertEqual(a.breakevens, [594]); XCTAssertEqual(a.riskRewardRatio!, 0.25, accuracy: 1e-9)
        XCTAssertEqual(a.points.first { $0.price >= 620 }?.expirationPct ?? 0, 25, accuracy: 1e-6)
    }

    func testBearCallCreditAndBullCallDebit() {
        var bc = WhatIfPreset.bearCallCredit(spot: 600, short: 605, long: 610, dte: 5)
        bc.netPremiumOverride = -1.5
        let a = OptionsPayoffEngine.analyze(bc)
        XCTAssertEqual(a.maxProfit!, 150, accuracy: 1e-9); XCTAssertEqual(a.maxLoss!, -350, accuracy: 1e-9)
        XCTAssertEqual(a.breakevens, [606.5])
        let d = OptionsStrategy(name: "BCS", underlying: "SPY", legs: [leg(600, "call", "buy", 3), leg(605, "call", "sell", 1)], spot: 600, dte: 5)
        let b = OptionsPayoffEngine.analyze(d)
        XCTAssertEqual(b.maxProfit!, 300, accuracy: 1e-9); XCTAssertEqual(b.maxLoss!, -200, accuracy: 1e-9)
        XCTAssertEqual(b.breakevens, [602]); XCTAssertEqual(b.riskRewardRatio!, 1.5, accuracy: 1e-9)
    }

    func testIronCondor() {
        let s = OptionsStrategy(name: "IC", underlying: "SPY", legs: DemoMissionControlService.demoIronCondorLegs, spot: 610, dte: 7)
        // credit = 1.05 + 0.98 - 0.62 - 0.55 = 0.86
        let a = OptionsPayoffEngine.analyze(s)
        XCTAssertEqual(a.maxProfit!, 86, accuracy: 1e-6); XCTAssertEqual(a.maxLoss!, -414, accuracy: 1e-6)
        XCTAssertEqual(a.breakevens.count, 2)
        XCTAssertEqual(a.breakevens[0], 594.14, accuracy: 1e-6); XCTAssertEqual(a.breakevens[1], 625.86, accuracy: 1e-6)
    }

    func testArbitraryLegsAndCurveFields() {
        // Straddle with BS-priced premiums (no entry price)
        let s = OptionsStrategy(name: "Straddle", underlying: "QQQ", legs: [leg(500, "call", "buy", nil), leg(500, "put", "buy", nil)], spot: 500, dte: 10)
        let a = OptionsPayoffEngine.analyze(s, steps: 40)
        XCTAssertEqual(a.breakevens.count, 2); XCTAssertNil(a.maxProfit)
        XCTAssertLessThan(a.maxLoss!, 0)
        XCTAssertTrue(a.points.contains { $0.price == 500 })
        let p = a.points[0]
        XCTAssertEqual(p.expirationPct, p.expirationPnl / s.capitalBasis * 100, accuracy: 1e-9)
        XCTAssertEqual(OptionsPayoffEngine.analyze(OptionsStrategy(name: "x", underlying: "SPY", legs: [], spot: 1, dte: 1)).breakevens, [])
    }

    func testTimeDecayHeatmap() {
        let s = OptionsStrategy(name: "Long Call", underlying: "SPY", legs: [leg(600, "call", "buy", 3)], spot: 600, dte: 6)
        let h = OptionsPayoffEngine.heatmap(s, rows: 7)
        XCTAssertEqual(h.prices.count, 7); XCTAssertEqual(h.columns.map(\.label), ["Now", "Mid", "Exp"])
        XCTAssertEqual(h.cells.count, 21)
        XCTAssertTrue(h.prices == h.prices.sorted(by: >))
        XCTAssertTrue(h.cells.allSatisfy { (-1...1).contains($0.heat) })
        XCTAssertEqual(h.cells.map { abs($0.heat) }.max()!, 1, accuracy: 1e-9)
        let mid = h.prices.count / 2
        // ATM: theta decay -> Now >= Mid >= Exp
        let now = h.cell(row: mid, column: 0)!.pnl, m = h.cell(row: mid, column: 1)!.pnl, e = h.cell(row: mid, column: 2)!.pnl
        XCTAssertGreaterThanOrEqual(now, m); XCTAssertGreaterThanOrEqual(m, e)
        XCTAssertEqual(e, s.expirationPnL(at: h.prices[mid]), accuracy: 1e-9)
        XCTAssertEqual(OptionsPayoffEngine.heatmap(OptionsStrategy(name: "0", underlying: "Q", legs: [leg(500, "call", "buy", 1)], spot: 500, dte: 0.3)).columns.last?.label, "Close")
    }

    // MARK: Presets & countdown

    func testWhatIfPresetsAnchorToLivePrice() {
        for p in WhatIfPreset.allCases {
            let s = p.strategy(spot: 612.4, iv: 0.16)
            XCTAssertEqual(s.underlying, p.underlying); XCTAssertFalse(s.legs.isEmpty)
            XCTAssertTrue(s.legs.allSatisfy { abs($0.strike - 612) <= 20 })
        }
        XCTAssertEqual(WhatIfPreset.spyBullPut.strategy(spot: 600).legs.map(\.strike), [596, 595], "$1 wide, inside 25% of $254")
        XCTAssertTrue(WhatIfPreset.spyBullPut.strategy(spot: 600).isCredit)
        XCTAssertFalse(WhatIfPreset.spyCallDebit.strategy(spot: 600).isCredit)
        XCTAssertEqual(WhatIfPreset.spyIronCondor.strategy(spot: 600).legs.count, 4)
        XCTAssertEqual(WhatIfPreset.qqq0DTECall.strategy(spot: 520).legs.count, 1)
        let o = WhatIfPreset.spyBullPut.strategy(spot: 600, contracts: 2, netPremium: -1.2)
        XCTAssertEqual(OptionsPayoffEngine.extremes(o).maxProfit!, 240, accuracy: 1e-9)
    }

    func testFlatCloseoutCountdown() {
        // Mon 2026-12-28
        XCTAssertEqual(FlatCloseoutClock.status(at: et(2026, 12, 28, 14, 20)), .countingDown(remaining: 3600))
        XCTAssertEqual(FlatCloseoutClock.label(at: et(2026, 12, 28, 15, 19, 30)), "Flat by 3:20 PM ET in 0:00:30")
        XCTAssertEqual(FlatCloseoutClock.status(at: et(2026, 12, 28, 15, 30)), .flatWindow)
        XCTAssertEqual(FlatCloseoutClock.status(at: et(2026, 12, 28, 9, 0)), .marketClosed)
        XCTAssertEqual(FlatCloseoutClock.status(at: et(2026, 12, 28, 16, 0)), .marketClosed)
        XCTAssertEqual(FlatCloseoutClock.label(at: et(2026, 12, 27, 12, 0)), "Market Closed · Next 3:20 PM ET Flat")
        XCTAssertEqual(FlatCloseoutClock.countdown(3725), "1:02:05")
        XCTAssertEqual(OptionsPayoffEngine.dte(expiry: "2026-12-31", now: et(2026, 12, 28, 16, 0))!, 3, accuracy: 1e-9)
    }

    func testPositionToPayoffUsesIVFallbacks() {
        let v = OptionStrategyView(id: "x", underlying: "SPY", strategyName: "BPS", legs: [leg(595, "put", "sell", iv: nil), leg(590, "put", "buy", iv: nil)],
                                   quantity: 1, netDebitCredit: 1.0, netType: "credit", dte: 4, targetPrice: nil, stopLoss: nil, livePnL: nil, isMultiLeg: true)
        let s = v.payoffStrategy(spot: 600, vix: 18)
        XCTAssertEqual(s.defaultIV, 0.18, accuracy: 1e-12); XCTAssertEqual(s.netPremium, -1)
        XCTAssertEqual(s.iv(for: s.legs[0]), 0.18, accuracy: 1e-12)
        XCTAssertEqual(v.payoffStrategy(spot: 600, vix: nil).defaultIV, 0.2)
    }

    // MARK: Preservation ladder

    func testPreservationLadderTiers() {
        let a = PreservationLadderState.compute(equity: 742.18, dailyLossUSD: 60, tradesCount: 1)
        XCTAssertEqual(a.tier, .growth); XCTAssertEqual(a.maxRiskPct, 25); XCTAssertEqual(a.maxRiskUSD, 185.545, accuracy: 1e-9)
        XCTAssertEqual(a.dailyLossCapUSD, 742.18 * 0.25, accuracy: 1e-9) // Dec 28: 25% daily equity loss cap
        XCTAssertEqual(a.nextMilestone, 1000); XCTAssertEqual(a.distanceToNext!, 257.82, accuracy: 1e-9)
        XCTAssertEqual(a.tradesRemaining, 1); XCTAssertFalse(a.lossCapBreached)
        XCTAssertEqual(a.milestones.map(\.label), ["$0", "Now", "$1,000", "$5,000"])
        let b = PreservationLadderState.compute(equity: 4999.99, dailyLossUSD: 0, tradesCount: 2)
        XCTAssertEqual(b.tier, .tenPercent); XCTAssertEqual(b.maxRiskPct, 10); XCTAssertEqual(b.nextMilestone, 5000); XCTAssertTrue(b.tradesExhausted)
        let c = PreservationLadderState.compute(equity: 5000, dailyLossUSD: 2000, tradesCount: 0)
        XCTAssertEqual(c.tier, .preservation); XCTAssertEqual(c.maxRiskPct, 5); XCTAssertNil(c.nextMilestone); XCTAssertTrue(c.lossCapBreached)
        XCTAssertEqual(c.dailyLossUsedFraction, 1); XCTAssertEqual(c.progressToNext, 1)
        XCTAssertEqual(PreservationLadderState.compute(equity: 50_000, dailyLossUSD: 0, tradesCount: 0).maxRiskPct, 2)
        let mid = PreservationLadderState.maxRiskPct(for: 12_500)
        XCTAssertTrue((2...5).contains(mid))
        XCTAssertEqual(PreservationLadderState.compute(equity: 0, dailyLossUSD: 0, tradesCount: 0).dailyLossUsedFraction, 0)
        XCTAssertNil(PreservationLadderState.from(hub: .unsynced))
        let hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "0642", totalEquity: 1200, cash: 0, buyingPower: 0, dayRealizedPnL: -50, dailyTradesCount: 1))
        let l = PreservationLadderState.from(hub: hub)!
        XCTAssertEqual(l.tier, .tenPercent); XCTAssertEqual(l.dailyLossUsedUSD, 50); XCTAssertEqual(l.dailyTradesLimit, 2)
    }

    // MARK: Scorecard

    func testScorecardDecoding() throws {
        let json = #"""
        {"source":"server","base_equity":700,"rows":[
          {"name":"ORB + VWAP hold","kind":"live","rating":7,"weight_pct":40,"trade_count":4,"wins":3,"losses":1,"total_pnl":"120.5","win_rate":0.75,"profit_factor":2.4,"avg_win":60,"avg_loss":-30},
          {"strategy":"orb:spy","source":"shadow","symbol":"spy","trades":10,"pnl":44}],
         "curves":[{"kind":"live","points":[{"ts":"2026-12-21T15:00:00Z","pnl":10,"pct":1.4},{"ts":"2026-12-20T15:00:00Z","pnl":5,"pct":0.7}]}]}
        """#
        let r = try decode(StrategyScorecardResponse.self, json)
        XCTAssertEqual(r.rows.count, 2); XCTAssertEqual(r.liveRows.first?.rating, 5); XCTAssertEqual(r.liveRows.first?.winRatePct, 75)
        XCTAssertEqual(r.liveRows.first?.totalPnL, 120.5); XCTAssertEqual(r.shadowRows.first?.symbol, "SPY")
        XCTAssertEqual(r.shadowRows.first?.tradeCount, 10); XCTAssertNil(r.shadowRows.first?.profitFactor)
        XCTAssertEqual(r.curves.first?.label, "Live Playbook"); XCTAssertEqual(r.curves.first?.points.first?.pnl, 5)
        XCTAssertEqual(r.baseEquity, 700)
        XCTAssertTrue(try decode(StrategyScorecardResponse.self, "{}").isEmpty)
    }

    func testRowStats() {
        let r = StrategyScorecardRow.stats(name: "x", kind: .live, pnls: [100, -50, 50, -25])
        XCTAssertEqual(r.winRatePct, 50); XCTAssertEqual(r.profitFactor!, 2, accuracy: 1e-9)
        XCTAssertEqual(r.avgWin, 75); XCTAssertEqual(r.avgLoss, -37.5); XCTAssertEqual(r.totalPnL, 75)
        let e = StrategyScorecardRow.stats(name: "e", kind: .live, rating: 4, weightPct: 30, pnls: [])
        XCTAssertEqual(e.tradeCount, 0); XCTAssertEqual(e.totalPnL, 0); XCTAssertNil(e.winRatePct); XCTAssertNil(e.profitFactor)
        XCTAssertEqual(e.rating, 4); XCTAssertEqual(e.weightPct, 30)
    }

    func testLocalFallbackNoFakeTrades() {
        let hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "0642", totalEquity: 800, cash: 800, buyingPower: 800),
                               strategies: [PortfolioStrategy(name: "ORB", rating: 4, weightPct: 60), PortfolioStrategy(name: "EMA", rating: 3, weightPct: 40)])
        let shadow = [ShadowStrategy(id: "orb:spy", name: "ORB SPY", summary: "", virtualPnL: 30, winRate: 0.5, maxDrawdown: 10,
                                     trades: [ShadowTrade(id: "1", symbol: "SPY", side: .long, entry: 1, exit: 2, pnl: 30, closedAt: t0)]),
                      ShadowStrategy(id: "orb:vix", name: "ORB VIX", summary: "", virtualPnL: 99, winRate: 1, maxDrawdown: 0, trades: [])]
        let r = StrategyScorecard.local(hub: hub, shadow: shadow)
        XCTAssertEqual(r.liveRows.map(\.name), ["ORB", "EMA"])
        XCTAssertTrue(r.liveRows.allSatisfy { $0.tradeCount == 0 && $0.totalPnL == 0 && $0.winRatePct == nil })
        XCTAssertEqual(r.liveRows.first?.rating, 4)
        XCTAssertEqual(r.shadowRows.count, 1); XCTAssertEqual(r.shadowRows.first?.symbol, "SPY")
        XCTAssertEqual(r.curves.map(\.id), ["live", "shadow-SPY", "shadow-QQQ"])
        XCTAssertTrue(r.curves[0].points.isEmpty); XCTAssertEqual(r.curves[1].last?.pnl, 30)
        XCTAssertEqual(r.curves[1].last!.pct, 30 / 800 * 100, accuracy: 1e-9)
        XCTAssertEqual(StrategyScorecard.resolve(server: nil, hub: hub, shadow: shadow).source, "local")
        XCTAssertEqual(StrategyScorecard.resolve(server: .empty, hub: hub, shadow: shadow).source, "local")
        let srv = StrategyScorecardResponse(rows: [StrategyScorecardRow(name: "S", kind: .live)])
        let res = StrategyScorecard.resolve(server: srv, hub: hub, shadow: shadow)
        XCTAssertEqual(res.source, "server"); XCTAssertEqual(res.curves.count, 3)
    }

    func testClientScorecardPath() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (200, Data(#"{"rows":[{"name":"A","kind":"live"}]}"#.utf8)) }
        let c = try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session())
        let r = try await c.fetchStrategyScorecard()
        XCTAssertEqual(r.rows.first?.name, "A")
        XCTAssertEqual(StubProtocol.seen.last?.url?.path, "/api/strategies/scorecard")
    }

    @MainActor
    func testStoreScorecardDemoAndFallback() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r2.\(UUID())")!, secrets: InMemorySecretStore())
        await store.refresh()
        let ok = await store.loadStrategyScorecard()
        XCTAssertTrue(ok); XCTAssertEqual(store.strategyScorecard.source, "demo")
        XCTAssertFalse(store.strategyScorecard.rows.isEmpty)
        XCTAssertNotNil(store.livePrice("SPY"))
        XCTAssertNotNil(store.preservationLadder)
        let s2 = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r2.\(UUID())")!, secrets: InMemorySecretStore(),
                                     makeService: { _, _ in R2StubService() })
        let ok2 = await s2.loadStrategyScorecard()
        XCTAssertFalse(ok2); XCTAssertEqual(s2.strategyScorecard.source, "local"); XCTAssertNil(s2.chartError)
    }
}

private struct R2StubService: MissionControlService {
    func heartbeats() async throws -> [MachineHeartbeat] { [] }
    func market() async throws -> [MarketIndicators] { [] }
    func positions() async throws -> [PositionMonitor] { [] }
    func shadow() async throws -> [ShadowStrategy] { [] }
    func catalysts() async throws -> [NewsHeadline] { [] }
    func packets() async throws -> [EventPacket] { [] }
    func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: true, message: "", sentAt: t0) }
}
