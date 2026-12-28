import XCTest
@testable import MissionControl

final class AuditLane3ModelTests: XCTestCase {
    func testRunnerAndPartialTrim() throws {
        let runner = try XCTUnwrap(HouseMoneyScaleOut(quantity: 1, avgEntry: 1.4, isOption: true, scaledOut: true, initialCostRecovered: true))
        XCTAssertTrue(runner.isRiskFreeRunner); XCTAssertEqual(runner.remainingRunners, 1); XCTAssertFalse(runner.targetReached)
        let partial = try XCTUnwrap(HouseMoneyScaleOut(quantity: 1, avgEntry: 1.4, isOption: true, scaledOut: true, initialCostRecovered: false))
        XCTAssertTrue(partial.isPartialTrim); XCTAssertFalse(partial.isRiskFreeRunner)
        XCTAssertNil(HouseMoneyScaleOut(quantity: .nan, avgEntry: 1, isOption: true))
    }

    func testDefaultWhatIfFitsSmallAccount() {
        for iv in [0.1, 0.15, 0.2, 0.3] {
            let s = WhatIfPreset.spyBullPut.strategy(spot: 600, iv: iv)
            XCTAssertEqual(s.legs[0].strike - s.legs[1].strike, 1)
            XCTAssertFalse(s.guardrailExceeded(equity: 254), "iv \(iv)")
        }
        XCTAssertTrue(OptionsPayoffEngine.analyze(WhatIfPreset.bearCallCredit(spot: 600, short: 605, long: 610, dte: 5)).guardrailExceeded(equity: 254))
    }

    func testGreeksStayFinite() {
        let legs = [OptionLeg(strike: 600, expiry: "2026-12-28", optionType: "call", side: "buy", qty: 1),
                    OptionLeg(strike: 601, expiry: "2026-12-28", optionType: "call", side: "sell", qty: 1)]
        for (spot, days) in [(600.0, 0.0), (0.0, 1.0), (.nan, 1.0)] {
            let g = OptionsPayoffEngine.computePositionGreeks(legs: legs, underlying: spot, dteDays: days, vix: 18)
            XCTAssertTrue([g.delta, g.gamma, g.vega, g.thetaPerDay, g.thetaPerHour].allSatisfy(\.isFinite))
        }
        XCTAssertEqual(OptionsPayoffEngine.computePositionGreeks(legs: legs, underlying: 600, dteDays: 1, vix: 18).ivUsed, 0.18, accuracy: 1e-9)
    }

    func testTwoContractPremiumScales() {
        var p = OptionStrategyView.sandbox(underlying: "SPY", legs: [OptionLeg(strike: 600, expiry: "", optionType: "call", side: "buy", qty: 2)])
        p.netDebitCredit = 1.4; p.netType = "debit"
        XCTAssertEqual(OptionsPayoffEngine.extremes(p.payoffStrategy(spot: 600, vix: 15)).maxLoss ?? 0, -280, accuracy: 0.01)
    }

    func testLegAliases() throws {
        let j = #"{"strike":600,"exp":"2026-12-31","right":"P","side":"sell","current_price":"1.2","entry":1.4}"#
        let l = try JSONDecoder().decode(OptionLeg.self, from: Data(j.utf8))
        XCTAssertEqual(l.expiry, "2026-12-31"); XCTAssertEqual(l.optionType, "put")
        XCTAssertEqual(l.markPrice, 1.2); XCTAssertEqual(l.entryPrice, 1.4)
    }

    func testFormattingAndConfidence() {
        XCTAssertEqual(FocusItem(symbol: "SPY", confidence: 0.78).confidenceText, "78%")
        for (raw, out) in ["calm_range": "Calm/Range", "trend_catalyst": "Trend/Catalyst", "brokerage_manager": "Brokerage Manager",
                           "above_orb": "Above ORB", "below_orb": "Below ORB", "inside_orb": "Inside ORB", "off_hours": "Off-Hours",
                           "open_drive": "Open Drive", "gap_fill": "Gap Fill"] {
            XCTAssertEqual(AlenaFormatting.humanizeLabel(raw), out)
        }
        XCTAssertEqual(AlenaFormatting.cleanMetric(nil, suffix: "x", zeroAsDash: false), "—")
        XCTAssertEqual(AlenaFormatting.cleanMetric(0, suffix: "x", zeroAsDash: true), "—")
        XCTAssertEqual(AlenaFormatting.cleanMetric(1.5, suffix: "x", zeroAsDash: true), "1.50x")
        XCTAssertEqual(AlenaFormatting.closeoutTimeText, "3:20 PM ET")
        XCTAssertEqual(CloseoutClock.closeoutMinute, 20)
    }

    func testReplayUsesRealTimesAndMarksMissing() {
        let opened = Date(timeIntervalSince1970: 1_798_468_000), closed = opened.addingTimeInterval(600)
        let day = PortfolioCalendarDay(date: "2026-12-28", trades: [
            CalendarTrade(id: "a", symbol: "SPY", entry: 1, exit: 2, closedAt: closed)])
        var real = day; real.trades[0].openedAt = opened
        XCTAssertEqual(TradeReplayMarker.markers(for: real).map(\.timestamp), [opened, closed])
        let entry = TradeReplayMarker.markers(for: day).first { $0.kind == .entry }
        XCTAssertTrue(entry?.label.contains("time unavailable") == true)
        XCTAssertNotEqual(entry?.timestamp, closed.addingTimeInterval(-35 * 60))
    }

    @MainActor func testChainCacheKey() {
        XCTAssertEqual(MissionControlStore.chainKey("spy", nil), "SPY|default")
        XCTAssertNotEqual(MissionControlStore.chainKey("SPY", "2026-12-28"), MissionControlStore.chainKey("SPY", "2026-12-31"))
    }

    func testUnreportedIndicatorsAndOptionPrices() throws {
        let m = try JSONDecoder().decode(MarketIndicators.self, from: Data(#"{"symbol":"SPY","price":600,"vwap":null}"#.utf8))
        XCTAssertNil(m.vwapValue); XCTAssertNil(m.rvolValue)
        var p = PositionMonitor(id: "o", symbol: "SPY", side: .long, quantity: 2, entry: 1.4, last: 1.4, target: 1.4, stop: 1.4)
        p.instrumentType = "option"; p.lastIsLive = false
        let snap = MissionControlSnapshot(indicators: [m], positions: [p]).fillingPositionPrices()
        XCTAssertEqual(snap.positions[0].last, 1.4)
        XCTAssertFalse(snap.positions[0].targetHit || snap.positions[0].stopHit)
    }

    func testPlaybookComplete() {
        XCTAssertEqual(PlaybookGuideData.indicators.map(\.id),
                       ["vwap", "orb", "ema_9_20", "rsi_14", "macd", "rvol", "atr", "vix", "greeks", "confluence", "internals"])
        XCTAssertEqual(PlaybookGuideData.activeStrategies.count, 4)
        XCTAssertEqual(PlaybookGuideData.parkedStrategies.count, 7)
        XCTAssertFalse(PlaybookGuideData.guardrails.isEmpty)
        XCTAssertEqual(Set(PlaybookGuideData.all.map(\.id)).count, PlaybookGuideData.all.count)
        for e in PlaybookGuideData.all {
            XCTAssertEqual(PlaybookGuideData.entry(id: e.id), e)
            XCTAssertFalse(e.whatItMeasures.isEmpty || e.watchingFor.isEmpty || e.triggers.isEmpty, e.id)
        }
    }
}
