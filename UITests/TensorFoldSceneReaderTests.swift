import UIKit
import XCTest

/// The illustrated reader on its demo chapter (`-tfUITesting -tfUISceneReader`). Pictures come from the labelled
/// test double, so no model is needed.
final class TensorFoldSceneReaderTests: XCTestCase {
    private static let reader = "-tfUISceneReader"
    /// The first paragraph of the demo chapter's third scene.
    private static let thirdScene = "p6 s2 n8"

    /// The locked Duo matrix with the reader's arrangement for each row. The `.tabletop` and `.book` posture names
    /// are those of the shared matrix: `.tabletop` is the wide half-open window, which the reader shows as two
    /// columns, and `.book` is the tall one, which stands on a table.
    private static let duoRows: [(DuoPosture, String)] = [
        (.closedPortrait, "stacked"), (.closedLandscape, "side-by-side"), (.tabletop, "book"),
        (.book, "tabletop"), (.openLandscape, "side-by-side"), (.openPortrait, "stacked"),
        (.closedPortrait, "stacked"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testSceneReaderKeepsPlaceAcrossDuoPostures() throws {
        try requireHinge()
        restoreClosedPortraitAfterTest()
        let app = try openReader()
        go(to: .closedPortrait)
        try goToThirdScene(app)

        for (posture, arrangement) in Self.duoRows {
            go(to: posture)
            let context = "\(posture.name) \(arrangement)"
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.scene.hinge", in: app, is: posture.hinge, context)
            assertReadout("tf.scene.layout", in: app, is: arrangement, context)
            assertReadout("tf.scene.place", in: app, is: Self.thirdScene, context)
            try assertPictureAndText(app, arrangement: arrangement, context: context)
            XCTAssertTrue(waitUntilHittable(element("tf.scene.paragraph.6", in: app)),
                          "\(context): the paragraph being read is off screen")
            XCTAssertTrue(waitUntilHittable(element("tf.scene.reroll", in: app)), "\(context): no redraw button")
            attachScreenshot("scene-reader-\(posture.name)")
        }
    }

    @MainActor
    func testSceneReaderDrawsAheadAndJumps() throws {
        let app = try openReader()
        _ = try requireHittable(element("tf.scene.image", in: app), "first picture")
        // The double labels itself: a test pattern must never pass for a generated picture.
        XCTAssertTrue(element("tf.scene.image", in: app).label.contains("Test pattern, not a generated picture"))
        let ahead = element("tf.scene.chip.2", in: app)
        XCTAssertTrue(waitFor { ahead.label == "Scene 3, drawn" }, "scene 3 was not drawn ahead: \(ahead.label)")

        try goToThirdScene(app)
        _ = try requireHittable(element("tf.scene.image", in: app), "picture for scene 3")
        XCTAssertTrue(element("tf.scene.image", in: app).label.hasPrefix("Illustration for scene 3 of 8"))

        try tapWhenReady(element("tf.scene.previous", in: app), "previous scene")
        assertReadout("tf.scene.place", in: app, is: "p3 s1 n8", "previous")
        attachScreenshot("scene-reader-jump")
    }

    @MainActor
    func testSceneReaderRedrawsOneSceneAndKeepsPlace() throws {
        let app = try openReader()
        try goToThirdScene(app)
        _ = try requireHittable(element("tf.scene.image", in: app), "picture for scene 3")
        let redraw = element("tf.scene.reroll", in: app)
        XCTAssertTrue(waitFor { redraw.isEnabled }, "redraw stayed disabled for a drawn scene")

        try tapWhenReady(redraw, "redraw")
        XCTAssertTrue(waitFor { redraw.isEnabled }, "scene 3 was not drawn again")
        _ = try requireHittable(element("tf.scene.image", in: app), "new picture for scene 3")
        XCTAssertEqual(element("tf.scene.chip.1", in: app).label, "Scene 2, drawn", "another scene was lost")
        assertReadout("tf.scene.place", in: app, is: Self.thirdScene, "after redraw")
        attachScreenshot("scene-reader-redraw")
    }

    @MainActor
    func testSceneReaderWithoutAModelSaysSo() throws {
        let app = try openReader(arguments: ["-tfUISceneRealPipeline"])
        XCTAssertTrue(element("tf.scene.noModel", in: app).waitForExistence(timeout: TFUI.patience),
                      "no 'Scene model not installed' state")
        XCTAssertFalse(element("tf.scene.image", in: app).exists, "a picture without a model")
        XCTAssertTrue(element("tf.scene.paragraph.0", in: app).exists, "the chapter must still be readable")
        attachScreenshot("scene-reader-no-model")
    }

    @MainActor
    func testProMaxRotationKeepsPlace() throws {
        try requireRotatingDevice(.phone)
        try checkRotation()
    }

    @MainActor
    func testIPadRotationKeepsPlace() throws {
        try requireRotatingDevice(.pad)
        try checkRotation()
    }

    // MARK: Helpers

    @MainActor
    private func openReader(arguments: [String] = []) throws -> XCUIApplication {
        let app = launchDemoApp(arguments: [Self.reader] + arguments)
        guard element("tf.scene.layout", in: app).waitForExistence(timeout: TFUI.launchPatience) else {
            throw TFUIFailure("the illustrated reader did not open", file: #filePath, line: #line)
        }
        return app
    }

    @MainActor
    private func goToThirdScene(_ app: XCUIApplication) throws {
        try tapWhenReady(element("tf.scene.next", in: app), "next scene")
        assertReadout("tf.scene.place", in: app, is: "p3 s1 n8", "one scene on")
        try tapWhenReady(element("tf.scene.next", in: app), "next scene")
        assertReadout("tf.scene.place", in: app, is: Self.thirdScene, "two scenes on")
    }

    @MainActor
    private func assertPictureAndText(_ app: XCUIApplication, arrangement: String, context: String) throws {
        let picture = element("tf.scene.image", in: app)
        let text = element("tf.scene.text", in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: TFUI.patience), "\(context): no picture")
        XCTAssertTrue(text.exists, "\(context): no chapter text")
        let window = app.windows.firstMatch.frame
        let pictureFrame = picture.frame
        let textFrame = text.frame
        switch arrangement {
        case "book":
            try checkAtMost(pictureFrame.maxX, window.midX + 1, "\(context): picture crosses the fold")
            try checkAtMost(window.midX - 1, textFrame.minX, "\(context): text crosses the fold")
        case "tabletop":
            try checkAtMost(pictureFrame.maxY, window.midY + 1, "\(context): picture below the fold")
            try checkAtMost(window.midY - 1, textFrame.minY, "\(context): text above the fold")
        case "side-by-side":
            try checkAtMost(pictureFrame.maxX, textFrame.minX + 1, "\(context): picture overlaps the text")
        default:
            try checkAtMost(pictureFrame.maxY, textFrame.minY + 1, "\(context): picture overlaps the text")
        }
    }

    @MainActor
    private func requireRotatingDevice(_ idiom: UIUserInterfaceIdiom) throws {
        if #available(iOS 27.3, *), XCUIDevice.shared.hinge != nil {
            throw XCTSkip("Hinge device: covered by testSceneReaderKeepsPlaceAcrossDuoPostures.")
        }
        guard UIDevice.current.userInterfaceIdiom == idiom else {
            throw XCTSkip(idiom == .pad ? "Run on the iPad 13-inch simulator." : "Run on an iPhone Pro Max simulator.")
        }
    }

    @MainActor
    private func checkRotation() throws {
        restoreUprightAfterTest()
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader()
        try goToThirdScene(app)
        let turns: [(UIDeviceOrientation, String)] = [
            (.portrait, "stacked"), (.landscapeLeft, "side-by-side"), (.portrait, "stacked"),
        ]
        for (orientation, arrangement) in turns {
            XCUIDevice.shared.orientation = orientation
            assertReadout("tf.scene.layout", in: app, is: arrangement, "rotation")
            assertReadout("tf.scene.place", in: app, is: Self.thirdScene, "rotation")
            try assertPictureAndText(app, arrangement: arrangement, context: "rotated to \(arrangement)")
            XCTAssertTrue(waitUntilHittable(element("tf.scene.paragraph.6", in: app)),
                          "\(arrangement): the paragraph being read is off screen")
            attachScreenshot("scene-reader-rotation-\(arrangement)")
        }
    }
}
