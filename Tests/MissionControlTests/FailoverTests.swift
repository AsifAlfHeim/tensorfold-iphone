import XCTest
@testable import MissionControl

final class FailoverTests: XCTestCase {
    func testStudioLeadsWhenHealthy() {
        let s = FailoverResolver.resolve([hb(.studio), hb(.rogster), hb(.proled)], now: t0)
        XCTAssertEqual(s.leader, .studio)
        XCTAssertEqual(s.entries.map(\.role), [.leader, .standby, .standby])
    }

    func testRogsterTakesOverWhenStudioStale() {
        let s = FailoverResolver.resolve([hb(.studio, age: 120), hb(.rogster), hb(.proled)], now: t0)
        XCTAssertEqual(s.leader, .rogster)
        XCTAssertEqual(s.entries[0].role, .down)
    }

    func testGamingFlagSkipsRogsterToProled() {
        let s = FailoverResolver.resolve([hb(.studio, age: 120), hb(.rogster, gaming: true), hb(.proled)], now: t0)
        XCTAssertEqual(s.leader, .proled)
        XCTAssertEqual(s.entries[1].role, .gaming)
        XCTAssertEqual(s.chainDescription, "Studio (down) -> ROGSTER [GAMING.flag] -> PROLED *")
    }

    func testGamingRogsterStaysOutEvenWhenStudioLeads() {
        let s = FailoverResolver.resolve([hb(.studio), hb(.rogster, gaming: true), hb(.proled)], now: t0)
        XCTAssertEqual(s.leader, .studio)
        XCTAssertEqual(s.entries.map(\.role), [.leader, .gaming, .standby])
        XCTAssertEqual(s.chainDescription, "Studio * -> ROGSTER [GAMING.flag] -> PROLED")
    }

    func testStudioReturnsAndReclaimsLeadership() {
        let before = FailoverResolver.resolve([hb(.studio, age: 300), hb(.proled)], now: t0)
        XCTAssertEqual(before.leader, .proled)
        let after = FailoverResolver.resolve([hb(.studio), hb(.proled)], now: t0)
        XCTAssertEqual(after.leader, .studio)
    }

    func testNoLeaderWhenAllDownOrGaming() {
        XCTAssertNil(FailoverResolver.resolve([], now: t0).leader)
        let s = FailoverResolver.resolve([hb(.studio, age: 999), hb(.rogster, gaming: true), hb(.proled, age: 999)], now: t0)
        XCTAssertNil(s.leader)
        XCTAssertEqual(s.entries.count, 3)
    }

    func testStaleBoundaryAndDuplicateHeartbeatsUseNewest() {
        XCTAssertEqual(FailoverResolver.resolve([hb(.studio, age: 45)], now: t0).leader, .studio)
        XCTAssertNil(FailoverResolver.resolve([hb(.studio, age: 46)], now: t0).leader)
        let s = FailoverResolver.resolve([hb(.studio, age: 500), hb(.studio, age: 1)], now: t0)
        XCTAssertEqual(s.leader, .studio)
    }

    func testPriorityOrderAndNames() {
        XCTAssertEqual(MachineID.allCases.sorted(), [.studio, .rogster, .proled])
        XCTAssertEqual(MachineID.allCases.map(\.displayName), ["Studio #1", "ROGSTER #2", "PROLED #3"])
    }

    func testIndicatorAndPositionMath() {
        let i = sampleIndicators()
        XCTAssertTrue(i.aboveVWAP); XCTAssertTrue(i.emaBullish); XCTAssertTrue(i.rvolElevated)
        XCTAssertEqual(i.openingRange, .aboveRange)

        let long = PositionMonitor(id: "a", symbol: "X", side: .long, quantity: 10, entry: 100, last: 103, target: 106, stop: 98)
        XCTAssertEqual(long.unrealizedPnL, 30); XCTAssertEqual(long.distanceToTarget, 3); XCTAssertEqual(long.distanceToStop, 5)
        XCTAssertEqual(long.progress, 5.0 / 8.0, accuracy: 1e-9); XCTAssertEqual(long.rMultiple, 1.5, accuracy: 1e-9)
        let short = PositionMonitor(id: "b", symbol: "X", side: .short, quantity: 10, entry: 100, last: 97, target: 94, stop: 102)
        XCTAssertEqual(short.unrealizedPnL, 30); XCTAssertEqual(short.distanceToTarget, 3); XCTAssertEqual(short.distanceToStop, 5)
        XCTAssertEqual(short.progress, 5.0 / 8.0, accuracy: 1e-9)
        let hit = PositionMonitor(id: "c", symbol: "X", side: .long, quantity: 1, entry: 100, last: 97, target: 106, stop: 98)
        XCTAssertTrue(hit.stopHit); XCTAssertEqual(hit.progress, 0); XCTAssertEqual(hit.distanceToStop, 0)
    }

    func testShadowLeaderboardOrdering() {
        func s(_ id: String, _ pnl: Double, _ wr: Double, _ dd: Double) -> ShadowStrategy {
            ShadowStrategy(id: id, name: id, summary: "", virtualPnL: pnl, winRate: wr, maxDrawdown: dd, trades: [])
        }
        let r = ShadowLeaderboard.ranked([s("c", 10, 0.5, 5), s("a", 100, 0.4, 9), s("b", 10, 0.6, 5), s("d", 10, 0.6, 2)])
        XCTAssertEqual(r.map(\.id), ["a", "d", "b", "c"])
    }
}
