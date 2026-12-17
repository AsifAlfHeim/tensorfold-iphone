import XCTest

final class TensorFoldDuoLinkTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDuoLockedMatrixKeepsPairingSelectionAndDraft() throws {
        try requireSimulator()
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        let matrix: [DuoPosture] = [
            .closedPortrait, .closedLandscape,
            // These labels and orientations follow the requested radian matrix.
            DuoPosture(name: "tabletop", angle: Double.pi / 2, orientation: .portrait,
                       window: CGSize(width: 951, height: 669), hinge: "2@1", layout: "landscape"),
            DuoPosture(name: "book", angle: Double.pi / 2, orientation: .landscapeLeft,
                       window: CGSize(width: 669, height: 951), hinge: "2@1", layout: "tabletop"),
            .openLandscape, .openPortrait,
        ]
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "DuoLink start")
        let composer = element("tf.composer", in: app)
        let draft = try requireText(of: composer, "composer")
        try checkEqual(draft, "Draft from the UI test", "starting draft")

        try tapWhenPresent(app.buttons["tf.duolink.open"], "DuoLink open")
        try requireStatus("Ready to pair", in: app)
        try tapWhenPresent(app.buttons["tf.duolink.search"], "DuoLink search")
        let peer = app.buttons["tf.duolink.peer"]
        try ensure(peer.waitForExistence(timeout: TFUI.patience), "Demo iPad was not found")
        try requireStatus("Found", in: app)
        try tapWhenPresent(peer, "DuoLink peer")

        for posture in matrix {
            go(to: posture)
            try requireWindow(app, is: posture)
            try assertHingeAngle(posture)
            try requireReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            try ensure(app.buttons["tf.duolink.accept"].waitForExistence(timeout: TFUI.patience), "\(posture.name): pairing card and peer selection")
            try ensure(peer.waitForExistence(timeout: TFUI.patience), "\(posture.name): Demo iPad is gone")
            try requireSelected(peer, "\(posture.name): Demo iPad")
            attachScreenshot("duolink-duo-\(posture.name)")
        }

        try tapWhenPresent(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try requireStatus("Connected", in: app)
        try ensure(app.staticTexts["Demo iPad"].exists, "the connected peer name is not showing")
        try tapWhenPresent(app.buttons["tf.duolink.ping"], "DuoLink ping")
        try ensure(app.staticTexts["tf.duolink.latency"].waitForExistence(timeout: TFUI.patience), "no latency after Test link")
        attachScreenshot("duolink-duo-connected")
        try tapWhenPresent(app.buttons["tf.duolink.close"], "DuoLink close")
        try ensure(composer.waitForExistence(timeout: TFUI.patience), "composer is missing after closing DuoLink")
        try requireValue(of: composer, equals: draft, "draft after closing DuoLink")
        try tapWhenPresent(app.buttons["tf.duolink.open"], "DuoLink open")
        try requireStatus("Connected", in: app)
        try tapWhenPresent(app.buttons["tf.duolink.disconnect"], "DuoLink disconnect")
        try requireStatus("Ready to pair", in: app)
    }

    @MainActor
    func testIPadAcceptsAndShowsAvatarCaptionsAndMuteAcrossRotation() throws {
        let app = try launchIPad()
        try tapWhenPresent(app.buttons["tf.duolink.open"], "DuoLink open")
        try requireStatus("Ready to pair", in: app)
        try ensure(app.staticTexts["Be the voice"].exists, "the iPad does not offer \"Be the voice\"")
        try tapWhenPresent(app.buttons["tf.duolink.search"], "DuoLink search")
        try requireHittable(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try requireStatus("Found", in: app)
        try tapWhenPresent(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try requireStatus("Connected", in: app)

        let liveScene = element("tf.scene.stage", in: app)
        try ensure(liveScene.waitForExistence(timeout: TFUI.patience), "no Live Scene on the paired iPad")
        try tapWhenPresent(app.buttons["tf.scene.mode.avatar"], "Lantern Avatar mode")
        let avatar = element("tf.duolink.avatar", in: app)
        let captions = app.staticTexts["tf.duolink.captions"]
        try ensure(avatar.waitForExistence(timeout: TFUI.patience), "no avatar on the paired iPad")
        try ensure(captions.waitForExistence(timeout: TFUI.patience), "no captions on the paired iPad")
        let reply = "I’m here with you. The Duo sent this reply as it was written."
        try requireLabel(of: captions, equals: reply, "captions in portrait")
        attachScreenshot("duolink-ipad-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: TFUI.settle)
        let landscape = try requireWindowFrame(app, "iPad landscape")
        try checkMoreThan(landscape.width, landscape.height, "landscape window width against height")
        try ensure(avatar.exists, "avatar is gone in landscape")
        try requireLabel(of: captions, equals: reply, "captions in landscape")
        let mute = app.switches["tf.duolink.mute"]
        try tapWhenReady(mute, "DuoLink mute")
        try requireValue(of: mute, equals: "1", "mute switch")
        try requireLabel(of: captions, equals: reply, "captions after muting")
        try ensure(app.staticTexts["Voice is muted."].exists, "no muted notice after muting")
        attachScreenshot("duolink-ipad-landscape-muted")
    }

    @MainActor
    func testIPadBackgroundReturnsToPairedStage() throws {
        let app = try launchIPad()
        try tapWhenPresent(app.buttons["tf.duolink.open"], "DuoLink open")
        try tapWhenPresent(app.buttons["tf.duolink.search"], "DuoLink search")
        try requireHittable(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try tapWhenPresent(app.buttons["tf.duolink.accept"], "DuoLink accept")
        try requireStatus("Connected", in: app)
        try ensure(element("tf.scene.stage", in: app).waitForExistence(timeout: TFUI.patience),
                   "no Live Scene on the paired iPad before backgrounding")
        try tapWhenPresent(app.buttons["tf.scene.mode.avatar"], "Lantern Avatar mode")
        let window = try requireWindowFrame(app, "iPad before backgrounding")
        XCUIDevice.shared.press(.home)
        try ensure(app.wait(for: .runningBackground, timeout: TFUI.patience)
                   || app.state == .runningBackgroundSuspended, "app did not go to the background: state \(app.state.rawValue)")
        app.activate()
        guard app.wait(for: .runningForeground, timeout: TFUI.launchPatience) else {
            throw TFUIFailure("app did not return to the front: state \(app.state.rawValue)", file: #filePath, line: #line)
        }
        try checkEqual(try requireWindowFrame(app, "iPad after returning"), window, "window after returning from the background")
        try requireStatus("Connected", in: app)
        try ensure(element("tf.duolink.avatar", in: app).waitForExistence(timeout: TFUI.patience), "no avatar after returning")
    }

    @MainActor
    private func launchIPad() throws -> XCUIApplication {
        try requireSimulator()
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        return try launchReadyDemoApp()
    }

    private func requireSimulator() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Requires a simulator.")
        #endif
    }

    /// The pairing status line shows `expected`. Read from a snapshot, so a missing line is a thrown error.
    @MainActor
    private func requireStatus(_ expected: String, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let status = app.staticTexts["tf.duolink.status"]
        guard waitFor(until: { labelValue(of: status) == expected }) else {
            let shown = labelValue(of: status).map { "\"\($0)\"" } ?? "no status line"
            throw TFUIFailure("Expected status \(expected), found \(shown)", file: file, line: line)
        }
    }
}
