import XCTest
@testable import LayoutCore

/// The locked Duo posture matrix, readout codes, and layout selection for Duo, iPad and large phones.
final class PostureMatrixAndDeviceTests: XCTestCase {
    private struct LockedPosture {
        let name: String
        let angle: Double
        let window: TFWindowSize
        let hinge: TFHingePosture
        let readout: String
        let layout: TFLayoutKind
    }

    /// From UITests/README.md. Angles are radians only: 0, pi/2, pi. The inner display's fold crosses its long side;
    /// a tall half-open window (669 x 951) is tabletop and a wide half-open window (951 x 669) is the book landscape.
    private let matrix: [LockedPosture] = [
        .init(name: "closed-portrait", angle: 0, window: .init(width: 466, height: 678),
              hinge: .closed, readout: "1@0", layout: .compact),
        .init(name: "closed-landscape", angle: 0, window: .init(width: 678, height: 466),
              hinge: .closed, readout: "1@0", layout: .compact),
        .init(name: "tabletop", angle: Double.pi / 2, window: .init(width: 669, height: 951),
              hinge: .halfOpen, readout: "2@1", layout: .tabletop),
        .init(name: "book", angle: Double.pi / 2, window: .init(width: 951, height: 669),
              hinge: .halfOpen, readout: "2@1", layout: .landscape),
        .init(name: "open-landscape", angle: Double.pi, window: .init(width: 951, height: 669),
              hinge: .open, readout: "3@3", layout: .landscape),
        .init(name: "open-portrait", angle: Double.pi, window: .init(width: 669, height: 951),
              hinge: .open, readout: "3@3", layout: .portrait),
    ]

    func testLockedDuoPostureMatrixSelectsWindowLayoutAndHingeReadout() {
        XCTAssertEqual(matrix.count, 6)
        for pose in matrix {
            XCTAssertEqual(TFLayoutResolver.resolve(window: pose.window, posture: pose.hinge), pose.layout,
                           "\(pose.name)")
            XCTAssertEqual(pose.hinge.accessibilityCode, pose.readout, "\(pose.name) readout")
            // The angle must be one of the three locked radian values.
            XCTAssertTrue(pose.angle == 0 || pose.angle == Double.pi / 2 || pose.angle == Double.pi,
                          "\(pose.name) angle \(pose.angle)")
        }
        XCTAssertEqual(TFHingePosture.allCases.map(\.accessibilityCode), ["1@0", "2@1", "3@3"])
        XCTAssertEqual(TFHingePosture.allCases.count, 3)
        XCTAssertEqual(TFHingePosture(rawValue: "halfOpen"), .halfOpen)
        XCTAssertEqual(Set(matrix.map(\.name)).count, 6)
        XCTAssertEqual(Set(matrix.map(\.layout)), Set(TFLayoutKind.allCases))
    }

    func testLockedMatrixIsStableWithEveryPreviousLayout() {
        for pose in matrix {
            for previous in [nil] + TFLayoutKind.allCases.map(Optional.some) {
                XCTAssertEqual(TFLayoutResolver.resolve(window: pose.window, posture: pose.hinge,
                                                        previous: previous),
                               pose.layout, "\(pose.name), previous \(String(describing: previous))")
            }
        }
    }

