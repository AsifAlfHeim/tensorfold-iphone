import XCTest
@testable import MissionControl

final class DisplayBoundaryTests: XCTestCase {
    @MainActor func testFractionalResizesAndHingeReleaseKeepTheExactPlace() {
        let layout = LayoutCoordinator()
        layout.nav = NavigationState(tab: .portfolio, symbol: "SPY", focusPane: .news,
                                     scrollAnchors: [.portfolio: "trade-42", .news: "packet-7", .market: "QQQ"])
        layout.nav.portfolioPane = .journal
        let place = layout.nav

        // Live sizes can change by less than the width publication threshold.
        // Releasing the hinge at the same size must reclassify immediately.
        let steps: [(CGFloat, CGFloat, Bool, DuoPosture)] = [
            (499.75, 440, true, .compact),
            (500, 440, false, .tabletop),
            (500, 440.25, false, .landscape),
            (500, 500, false, .portrait),
            (500, 500, true, .tabletop),
            (500, 500, false, .portrait),
            (500.25, 500, false, .landscape),
            (499.75, 500, false, .compact),
        ]
        for (width, height, folded, expected) in steps {
            let size = CGSize(width: width, height: height)
            layout.update(size: size, halfFolded: folded)
            XCTAssertEqual(layout.posture, expected, "\(size), halfFolded=\(folded)")
            XCTAssertEqual(layout.nav, place)
        }
    }

    func testEachLayoutKeepsItsOwnArrangement() {
        XCTAssertEqual(DuoPosture.allCases, [.compact, .portrait, .landscape, .tabletop])
        let arrangements = Set(DuoPosture.allCases.map { "\($0.columns) \($0.usesSideRail) \($0.controlsInLowerHalf)" })
        XCTAssertEqual(arrangements.count, 4, "\(arrangements)")
    }

    @MainActor func testPlaceSurvivesEveryLayoutAndARelaunch() {
        let suite = "alena.display.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = LayoutCoordinator(defaults: defaults)
        layout.nav = NavigationState(tab: .portfolio, symbol: "QQQ", focusPane: .shadow, scrollAnchors: [.portfolio: "trade-42"])
        layout.nav.portfolioPane = .analytics
        let place = layout.nav
        let windows: [(CGFloat, CGFloat, DuoPosture)] = [
            (390, 844, .compact), (720, 960, .portrait), (960, 720, .landscape), (960, 440, .tabletop),
        ]
        for (width, height, expected) in windows + windows.reversed() {
            layout.update(size: CGSize(width: width, height: height))
            XCTAssertEqual(layout.posture, expected)
            XCTAssertEqual(LayoutCoordinator(defaults: defaults).nav, place, "relaunch in \(expected)")
        }
    }

    /// Fixed UTC instants for the Friday and Monday around each 2026 clock change, plus the weekend between them.
    /// Every native clock must switch at the same second whatever the UTC offset or the host's time zone.
    func testMarketClocksAgreeAcrossDaylightSavingChanges() {
        let iso = ISO8601DateFormatter()
        func at(_ text: String) -> Date { iso.date(from: text)! }
        let sessions = [
            ("2026-03-06T14:30:00Z", "2026-03-06T20:20:00Z", "2026-03-06T21:00:00Z", "2026-03-09T13:30:00Z"),
            ("2026-03-09T13:30:00Z", "2026-03-09T19:20:00Z", "2026-03-09T20:00:00Z", "2026-03-10T13:30:00Z"),
            ("2026-10-30T13:30:00Z", "2026-10-30T19:20:00Z", "2026-10-30T20:00:00Z", "2026-11-02T14:30:00Z"),
            ("2026-11-02T14:30:00Z", "2026-11-02T20:20:00Z", "2026-11-02T21:00:00Z", "2026-11-03T14:30:00Z"),
        ]
        for (openText, flatText, closeText, nextText) in sessions {
            let open = at(openText), flat = at(flatText), close = at(closeText), next = at(nextText)
            let steps: [(Date, MarketSession, FlatCloseoutClock.Status, CloseoutClock.Status, HardCloseCountdown.Phase, SessionPhase)] = [
                (open - 1, .pre, .marketClosed, .closed(nextSessionOpen: open), .closed, .preMarket),
                (open, .regular, .countingDown(remaining: flat.timeIntervalSince(open)), .countingDown(remaining: flat.timeIntervalSince(open)), .counting, .openDrive),
                (flat - 1, .regular, .countingDown(remaining: 1), .countingDown(remaining: 1), .counting, .midday),
                (flat, .regular, .flatWindow, .pastCloseout, .flatWindow, .closeout),
                (close - 1, .regular, .flatWindow, .pastCloseout, .flatWindow, .closeout),
                (close, .post, .marketClosed, .closed(nextSessionOpen: next), .closed, .afterHours),
            ]
            for (now, session, flatStatus, closeout, countdown, phase) in steps {
                let when = iso.string(from: now)
                XCTAssertEqual(MarketSession.at(now), session, when)
                XCTAssertEqual(FlatCloseoutClock.status(at: now), flatStatus, when)
                XCTAssertEqual(CloseoutClock.status(at: now), closeout, when)
                XCTAssertEqual(HardCloseCountdown(at: now).phase, countdown, when)
                XCTAssertEqual(SessionPhaseEngine.phase(at: now), phase, when)
            }
        }
        for (saturday, monday) in [("2026-03-07T17:00:00Z", "2026-03-09T13:30:00Z"), ("2026-10-31T16:00:00Z", "2026-11-02T14:30:00Z")] {
            let now = at(saturday)
            XCTAssertEqual(MarketSession.at(now), .closed)
            XCTAssertEqual(FlatCloseoutClock.status(at: now), .marketClosed)
            XCTAssertEqual(CloseoutClock.status(at: now), .closed(nextSessionOpen: at(monday)))
            XCTAssertEqual(SessionPhaseEngine.phase(at: now), .closed)
        }
    }

    func testHeaderFreshnessAgreesWithStaleFlagAtTheMinuteBoundary() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cases: [(Date, String, Bool)] = [
            (now, "Updated 0s ago", false),
            (now.addingTimeInterval(5), "Awaiting data", true),  // a future source time is never shown as fresh
            (now.addingTimeInterval(-60), "Updated 1m ago", false),
            (now.addingTimeInterval(-60.25), "Stale 1m", true),
            (.distantPast, "Awaiting data", true),
        ]
        for (update, freshness, stale) in cases {
            XCTAssertEqual(HeaderIdentity.isStale(lastUpdate: update, now: now), stale)
            XCTAssertEqual(HeaderIdentity.label(isDemo: false, lastUpdate: update, now: now), "LIVE · \(freshness)")
            XCTAssertEqual(HeaderIdentity.label(isDemo: true, lastUpdate: update, now: now), "DEMO · \(freshness)")
        }
    }
}
