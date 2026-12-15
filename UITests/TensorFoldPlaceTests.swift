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
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }
        assertWindow(app, is: .closedPortrait)
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "start")

        // The draft: the demo one plus what we type.
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: TFUI.patience), "no composer")
        composer.tap()
        composer.typeText(" kept across folds")
        let draft = composer.value as? String ?? ""
        XCTAssertTrue(draft.contains("kept across folds"), "typing did not reach the draft: \(draft)")

        // The place: message 20 in the upper part of the conversation.
        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.waitForExistence(timeout: TFUI.patience), "no conversation")
        let message = demoMessage(middle, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message \(middle)")
        bringNearTop(message, in: conversation, app: app)
        XCTAssertTrue(waitUntilHittable(message), "could not scroll to demo message \(middle)")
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

    /// Drags the conversation until `message` sits a quarter of the way down its visible part (above the keyboard, if
    /// one is up). Short presses and a hold at the end: no text selection, no fling.
    @MainActor
    private func bringNearTop(_ message: XCUIElement, in conversation: XCUIElement, app: XCUIApplication) {
        for _ in 0..<12 {
            let area = conversation.frame
            var bottom = area.maxY
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists { bottom = min(bottom, keyboard.frame.minY) }
            let visible = max(bottom - area.minY, 80)
            let goal = area.minY + visible * 0.25
            let distance = message.frame.minY - goal
            if abs(distance) < 24, message.isHittable { return }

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
