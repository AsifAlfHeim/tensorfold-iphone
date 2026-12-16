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
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()

        let visits: [(DuoPosture, String)] = [(.tabletop, "halfopen-tabletop-951x669"), (.book, "halfopen-book-669x951")]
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
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()

        go(to: posture)

        assertWindow(app, is: posture)
        try assertHingeAngle(posture)
        assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
        assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
        XCTAssertTrue(element("tf.conversation", in: app).exists, "\(posture.name): no conversation")
        XCTAssertTrue(element("tf.composer", in: app).exists, "\(posture.name): no composer")
        attachScreenshot("posture-\(posture.name)")
    }
}
