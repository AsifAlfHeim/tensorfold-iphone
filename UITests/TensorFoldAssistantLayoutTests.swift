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

        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant cover")
        try requireReadout("tf.layout", in: app, is: "compact", "Assistant cover")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")

        let memory = element("tf.memory", in: app)
        let composer = element("tf.composer", in: app)
        try requireHittable(composer, "composer on the Assistant tab")
        try ensure(waitUntilUnreachable(memory), "Memory is reachable behind the Assistant tab")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")

        try requireHittable(memory, "Memory list on the Memory tab")
        try ensure(waitUntilUnreachable(composer), "composer is reachable behind the Memory tab")
        try tapWhenReady(app.buttons["tf.memory.add"], "Add memory")
        let editor = app.textViews["tf.memory.text"]
        try tapWhenReady(editor, "memory editor")
        editor.typeText("A compact memory")
        try tapWhenReady(app.buttons["Save"], "editor Save")
        try requireHittable(app.buttons["A compact memory"], "the new compact memory")

        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        try requireHittable(composer, "composer back on the Assistant tab")
        try requireValue(of: composer, equals: "Draft from the UI test", "composer draft")
        try ensure(waitUntilUnreachable(memory), "Memory is reachable behind the Assistant tab")
    }

    @MainActor
    func testWideAssistantShowsBothPanesAndPreservesPlaceAcrossTheCoverHandoff() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()

        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant cover")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept in Assistant")
        let draft = try requireText(of: composer, "composer")
        try ensure(draft.hasSuffix(" kept in Assistant"), "typing did not reach the draft: \(draft)")

        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")
        let memory = element("tf.memory", in: app)
        try requireHittable(memory, "Memory list")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        try ensure(row.waitForExistence(timeout: TFUI.patience), "memory 10 is missing")
        try bringNearTop(row, in: memory)
        try tapWhenReady(row, "memory 10")
        try requireHittable(app.textViews["tf.memory.text"], "memory editor")
        try tapWhenReady(editorCancelButton(in: app), "editor Cancel")
        try requireHittable(row, "memory 10 after the editor closed")
        try requireSelected(row, "memory 10 after the editor closed")
        let coverOffset = try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY

        go(to: .openLandscape)
        try requireWindow(app, is: .openLandscape)
        try assertHingeAngle(.openLandscape)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.openLandscape.hinge, "Assistant inner display")
        try requireReadout("tf.layout", in: app, is: "landscape", "Assistant inner display")
        try requireHittable(memory, "Memory list on the inner display")
        try requireHittable(composer, "composer on the inner display")
        try requireHittable(row, "memory 10 on the inner display")
        try requireSelected(row, "memory 10 on the inner display")
        let conversation = element("tf.conversation", in: app)
        try ensure(conversation.exists, "conversation is missing on the inner display")
        try checkAtMost(try requireFrame(of: conversation, "conversation").maxX,
                        try requireFrame(of: memory, "Memory list").minX + TFUI.tolerance,
                        "conversation right edge against Memory left edge")
        try requireValue(of: composer, equals: draft, "composer draft on the inner display")

        go(to: .closedPortrait)
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Assistant back on the cover")
        try requireReadout("tf.layout", in: app, is: "compact", "Assistant back on the cover")
        try requireHittable(row, "memory 10 back on the cover")
        try requireSelected(row, "memory 10 back on the cover")
        try checkClose(try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY,
                       coverOffset, accuracy: 8, "memory 10 reading offset back on the cover")
        try ensure(waitUntilUnreachable(composer), "composer is reachable behind the Memory tab")
        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        try requireHittable(composer, "composer back on the Assistant tab")
        try requireValue(of: composer, equals: draft, "composer draft back on the Assistant tab")
    }

    @MainActor
    func testOpenMemoryEditorAndSelectionSurviveFolding() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Editor start")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")

        let memory = element("tf.memory", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory 10 ·")).firstMatch
        try ensure(row.waitForExistence(timeout: TFUI.patience), "memory 10 is missing")
        try bringNearTop(row, in: memory)
        try requireHittable(row, "memory 10")
        let offset = try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY
        guard let original = labelValue(of: row) else { throw TFUIFailure("memory 10 has no label", file: #filePath, line: #line) }
        try tapWhenReady(row, "memory 10")

        let editor = app.textViews["tf.memory.text"]
        try tapWhenReady(editor, "memory editor")
        editor.typeText(" unsaved through folding")
        let draft = try requireText(of: editor, "memory editor")
        try ensure(draft.contains("unsaved through folding"), "typing did not reach the editor: \(draft)")

        let visits: [DuoPosture] = [.closedPortrait, .openLandscape, .tabletop, .book, .closedPortrait]
        for (index, posture) in visits.enumerated() {
            go(to: posture)
            try requireWindow(app, is: posture)
            try assertHingeAngle(posture)
            try requireReadout("tf.editor.hinge", in: app, is: posture.hinge, posture.name)
            try requireHittable(editor, "\(posture.name): memory editor")
            try requireValue(of: editor, equals: draft, "\(posture.name): unsaved editor text")
            attachScreenshot("memory-editor-\(index + 1)-\(posture.name)")
        }

        try tapWhenReady(editorCancelButton(in: app), "editor Cancel")
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "After closing the editor")
        try requireHittable(row, "memory 10 after the editor closed")
        try requireSelected(row, "memory 10 after the editor closed")
        try requireLabel(of: row, equals: original, "memory 10 label after the editor closed")
        try checkClose(try requireFrame(of: row, "memory 10").minY - requireFrame(of: memory, "Memory list").minY,
                       offset, accuracy: 8, "memory 10 reading offset after the editor closed")
    }
}
