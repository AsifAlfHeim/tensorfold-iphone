import XCTest

/// Compile with build-for-testing; execute only on an exclusively reserved simulator.
final class TensorFoldAvatarTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAvatarRetainsDraftAndModeAcrossDuoLayoutsAndMemory() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Avatar start")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let toggle = app.buttons["tf.avatar.toggle"]
        try tapWhenReady(toggle, "Avatar toggle")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" with TensorFold")
        let draft = try requireText(of: composer, "composer")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")
        XCTAssertTrue(waitUntilHittable(element("tf.memory", in: app)))
        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        for posture in [DuoPosture.openPortrait, .openLandscape, .tabletop, .closedPortrait] {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, "Avatar layout")
            XCTAssertTrue(toggle.waitForExistence(timeout: TFUI.patience), "\(posture.name): no avatar toggle")
            XCTAssertEqual(toggle.value as? String, "Avatar on")
            XCTAssertTrue(element("tf.conversation", in: app).exists)
            XCTAssertTrue(waitUntilHittable(composer))
            XCTAssertEqual(composer.value as? String, draft)
            XCTAssertFalse(app.buttons["Talk"].exists)
        }
        try tapWhenReady(toggle, "Avatar toggle")
        XCTAssertEqual(toggle.value as? String, "Avatar off")
        XCTAssertEqual(composer.value as? String, draft)
    }

    @MainActor
    func testAvatarIPadRotationKeepsReadingAnchorAndFocusedDraft() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires a 13-inch iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        let app = try launchReadyDemoApp()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience))
        guard min(window.frame.width, window.frame.height) >= 1024 else { throw XCTSkip("Requires full-size iPad window.") }
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let toggle = app.buttons["tf.avatar.toggle"]
        try tapWhenReady(toggle, "Avatar toggle")
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience))
        for _ in 0..<16 {
            let distance = message.frame.minY - conversation.frame.minY - 28
            if abs(distance) < 20, isReachable(message) { break }
            let step = max(-conversation.frame.height * 0.55, min(conversation.frame.height * 0.55, distance))
            let middle = conversation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(forDuration: 0.05,
                thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)), withVelocity: .slow,
                thenHoldForDuration: 0.3)
        }
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" avatar draft")
        let draft = try requireText(of: composer, "composer")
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
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button, to close")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button, to reopen")
        XCTAssertEqual(toggle.value as? String, "Avatar on")
        try tapWhenReady(toggle, "Avatar toggle")
        XCTAssertEqual(toggle.value as? String, "Avatar off")
        XCTAssertTrue(conversation.exists)
    }
}
