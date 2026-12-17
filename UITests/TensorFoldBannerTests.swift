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
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp(arguments: ["-tfUIDemoBanners"])
        go(to: posture)
        try requireWindow(app, is: posture)
        try assertHingeAngle(posture)
        try requireReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
        try requireReadout("tf.layout", in: app, is: posture.layout, posture.name)

        let conversation = element("tf.conversation", in: app)
        try ensure(conversation.waitForExistence(timeout: TFUI.patience), "\(posture.name): no conversation")
        let transcriptFrame = try requireFrame(of: conversation, "conversation")
        let banners = [
            ("Device is hot", "Replies may slow while it cools."),
            ("Low memory", "Try a smaller expert cache in More."),
            ("Volume is at zero", "Raise it with the side buttons.")
        ].map { title, detail in
            let message = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "\(title). \(detail)")).firstMatch
            return (title: title, message: message, dismiss: app.buttons["Dismiss \(title)"])
        }
        for banner in banners {
            try ensure(banner.message.waitForExistence(timeout: TFUI.patience), "\(posture.name): no \(banner.title) banner")
            try requireHittable(banner.dismiss, "\(posture.name): Dismiss \(banner.title)")
        }
        attachScreenshot("banners-\(posture.name)")

        for (index, banner) in banners.enumerated() {
            try tapWhenReady(banner.dismiss, "Dismiss \(banner.title)")
            try ensure(banner.dismiss.waitForNonExistence(timeout: TFUI.patience), "\(banner.title) dismiss button stayed")
            try ensure(!banner.message.exists, "\(banner.title) banner stayed after dismissing")
            try checkEqual(try requireFrame(of: conversation, "conversation"), transcriptFrame,
                           "transcript frame after dismissing \(banner.title)")
            for remaining in banners.dropFirst(index + 1) {
                try ensure(remaining.message.exists, "\(remaining.title) banner went away with \(banner.title)")
            }
        }
    }
}
