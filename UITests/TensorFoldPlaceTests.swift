import XCTest

/// Type, select text and scroll on the cover screen, then visit both displays and both half-open orientations.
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
        let app = try launchReadyDemoApp(arguments: [TFUI.selectionProbeArgument])
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "start")
        try requireReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "start")

        // Scroll with the whole cover display available, then type while the reading position is visible.
        let conversation = element("tf.conversation", in: app)
        try ensure(conversation.waitForExistence(timeout: TFUI.patience), "no conversation")
        let message = demoMessage(middle, in: app)
        try ensure(message.waitForExistence(timeout: TFUI.patience), "no demo message \(middle)")
        try bringNearTop(message, in: conversation, tolerance: 24)
        try requireHittable(message, "demo message \(middle) after scrolling to it")

        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" kept across folds")
        let draft = try requireText(of: composer, "composer")
        try ensure(draft.hasSuffix("kept across folds"), "typing did not reach the draft: \(draft)")
        let selectLastWord = element("tf.composer.selectLastWord", in: app)
        try ensure(selectLastWord.waitForExistence(timeout: TFUI.patience), "no select-last-word control")
        try tapWhenReady(selectLastWord, "select-last-word control")
        // Prove the selection took before the first handoff, so a selection that never existed
        // cannot be mistaken for one that a fold lost.
        let selection = "\(draft.utf16.count - "folds".utf16.count)+5:folds"
        try requireReadout("tf.composer.selection", in: app, is: selection, "before folding")
        try requireHittable(message, "demo message \(middle) with the keyboard up")
        attachScreenshot("place-start")

        continueAfterFailure = true
        let coverOffset = message.frame.minY - conversation.frame.minY
        var landscapeOffset: CGFloat?
        let visits: [DuoPosture] = [.openLandscape, .tabletop, .book, .openPortrait, .closedLandscape,
                                    .closedPortrait, .openLandscape, .closedPortrait]
        for (index, posture) in visits.enumerated() {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            assertReadout("tf.layout", in: app, is: posture.layout, posture.name)
            XCTAssertTrue(waitUntilHittable(message), "\(posture.name): demo message \(middle) is no longer on screen")
            XCTAssertEqual(composer.value as? String, draft, "\(posture.name): the draft changed")
            assertReadout("tf.composer.selection", in: app, is: selection, posture.name)
            if posture.name == DuoPosture.closedPortrait.name {
                XCTAssertEqual(message.frame.minY - conversation.frame.minY, coverOffset, accuracy: 8,
                               "Reading position changed after returning to the cover")
            }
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
        // Replacing only the selected word verifies the same caret and selection after both display handoffs.
        composer.typeText("layouts")
        let replaced = String(draft.dropLast("folds".count)) + "layouts"
        XCTAssertEqual(composer.value as? String, replaced)
        assertReadout("tf.composer.selection", in: app, is: "\(replaced.utf16.count)+0:", "caret after replacing")
    }
}
