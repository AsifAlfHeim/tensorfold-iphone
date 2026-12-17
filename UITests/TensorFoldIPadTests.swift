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
            try requireHittable(composer, "composer")
            try ensure(conversation.exists, "conversation is missing")
            let memoryButton = try requireHittable(app.buttons["tf.workspace.memory"], "Memory button")
            let memoryFrame = try requireFrame(of: memoryButton, "Memory button")
            if orientation.isPortrait {
                let shelf = element("tf.workspace.shelf", in: app)
                try ensure(shelf.exists, "workspace shelf is missing")
                try checkAtMost(try requireFrame(of: composer, "composer").maxY,
                                try requireFrame(of: shelf, "shelf").minY + 1, "composer bottom against shelf top")
            } else {
                try checkMoreThan(memoryFrame.minX, try requireFrame(of: conversation, "conversation").maxX,
                                  "Memory button left edge against conversation right edge")
            }
            attachScreenshot("ipad-\(orientation.rawValue)")
        }
    }

    @MainActor
    func testReadingPositionAndFocusedDraftSurviveRotation() throws {
        let app = try launchIPad(arguments: [TFUI.selectionProbeArgument])
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        try ensure(message.waitForExistence(timeout: TFUI.patience), "demo message 20 is missing")
        try requireHittable(conversation, "conversation")
        try bringNearTop(message, in: conversation)
        try requireHittable(message, "demo message 20 after scrolling to it")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept on iPad")
        let draft = try requireText(of: composer, "composer")
        try ensure(draft.hasSuffix(" kept on iPad"), "typing did not reach the draft: \(draft)")
        let offset = try requireFrame(of: message, "demo message 20").minY - requireFrame(of: conversation, "conversation").minY
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            try rotate(orientation, app: app)
            try requireHittable(message, "demo message 20 after rotating to \(orientation.rawValue)")
            try requireValue(of: composer, equals: draft, "draft after rotating to \(orientation.rawValue)")
            // Both full-size orientations use the same line width, so no reflow tolerance is needed.
            let now = try requireFrame(of: message, "demo message 20").minY - requireFrame(of: conversation, "conversation").minY
            try checkClose(now, offset, accuracy: 2, "reading offset after rotating to \(orientation.rawValue)")
        }
        // A retained draft is not enough: the original field must still own the keyboard/caret.
        composer.typeText(" still focused")
        let focusedDraft = draft + " still focused"
        try requireValue(of: composer, equals: focusedDraft, "draft after typing again")
        let selectLastWord = element("tf.composer.selectLastWord", in: app)
        try ensure(selectLastWord.waitForExistence(timeout: TFUI.patience), "no select-last-word control")
        try tapWhenReady(selectLastWord, "select-last-word control")
        let selection = "\(focusedDraft.utf16.count - "focused".utf16.count)+7:focused"
        try requireReadout("tf.composer.selection", in: app, is: selection, "before rotating")
        try rotate(.landscapeLeft, app: app)
        try requireReadout("tf.composer.selection", in: app, is: selection, "landscape")
        try rotate(.portrait, app: app)
        try requireReadout("tf.composer.selection", in: app, is: selection, "portrait again")
        composer.typeText("selected")
        let replaced = draft + " still selected"
        try requireValue(of: composer, equals: replaced, "draft after replacing the selected word")
        try requireReadout("tf.composer.selection", in: app, is: "\(replaced.utf16.count)+0:", "caret after replacing")
    }

    @MainActor
    func testAssistantMemorySelectionAndUnsavedEditorSurviveRotation() throws {
        let app = try launchIPad()
        try tapWhenReady(app.buttons["tf.workspace.memory"], "Memory button")
        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        try requireHittable(memory, "Memory list")
        try requireHittable(composer, "composer beside the Memory list")
        try ensure(!app.buttons["tf.assistant.memoryTab"].exists, "compact Memory tab is showing on the iPad workspace")
        let row = memoryRow(10, in: app)
        try ensure(row.waitForExistence(timeout: TFUI.patience), "memory 10 is missing")
        try bringNearTop(row, in: memory)
        try requireHittable(row, "memory 10")
        let offset = try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY
        try tapWhenReady(row, "memory 10")
        let editor = app.textViews["tf.memory.text"]
        try tapWhenReady(editor, "memory editor")
        editor.typeText(" — edited on iPad")
        let text = try requireText(of: editor, "memory editor")

        // The editor is a sheet. While it is up the workspace behind it (and its tf.layout readouts) is out of the
        // accessibility tree, so the rotation is checked on the editor itself and the layout readouts are checked
        // again once the sheet is closed.
        try rotate(.landscapeLeft, app: app, sheetUp: true)
        try requireHittable(editor, "memory editor after rotating")
        try requireValue(of: editor, equals: text, "unsaved editor text after rotating")
        try tapWhenReady(editorCancelButton(in: app), "editor Cancel")
        try ensure(waitUntilGone(editor), "the memory editor stayed up after Cancel")

        try checkLayout(.landscapeLeft, app: app, "after the editor closed")
        try requireHittable(row, "memory 10 after the editor closed")
        try requireSelected(row, "memory 10 after the editor closed")
        try checkAtMost(try requireFrame(of: conversation(app), "conversation").maxX,
                        try requireFrame(of: memory, "Memory list").minX, "conversation right edge against Memory left edge")
        try rotate(.portrait, app: app)
        try requireHittable(row, "memory 10 back in portrait")
        try requireSelected(row, "memory 10 back in portrait")
        try checkClose(try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY,
                       offset, accuracy: 2, "memory 10 reading offset back in portrait")
        try requireValue(of: composer, equals: testDraft, "composer draft")
    }

    @MainActor
    func testMemoryReadingOffsetSurvivesClosingAndReopeningAssistant() throws {
        let app = try launchIPad()
        let assistant = app.buttons["tf.assistant.open"]
        try tapWhenReady(assistant, "Assistant button")
        let memory = element("tf.memory", in: app)
        let row = memoryRow(10, in: app)
        try requireHittable(memory, "Memory list")
        try ensure(row.waitForExistence(timeout: TFUI.patience), "memory 10 is missing")
        try bringNearTop(row, in: memory)
        try requireHittable(row, "memory 10")
        let offset = try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY
        try checkClose(offset, 28, accuracy: 20, "memory 10 offset below the top of the list")

        try tapWhenReady(assistant, "Assistant button, to close")
        try ensure(waitUntilGone(memory), "Memory stayed up after Assistant closed")
        try tapWhenReady(assistant, "Assistant button, to reopen")
        try requireHittable(row, "memory 10 after reopening")
        try checkClose(try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY,
                       offset, accuracy: 2, "memory 10 reading offset after reopening")
    }

    private let testDraft = "Draft from the UI test"

    @MainActor
    private func conversation(_ app: XCUIApplication) -> XCUIElement { element("tf.conversation", in: app) }

    @MainActor
    private func memoryRow(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory \(number) ·")).firstMatch
    }

    @MainActor
    private func launchIPad(arguments: [String] = []) throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests are Simulator-only.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        let app = try launchReadyDemoApp(arguments: arguments)
        let size = try requireWindowFrame(app, "iPad launch").size
        guard [1024.0, 1032.0].contains(Double(min(size.width, size.height))),
              [1366.0, 1376.0].contains(Double(max(size.width, size.height))) else {
            throw XCTSkip("Requires a full-size 13-inch iPad window; got \(size).")
        }
        try requireReadout("tf.workspace", in: app, is: "expanded", "iPad")
        return app
        #endif
    }

    /// Turns the device and waits for the layout to follow. With `sheetUp` the readouts behind a sheet cannot be
    /// read, so only the device orientation is set here and `checkLayout` is called once the sheet is gone.
    @MainActor
    private func rotate(_ orientation: UIDeviceOrientation, app: XCUIApplication, sheetUp: Bool = false) throws {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)
        if sheetUp {
            // A full-size window, if the tree still shows one behind the sheet, must have turned too. A sheet's own
            // window is smaller than the iPad screen and says nothing about the orientation, so it is not asked.
            if let window = appWindowFrame(app), min(window.width, window.height) >= 1000 {
                try checkEqual(window.width > window.height, orientation.isLandscape,
                               "iPad rotation with the sheet up: window is \(window.size)")
            }
        } else {
            try checkLayout(orientation, app: app, "iPad rotation")
        }
    }

    /// The layout readouts and the app window all agree with the orientation.
    @MainActor
    private func checkLayout(_ orientation: UIDeviceOrientation, app: XCUIApplication, _ context: String) throws {
        try requireReadout("tf.layout", in: app, is: orientation.isLandscape ? "landscape" : "portrait", context)
        try requireReadout("tf.workspace", in: app, is: "expanded", context)
        let size = try requireWindowFrame(app, context).size
        try checkEqual(size.width > size.height, orientation.isLandscape, "\(context): window is \(size)")
    }
}
