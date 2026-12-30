import XCTest
@testable import MissionControl

final class ExposureTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T16:00:00Z")!

    private func decode(_ rows: String, count: Int) throws -> PortfolioHub {
        try MissionControlClient.decodePortfolio(Data("""
        {"synced":true,"account":{"account_mask":"fixture","total_equity":850,"updated_at":"2026-12-30T15:59:00Z",
        "open_positions_count":\(count)},"open_positions":[\(rows)]}
        """.utf8))
    }

    func testPartialPositionsNeverConfirmFlatOrNoExpiry() throws {
        let partial = try decode(#"{"symbol":"QQQ","qty":2,"avg_entry":30,"mark_price":31},{}"#, count: 2)
        let view = PortfolioExposure(monitors: [], hub: partial, now: now)
        XCTAssertEqual(view.equities.count, 1)
        XCTAssertEqual(partial.unreadablePositions, 1)
        XCTAssertFalse(view.expiryCoverageKnown)
        XCTAssertNil(view.openPnL)
        XCTAssertNil(view.tradePnL(in: partial))
        XCTAssertFalse(try PortfolioExposure(monitors: [], hub: decode("", count: 1), now: now).complete)
        XCTAssertFalse(PortfolioExposure(monitors: [], hub: .unsynced, now: now).complete)
        XCTAssertTrue(try PortfolioExposure(monitors: [], hub: decode("", count: 0), now: now).complete)
    }

    func testMissingMarkCannotMakeAZeroTradeTotal() throws {
        let hub = try decode(#"{"symbol":"QQQ","qty":2,"avg_entry":30}"#, count: 1)
        let view = PortfolioExposure(monitors: [], hub: hub, now: now)
        XCTAssertTrue(view.complete)
        XCTAssertNil(view.tradePnL(in: hub))
        let flat = try decode("", count: 0)
        XCTAssertEqual(PortfolioExposure(monitors: [], hub: flat, now: now).tradePnL(in: flat)?.totalPnL, 0)
    }

    func testNewerSharesPreserveStopsAndRemainDistinctFromOption() throws {
        let hub = try decode("""
          {"symbol":"QQQ","qty":2,"avg_entry":30,"mark_price":31},
          {"symbol":"QQQ","instrument_type":"option","qty":1,"live_pnl":10,"legs":[
            {"expiry":"2026-12-30","strike":30,"qty":1,"option_type":"call","side":"buy","entry_price":1}]}
          """, count: 2)
        var old = PositionMonitor(id: "m", symbol: "QQQ", side: .long, quantity: 10, entry: 29, last: 28, target: 35, stop: 27)
        old.updatedAt = now.addingTimeInterval(-3600)
        let view = PortfolioExposure(monitors: [old], hub: hub, now: now)
        XCTAssertTrue(view.complete)
        XCTAssertEqual(view.equities.first?.quantity, 2)
        XCTAssertEqual(view.equities.first?.stop, 27)
        XCTAssertEqual(view.zeroDTECount, 1)
        XCTAssertEqual(view.openPnL, 12)
        XCTAssertEqual(view.tradePnL(in: hub)?.unrealizedPnL, 12)
        XCTAssertEqual(view.tradePnL(in: hub)?.totalPnL, 12)
        XCTAssertEqual(view.stressLoss, 106)
        old.updatedAt = now
        XCTAssertEqual(PortfolioExposure(monitors: [old], hub: hub, now: now).equities.first?.quantity, 10)
    }

    func testUnknownAndUnboundedRiskDoNotBecomeZero() throws {
        let p = try JSONDecoder().decode(PositionMonitor.self, from: Data(#"{"symbol":"SPY","qty":10,"avg_entry":100}"#.utf8))
        XCTAssertNil(p.initialRiskUSD)
        XCTAssertNil(p.stop)
        XCTAssertNil(p.target)
        XCTAssertNil(p.reportedPnL)
        let call = OptionLeg(strike: 600, expiry: "2026-12-31", optionType: "call", side: "sell", qty: 2, entryPrice: 2)
        var position = p
        position.legs = [call]
        XCTAssertNil(position.strategy(at: now)?.maximumRisk)
        position.legs[0].side = "buy"
        XCTAssertEqual(position.strategy(at: now)?.maximumRisk, 400)
        position.legs[0].entryPrice = nil
        position.entry = 0
        XCTAssertNotNil(position.strategy(at: now)?.valuationError)
        position.legs.append(call)
        position.legs[0].expiry = "2027-01-29"
        XCTAssertNotNil(position.strategy(at: now)?.valuationError)
        position.legs = [try JSONDecoder().decode(OptionLeg.self, from: Data("{}".utf8))]
        XCTAssertFalse(position.legs[0].isValidContract)
        XCTAssertNil(position.strategy(at: now)?.maximumRisk)
    }

    func testShortDatedGreeksUseRemainingSessionAndRejectTinyIV() {
        var call = OptionLeg(strike: 600, expiry: "2026-12-29", optionType: "call", side: "buy", qty: 1, iv: 0.00001)
        XCTAssertEqual(OptionsPayoffEngine.computePositionGreeks(legs: [call], underlying: 600, now: now), .zero)
        call.expiry = "2026-12-30"
        let g = OptionsPayoffEngine.computePositionGreeks(legs: [call], underlying: 600, now: now)
        XCTAssertEqual(g.ivUsed, 0.2)
        XCTAssertEqual(g.thetaPerDay, -BlackScholes.call(spot: 600, strike: 600, years: 5.0 / (24 * 365), vol: 0.2) * 100, accuracy: 0.01)
    }

    func testStockPreflightUsesRealCostAndNoExpiryDeadline() throws {
        let p = PositionMonitor(id: "m", symbol: "QQQ", side: .long, quantity: 10, entry: 100, last: 95, target: 110, stop: 96)
        let risk = PortfolioRiskMeters(maxRiskPerTradePct: 100, maxRiskPerTradeUSD: 500, dailyLossCapPct: 10,
            dailyLossCapUSD: 50, dailyDrawdownUSD: 55, dailyLossUsedPct: 100, dailyTradesCount: 1,
            dailyTradesLimit: 0, preservationLadder: .from(equity: 445))
        let report = try XCTUnwrap(PreFlightReport.forPosition(p, account: PortfolioAccount(accountMask: "test",
            totalEquity: 445, cash: 400, buyingPower: 400), risk: risk, now: now.addingTimeInterval(4.5 * 3600)))
        XCTAssertEqual(report.checks.first { $0.kind == .riskSizing }?.status, .fail)
        XCTAssertEqual(report.checks.first { $0.kind == .dailyLoss }?.status, .fail)
        XCTAssertEqual(report.checks.first { $0.kind == .sessionWindow }?.status, .pass)
    }
}
