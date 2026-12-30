import XCTest
@testable import MissionControl

private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
    try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
}

final class Round5GreeksTests: XCTestCase {
    func testLongCallThetaAgainst() {
        let leg = OptionLeg(strike: 600, expiry: "2027-01-15", optionType: "call", side: "buy", qty: 1, iv: 0.2)
        let g = OptionsPayoffEngine.computePositionGreeks(legs: [leg], underlying: 600, dteDays: 7)
        XCTAssertGreaterThan(g.delta, 45); XCTAssertLessThan(g.delta, 60)       // ~0.5 * 100
        XCTAssertGreaterThan(g.gamma, 0); XCTAssertGreaterThan(g.vega, 0)
        XCTAssertLessThan(g.thetaPerDay, 0)
        let later = BlackScholes.call(spot: 600, strike: 600, years: (7 - 1.0 / 24) / 365, vol: 0.2)
        let current = BlackScholes.call(spot: 600, strike: 600, years: 7.0 / 365, vol: 0.2)
        XCTAssertEqual(g.thetaPerHour, (later - current) * 100, accuracy: 0.01)
        XCTAssertEqual(g.thetaDirection, .against)
        XCTAssertEqual(g.dteDays, 7); XCTAssertEqual(g.ivUsed, 0.2, accuracy: 1e-9)
    }

    func testShortPutThetaForAndQtySign() {
        let leg = OptionLeg(strike: 600, expiry: "2027-01-15", optionType: "put", side: "sell", qty: 2)
        let g = OptionsPayoffEngine.computePositionGreeks(legs: [leg], underlying: 600, ivFallback: 0.25, dteDays: 5)
        XCTAssertEqual(g.thetaDirection, .for); XCTAssertGreaterThan(g.thetaPerHour, 0.01)
        XCTAssertGreaterThan(g.delta, 0)        // short put = long delta
        XCTAssertLessThan(g.gamma, 0); XCTAssertEqual(g.ivUsed, 0.25, accuracy: 1e-9)
        let one = OptionsPayoffEngine.computePositionGreeks(legs: [OptionLeg(strike: 600, expiry: "x", optionType: "put", side: "sell", qty: 1)],
                                                           underlying: 600, ivFallback: 0.25, dteDays: 5)
        XCTAssertEqual(g.thetaPerDay, one.thetaPerDay * 2, accuracy: 0.02)
    }

    func testNeutralWhenEmptyOrBalanced() {
        XCTAssertEqual(OptionsPayoffEngine.computePositionGreeks(legs: [], underlying: 600).thetaDirection, .neutral)
        let a = OptionLeg(strike: 600, expiry: "x", optionType: "call", side: "buy", qty: 1, iv: 0.2)
        var b = a; b.side = "sell"
        let g = OptionsPayoffEngine.computePositionGreeks(legs: [a, b], underlying: 600, dteDays: 3)
        XCTAssertEqual(g.thetaDirection, .neutral); XCTAssertEqual(g.delta, 0, accuracy: 1e-9)
    }
}

final class Round5ConfluenceTests: XCTestCase {
    func testAPlusBullish() {
        let r = ConfluenceEngine.compute(ConfluenceInput(price: 615, vwap: 611, orbHigh: 613, orbLow: 610, ema9: 613, ema20: 611,
                                                         rvol: 2.2, vix: 14, newsScore: 0.6))
        XCTAssertEqual(r.score, 100); XCTAssertEqual(r.grade, .aPlus); XCTAssertEqual(r.bias, .bullish)
        XCTAssertEqual(r.factors.count, 6); XCTAssertEqual(r.factors.map(\.maxPoints).reduce(0, +), 100)
        XCTAssertEqual(r.pill, "A+ 100")
    }

    func testBearishAndMixed() {
        let bear = ConfluenceEngine.compute(ConfluenceInput(price: 605, vwap: 611, orbHigh: 613, orbLow: 610, ema9: 607, ema20: 609,
                                                            rvol: 1.6, vix: 22, newsScore: -0.4))
        XCTAssertEqual(bear.bias, .bearish); XCTAssertEqual(bear.score, 91)
        let empty = ConfluenceEngine.compute(ConfluenceInput())
        XCTAssertEqual(empty.bias, .neutral); XCTAssertEqual(empty.score, 50); XCTAssertEqual(empty.grade, .c)
    }

