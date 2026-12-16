import XCTest

final class TensorFoldAssistantLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCompactAssistantAndMemoryUseSeparatePanes() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()

        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant cover")
        assertReadout("tf.layout", in: app, is: "compact", "Assistant cover")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")

        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertTrue(waitUntilUnreachable(memory), "Memory is reachable behind the Assistant tab")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")

        XCTAssertTrue(waitUntilHittable(memory))
        XCTAssertTrue(waitUntilUnreachable(composer), "composer is reachable behind the Memory tab")
        try tapWhenReady(app.buttons["tf.memory.add"], "Add memory")
        let editor = app.textViews["tf.memory.text"]
        try tapWhenReady(editor, "memory editor")
        editor.typeText("A compact memory")
        try tapWhenReady(app.buttons["Save"], "editor Save")
        XCTAssertTrue(waitUntilHittable(app.buttons["A compact memory"]))

        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        XCTAssertTrue(waitUntilHittable(composer))
        XCTAssertEqual(composer.value as? String, "Draft from the UI test")
        XCTAssertTrue(waitUntilUnreachable(memory), "Memory is reachable behind the Assistant tab")
    }

    @MainActor
    func testWideAssistantShowsBothPanesAndPreservesPlaceAcrossTheCoverHandoff() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()

        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant cover")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept in Assistant")
        let draft = try requireText(of: composer, "composer")
        XCTAssertTrue(draft.hasSuffix(" kept in Assistant"))

        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")
        let memory = element("tf.memory", in: app)
        try requireHittable(memory, "Memory list")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        try tapWhenReady(row, "memory 10")
        try requireHittable(app.textViews["tf.memory.text"], "memory editor")
        try tapWhenReady(app.buttons["Cancel"], "editor Cancel")
        try requireHittable(row, "memory 10 after the editor closed")
        XCTAssertTrue(row.isSelected)
        let coverOffset = row.frame.minY - memory.frame.minY

        go(to: .openLandscape)
        assertWindow(app, is: .openLandscape)
        try assertHingeAngle(.openLandscape)
        assertReadout("tf.hinge", in: app, is: DuoPosture.openLandscape.hinge, "Assistant inner display")
        assertReadout("tf.layout", in: app, is: "landscape", "Assistant inner display")
        try requireHittable(memory, "Memory list on the inner display")
        try requireHittable(composer, "composer on the inner display")
        try requireHittable(row, "memory 10 on the inner display")
        XCTAssertTrue(row.isSelected)
        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.exists)
        XCTAssertLessThanOrEqual(conversation.frame.maxX, memory.frame.minX + TFUI.tolerance)
        XCTAssertEqual(composer.value as? String, draft)

        go(to: .closedPortrait)
        assertWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant back on the cover")
        assertReadout("tf.layout", in: app, is: "compact", "Assistant back on the cover")
        try requireHittable(row, "memory 10 back on the cover")
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.frame.minY - memory.frame.minY, coverOffset, accuracy: 8)
        XCTAssertTrue(waitUntilUnreachable(composer), "composer is reachable behind the Memory tab")
        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        try requireHittable(composer, "composer back on the Assistant tab")
        XCTAssertEqual(composer.value as? String, draft)
    }

    @MainActor
    func testOpenMemoryEditorAndSelectionSurviveFolding() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")

        let memory = element("tf.memory", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row))
        let offset = row.frame.minY - memory.frame.minY
        let original = row.label
        row.tap()

        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor))
        editor.tap()
        editor.typeText(" unsaved through folding")
        let draft = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(draft.contains("unsaved through folding"))

        let visits: [DuoPosture] = [.closedPortrait, .openLandscape, .tabletop, .book, .closedPortrait]
        for (index, posture) in visits.enumerated() {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.editor.hinge", in: app, is: posture.hinge, posture.name)
            XCTAssertTrue(waitUntilHittable(editor))
            XCTAssertEqual(editor.value as? String, draft)
            attachScreenshot("memory-editor-\(index + 1)-\(posture.name)")
        }

        app.buttons["Cancel"].tap()
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "After closing the editor")
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.label, original)
        XCTAssertEqual(row.frame.minY - memory.frame.minY, offset, accuracy: 8)
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in memory: XCUIElement) {
        for _ in 0..<12 {
            let viewport = memory.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 24, isReachable(row) { return }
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
