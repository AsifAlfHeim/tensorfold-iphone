import XCTest

/// Every row of the locked Duo posture matrix: drive the hinge (radians) and the orientation, then check the window
/// size, the hinge the app read and the layout it chose. Skips on simulators without a hinge.
final class TensorFoldPostureTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor func testClosedPortrait() throws { try check(.closedPortrait) }
    @MainActor func testClosedLandscape() throws { try check(.closedLandscape) }
    @MainActor func testTabletop() throws { try check(.tabletop) }
    @MainActor func testBook() throws { try check(.book) }
    @MainActor func testOpenLandscape() throws { try check(.openLandscape) }
    @MainActor func testOpenPortrait() throws { try check(.openPortrait) }

    /// Both half-open layouts in one running app, so the switch between them is covered too.
    @MainActor
    func testBothHalfOpenPostures() throws {
        try requireHinge()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        let visits: [(DuoPosture, String)] = [(.book, "halfopen-book-951x669"), (.tabletop, "halfopen-tabletop-669x951")]
        for (posture, screenshot) in visits {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
            attachScreenshot(screenshot)
        }
    }

    @MainActor
    private func check(_ posture: DuoPosture) throws {
        try requireHinge()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        go(to: posture)

        assertWindow(app, is: posture)
        try assertHingeAngle(posture)
        assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
        assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
        XCTAssertTrue(element("tf.conversation", in: app).exists, "\(posture.name): no conversation")
        XCTAssertTrue(element("tf.composer", in: app).exists, "\(posture.name): no composer")
        attachScreenshot("posture-\(posture.name)")
    }

    /// 0 -> pi/2 -> pi -> 0 with the orientation fixed upright: the draft and reading place must survive.
    /// 0 closed portrait -> pi/2 book (951 x 669) -> pi open landscape (951 x 669) -> 0 closed portrait.
    @MainActor
    func testDraftAndScrollSurviveHingeSweep() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "sweep start")
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "sweep start")
        XCTAssertTrue(element("tf.conversation", in: app).exists, "sweep start: no conversation")

        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message 20")
        bringNearTop(message, in: conversation)
        XCTAssertTrue(waitUntilHittable(message), "could not scroll to demo message 20")

        let composer = element("tf.composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: TFUI.patience), "no composer")
        composer.tap()
        composer.typeText(" kept through hinge sweep")
        let draft = composer.value as? String ?? ""
        XCTAssertTrue(draft.hasSuffix("kept through hinge sweep"), "typing did not reach the draft: \(draft)")
        XCTAssertTrue(waitUntilHittable(message), "the keyboard covered demo message 20")
        let compactOffset = message.frame.minY - conversation.frame.minY

        var landscapeOffset: CGFloat?
        for posture in [DuoPosture.book, .openLandscape] {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
            XCTAssertEqual(composer.value as? String, draft, "\(posture.name): the draft changed")
            XCTAssertTrue(waitUntilHittable(message), "\(posture.name): demo message 20 is no longer visible")
            let offset = message.frame.minY - conversation.frame.minY
            if let landscapeOffset {
                XCTAssertEqual(offset, landscapeOffset, accuracy: 8,
                               "\(posture.name): reading position changed between half-open and open landscape")
            } else {
                landscapeOffset = offset
            }
            attachScreenshot("sweep-\(posture.name)")
        }

        go(to: .closedPortrait)
        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "sweep return")
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "sweep return")
        XCTAssertEqual(composer.value as? String, draft, "return: the draft changed")
        XCTAssertTrue(waitUntilHittable(message), "return: demo message 20 is no longer visible")
        XCTAssertEqual(message.frame.minY - conversation.frame.minY, compactOffset, accuracy: 8,
                       "return: reading position in compact changed")
        attachScreenshot("sweep-closed-portrait-return")
    }

    /// Positions the message near the top so it still fits when the keyboard appears. Short drags prevent a fling.
    @MainActor
    private func bringNearTop(_ message: XCUIElement, in conversation: XCUIElement) {
        for _ in 0..<12 {
            let area = conversation.frame
            let visible = area.height
            let goal = area.minY + 28
            let distance = message.frame.minY - goal
            if abs(distance) < 24, message.isHittable { return }

            let step = max(-visible * 0.6, min(visible * 0.6, distance))
            let start = conversation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: visible * 0.5 + step / 2))
            let end = start.withOffset(CGVector(dx: 0, dy: -step))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.4)
        }
    }
}
