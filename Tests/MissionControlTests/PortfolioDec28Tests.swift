import XCTest
@testable import MissionControl

/// Dec 28 standing rules + Portfolio fixes: 25% daily equity loss cap, no per-trade cap, no daily trade-count cap,
/// 0DTE flat by 3:20 PM ET (non-0DTE swings may hold past close), compact trades badge at limit 20, and
/// underlying_quotes / underlying_price hydration so Live Greeks populate for tickers like SOXL.
final class PortfolioDec28Tests: XCTestCase {
    private func et(_ h: Int, _ m: Int) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = FlatCloseoutClock.zone
        return cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: h, minute: m))!
    }
    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testDailyLossCapIs25Percent() {
        XCTAssertEqual(PreservationLadderState.dailyLossCapPct, 25)
        let a = PreservationLadderState.compute(equity: 253.54, dailyLossUSD: 8.5, tradesCount: 1, tradesLimit: 20)
        XCTAssertEqual(a.dailyLossCapUSD, 253.54 * 0.25, accuracy: 1e-9)
    }

    func testLimit20UsesCompactBadgeAndIsNotExhausted() {
        let s = PreservationLadderState.compute(equity: 245.04, dailyLossUSD: 8.5, tradesCount: 1, tradesLimit: 20)
        XCTAssertTrue(s.noDailyTradeCap)
        XCTAssertEqual(s.tradesBadgeText, "1 trade today · No daily cap")
        XCTAssertFalse(s.tradesExhausted)
        let zero = PreservationLadderState.compute(equity: 245, dailyLossUSD: 0, tradesCount: 0, tradesLimit: 0)
        XCTAssertTrue(zero.noDailyTradeCap)
        XCTAssertEqual(zero.tradesBadgeText, "0 trades today · No daily cap")
        let small = PreservationLadderState.compute(equity: 245, dailyLossUSD: 0, tradesCount: 2, tradesLimit: 2)
        XCTAssertFalse(small.noDailyTradeCap)
        XCTAssertTrue(small.tradesExhausted)
    }

    func testLadderRulesUseDec28Copy() {
        let s = PreservationLadderState.compute(equity: 245.04, dailyLossUSD: 8.5, tradesCount: 1, tradesLimit: 20)
        let text = (s.rules + [s.tier.rule, s.tier.name] + s.milestones.map(\.riskLabel)).joined(separator: " | ")
        XCTAssertFalse(text.contains("24%"), text)
        XCTAssertFalse(text.contains("per trade."), text)
        XCTAssertFalse(text.contains("Max 20 trades"), text)
        XCTAssertTrue(text.contains("25% of day-start equity"), text)
        XCTAssertTrue(text.contains("No per-trade cap"), text)
        XCTAssertTrue(text.contains("0DTE flat by 3:20 PM ET (non-0DTE swings may hold past close)."), text)
    }

    func testLadderUsesServerDayStartCap() {
        let hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "0642", totalEquity: 245.04, cash: 211.04, buyingPower: 211.04,
                                                                      dayRealizedPnL: 0, dayUnrealizedPnL: -8.5, dailyTradesCount: 1, dailyTradesLimit: 20))
        let l = PreservationLadderState.from(hub: hub)!
        XCTAssertEqual(l.dailyLossCapUSD, 253.54 * 0.25, accuracy: 0.01)
        XCTAssertEqual(l.dailyLossUsedUSD, 8.5, accuracy: 1e-9)
    }

    func testPreFlightDec28Rules() {
        // No per-trade cap: $150 risk is > 25% of $245 equity but within $211 buying power.
        let sizing = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 150, accountEquity: 245, now: et(11, 0), spreadPct: 2,
                                                             dayTradesUsed: 20, buyingPower: 211, costUsd: 150, dteDays: 11))
        let m = Dictionary(uniqueKeysWithValues: sizing.checks.map { ($0.kind, $0.status) })
        XCTAssertEqual(m[.riskSizing], .pass)
        XCTAssertEqual(m[.pdtBuyingPower], .pass)
        XCTAssertTrue(sizing.checks.first { $0.kind == .pdtBuyingPower }!.detail.contains("no daily cap"))
        // 25% daily cap vs day-start equity.
        let loss = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 10, accountEquity: 740, dayPnlUsd: -260, now: et(11, 0), spreadPct: 2,
                                                           buyingPower: 500, costUsd: 10))
        XCTAssertEqual(loss.checks.first { $0.kind == .dailyLoss }!.status, .fail) // 260 / 1000 = 26%
        // After 3:20 PM: 0DTE fails, non-0DTE swing may hold.
        let zero = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 10, accountEquity: 700, now: et(15, 30), spreadPct: 2, buyingPower: 300, costUsd: 10, dteDays: 0))
        XCTAssertEqual(zero.checks.first { $0.kind == .sessionWindow }!.status, .fail)
        let swing = PreFlightEngine.evaluate(PreFlightInput(riskUsd: 10, accountEquity: 700, now: et(15, 30), spreadPct: 2, buyingPower: 300, costUsd: 10, dteDays: 11))
        XCTAssertEqual(swing.checks.first { $0.kind == .sessionWindow }!.status, .pass)
        XCTAssertTrue(swing.checks.first { $0.kind == .sessionWindow }!.detail.contains("non-0DTE swing may hold past close"))
    }

    func testDecodesUnderlyingQuotesAndPositionUnderlyingPrice() throws {
        let hub = try decode(PortfolioHub.self, #"""
        {"synced":true,"account":{"account_mask":"0642","total_equity":245.04,"cash":211.04,"buying_power":211.04,"daily_trades_limit":20},
         "open_positions":[],"underlying_quotes":{"SOXL":{"symbol":"SOXL","price":31.42,"source":"yahoo","live":true},"SPY":{"price":737.06}}}
        """#)
        XCTAssertEqual(hub.underlyingQuotes["SOXL"], 31.42)
        XCTAssertEqual(hub.underlyingQuotes["SPY"], 737.06)
        let pos = try decode(PositionMonitor.self, #"""
        {"symbol":"SOXL 2027-01-08 44/46 CALL DEBIT SPREAD","side":"long","instrument_type":"multi_leg_option","underlying":"SOXL",
         "underlying_price":31.42,"underlying_price_source":"yahoo","dte":11,
         "legs":[{"strike":44,"expiry":"2027-01-08","option_type":"call","side":"buy","qty":1},{"strike":46,"expiry":"2027-01-08","option_type":"call","side":"sell","qty":1}]}
        """#)
        XCTAssertEqual(pos.options.underlyingPrice, 31.42)
        XCTAssertEqual(pos.underlying, "SOXL")
    }

    @MainActor
    func testLivePriceHydratesFromUnderlyingQuotesForSOXL() throws {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore())
        XCTAssertNil(store.livePrice("SOXL"))
        let hub = try decode(PortfolioHub.self, #"{"synced":true,"account":{"account_mask":"0642","total_equity":245.04,"cash":211.04,"buying_power":211.04},"underlying_quotes":{"SOXL":{"price":31.42}}}"#)
        store.applyPortfolioForTesting(hub)
        XCTAssertEqual(store.livePrice("SOXL"), 31.42)
        XCTAssertEqual(store.livePrice("soxl"), 31.42)
    }
}
