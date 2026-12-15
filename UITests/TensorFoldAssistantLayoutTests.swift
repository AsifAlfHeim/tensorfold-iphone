import XCTest

final class TensorFoldAssistantLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCompactAssistantAndMemoryUseSeparatePanes() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.layout", in: app, is: "compact", "Assistant cover")
        app.buttons["tf.assistant.open"].tap()

        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertFalse(memory.isHittable)
        app.buttons["tf.assistant.memoryTab"].tap()

        XCTAssertTrue(waitUntilHittable(memory))
        XCTAssertFalse(composer.isHittable)
        app.buttons["tf.memory.add"].tap()
        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor))
        editor.tap()
        editor.typeText("A compact memory")
        app.buttons["Save"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["A compact memory"]))

        app.buttons["tf.assistant.chatTab"].tap()
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertEqual(composer.value as? String, "Draft from the UI test")
        XCTAssertFalse(memory.isHittable)
    }

    @MainActor
    func testWideAssistantShowsBothPanesAndPreservesPlaceAcrossTheCoverHandoff() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        assertWindow(app, is: .closedPortrait)
        app.buttons["tf.assistant.open"].tap()
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer))
        composer.tap()
        composer.typeText(" kept in Assistant")
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertTrue(draft.hasSuffix(" kept in Assistant"))

        app.buttons["tf.assistant.memoryTab"].tap()
        let memory = element("tf.memory", in: app)
        XCTAssertTrue(waitUntilHittable(memory))
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row))
        row.tap()
        XCTAssertTrue(waitUntilHittable(app.textViews["tf.memory.text"]))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        let coverOffset = row.frame.minY - memory.frame.minY

        go(to: .openLandscape)
        assertWindow(app, is: .openLandscape)
        try assertHingeAngle(.openLandscape)
        assertReadout("tf.layout", in: app, is: "landscape", "Assistant inner display")
        XCTAssertTrue(waitUntilHittable(memory))
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.exists)
        XCTAssertLessThanOrEqual(conversation.frame.maxX, memory.frame.minX + TFUI.tolerance)
        XCTAssertEqual(composer.value as? String, draft)

        go(to: .closedPortrait)
        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.frame.minY - memory.frame.minY, coverOffset, accuracy: 8)
        XCTAssertFalse(composer.isHittable)
        app.buttons["tf.assistant.chatTab"].tap()
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertEqual(composer.value as? String, draft)
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in memory: XCUIElement) {
        for _ in 0..<12 {
            let viewport = memory.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 24, row.isHittable { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = memory.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05,
                thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow,
                thenHoldForDuration: 0.25
            )
        }
    }
}
