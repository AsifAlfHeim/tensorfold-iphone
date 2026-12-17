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

/// A precondition of the rest of a test that did not hold. Thrown rather than recorded with XCTFail: with
/// `continueAfterFailure = false` a recorded failure aborts the test with an Objective-C exception.
struct TFUIFailure: Error, CustomStringConvertible {
    let description: String

    init(_ message: String, file: StaticString, line: UInt) {
        description = "\(message) (\(file):\(line))"
    }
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
    /// How long a cold launch may take on a busy simulator before the app shows its first layout.
    static let launchPatience: TimeInterval = 30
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

    /// Launches the demo app and returns once it is in front and has laid out its workspace.
    @MainActor
    func launchReadyDemoApp(arguments: [String] = [],
                            file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        let app = launchDemoApp(arguments: arguments)
        guard app.wait(for: .runningForeground, timeout: TFUI.launchPatience) else {
            throw TFUIFailure("app did not come to the front: state \(app.state.rawValue)", file: file, line: line)
        }
        guard app.windows.firstMatch.waitForExistence(timeout: TFUI.launchPatience),
              element("tf.layout", in: app).waitForExistence(timeout: TFUI.launchPatience) else {
            throw TFUIFailure("app showed no window or tf.layout readout in demo mode", file: file, line: line)
        }
        return app
    }

    /// Registered as a teardown block, not a `defer`: it also runs when a failed assertion aborts the test.
    @MainActor
    func restoreClosedPortraitAfterTest() {
        addTeardownBlock { @MainActor [self] in
            restoreClosedPortrait()
        }
    }

    @MainActor
    func restoreUprightAfterTest() {
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.orientation = .portrait
        }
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
            try checkClose(CGFloat(hinge.angle), CGFloat(posture.angle), accuracy: 0.01,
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

    /// Records a failure instead of throwing, for tests that keep going after a failure (`continueAfterFailure =
    /// true`) so one run reports every posture. Tests that stop at the first failure use `requireWindow`.
    @MainActor
    func assertWindow(_ app: XCUIApplication, is posture: DuoPosture,
                      file: StaticString = #filePath, line: UInt = #line) {
        _ = poll(TFUI.patience) { appWindowFrame(app).map { Self.matches($0.size, posture.window) } ?? false }
        guard let size = appWindowFrame(app)?.size else {
            XCTFail("\(posture.name): no window", file: file, line: line)
            return
        }
        XCTAssertEqual(size.width, posture.window.width, accuracy: TFUI.tolerance,
                       "\(posture.name): window width", file: file, line: line)
        XCTAssertEqual(size.height, posture.window.height, accuracy: TFUI.tolerance,
                       "\(posture.name): window height", file: file, line: line)
    }

    /// Waits for a readout to show `expected`, then asserts it. Records a failure (see `assertWindow`); tests that
    /// stop at the first failure use `requireReadout`.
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

    /// Whether the element can take a touch now. A missing element or one without a frame is answered from a
    /// snapshot, which throws, so XCTest is not asked to compute a hit point for it.
    @MainActor
    func isReachable(_ element: XCUIElement) -> Bool {
        guard let snapshot = try? element.snapshot() else { return false }
        let frame = snapshot.frame
        guard !frame.isNull, !frame.isInfinite, frame.width > 0, frame.height > 0 else { return false }
        return element.isHittable
    }

    @MainActor
    func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = TFUI.patience) -> Bool {
        poll(timeout) { isReachable(element) }
    }

    @MainActor
    func waitUntilUnreachable(_ element: XCUIElement, timeout: TimeInterval = TFUI.patience) -> Bool {
        poll(timeout) { !isReachable(element) }
    }

