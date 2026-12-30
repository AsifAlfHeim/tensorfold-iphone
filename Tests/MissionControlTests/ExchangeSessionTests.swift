import XCTest
@testable import MissionControl

final class ExchangeSessionTests: XCTestCase {
    private func instant(_ text: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: text))
    }

    func testHolidayAndNextSession() throws {
        for date in ["2026-04-03", "2026-06-19", "2026-07-03", "2026-12-25", "2027-01-01"] {
            let t = try instant(date + "T16:00:00Z")
            XCTAssertEqual(FlatCloseoutClock.status(at: t), .marketClosed)
            XCTAssertEqual(MarketSession.at(t), .closed)
            XCTAssertEqual(SessionPhaseEngine.phase(at: t), .closed)
        }
        XCTAssertEqual(try CloseoutClock.nextOpen(after: instant("2026-12-24T18:00:00Z")), try instant("2026-12-28T14:30:00Z"))
    }

    func testEarlyCloseAndDST() throws {
        let t = try instant("2026-11-27T17:30:00Z")
        XCTAssertEqual(SessionPhaseEngine.phase(at: t), .closeout)
        XCTAssertEqual(ZeroDTECloseout.state(at: t, zeroDTECount: 1), .pastDeadline(count: 1))
        XCTAssertTrue(ZeroDTECloseout.title(at: t, zeroDTECount: 1).contains("12:20 PM ET"))
        XCTAssertEqual(LiveActivityPreference.closeoutTarget(after: t), try instant("2026-11-27T17:20:00Z"))
        XCTAssertEqual(try MarketSession.at(instant("2026-11-27T18:00:00Z")), .post)
        XCTAssertEqual(try MarketSession.at(instant("2026-03-06T13:30:00Z")), .pre)
        XCTAssertEqual(try MarketSession.at(instant("2026-03-09T13:30:00Z")), .regular)
    }

    func testHalfDayRulesAndMissingReplayTimes() throws {
        let thanksgiving = try instant("2026-11-26T18:00:00Z")
        let cutoff = ExchangeSession.currentOrNext(at: thanksgiving).cutoff
        var ladder = PreservationLadderState.compute(equity: 1000, dailyLossUSD: 5, tradesCount: 1)
        ladder.effectiveLimitPct = 12.5
        let rules = ladder.rules(cutoff: cutoff).joined()
        XCTAssertFalse(rules.contains(" 25%"))
        XCTAssertTrue(rules.contains("12.5%"))
        XCTAssertTrue(rules.contains("12:20 PM ET"))
        let day = PortfolioCalendarDay(date: "2026-11-27", trades: [
            CalendarTrade(id: "a", symbol: "SPY", entry: 1, exit: 2)])
        let marker = try XCTUnwrap(TradeReplayMarker.markers(for: day).first)
        XCTAssertTrue(marker.label.contains("time unavailable"))
        XCTAssertEqual(marker.timestamp, try instant("2026-11-27T18:00:00Z"))
    }

    func testHealthRespectsCloseAndFirstSyncGrace() throws {
        let close = try instant("2026-12-24T18:00:00Z")
        let holiday = try instant("2026-12-25T17:00:00Z")
        let open = try instant("2026-12-28T14:30:00Z")
        XCTAssertEqual(ExchangeSession.syncLevel(at: close, now: holiday), .green)
        XCTAssertEqual(ExchangeSession.syncLevel(at: close.addingTimeInterval(-10800), now: holiday), .red)
        XCTAssertEqual(ExchangeSession.syncLevel(at: close, now: open), .green)
        XCTAssertEqual(ExchangeSession.syncLevel(at: close, now: open.addingTimeInterval(1801)), .amber)
        XCTAssertEqual(ExchangeSession.syncLevel(at: nil, now: open), .red)
        XCTAssertEqual(ExchangeSession.syncLevel(at: open.addingTimeInterval(60), now: open), .red)
    }

    /// Same fixtures as mission-control/tests/adm354-daily-reset.test.ts and adm364-web-review.test.ts.
    func testSyncHealthMatchesWebAroundTheClose() throws {
        let cases: [(String, String, HealthLevel)] = [
            ("2026-12-28T20:16:00Z", "2026-12-28T20:40:00Z", .green),  // 3:16 PM sync, 3:40 PM
            ("2026-12-28T20:16:00Z", "2026-12-28T23:00:00Z", .green),  // after the close
            ("2026-12-28T20:16:00Z", "2026-12-29T14:29:59Z", .green),  // before the next open
            ("2026-12-28T20:16:00Z", "2026-12-29T14:30:00Z", .green),  // opening grace
            ("2026-12-28T20:16:00Z", "2026-12-29T15:01:00Z", .amber),  // past grace
            ("2026-12-28T20:16:00Z", "2026-12-29T16:31:00Z", .red),    // two hours in
            ("2026-12-24T17:15:00Z", "2026-12-24T18:30:00Z", .green),  // half-day
            ("2026-12-24T17:15:00Z", "2026-12-25T17:00:00Z", .green),  // holiday
            ("2026-12-28T17:00:00Z", "2026-12-28T17:31:00Z", .amber),  // 31 minutes old in session
            ("2026-12-30T19:30:00Z", "2026-12-30T21:30:00Z", .amber),  // stopped 90 minutes before the close
            ("2026-12-30T15:15:00Z", "2026-12-30T21:30:00Z", .red),    // stopped mid-morning
        ]
        for (stamp, now, level) in cases {
            XCTAssertEqual(ExchangeSession.syncLevel(at: try instant(stamp), now: try instant(now)), level, "\(stamp) at \(now)")
        }
    }

    /// Same fixtures as "previous-session syncs" in mission-control/tests/adm364-review-fix.test.ts.
    func testSyncHealthMatchesWebForPreviousSessionSyncs() throws {
        let cases: [(String, String, HealthLevel)] = [
            ("2026-12-28T15:15:00Z", "2026-12-29T14:29:59Z", .red),    // stopped Monday morning, still before Tuesday's open
            ("2026-12-28T15:15:00Z", "2026-12-29T14:45:00Z", .green),  // Tuesday's first sync is not due yet
            ("2026-12-28T15:15:00Z", "2026-12-29T15:01:00Z", .amber),  // past the opening grace
            ("2026-12-28T15:15:00Z", "2026-12-29T16:30:00Z", .amber),  // exactly two hours in
            ("2026-12-28T15:15:00Z", "2026-12-29T16:31:00Z", .red),    // more than two hours in
            ("2026-12-28T20:16:00Z", "2026-12-29T22:00:00Z", .amber),  // missed Tuesday's session
            ("2026-12-28T20:16:00Z", "2026-12-30T14:29:59Z", .amber),  // still only one session missed
            ("2026-12-28T20:16:00Z", "2026-12-30T14:30:00Z", .red),    // Wednesday opens: a second one
            ("2026-12-28T14:30:00Z", "2026-12-29T22:00:00Z", .amber),  // first second of the prior session
            ("2026-12-28T14:29:59Z", "2026-12-29T22:00:00Z", .red),    // just before it
            ("2026-12-24T17:15:00Z", "2026-12-28T15:01:00Z", .amber),  // prior session is before a holiday weekend
            ("2026-12-23T20:16:00Z", "2026-12-26T17:00:00Z", .amber),  // missed the half-day, seen on Saturday
        ]
        for (stamp, now, level) in cases {
            XCTAssertEqual(ExchangeSession.syncLevel(at: try instant(stamp), now: try instant(now)), level, "\(stamp) at \(now)")
        }
    }

    /// Deliberate difference from web, which shows a full, unused loss limit until the first sync is 30 minutes overdue.
    func testOpeningGraceNeverPresentsAnUnusedLossLimitAsCurrent() throws {
        let hub = try MissionControlClient.decodePortfolio(Data("""
        {"synced":true,"account":{"account_mask":"test","total_equity":850,"day_realized_pnl":0,"day_unrealized_pnl":0,
        "open_positions_count":0,"daily_reset":true,"updated_at":"2026-12-28T20:16:00Z"},"open_positions":[],
        "risk":{"available":true,"stale":false,"daily_loss_cap":{"pct":25,"cap_usd":212.5}}}
        """.utf8))
        let sync = try instant("2026-12-28T20:16:00Z")
        let beforeOpen = try instant("2026-12-29T14:29:59Z"), inGrace = try instant("2026-12-29T14:45:00Z")
        XCTAssertEqual(hub.currentRisk(at: beforeOpen)?.dailyLossCapUSD, 212.5)
        XCTAssertTrue(PortfolioExposure(monitors: [], hub: hub, now: beforeOpen).complete)
        XCTAssertEqual(ExchangeSession.syncLevel(at: sync, now: inGrace), .green, "the sync itself is not overdue")
        XCTAssertNil(hub.currentRisk(at: inGrace))
        XCTAssertFalse(PortfolioExposure(monitors: [], hub: hub, now: inGrace).complete)
    }

    func testRiskRequiresCurrentCompleteFiguresAndHonorsTighterCap() throws {
        let now = try instant("2026-12-30T20:45:00Z")
        var hub = try MissionControlClient.decodePortfolio(Data("""
        {"synced":true,"account":{"account_mask":"test","total_equity":850,"day_realized_pnl":-150,
        "day_unrealized_pnl":0,"updated_at":"2026-12-30T20:44:00Z"},
        "risk":{"available":true,"stale":false,"daily_loss_cap":{"pct":10,"cap_usd":100}}}
        """.utf8))
        let meters = try XCTUnwrap(hub.currentRisk(at: now))
        let display = DailyRiskDisplay(dayStartEquity: 1000, netPnLUSD: -150, meters: meters)
        XCTAssertTrue(meters.lossCapBreached)
        XCTAssertTrue(display.breached)
        XCTAssertEqual(display.hardFloorUSD, 900)
        XCTAssertEqual(display.distanceToFloorUSD, 0)
        hub.risk?.dailyLossCapUSD = 500
        hub.risk?.dailyLossCapPct = 50
        XCTAssertEqual(hub.currentRisk(at: now)?.dailyLossCapUSD, 250)
        hub.risk?.available = false
        XCTAssertNil(hub.currentRisk(at: now))
        hub.risk?.available = true
        hub.risk?.missingFields = ["day_realized_pnl"]
        XCTAssertNil(hub.currentRisk(at: now))
        hub.risk?.missingFields = []
        hub.account?.updatedAt = now.addingTimeInterval(-3600)
        XCTAssertNil(hub.currentRisk(at: now))
        hub.account?.updatedAt = nil
        XCTAssertNil(hub.currentRisk(at: now))
    }
}
