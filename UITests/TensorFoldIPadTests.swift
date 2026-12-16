import XCTest

/// Model-free checks for an exclusively reserved 13-inch iPad Simulator. Buildable without launching one.
final class TensorFoldIPadTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testThirteenInchPortraitAndLandscapeShowNativeWorkspace() throws {
        let app = try launchIPad()
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .portraitUpsideDown, .landscapeRight] {
            try rotate(orientation, app: app)
            let conversation = element("tf.conversation", in: app)
            let composer = element("tf.composer", in: app)
            XCTAssertTrue(waitUntilHittable(composer))
            XCTAssertTrue(conversation.exists)
            XCTAssertTrue(waitUntilHittable(app.buttons["tf.workspace.memory"]))
            if orientation.isPortrait {
                let shelf = element("tf.workspace.shelf", in: app)
                XCTAssertTrue(shelf.exists)
                XCTAssertLessThanOrEqual(composer.frame.maxY, shelf.frame.minY + 1)
            } else {
                XCTAssertGreaterThan(app.buttons["tf.workspace.memory"].frame.minX, conversation.frame.maxX)
            }
            attachScreenshot("ipad-\(orientation.rawValue)")
        }
    }

    @MainActor
    func testReadingPositionAndFocusedDraftSurviveRotation() throws {
        let app = try launchIPad()
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience))
        try requireHittable(conversation, "conversation")
        bringNearTop(message, in: conversation)
        try requireHittable(message, "demo message 20 after scrolling to it")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept on iPad")
        let draft = try requireText(of: composer, "composer")
        XCTAssertTrue(draft.hasSuffix(" kept on iPad"))
        let offset = message.frame.minY - conversation.frame.minY
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            try rotate(orientation, app: app)
            XCTAssertTrue(waitUntilHittable(message))
            XCTAssertEqual(composer.value as? String, draft)
            // Both full-size orientations use the same line width, so no reflow tolerance is needed.
            XCTAssertEqual(message.frame.minY - conversation.frame.minY, offset, accuracy: 2)
        }
        // A retained draft is not enough: the original field must still own the keyboard/caret.
        composer.typeText(" still focused")
        XCTAssertEqual(composer.value as? String, draft + " still focused")
    }

    @MainActor
    func testAssistantMemorySelectionAndUnsavedEditorSurviveRotation() throws {
        let app = try launchIPad()
        try tapWhenReady(app.buttons["tf.workspace.memory"], "Memory button")
        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        try requireHittable(memory, "Memory list")
        try requireHittable(composer, "composer")
        guard !app.buttons["tf.assistant.memoryTab"].exists else {
            throw TFUIFailure("memory tab shown on a workspace iPad")
        }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        guard row.waitForExistence(timeout: TFUI.patience) else { throw TFUIFailure("memory 10 row did not appear") }
        bringNearTop(row, in: memory)
        try requireHittable(row, "memory 10")
        let offset = row.frame.minY - memory.frame.minY
        try tapWhenReady(row, "memory 10")
        let editor = app.textViews["tf.memory.text"]
        try tapWhenReady(editor, "memory editor")
        editor.typeText(" — edited on iPad")
        let text = try requireText(of: editor, "memory editor")
        try rotate(.landscapeLeft, app: app)
        try requireHittable(editor, "memory editor after rotation")
        guard editor.value as? String == text else { throw TFUIFailure("memory editor text changed on rotation") }
        try tapWhenReady(app.buttons["Cancel"], "editor Cancel")
        try requireHittable(row, "memory 10 after the editor closed")
        XCTAssertTrue(row.isSelected)
        let conversation = element("tf.conversation", in: app)
        XCTAssertLessThanOrEqual(conversation.frame.maxX, memory.frame.minX)
        try rotate(.portrait, app: app)
        try requireHittable(row, "memory 10 back in portrait")
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.frame.minY - memory.frame.minY, offset, accuracy: 2)
        XCTAssertEqual(composer.value as? String, testDraft)
    }

    @MainActor
    func testMemoryReadingOffsetSurvivesClosingAndReopeningAssistant() throws {
        let app = try launchIPad()
        let assistant = app.buttons["tf.assistant.open"]
        try tapWhenReady(assistant, "Assistant button")
        let memory = element("tf.memory", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        try requireHittable(memory, "Memory list")
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        try requireHittable(row, "memory 10")
        let offset = row.frame.minY - memory.frame.minY
        XCTAssertEqual(offset, 28, accuracy: 20)

        try tapWhenReady(assistant, "Assistant button, to close")
        XCTAssertTrue(waitUntilGone(memory), "Memory stayed up after Assistant closed")
        try tapWhenReady(assistant, "Assistant button, to reopen")
        try requireHittable(row, "memory 10 after reopening")
        XCTAssertEqual(row.frame.minY - memory.frame.minY, offset, accuracy: 2)
    }

    private let testDraft = "Draft from the UI test"

    @MainActor
    private func launchIPad() throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests are Simulator-only.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        let app = try launchReadyDemoApp()
        let size = app.windows.firstMatch.frame.size
        guard [1024.0, 1032.0].contains(Double(min(size.width, size.height))),
              [1366.0, 1376.0].contains(Double(max(size.width, size.height))) else {
            throw XCTSkip("Requires a full-size 13-inch iPad window; got \(size).")
        }
        try requireReadout("tf.workspace", in: app, is: "expanded", "iPad")
        return app
        #endif
    }

    @MainActor
    private func rotate(_ orientation: UIDeviceOrientation, app: XCUIApplication) throws {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)
        try requireReadout("tf.layout", in: app, is: orientation.isLandscape ? "landscape" : "portrait", "iPad rotation")
        try requireReadout("tf.workspace", in: app, is: "expanded", "iPad rotation")
        let sizes = app.windows.allElementsBoundByIndex.map(\.frame.size)
        guard sizes.contains(where: { ($0.width > $0.height) == orientation.isLandscape }) else {
            throw TFUIFailure("iPad rotation: no window matches \(orientation.rawValue), windows \(sizes)")
        }
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<16 {
            let viewport = scroll.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 20, isReachable(row) { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
}
