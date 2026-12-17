import XCTest

/// Model-free checks for an exclusively reserved 13-inch iPad Simulator. Buildable without launching one.
final class TensorFoldIPadTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testThirteenInchPortraitAndLandscapeShowNativeWorkspace() throws {
        let app = try launchIPad()
        defer { XCUIDevice.shared.orientation = .portrait }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .portraitUpsideDown, .landscapeRight] {
            rotate(orientation, app: app)
            let conversation = element("tf.conversation", in: app)
            let composer = element("tf.composer", in: app)
            XCTAssertTrue(waitUntilHittable(composer))
            XCTAssertTrue(conversation.exists)
            XCTAssertTrue(app.buttons["tf.workspace.memory"].isHittable)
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
        let app = try launchIPad(arguments: [TFUI.selectionProbeArgument])
        defer { XCUIDevice.shared.orientation = .portrait }
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience))
        bringNearTop(message, in: conversation)
        let composer = element("tf.composer", in: app)
        composer.tap()
        composer.typeText(" kept on iPad")
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertTrue(draft.hasSuffix(" kept on iPad"))
        let offset = message.frame.minY - conversation.frame.minY
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            rotate(orientation, app: app)
            XCTAssertTrue(waitUntilHittable(message))
            XCTAssertEqual(composer.value as? String, draft)
            // Both full-size orientations use the same line width, so no reflow tolerance is needed.
            XCTAssertEqual(message.frame.minY - conversation.frame.minY, offset, accuracy: 2)
        }
        // A retained draft is not enough: the original field must still own the keyboard/caret.
        composer.typeText(" still focused")
        let focusedDraft = draft + " still focused"
        XCTAssertEqual(composer.value as? String, focusedDraft)
        let selectLastWord = element("tf.composer.selectLastWord", in: app)
        XCTAssertTrue(selectLastWord.waitForExistence(timeout: TFUI.patience), "no select-last-word control")
        selectLastWord.tap()
        let selection = "\(focusedDraft.utf16.count - "focused".utf16.count)+7:focused"
        assertReadout("tf.composer.selection", in: app, is: selection, "before rotating")
        rotate(.landscapeLeft, app: app)
        assertReadout("tf.composer.selection", in: app, is: selection, "landscape")
        rotate(.portrait, app: app)
        assertReadout("tf.composer.selection", in: app, is: selection, "portrait again")
        composer.typeText("selected")
        let replaced = draft + " still selected"
        XCTAssertEqual(composer.value as? String, replaced)
        assertReadout("tf.composer.selection", in: app, is: "\(replaced.utf16.count)+0:", "caret after replacing")
    }

    @MainActor
    func testAssistantMemorySelectionAndUnsavedEditorSurviveRotation() throws {
        let app = try launchIPad()
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["tf.workspace.memory"].tap()
        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(memory))
        XCTAssertTrue(composer.isHittable)
        XCTAssertFalse(app.buttons["tf.assistant.memoryTab"].exists)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        let offset = row.frame.minY - memory.frame.minY
        row.tap()
        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor))
        editor.tap()
        editor.typeText(" — edited on iPad")
        let text = try XCTUnwrap(editor.value as? String)
        rotate(.landscapeLeft, app: app)
        XCTAssertTrue(waitUntilHittable(editor))
        XCTAssertEqual(editor.value as? String, text)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        let conversation = element("tf.conversation", in: app)
        XCTAssertLessThanOrEqual(conversation.frame.maxX, memory.frame.minX)
        rotate(.portrait, app: app)
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.frame.minY - memory.frame.minY, offset, accuracy: 2)
        XCTAssertEqual(composer.value as? String, testDraft)
    }

    @MainActor
    func testMemoryReadingOffsetSurvivesClosingAndReopeningAssistant() throws {
        let app = try launchIPad()
        let assistant = app.buttons["tf.assistant.open"]
        assistant.tap()
        let memory = element("tf.memory", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        XCTAssertTrue(waitUntilHittable(memory))
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience))
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row))
        let offset = row.frame.minY - memory.frame.minY
        XCTAssertEqual(offset, 28, accuracy: 20)

        assistant.tap()
        XCTAssertFalse(memory.exists)
        assistant.tap()
        XCTAssertTrue(waitUntilHittable(row))
        XCTAssertEqual(row.frame.minY - memory.frame.minY, offset, accuracy: 2)
    }

    private let testDraft = "Draft from the UI test"

    @MainActor
    private func launchIPad(arguments: [String] = []) throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests are Simulator-only.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        let app = launchDemoApp(arguments: arguments)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: TFUI.patience))
        let size = app.windows.firstMatch.frame.size
        guard [1024.0, 1032.0].contains(Double(min(size.width, size.height))),
              [1366.0, 1376.0].contains(Double(max(size.width, size.height))) else {
            throw XCTSkip("Requires a full-size 13-inch iPad window; got \(size).")
        }
        assertReadout("tf.workspace", in: app, is: "expanded", "iPad")
        return app
        #endif
    }

    @MainActor
    private func rotate(_ orientation: UIDeviceOrientation, app: XCUIApplication) {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)
        assertReadout("tf.layout", in: app, is: orientation.isLandscape ? "landscape" : "portrait", "iPad rotation")
        assertReadout("tf.workspace", in: app, is: "expanded", "iPad rotation")
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<16 {
            let viewport = scroll.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 20, row.isHittable { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
}
