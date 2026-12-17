import XCTest

final class TensorFoldLiveSceneTests: XCTestCase {
    private let standardReply = "I’m here with you. The Duo sent this reply as it was written."
    private let forest = "We’re in a pine forest at dusk, listening to the rain. "
    private let peaks = "A snowy peak rises into the sky at night. "
    private let ocean = "Now the ocean meets the sunrise beside a lighthouse."

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testPairedIPadDefaultsToLiveSceneAndTogglesWithoutLosingCaptions() throws {
        let app = try launchPairedIPad()
        let scene = element("tf.scene.stage", in: app)
        let avatar = element("tf.duolink.avatar", in: app)
        let captions = app.staticTexts["tf.duolink.captions"]
        let liveMode = app.buttons["tf.scene.mode.live"]
        let avatarMode = app.buttons["tf.scene.mode.avatar"]

        try requireScene("Dusk · Horizon", in: app)
        try requireSelected(liveMode, "default Live Scene mode")
        try requireLabel(of: captions, equals: standardReply, "captions in default Live Scene")
        attachScreenshot("live-scene-ipad-portrait")

        try tapWhenPresent(avatarMode, "Lantern Avatar mode")
        try requireSelected(avatarMode, "selected Lantern Avatar mode")
        try ensure(avatar.waitForExistence(timeout: TFUI.patience), "avatar did not appear")
        try ensure(!scene.exists, "Live Scene is present in Lantern Avatar mode")
        try requireLabel(of: captions, equals: standardReply, "captions in Lantern Avatar mode")

        try tapWhenPresent(liveMode, "Live Scene mode")
        try requireSelected(liveMode, "selected Live Scene mode")
        try requireScene("Dusk · Horizon", in: app)
        try ensure(!avatar.exists, "avatar is present in Live Scene mode")
        try requireLabel(of: captions, equals: standardReply, "captions after returning to Live Scene")
    }

    @MainActor
    func testStreamedDialogueChangesScene() throws {
        let app = try launchPairedIPad(arguments: ["-tfUISceneDemo"])
        let captions = app.staticTexts["tf.duolink.captions"]

        try requireScene("Dusk · Rain · Forest", in: app)
        try ensure(labelValue(of: captions)?.hasPrefix(forest.trimmingCharacters(in: .whitespaces)) == true,
                   "forest scene appeared without its captions")
        attachScreenshot("live-scene-rain-forest")

        try requireScene("Night · Snow · Peaks", in: app)
        try ensure(labelValue(of: captions)?.contains(peaks.trimmingCharacters(in: .whitespaces)) == true,
                   "snow scene appeared without its captions")
        attachScreenshot("live-scene-snow-peaks")

        try requireScene("Dawn · Ocean", in: app)
        try requireLabel(of: captions, equals: forest + peaks + ocean, "captions after all three scenes")
        attachScreenshot("live-scene-dawn-ocean")
    }

    @MainActor
    func testReduceMotionStillRendersChangingScene() throws {
        let app = try launchPairedIPad(arguments: ["-tfUISceneDemo", "-tfUIReduceMotion"])
        try requireScene("Dusk · Rain · Forest", in: app)
        try requireScene("Dawn · Ocean", in: app)
        let scene = element("tf.scene.stage", in: app)
        try checkMoreThan(try requireFrame(of: scene, "reduced-motion scene").height, 100, "reduced-motion canvas height")
        try requireLabel(of: app.staticTexts["tf.duolink.captions"], equals: forest + peaks + ocean, "reduced-motion captions")
        attachScreenshot("live-scene-reduce-motion")
    }

