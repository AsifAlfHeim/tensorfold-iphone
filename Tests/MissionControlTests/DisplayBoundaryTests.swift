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

    func testHeaderFreshnessAgreesWithStaleFlagAtTheMinuteBoundary() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cases: [(Date, String, Bool)] = [
            (now.addingTimeInterval(5), "Updated 0s ago", false),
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
