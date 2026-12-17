import XCTest

/// Type and scroll on the folded cover screen, then go through open landscape, folded portrait and tabletop.
/// The draft and reading position must survive the display handoffs.
final class TensorFoldPlaceTests: XCTestCase {
    /// A message in the middle of the 40-message demo conversation.
    private let middle = 20

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPlaceSurvivesFoldAndUnfold() throws {
        try requireHinge()
        // Set up on the cover display before the first handoff. XCUITest waits for animation completion
        // before every gesture on the inner display, even after the new layout has settled.
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "start")
        try requireReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "start")

        // Scroll with the whole cover display available, then type while the reading position is visible.
        let conversation = element("tf.conversation", in: app)
        try ensure(conversation.waitForExistence(timeout: TFUI.patience), "no conversation")
        let message = demoMessage(middle, in: app)
        try ensure(message.waitForExistence(timeout: TFUI.patience), "no demo message \(middle)")
        try bringNearTop(message, in: conversation, tolerance: 24)
        try requireHittable(message, "demo message \(middle) after scrolling to it")

        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept across folds")
        let draft = try requireText(of: composer, "composer")
        try ensure(draft.contains("kept across folds"), "typing did not reach the draft: \(draft)")
        try requireHittable(message, "demo message \(middle) with the keyboard up")
        attachScreenshot("place-start")

        continueAfterFailure = true
        var landscapeOffset: CGFloat?
        for (index, posture) in [DuoPosture.openLandscape, .closedPortrait, .tabletop, .openLandscape].enumerated() {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
            XCTAssertTrue(waitUntilHittable(message), "\(posture.name): demo message \(middle) is no longer on screen")
            XCTAssertEqual(composer.value as? String, draft, "\(posture.name): the draft changed")
            if posture.name == DuoPosture.openLandscape.name {
                let offset = message.frame.minY - conversation.frame.minY
                if let landscapeOffset {
                    XCTAssertEqual(offset, landscapeOffset, accuracy: 8, "Reading position changed after returning to landscape")
                } else {
                    landscapeOffset = offset
                }
            }
            attachScreenshot("place-\(index + 1)-\(posture.name)")
        }
    }
}
