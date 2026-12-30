import XCTest
@testable import MissionControl

final class DuoLayoutTests: XCTestCase {
    func testInnerRowOffsetAcrossEveryResize() throws {
        let start = ["lanes": CGRect(x: 0, y: -475, width: 300, height: 900),
                     "lane-2": CGRect(x: 0, y: -37, width: 300, height: 120)]
        let mark = try XCTUnwrap(ScrollBookmark(frames: start, height: 400))
        XCTAssertEqual(mark.id, "lane-2")
        for y in [0, 220, -90, -37] {
            let frame = CGRect(x: 0, y: y, width: 500, height: 100)
            let shift = try XCTUnwrap(mark.correction(in: [mark.id: frame]))
            XCTAssertEqual(frame.minY - shift, -37)
        }
        XCTAssertNil(mark.correction(in: [:]))
    }

    func testPostureFromWindowSize() {
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 390, height: 844)), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 499, height: 300)), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 720, height: 960)), .portrait)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 960, height: 720)), .landscape)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 900, height: 400)), .tabletop)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 960, height: 720), halfFolded: true), .tabletop)
        // A narrow window is compact even if the platform says half-folded.
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 400, height: 800), halfFolded: true), .compact)
    }

    func testPostureTraits() {
        XCTAssertEqual(DuoPosture.allCases.map(\.columns), [1, 2, 3, 2])
        XCTAssertTrue(DuoPosture.landscape.usesSideRail)
        XCTAssertTrue(DuoPosture.tabletop.controlsInLowerHalf)
        XCTAssertFalse(DuoPosture.compact.usesSideRail)
    }

    @MainActor func testStateSurvivesEveryFoldAndRotation() {
        let c = LayoutCoordinator()
        c.update(size: CGSize(width: 390, height: 844))
        XCTAssertEqual(c.posture, .compact)
        c.nav.tab = .market; c.nav.symbol = "NVDA"
        c.setScrollAnchor("positions", for: .market); c.setScrollAnchor("headlines", for: .news)
        let saved = c.nav

        for size in [CGSize(width: 720, height: 960), CGSize(width: 960, height: 720), CGSize(width: 900, height: 400),
                     CGSize(width: 390, height: 844), CGSize(width: 960, height: 720)] {
            c.update(size: size)
            XCTAssertEqual(c.nav, saved, "navigation state must not change when the posture does (\(size))")
        }
        XCTAssertEqual(c.postureChanges, 6)
        XCTAssertEqual(c.nav.tab, .market); XCTAssertEqual(c.nav.symbol, "NVDA")
        XCTAssertEqual(c.scrollAnchor(for: .market), "positions"); XCTAssertEqual(c.scrollAnchor(for: .news), "headlines")
    }

    @MainActor func testSamePostureDoesNotCountAsChange() {
        let c = LayoutCoordinator()
        c.update(size: CGSize(width: 720, height: 960)); let n = c.postureChanges
        c.update(size: CGSize(width: 730, height: 970))
        XCTAssertEqual(c.postureChanges, n)
    }

    @MainActor func testNavigationStatePersistsAcrossLaunches() {
        let d = UserDefaults(suiteName: "alena.nav.\(UUID())")!
        let a = LayoutCoordinator(defaults: d)
        a.nav.tab = .watchlist; a.nav.symbol = "TSLA"; a.setScrollAnchor("leaderboard", for: .shadow)
        let b = LayoutCoordinator(defaults: d)
        XCTAssertEqual(b.nav, a.nav)
        XCTAssertEqual(b.nav.scrollAnchors[.shadow], "leaderboard")
    }

    func testNavigationStateCodableToleratesUnknownTabKeys() throws {
        let json = #"{"tab":"news","symbol":"SPY","scrollAnchors":{"news":"packets","bogus":"x"}}"#
        let s = try JSONDecoder().decode(NavigationState.self, from: Data(json.utf8))
        // Legacy "news" tab now opens Focus on its News segment.
        XCTAssertEqual(s.tab, .focus); XCTAssertEqual(s.focusPane, .news); XCTAssertEqual(s.scrollAnchors, [.news: "packets"])
    }
}