    @MainActor
    func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = TFUI.patience) -> Bool {
        poll(timeout) { !element.exists }
    }

    /// Returns the element once it can take a touch, and ends the test with an ordinary error if it never can.
    @MainActor
    @discardableResult
    func requireHittable(_ element: XCUIElement, _ what: String,
                         file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        guard waitUntilHittable(element) else {
            let state = (try? element.snapshot()).map { "frame \($0.frame)" } ?? "not in the accessibility tree"
            throw TFUIFailure("\(what) is not hittable: \(state)", file: file, line: line)
        }
        return element
    }

    @MainActor
    func tapWhenReady(_ element: XCUIElement, _ what: String,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        try requireHittable(element, what, file: file, line: line).tap()
    }

    /// For a control that may be below the fold of its scroll view: waits until it has a frame, then lets `tap()`
    /// scroll to it.
    @MainActor
    func tapWhenPresent(_ element: XCUIElement, _ what: String,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let present = poll(TFUI.patience) {
            guard let frame = (try? element.snapshot())?.frame else { return false }
            return !frame.isNull && !frame.isInfinite && frame.width > 0 && frame.height > 0
        }
        guard present else {
            throw TFUIFailure("\(what) is not in the accessibility tree", file: file, line: line)
        }
        element.tap()
    }

    /// The text of a field or text view that must be on screen. Read from a snapshot, so an element that has just
    /// left the accessibility tree gives an ordinary error instead of an XCTest failure.
    @MainActor
    func requireText(of element: XCUIElement, _ what: String,
                     file: StaticString = #filePath, line: UInt = #line) throws -> String {
        var found: String?
        guard poll(TFUI.patience, until: { found = stringValue(of: element); return found != nil }), let text = found else {
            throw TFUIFailure("\(what) has no text value", file: file, line: line)
        }
        return text
    }

    // MARK: Checks that throw

    // With `continueAfterFailure = false`, XCTAssert*, XCTFail and any read of `.frame`, `.value` or `.isSelected` on
    // an element that is not in the accessibility tree raise an Objective-C exception, which can take the whole
    // `xctest` process down ("Critical process xctest crashed"). These helpers keep the same checks but throw a
    // Swift error, so the test fails with a message and teardown still runs.

    @MainActor
    func ensure(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String,
               file: StaticString = #filePath, line: UInt = #line) throws {
        guard condition() else { throw TFUIFailure(message(), file: file, line: line) }
    }

    @MainActor
    func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ what: String,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        guard actual == expected else {
            throw TFUIFailure("\(what): expected \(expected), got \(actual)", file: file, line: line)
        }
    }

    @MainActor
    func checkClose(_ actual: CGFloat, _ expected: CGFloat, accuracy: CGFloat, _ what: String,
                    file: StaticString = #filePath, line: UInt = #line) throws {
        guard abs(actual - expected) <= accuracy else {
            throw TFUIFailure("\(what): expected \(expected) ± \(accuracy), got \(actual)", file: file, line: line)
        }
    }

    @MainActor
    func checkAtMost(_ actual: CGFloat, _ limit: CGFloat, _ what: String,
                     file: StaticString = #filePath, line: UInt = #line) throws {
        guard actual <= limit else {
            throw TFUIFailure("\(what): \(actual) is more than \(limit)", file: file, line: line)
        }
    }

    @MainActor
    func checkMoreThan(_ actual: CGFloat, _ limit: CGFloat, _ what: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        guard actual > limit else {
            throw TFUIFailure("\(what): \(actual) is not more than \(limit)", file: file, line: line)
        }
    }

    /// The element's frame from a snapshot, or nil if it is missing or has no usable frame.
    @MainActor
    func snapshotFrame(of element: XCUIElement) -> CGRect? {
        guard let frame = (try? element.snapshot())?.frame,
              !frame.isNull, !frame.isInfinite, frame.width > 0, frame.height > 0 else { return nil }
        return frame
    }

    @MainActor
    func requireFrame(of element: XCUIElement, _ what: String,
                      file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        guard let frame = snapshotFrame(of: element) else {
            throw TFUIFailure("\(what) has no frame: not in the accessibility tree", file: file, line: line)
        }
        return frame
    }

    /// The element's value as text from a snapshot; nil if it is missing or has no text value.
    @MainActor
    func stringValue(of element: XCUIElement) -> String? {
        (try? element.snapshot())?.value as? String
    }

    /// Whether the element is selected, from a snapshot; nil if it is missing.
    @MainActor
    func selectedState(of element: XCUIElement) -> Bool? {
        (try? element.snapshot()).map(\.isSelected)
    }

    /// Waits for the element's text value to equal `expected`, then throws if it never does.
    @MainActor
    func requireValue(of element: XCUIElement, equals expected: String, _ what: String,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        guard poll(TFUI.patience, until: { stringValue(of: element) == expected }) else {
            let shown = stringValue(of: element).map { "\"\($0)\"" } ?? "nothing"
            throw TFUIFailure("\(what): expected \"\(expected)\", showing \(shown)", file: file, line: line)
        }
    }

    /// Waits for the element to be selected, then throws if it never is.
    @MainActor
    func requireSelected(_ element: XCUIElement, _ what: String,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        guard poll(TFUI.patience, until: { selectedState(of: element) == true }) else {
            throw TFUIFailure("\(what) is not selected", file: file, line: line)
        }
    }

    /// Waits for a readout to show `expected`; throws if it is missing, duplicated or shows something else.
    @MainActor
    func requireReadout(_ identifier: String, in app: XCUIApplication, is expected: String, _ context: String,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        let readout = matches.firstMatch
        guard poll(TFUI.patience, until: { stringValue(of: readout) == expected }) else {
            let shown = stringValue(of: readout).map { "\"\($0)\"" } ?? "nothing (not in the accessibility tree)"
            throw TFUIFailure("\(context): \(identifier) shows \(shown), expected \"\(expected)\"", file: file, line: line)
        }
        try checkEqual(matches.count, 1, "\(context): number of \(identifier) readouts", file: file, line: line)
    }

    /// The frame of the app's own window. Never `windows.firstMatch`: while a sheet is up that can resolve the
    /// sheet's window, and reading `.frame` of a window that has just gone throws an XCTest failure. Takes the
    /// largest window, and reads every candidate from a snapshot.
    @MainActor
    func appWindowFrame(_ app: XCUIApplication) -> CGRect? {
        app.windows.allElementsBoundByIndex
            .compactMap { snapshotFrame(of: $0) }
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    /// Waits for the app window and returns its frame; throws if there is none.
    @MainActor
    func requireWindowFrame(_ app: XCUIApplication, _ context: String,
                            file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        var found: CGRect?
        guard poll(TFUI.patience, until: { found = appWindowFrame(app); return found != nil }), let frame = found else {
            throw TFUIFailure("\(context): no app window", file: file, line: line)
        }
        return frame
    }

    /// Waits for the app window to be the posture's size, then throws if it is not.
    @MainActor
    func requireWindow(_ app: XCUIApplication, is posture: DuoPosture,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        var size = CGSize.zero
        let settled = poll(TFUI.patience) {
            size = appWindowFrame(app)?.size ?? .zero
            return Self.matches(size, posture.window)
        }
        guard settled else {
            throw TFUIFailure("\(posture.name): window is \(size), expected \(posture.window)", file: file, line: line)
        }
    }

    /// The element's label from a snapshot; nil if it is missing.
    @MainActor
    func labelValue(of element: XCUIElement) -> String? {
        (try? element.snapshot())?.label
    }

    /// Waits for the element's label to equal `expected`, then throws if it never does.
    @MainActor
    func requireLabel(of element: XCUIElement, equals expected: String, _ what: String,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        guard poll(TFUI.patience, until: { labelValue(of: element) == expected }) else {
            let shown = labelValue(of: element).map { "\"\($0)\"" } ?? "nothing"
            throw TFUIFailure("\(what): expected \"\(expected)\", showing \(shown)", file: file, line: line)
        }
    }

    /// Drags a scroll view in short, slow steps (no fling) until `row` sits near its top, so it still fits when the
    /// keyboard comes up. Frames come from snapshots, so a row that is not in the tree is an ordinary error.
    @MainActor
    func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement, tolerance: CGFloat = 20,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        for _ in 0..<16 {
            let viewport = try requireFrame(of: scroll, "scroll view", file: file, line: line)
            let distance = try requireFrame(of: row, "row", file: file, line: line).minY - viewport.minY - 28
            if abs(distance) < tolerance, isReachable(row) { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw TFUIFailure("row did not come near the top of its scroll view", file: file, line: line)
    }

    /// The editor sheet's Cancel button. Scoped to navigation bars: other controls are also called Cancel.
    @MainActor
    func editorCancelButton(in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.buttons.matching(identifier: "Cancel").firstMatch
    }

    /// Keeps looking until `condition` holds or `timeout` runs out; never records a failure.
    @MainActor
    func waitFor(timeout: TimeInterval = TFUI.patience, until condition: () -> Bool) -> Bool {
        poll(timeout, until: condition)
    }

    @MainActor
    private func poll(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    @MainActor
    func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    fileprivate static func matches(_ size: CGSize, _ expected: CGSize) -> Bool {
        abs(size.width - expected.width) <= TFUI.tolerance && abs(size.height - expected.height) <= TFUI.tolerance
    }
}
