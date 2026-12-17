import XCTest

/// A row of the Duo posture matrix: hinge radians, device orientation and the expected app window and layout.
struct DuoPosture {
    let name: String
    /// Radians only: 0, Double.pi / 2, Double.pi. Never degrees.
    let angle: Double
    let orientation: UIDeviceOrientation
    let window: CGSize
    /// The `tf.hinge` readout: hinge status @ whole radians.
    let hinge: String
    /// The `tf.layout` readout: compact, portrait, landscape or tabletop.
    let layout: String

    static let closedPortrait = DuoPosture(name: "closed-portrait", angle: 0, orientation: .portrait,
                                           window: CGSize(width: 466, height: 678), hinge: "1@0", layout: "compact")
    static let closedLandscape = DuoPosture(name: "closed-landscape", angle: 0, orientation: .landscapeLeft,
                                            window: CGSize(width: 678, height: 466), hinge: "1@0", layout: "compact")
    static let tabletop = DuoPosture(name: "tabletop", angle: Double.pi / 2, orientation: .portrait,
                                     window: CGSize(width: 951, height: 669), hinge: "2@1", layout: "landscape")
    static let book = DuoPosture(name: "book", angle: Double.pi / 2, orientation: .landscapeLeft,
                                 window: CGSize(width: 669, height: 951), hinge: "2@1", layout: "tabletop")
    static let openLandscape = DuoPosture(name: "open-landscape", angle: Double.pi, orientation: .portrait,
                                          window: CGSize(width: 951, height: 669), hinge: "3@3", layout: "landscape")
    static let openPortrait = DuoPosture(name: "open-portrait", angle: Double.pi, orientation: .landscapeLeft,
                                         window: CGSize(width: 669, height: 951), hinge: "3@3", layout: "portrait")

    static let matrix: [DuoPosture] = [closedPortrait, closedLandscape, tabletop, book, openLandscape, openPortrait]
}

enum TFUI {
    /// Makes the app skip the engine, the model and every permission prompt, and open on a demo conversation.
    static let launchArgument = "-tfUITesting"
    /// Adds `tf.composer.selectLastWord` and the `tf.composer.selection` readout.
    static let selectionProbeArgument = "-tfUISelectionProbe"
    /// Pause after each hinge or orientation change, so the cover-to-inner display handoff can finish.
    static let settle: TimeInterval = 1.5
    /// How long an assertion keeps looking before it fails, on top of `settle`.
    static let patience: TimeInterval = 6
    static let tolerance: CGFloat = 0.5
}

extension XCTestCase {
    @MainActor
    func launchDemoApp(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [TFUI.launchArgument] + arguments
        app.launch()
        return app
    }

    /// Skips the test cleanly on a simulator or phone without a hinge, and on systems before XCUIHinge.
    @MainActor
    func requireHinge() throws {
        if #available(iOS 27.3, *) {
            guard XCUIDevice.shared.hinge != nil else {
                throw XCTSkip("No hinge on this device: run on the iPhone Duo simulator.")
            }
        } else {
            throw XCTSkip("XCUIDevice.shared.hinge needs iOS 27.3 (Xcode 27.3).")
        }
    }

    /// Hinge first, then orientation, pausing after each: the order of the measured protocol run.
    @MainActor
    func go(to posture: DuoPosture) {
        if #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge {
            hinge.angle = CGFloat(posture.angle)
            Thread.sleep(forTimeInterval: TFUI.settle)
        }
        XCUIDevice.shared.orientation = posture.orientation
        Thread.sleep(forTimeInterval: TFUI.settle)
    }

    @MainActor
    func assertHingeAngle(_ posture: DuoPosture, file: StaticString = #filePath, line: UInt = #line) throws {
        if #available(iOS 27.3, *) {
            let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, file: file, line: line)
            XCTAssertEqual(Double(hinge.angle), posture.angle, accuracy: 0.01,
                           "\(posture.name): hinge angle in radians", file: file, line: line)
        }
    }

    /// Leaves the simulator as the next test expects it: closed, upright.
    @MainActor
    func restoreClosedPortrait() {
        go(to: .closedPortrait)
    }

    @MainActor
    func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The demo message "Demo NN · ...".
    @MainActor
    func demoMessage(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        let label = "Demo " + (number < 10 ? "0\(number)" : "\(number)") + " ·"
        return app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    @MainActor
    func assertWindow(_ app: XCUIApplication, is posture: DuoPosture,
                      file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience), "\(posture.name): no window", file: file, line: line)
        let deadline = Date().addingTimeInterval(TFUI.patience)
        var size = window.frame.size
        while !Self.matches(size, posture.window), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            size = window.frame.size
        }
        XCTAssertEqual(size.width, posture.window.width, accuracy: TFUI.tolerance,
                       "\(posture.name): window width", file: file, line: line)
        XCTAssertEqual(size.height, posture.window.height, accuracy: TFUI.tolerance,
                       "\(posture.name): window height", file: file, line: line)
    }

    /// Waits for a readout to show `expected`, then asserts it.
    @MainActor
    func assertReadout(_ identifier: String, in app: XCUIApplication, is expected: String, _ context: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        let readout = matches.firstMatch
        guard readout.waitForExistence(timeout: TFUI.patience) else {
            XCTFail("\(context): \(identifier) not found", file: file, line: line)
            return
        }
        XCTAssertEqual(matches.count, 1, "\(context): duplicate \(identifier)", file: file, line: line)
        let shows = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: readout)
        _ = XCTWaiter().wait(for: [shows], timeout: TFUI.patience)
        XCTAssertEqual(readout.value as? String, expected, "\(context): \(identifier)", file: file, line: line)
    }

    @MainActor
    func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = TFUI.patience) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                                 object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    @MainActor
    func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private static func matches(_ size: CGSize, _ expected: CGSize) -> Bool {
        abs(size.width - expected.width) <= TFUI.tolerance && abs(size.height - expected.height) <= TFUI.tolerance
    }
}