    func testClosedHingeOnlyForcesCompactOnPhoneSizedWindows() {
        let tallInner = TFWindowSize(width: 669, height: 951)
        let wideInner = TFWindowSize(width: 951, height: 669)
        XCTAssertEqual(TFLayoutResolver.resolve(window: tallInner, posture: .closed), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: wideInner, posture: .closed), .landscape)
        // A closed phone showing a phone-sized outer display is compact in either orientation.
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 466, height: 678), posture: .closed), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 678, height: 466), posture: .closed), .compact)
    }

    func testProMaxAndLargeIPhoneWindowsRouteByShape() {
        let sizes: [(Double, Double)] = [(440, 956), (430, 932), (428, 926), (414, 896), (402, 874), (393, 852)]
        for (width, height) in sizes {
            XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: width, height: height)), .portrait,
                           "\(width) x \(height)")
            XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: height, height: width)), .landscape,
                           "\(height) x \(width)")
            XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: width, height: height), posture: nil,
                                                    previous: .portrait), .portrait)
        }
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 375, height: 667)), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 320, height: 693)), .compact)
    }

    func testIPadThirteenInchAndStageManagerWindows() {
        let pairs: [(TFWindowSize, TFLayoutKind)] = [
            (.init(width: 1032, height: 1376), .portrait),
            (.init(width: 1376, height: 1032), .landscape),
            (.init(width: 1024, height: 1366), .portrait),
            (.init(width: 1366, height: 1024), .landscape),
            (.init(width: 820, height: 1180), .portrait),
            (.init(width: 1180, height: 820), .landscape),
            (.init(width: 768, height: 981), .portrait),
            (.init(width: 981, height: 768), .landscape),
            (.init(width: 507, height: 1024), .portrait),
            (.init(width: 1024, height: 507), .landscape),
            (.init(width: 320, height: 1024), .compact),
            (.init(width: 344, height: 1024), .compact),
            (.init(width: 345, height: 1024), .portrait),
        ]
        for (window, expected) in pairs {
            XCTAssertEqual(TFLayoutResolver.resolve(window: window), expected, "\(window)")
            XCTAssertEqual(TFLayoutResolver.resolve(window: window, posture: nil, previous: expected), expected,
                           "\(window) stable")
        }
    }

    func testLayoutThresholdBoundaries() {
        // Default slack is zero: 740 long side is not compact; 344 wide is compact; square is portrait.
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 400, height: 740)), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 400, height: 739.9)), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 344, height: 900)), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 344.1, height: 900)), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 800, height: 800)), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 800, height: 800), posture: .halfOpen),
                       .tabletop)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 800.1, height: 800)), .landscape)
    }

    func testWindowAndInsetsGeometryIncludesTheKeyboard() {
        let insets = TFInsets(top: 106, leading: 0, bottom: 336, trailing: 0)
        let room = TFWindowSize(width: 466, height: 342)
        let whole = TFWindowSize(content: room, insets: insets)
        XCTAssertEqual(whole, TFWindowSize(width: 466, height: 784))
        XCTAssertEqual(whole.maxSide, 784)
        XCTAssertEqual(whole.minSide, 466)
        XCTAssertTrue(whole.isUsable)
        XCTAssertFalse(TFWindowSize(width: 0, height: 100).isUsable)
        XCTAssertFalse(TFWindowSize(width: 100, height: -1).isUsable)
        XCTAssertFalse(TFWindowSize(width: .nan, height: 100).isUsable)
        XCTAssertFalse(TFWindowSize(width: .infinity, height: 100).isUsable)
    }

    /// 0 -> pi/2 -> pi -> 0, with the half-open hold: closed counts at once, half open only after 0.6 s.
    func testHingeSweepZeroHalfPiPiZeroThroughPostureSettler() {
        var settler = TFPostureSettler()
        XCTAssertNil(settler.posture)

        // Angle 0: closed, tall inner window would be portrait but closed wins on phone-sized windows.
        XCTAssertNil(settler.read(.closed, at: 0))
        XCTAssertEqual(settler.posture, .closed)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 466, height: 678),
                                                posture: settler.posture), .compact)

        // Angle pi/2 held like a book: wide window, landscape layout once settled.
        let wait = settler.read(.halfOpen, at: 10)
        XCTAssertEqual(wait ?? -1, TFPostureSettler.holdSeconds, accuracy: 0.001)
        XCTAssertEqual(settler.posture, .closed)
        settler.settle(at: 10.3)
        XCTAssertEqual(settler.posture, .closed)
        settler.settle(at: 10.6)
        XCTAssertEqual(settler.posture, .halfOpen)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 951, height: 669),
                                                posture: settler.posture), .landscape)

        // Angle pi: open, no wait; returning to open also cancels a pending half-open settle.
        XCTAssertNil(settler.read(.open, at: 11))
        XCTAssertEqual(settler.posture, .open)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 669, height: 951),
                                                posture: settler.posture), .portrait)

        // Angle 0 again: closed at once; a late timer from the half-open stage cannot override it.
        XCTAssertEqual(settler.read(.halfOpen, at: 12) ?? -1, TFPostureSettler.holdSeconds, accuracy: 0.001)
        XCTAssertNil(settler.read(.closed, at: 12.2))
        XCTAssertEqual(settler.posture, .closed)
        settler.settle(at: 13)
        XCTAssertEqual(settler.posture, .closed)
        XCTAssertEqual(TFLayoutResolver.resolve(window: .init(width: 466, height: 678),
                                                posture: settler.posture), .compact)
    }

    func testLosingTheHingeClearsAPendingHalfOpenSettle() {
        var settler = TFPostureSettler()
        _ = settler.read(.halfOpen, at: 0)
        XCTAssertNil(settler.read(nil, at: 0.3))
        XCTAssertNil(settler.posture)
        settler.settle(at: 0.6)
        XCTAssertNil(settler.posture)
    }

    func testTabletopAndBookOnlyComeFromHalfOpenTallOrWideWindows() {
        let tall = TFWindowSize(width: 669, height: 951)
        let wide = TFWindowSize(width: 951, height: 669)
        let outer = TFWindowSize(width: 466, height: 678)
        XCTAssertEqual(TFLayoutResolver.resolve(window: tall, posture: .halfOpen), .tabletop)
        XCTAssertEqual(TFLayoutResolver.resolve(window: wide, posture: .halfOpen), .landscape)
        XCTAssertEqual(TFLayoutResolver.resolve(window: outer, posture: .halfOpen), .compact)
        XCTAssertEqual(TFLayoutResolver.resolve(window: tall, posture: .open), .portrait)
        XCTAssertEqual(TFLayoutResolver.resolve(window: wide, posture: .open), .landscape)
        XCTAssertEqual(TFLayoutResolver.resolve(window: outer, posture: .open), .compact)
    }
}
