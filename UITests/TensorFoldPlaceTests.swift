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
        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "start")
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "start")

        // Scroll with the whole cover display available, then type while the reading position is visible.
        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.waitForExistence(timeout: TFUI.patience), "no conversation")
        let message = demoMessage(middle, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message \(middle)")
        bringNearTop(message, in: conversation)
        try requireHittable(message, "demo message \(middle) after scrolling to it")

        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept across folds")
        let draft = composer.value as? String ?? ""
        XCTAssertTrue(draft.contains("kept across folds"), "typing did not reach the draft: \(draft)")
        XCTAssertTrue(waitUntilHittable(message), "the keyboard covered demo message \(middle)")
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

    /// Positions the message near the top so it still fits when the keyboard appears. Short drags prevent a fling.
    @MainActor
    private func bringNearTop(_ message: XCUIElement, in conversation: XCUIElement) {
        for _ in 0..<12 {
            let area = conversation.frame
            let visible = area.height
            let goal = area.minY + 28
            let distance = message.frame.minY - goal
            if abs(distance) < 24, isReachable(message) { return }

            // Never drag farther than 60 % of the visible part in one go; the drag is centred on the visible part.
            // A positive step drags up (the message is too low), a negative one drags down.
            let step = max(-visible * 0.6, min(visible * 0.6, distance))
            let start = conversation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: visible * 0.5 + step / 2))
            let end = start.withOffset(CGVector(dx: 0, dy: -step))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.4)
        }
    }
}
