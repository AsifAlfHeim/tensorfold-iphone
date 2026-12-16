import XCTest

/// Compile with build-for-testing; execute only on an exclusively reserved simulator.
final class TensorFoldAvatarTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAvatarRetainsDraftAndModeAcrossDuoLayoutsAndMemory() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }
        app.buttons["tf.assistant.open"].tap()
        let toggle = app.buttons["tf.avatar.toggle"]
        toggle.tap()
        let composer = element("tf.composer", in: app)
        composer.tap()
        composer.typeText(" with TensorFold")
        let draft = try XCTUnwrap(composer.value as? String)
        app.buttons["tf.assistant.memoryTab"].tap()
        XCTAssertTrue(waitUntilHittable(element("tf.memory", in: app)))
        app.buttons["tf.assistant.chatTab"].tap()
        for posture in [DuoPosture.openPortrait, .openLandscape, .book, .closedPortrait] {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, "Avatar layout")
            XCTAssertEqual(toggle.value as? String, "Avatar on")
            XCTAssertTrue(element("tf.conversation", in: app).exists)
            XCTAssertTrue(waitUntilHittable(composer))
            XCTAssertEqual(composer.value as? String, draft)
            XCTAssertFalse(app.buttons["Talk"].exists)
        }
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "Avatar off")
        XCTAssertEqual(composer.value as? String, draft)
    }

    @MainActor
    func testAvatarIPadRotationKeepsReadingAnchorAndFocusedDraft() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires a 13-inch iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        let app = launchDemoApp()
        defer { XCUIDevice.shared.orientation = .portrait }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience))
        guard min(window.frame.width, window.frame.height) >= 1024 else { throw XCTSkip("Requires full-size iPad window.") }
        app.buttons["tf.assistant.open"].tap()
        let toggle = app.buttons["tf.avatar.toggle"]
        toggle.tap()
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience))
        for _ in 0..<16 {
            let distance = message.frame.minY - conversation.frame.minY - 28
            if abs(distance) < 20, message.isHittable { break }
            let step = max(-conversation.frame.height * 0.55, min(conversation.frame.height * 0.55, distance))
            let middle = conversation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(forDuration: 0.05,
                thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)), withVelocity: .slow,
                thenHoldForDuration: 0.3)
        }
        let composer = element("tf.composer", in: app)
        composer.tap()
        composer.typeText(" avatar draft")
        let draft = try XCTUnwrap(composer.value as? String)
        let offset = message.frame.minY - conversation.frame.minY
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: TFUI.settle)
            XCTAssertEqual(toggle.value as? String, "Avatar on")
            XCTAssertTrue(waitUntilHittable(message))
            XCTAssertEqual(message.frame.minY - conversation.frame.minY, offset, accuracy: 2)
            XCTAssertEqual(composer.value as? String, draft)
            XCTAssertTrue(element("tf.avatar", in: app).exists)
            XCTAssertFalse(app.buttons["Talk"].exists)
        }
        composer.typeText(" still focused")
        XCTAssertEqual(composer.value as? String, draft + " still focused")
        app.buttons["tf.assistant.open"].tap()
        app.buttons["tf.assistant.open"].tap()
        XCTAssertEqual(toggle.value as? String, "Avatar on")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "Avatar off")
        XCTAssertTrue(conversation.exists)
    }
}