    @MainActor
    func testLiveSceneAndCaptionsSurviveIPadRotation() throws {
        let app = try launchPairedIPad(arguments: ["-tfUISceneDemo"])
        let captions = app.staticTexts["tf.duolink.captions"]
        let live = app.buttons["tf.scene.mode.live"]
        let reply = forest + peaks + ocean

        try requireScene("Dawn · Ocean", in: app)
        try requireSelected(live, "Live Scene in portrait")
        try requireLabel(of: captions, equals: reply, "portrait captions")
        let portrait = try requireWindowFrame(app, "iPad Scene Stage in portrait")
        try checkMoreThan(portrait.height, portrait.width, "portrait window")
        for orientation: UIDeviceOrientation in [.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: TFUI.settle)
            let window = try requireWindowFrame(app, "iPad Scene Stage after rotating")
            if orientation.isLandscape {
                try checkClose(window.width, portrait.height, accuracy: 1, "iPad landscape width")
                try checkClose(window.height, portrait.width, accuracy: 1, "iPad landscape height")
            } else {
                try checkEqual(window, portrait, "iPad returning to portrait")
            }
            try requireScene("Dawn · Ocean", in: app)
            try requireSelected(live, "Live Scene after rotating")
            try requireLabel(of: captions, equals: reply, "captions after rotating")
            try requireHittable(app.buttons["tf.duolink.close"], "pairing close button after rotating")
            attachScreenshot(orientation.isLandscape ? "live-scene-ipad-landscape" : "live-scene-ipad-return-portrait")
        }
    }

    @MainActor
    func testScrolledCaptionViewportSurvivesAnIPadRotationRoundTrip() throws {
        let app = try launchPairedIPad(arguments: ["-tfUISceneDemo", "-tfUISceneLongCaptions", "-tfUIReduceMotion"])
        try requireScene("Dawn · Ocean", in: app)
        let caption = app.staticTexts["tf.duolink.captions"]
        try ensure(waitFor(until: { labelValue(of: caption)?.contains("Part 14.") == true }),
                   "long caption turn did not finish")
        let viewport = app.scrollViews["tf.duolink.captionScroll"]
        try requireHittable(viewport, "long captions viewport")
        Thread.sleep(forTimeInterval: TFUI.settle)
        let end = viewport.screenshot().pngRepresentation

        viewport.swipeDown()
        Thread.sleep(forTimeInterval: TFUI.settle)
        let reading = viewport.screenshot().pngRepresentation
        try ensure(reading != end, "no earlier captions became visible after scrolling back")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: TFUI.settle)
        let landscape = try requireWindowFrame(app, "reading captions in iPad landscape")
        try checkMoreThan(landscape.width, landscape.height, "landscape window while reading captions")
        try requireScene("Dawn · Ocean", in: app)
        try requireHittable(viewport, "long captions in landscape")
        attachScreenshot("live-scene-landscape-reading-captions")

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: TFUI.settle)
        try requireHittable(viewport, "long captions after rotating back to portrait")
        try ensure(viewport.screenshot().pngRepresentation == reading,
                   "the visible caption lines moved after rotating to landscape and back")
    }

    @MainActor
    func testDebugCompactAndTabletopLayoutsKeepTheStageAndCaptionsTogether() throws {
        for (kind, height): (String, CGFloat) in [("compact", 348), ("tabletop", 420)] {
            let app = try launchPairedIPad(layout: kind)
            try requireScene("Dusk · Horizon", in: app)
            let frame = try requireFrame(of: element("tf.scene.stage", in: app), "\(kind) artwork")
            let caption = app.staticTexts["tf.duolink.captions"]
            try checkClose(frame.height, height, accuracy: 2, "\(kind) artwork height")
            try requireLabel(of: caption, equals: standardReply, "\(kind) captions")
            let captionFrame = try requireFrame(of: caption, "\(kind) caption bounds")
            try ensure(frame.intersects(captionFrame), "\(kind) captions are outside the artwork")
            try requireHittable(app.buttons["tf.duolink.close"], "\(kind) close button")
            attachScreenshot("live-scene-debug-\(kind)")
            app.terminate()
        }
    }

    @MainActor
    private func launchPairedIPad(arguments: [String] = [], layout: String? = nil) throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Requires a simulator.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        let app: XCUIApplication
        if let layout {
            app = XCUIApplication()
            app.launchArguments += [TFUI.launchArgument] + arguments
            app.launchEnvironment["TF_LAYOUT"] = layout
            app.launch()
            try ensure(app.wait(for: .runningForeground, timeout: TFUI.launchPatience), "iPad did not launch")
            try requireReadout("tf.layout", in: app, is: layout, "forced stage layout")
        } else {
            app = try launchReadyDemoApp(arguments: arguments)
        }
        try tapWhenPresent(app.buttons["tf.duolink.open"], "DuoLink open")
        try tapWhenPresent(app.buttons["tf.duolink.search"], "DuoLink search")
        try tapWhenPresent(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try requireLabel(of: app.staticTexts["tf.duolink.status"], equals: "Connected", "paired iPad status")
        return app
        #endif
    }

    @MainActor
    private func requireScene(_ label: String, in app: XCUIApplication) throws {
        let scene = element("tf.scene.stage", in: app)
        try ensure(waitFor(timeout: 14, until: { stringValue(of: scene) == label }),
                   "expected scene \(label), showing \(stringValue(of: scene) ?? "nothing")")
        try requireLabel(of: app.staticTexts["tf.scene.label"], equals: label, "scene label")
    }
}
