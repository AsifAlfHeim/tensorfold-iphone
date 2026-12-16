import XCTest
@testable import LayoutCore

/// Pure geometry: runs anywhere Swift runs, no iOS SDK needed.
final class LayoutResolverTests: XCTestCase {

    /// The panels of the iPhone Duo in points, from the simulator's device profile (1398 x 2034 and 2007 x 2853 px
    /// at 3x). The fold crosses the long side of the inner one.
    private let outer = TFWindowSize(width: 466, height: 678)
    private let innerTall = TFWindowSize(width: 669, height: 951)
    private let innerWide = TFWindowSize(width: 951, height: 669)

    private func resolve(_ width: Double, _ height: Double, _ posture: TFHingePosture? = nil,
                         previous: TFLayoutKind? = nil) -> TFLayoutKind {
        TFLayoutResolver.resolve(window: TFWindowSize(width: width, height: height), posture: posture,
                                 previous: previous)
    }

    // MARK: The Duo

    func testEachDuoStateHasItsOwnLayout() {
        XCTAssertEqual(TFLayoutResolver.resolve(window: outer, posture: .closed), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall, posture: .open), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerWide, posture: .open), .landscape)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerWide, posture: .halfOpen), .landscape)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall, posture: .halfOpen), .tabletop)
    }

    /// Before the first hinge reading, and wherever there is no hinge API, the window alone has to get these right.
    func testTheWindowAloneDecidesAllButTabletop() {
        XCTAssertEqual(TFLayoutResolver.resolve(window: outer), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerWide), .landscape)
    }

    func testTheFoldedDuoStaysCompactWhenTurned() {
        XCTAssertEqual(resolve(678, 466, .closed), .compact)
        XCTAssertEqual(resolve(678, 466), .compact)
    }

    func testAFlatDuoIsNeverTabletop() {
        for window in [innerTall, innerWide, outer] {
            XCTAssertNotEqual(TFLayoutResolver.resolve(window: window, posture: .open), .tabletop)
            XCTAssertNotEqual(TFLayoutResolver.resolve(window: window), .tabletop)
        }
    }

    func testHeldLikeABookIsLandscape() {
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerWide, posture: .halfOpen), .landscape)
    }

    func testStoodOnATableIsTabletop() {
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall, posture: .halfOpen), .tabletop)
    }

    func testTheOuterDisplayIsCompactWhileThePhoneIsBeingOpened() {
        XCTAssertEqual(TFLayoutResolver.resolve(window: outer, posture: .halfOpen), .compact)
    }

    func testClosingChangesNothingUntilTheWindowDoes() {
        // The hinge reports closed before the app has moved to the outer display.
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall, posture: .closed, previous: .portrait), .portrait)
        // And a closed phone can still show the app on a larger screen.
        XCTAssertEqual(resolve(1920, 1080, .closed), .landscape)
    }

    func testAClosedPhoneIsCompactEvenIfItsOuterDisplayIsLarger() {
        // Larger than the Duo's, as a later phone's may be: by size alone this would be portrait.
        XCTAssertEqual(resolve(500, 800, nil), .portrait)
        XCTAssertEqual(resolve(500, 800, .closed), .compact)
        XCTAssertEqual(resolve(800, 500, .closed), .compact)
    }

    // MARK: Other devices

    func testOrdinaryPhonesKeepTheColumnTheyHad() {
        for (width, height) in [(375.0, 812.0), (390, 844), (393, 852), (402, 874), (430, 932), (440, 956)] {
            XCTAssertEqual(resolve(width, height), .portrait, "\(width) x \(height)")
            XCTAssertEqual(resolve(height, width), .landscape, "\(height) x \(width)")
        }
    }

    func testSmallPhonesAreCompact() {
        XCTAssertEqual(resolve(375, 667), .compact)
        XCTAssertEqual(resolve(320, 693), .compact)   // Display Zoom on a 6.1 inch iPhone
    }

    func testIPadWindows() {
        XCTAssertEqual(resolve(820, 1180), .portrait)
        XCTAssertEqual(resolve(1180, 820), .landscape)
        XCTAssertEqual(resolve(1024, 768), .landscape)
        XCTAssertEqual(resolve(981, 768), .landscape)   // two thirds
        XCTAssertEqual(resolve(507, 1024), .portrait)   // half
        XCTAssertEqual(resolve(320, 1024), .compact)    // the narrowest pane
    }

    func testAWindowWithoutASizeKeepsTheLayout() {
        XCTAssertEqual(resolve(0, 0, previous: .landscape), .landscape)
        XCTAssertEqual(resolve(.infinity, 600, previous: .compact), .compact)
        XCTAssertEqual(resolve(0, 0), .portrait)
    }

    // MARK: Around the thresholds

    func testAWindowHoveringAtTheSmallThresholdKeepsItsLayout() {
        XCTAssertEqual(resolve(500, 735, previous: .portrait), .portrait)
        XCTAssertEqual(resolve(500, 745, previous: .compact), .compact)
        XCTAssertEqual(resolve(500, 700, previous: .portrait), .compact)
        XCTAssertEqual(resolve(500, 780, previous: .compact), .portrait)
    }

    func testANearlySquareWindowKeepsItsOrientation() {
        XCTAssertEqual(resolve(810, 800, previous: .portrait), .portrait)
        XCTAssertEqual(resolve(790, 800, previous: .landscape), .landscape)
        XCTAssertEqual(resolve(900, 800, previous: .portrait), .landscape)
        XCTAssertEqual(resolve(700, 800, previous: .landscape), .portrait)
    }

    func testANearlySquareHalfOpenWindowKeepsItsOrientation() {
        XCTAssertEqual(resolve(810, 800, .halfOpen, previous: .tabletop), .tabletop)
        XCTAssertEqual(resolve(790, 800, .halfOpen, previous: .landscape), .landscape)
        XCTAssertEqual(resolve(900, 800, .halfOpen, previous: .tabletop), .landscape)
        XCTAssertEqual(resolve(700, 800, .halfOpen, previous: .landscape), .tabletop)
    }

    /// The view asks again after every answer. If an answer led to a different one, the layout would never rest.
    func testEveryAnswerIsStable() {
        let postures: [TFHingePosture?] = [nil, .closed, .halfOpen, .open]
        let starts: [TFLayoutKind?] = [nil, .compact, .portrait, .landscape, .tabletop]
        for width in stride(from: 300.0, through: 1400, by: 13) {
            for height in stride(from: 300.0, through: 1400, by: 13) {
                for posture in postures {
                    for start in starts {
                        let first = resolve(width, height, posture, previous: start)
                        let second = resolve(width, height, posture, previous: first)
                        XCTAssertEqual(first, second, "\(width) x \(height), \(String(describing: posture))")
                    }
                }
            }
        }
    }

    // MARK: The keyboard

    func testTheKeyboardNeverChangesTheLayout() {
        let bars = TFInsets(top: 106, leading: 0, bottom: 34, trailing: 0)
        for window in [outer, innerTall, innerWide] {
            for posture in [TFHingePosture.open, .halfOpen] {
                let before = TFLayoutResolver.resolve(window: window, posture: posture)
                var insets = bars
                insets.bottom = 336
                let room = TFWindowSize(width: window.width, height: window.height - insets.top - insets.bottom)
                let whole = TFWindowSize(content: room, insets: insets)
                XCTAssertEqual(whole, window)
                XCTAssertEqual(TFLayoutResolver.resolve(window: whole, posture: posture, previous: before), before)
            }
        }
    }

    func testTypingHoldsTheLayoutEvenIfTheKeyboardIsNotInTheInsets() {
        var tracker = TFLayoutTracker()
        tracker.settle(tracker.choose(window: outer, posture: .closed, isTyping: false))
        let shorter = TFWindowSize(width: 466, height: 342)
        XCTAssertEqual(tracker.choose(window: shorter, posture: .open, isTyping: true),
                       TFLayoutTracker.Choice(kind: .compact, window: outer))

        tracker.settle(tracker.choose(window: innerTall, posture: .open, isTyping: false))
        XCTAssertEqual(tracker.choose(window: TFWindowSize(width: 669, height: 615), posture: .open, isTyping: true).kind,
                       .portrait)
    }

    func testFoldingWhileTypingStillChangesTheLayout() {
        var tracker = TFLayoutTracker()
        tracker.settle(tracker.choose(window: innerTall, posture: .open, isTyping: true))
        XCTAssertEqual(tracker.choose(window: outer, posture: .closed, isTyping: true).kind, .compact)
        XCTAssertEqual(tracker.choose(window: innerWide, posture: .open, isTyping: true).kind, .landscape)
        XCTAssertEqual(tracker.choose(window: innerWide, posture: .halfOpen, isTyping: true).kind, .landscape)
        XCTAssertEqual(tracker.choose(window: innerTall, posture: .halfOpen, isTyping: true).kind, .tabletop)
    }

    // MARK: Fold and unfold

    /// One evening with the phone: folded, opened, turned, turned back, stood on the table, flat, folded.
    func testFoldingThroughAllFourLayoutsAndBack() {
        let steps: [(TFWindowSize, TFHingePosture, TFLayoutKind)] = [
            (outer, .closed, .compact),
            (innerTall, .open, .portrait),
            (innerWide, .open, .landscape),
            (innerTall, .open, .portrait),
            (innerWide, .halfOpen, .landscape),
            (innerTall, .halfOpen, .tabletop),
            (innerTall, .open, .portrait),
            (outer, .closed, .compact),
        ]
        var tracker = TFLayoutTracker()
        for round in 1...3 {
            for (index, step) in steps.enumerated() {
                let choice = tracker.choose(window: step.0, posture: step.1, isTyping: false)
                XCTAssertEqual(choice.kind, step.2, "round \(round), step \(index)")
                tracker.settle(choice)
            }
        }
    }

    func testOpeningThePhoneDoesNotFlashTabletop() {
        var hinge = TFPostureSettler()
        XCTAssertNil(hinge.read(.closed, at: 0))
        XCTAssertNotNil(hinge.read(.halfOpen, at: 10))
        XCTAssertEqual(TFLayoutResolver.resolve(window: innerTall, posture: hinge.posture, previous: .compact), .portrait)
        XCTAssertNil(hinge.read(.open, at: 10.4))
        hinge.settle(at: 10.6)   // the timer from the half-open reading still fires
        XCTAssertEqual(hinge.posture, .open)
    }

    func testHalfOpenCountsOnceItHasLasted() {
        var hinge = TFPostureSettler()
        _ = hinge.read(.open, at: 0)
        XCTAssertEqual(hinge.read(.halfOpen, at: 5) ?? 0, TFPostureSettler.holdSeconds, accuracy: 0.001)
        hinge.settle(at: 5.3)
        XCTAssertEqual(hinge.posture, .open)
        hinge.settle(at: 5.6)
        XCTAssertEqual(hinge.posture, .halfOpen)
        XCTAssertNil(hinge.read(.halfOpen, at: 6))
    }

    func testATremblingPhoneStillSettles() {
        var hinge = TFPostureSettler()
        _ = hinge.read(.open, at: 0)
        for tick in 0..<5 { _ = hinge.read(.halfOpen, at: 1 + Double(tick) * 0.1) }
        XCTAssertEqual(hinge.read(.halfOpen, at: 1.5) ?? 0, 0.1, accuracy: 0.001)
        hinge.settle(at: 1.6)
        XCTAssertEqual(hinge.posture, .halfOpen)
    }

    func testLosingTheHingeLeavesTabletop() {
        var hinge = TFPostureSettler()
        _ = hinge.read(.halfOpen, at: 0)
        hinge.settle(at: 1)
        XCTAssertNil(hinge.read(nil, at: 2))
        XCTAssertNil(hinge.posture)
    }
}