    func testGradeThresholdsAndDeterminism() {
        XCTAssertEqual(ConfluenceGrade.from(score: 90), .aPlus); XCTAssertEqual(ConfluenceGrade.from(score: 89), .a)
        XCTAssertEqual(ConfluenceGrade.from(score: 80), .a); XCTAssertEqual(ConfluenceGrade.from(score: 70), .bPlus)
        XCTAssertEqual(ConfluenceGrade.from(score: 60), .b); XCTAssertEqual(ConfluenceGrade.from(score: 59), .c)
        let i = ConfluenceInput(price: 612, vwap: 611, orbHigh: 613, orbLow: 610, rvol: 1.2, vix: 18)
        XCTAssertEqual(ConfluenceEngine.compute(i), ConfluenceEngine.compute(i))
    }
}

final class Round5DecodingTests: XCTestCase {
    func testAnalyticsBreakdown() throws {
        let r = try decode(AnalyticsBreakdownResponse.self, #"{"by_time_of_day":[{"key":"open_drive","label":"9:30–11:00 ET","trade_count":4,"wins":3,"losses":1,"win_rate":75,"net_pnl":120.5,"avg_pnl":30.1}],"by_day_type":[{"key":"unclassified","label":"Unclassified","trade_count":0,"wins":0,"losses":0,"win_rate":null,"net_pnl":0,"avg_pnl":null}],"total_closed_trades":4}"#)
        XCTAssertEqual(r.totalClosedTrades, 4); XCTAssertEqual(r.byTimeOfDay.first?.winFraction ?? 0, 0.75, accuracy: 1e-9)
        XCTAssertNil(r.byDayType.first?.winRate); XCTAssertNil(r.byDayType.first?.avgPnL)
    }

    func testNewsAccuracy() throws {
        let r = try decode(NewsAccuracyResponse.self, #"{"summary":{"total_scored":10,"evaluated_15m":8,"hits_15m":6,"hit_rate_15m":75,"evaluated_60m":0,"hits_60m":0,"hit_rate_60m":null},"pending":[{"id":7,"symbol":"SPY","outcome_15m":"pending"}],"recent":[{"id":"3","symbol":"NVDA","move_15m_pct":0.8,"outcome_15m":"hit","outcome_60m":"miss","move_60m_pct":-0.2}]}"#)
        XCTAssertEqual(r.summary.label15m, "75%"); XCTAssertEqual(r.summary.label60m, "—")
        XCTAssertEqual(r.pending.first?.id, "7"); XCTAssertEqual(r.record(for: "3")?.bestOutcome, .miss)
        XCTAssertEqual(r.record(for: "3")?.bestMovePct ?? 0, -0.2, accuracy: 1e-9)
    }

    func testFeedback() throws {
        let r = try decode(FeedbackListResponse.self, #"{"feedback":[{"id":"f1","target_type":"decision","target_id":"d9","symbol":"QQQ","reaction":"early","note":"Jumped the gun","unread":false,"created_at":"2026-12-27T14:00:00Z"}],"unread_count":3}"#)
        XCTAssertEqual(r.unreadCount, 3); XCTAssertEqual(r.feedback.first?.targetType, .decision)
        XCTAssertEqual(r.feedback.first?.reactionValue, .early); XCTAssertEqual(r.feedback.first?.unread, false)
        let body = try JSONEncoder().encode(FeedbackSubmitRequest(targetType: .trade, targetID: "t1", symbol: "SPY", reaction: nil, note: "ok"))
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("\"target_type\":\"trade\""))
    }

    func testOptionsChain() throws {
        let r = try decode(OptionsChainResponse.self, #"{"symbol":"SPY","underlying_price":612.4,"expiry":"2026-12-28","expirations":["2026-12-28","2026-12-29"],"calls":[{"contract_symbol":"SPY261228C00610000","strike":610,"kind":"call","expiry":"2026-12-28","bid":2.9,"ask":3.1,"last":3,"mid":3,"spread":0.2,"spread_pct":6.67,"iv":18.5,"delta":0.58,"volume":1200,"open_interest":5000,"in_the_money":true}],"puts":[],"source":"tradier","updated_at":"2026-12-27T15:00:00Z"}"#)
        XCTAssertEqual(r.expirations.count, 2); XCTAssertEqual(r.calls.first?.iv ?? 0, 0.185, accuracy: 1e-9)
        let leg = try XCTUnwrap(r.calls.first).leg(side: "buy")
        XCTAssertEqual(leg.entryPrice, 3); XCTAssertTrue(leg.isCall); XCTAssertEqual(leg.strike, 610)
    }

    func testDemoFixtures() async throws {
        let d = DemoMissionControlService()
        let a = try await d.fetchAnalyticsBreakdown()
        XCTAssertEqual(a.byTimeOfDay.map(\.key), ["open_drive", "midday", "power_hour", "other"])
        XCTAssertEqual(a.byDayType.map(\.key), ["calm_range", "trend_catalyst", "unclassified"])
        let c = try await d.fetchOptionsChain(symbol: "spy", expiry: nil)
        XCTAssertEqual(c.calls.count, 13); XCTAssertFalse(c.expirations.isEmpty)
        let item = try await d.submitFeedback(targetType: .trade, targetID: "demo-t1", symbol: "spy", reaction: "good", note: "nice")
        let list = try await d.fetchFeedback(unreadOnly: false, targetType: .trade, targetID: "demo-t1")
        XCTAssertTrue(list.feedback.contains(item)); XCTAssertEqual(item.symbol, "SPY")
        XCTAssertEqual(DemoMissionControlService.demoReplayMarkers().map(\.kind), [.entry, .trim, .exit])
    }
}

@MainActor
final class Round5LiveActivityTests: XCTestCase {
    func testDefaultsOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "r5-la-\(UUID().uuidString)"))
        XCTAssertFalse(LiveActivityPreference.isEnabled(defaults))
        let store = MissionControlStore(defaults: defaults, secrets: InMemorySecretStore())
        XCTAssertFalse(store.liveActivityEnabled)
        store.liveActivityEnabled = true
        XCTAssertTrue(defaults.bool(forKey: "alena.liveActivityEnabled"))
        XCTAssertTrue(MissionControlStore(defaults: defaults, secrets: InMemorySecretStore()).liveActivityEnabled)
    }

