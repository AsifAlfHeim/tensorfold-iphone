import XCTest

/// The actual heat, memory and voice overlays, with model-free sources in the debug demo.
final class TensorFoldBannerTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testClosedPortrait() throws { try check(.closedPortrait) }
    @MainActor func testClosedLandscape() throws { try check(.closedLandscape) }
    @MainActor func testTabletop() throws { try check(.tabletop) }
    @MainActor func testBook() throws { try check(.book) }
    @MainActor func testOpenLandscape() throws { try check(.openLandscape) }
    @MainActor func testOpenPortrait() throws { try check(.openPortrait) }

    @MainActor
    private func check(_ posture: DuoPosture) throws {
        try requireHinge()
        let app = launchDemoApp(arguments: ["-tfUIDemoBanners"])
        defer { restoreClosedPortrait() }
        go(to: posture)
        assertWindow(app, is: posture)
        try assertHingeAngle(posture)
        assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
        assertReadout("tf.layout", in: app, is: posture.layout, posture.name)

        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.waitForExistence(timeout: TFUI.patience))
        let transcriptFrame = conversation.frame
        let banners = [
            ("Device is hot", "Replies may slow while it cools."),
            ("Low memory", "Try a smaller expert cache in More."),
            ("Volume is at zero", "Raise it with the side buttons.")
        ].map { title, detail in
            let message = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "\(title). \(detail)")).firstMatch
            return (message: message, dismiss: app.buttons["Dismiss \(title)"])
        }
        for banner in banners {
            XCTAssertTrue(banner.message.waitForExistence(timeout: TFUI.patience))
            XCTAssertTrue(waitUntilHittable(banner.dismiss))
        }
        attachScreenshot("banners-\(posture.name)")

        for (index, banner) in banners.enumerated() {
            banner.dismiss.tap()
            XCTAssertTrue(banner.dismiss.waitForNonExistence(timeout: TFUI.patience))
            XCTAssertFalse(banner.message.exists)
            XCTAssertEqual(conversation.frame, transcriptFrame)
            for remaining in banners.dropFirst(index + 1) {
                XCTAssertTrue(remaining.message.exists)
            }
        }
    }
}
