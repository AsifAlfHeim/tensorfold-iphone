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
}