    func testPlanEndsWhenOff() {
        let p = PositionMonitor(id: "p", symbol: "SPY", side: .long, quantity: 10, entry: 600, last: 602, target: 610, stop: 595)
        XCTAssertEqual(LiveActivityPlan.decide(enabled: false, position: p), .endAll)
        XCTAssertEqual(LiveActivityPlan.decide(enabled: true, position: nil), .endAll)
        guard case let .startOrUpdate(sym, pnl, _) = LiveActivityPlan.decide(enabled: true, position: p) else { return XCTFail() }
        XCTAssertEqual(sym, "SPY"); XCTAssertEqual(pnl, 20, accuracy: 1e-9)
    }

    func testActivityFollowsDisplayedMarkAndOnlyExpiringOptionsGetDeadline() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T17:00:00Z"))
        var p = PositionMonitor(id: "p", symbol: "SPY", side: .long, quantity: 1, entry: 100, last: 110, target: nil, stop: nil)
        XCTAssertNil(LiveActivityUpdate(enabled: true, position: p, now: now))
        p.markAt = now
        let first = try XCTUnwrap(LiveActivityUpdate(enabled: true, position: p, now: now))
        XCTAssertNil(first.deadline)
        p.last = 90
        XCTAssertNotEqual(first, LiveActivityUpdate(enabled: true, position: p, now: now))
        p.lastIsLive = false
        XCTAssertEqual(LiveActivityPlan.decide(enabled: true, position: p), .endAll)
        p.livePnL = 10
        p.legs = [OptionLeg(strike: 600, expiry: "2026-11-27", optionType: "call", side: "buy", qty: 1)]
        let expiring = try XCTUnwrap(LiveActivityUpdate(enabled: true, position: p, now: now))
        XCTAssertEqual(expiring.deadline, now.addingTimeInterval(1200))
        XCTAssertNil(LiveActivityUpdate(enabled: true, position: p, now: now.addingTimeInterval(900)))
    }

    func testCloseoutTarget320ET() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10))!
        let t = LiveActivityPreference.closeoutTarget(after: morning)
        XCTAssertEqual(cal.component(.hour, from: t), 15); XCTAssertEqual(cal.component(.minute, from: t), 20)
        XCTAssertEqual(cal.component(.day, from: t), 28)
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 16))!
        XCTAssertEqual(cal.component(.day, from: LiveActivityPreference.closeoutTarget(after: late)), 28, "stays pinned once overdue")
    }
}
