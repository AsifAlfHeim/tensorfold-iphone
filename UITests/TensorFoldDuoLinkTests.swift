import XCTest

final class TensorFoldDuoLinkTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDuoLockedMatrixKeepsPairingSelectionAndDraft() throws {
        try requireSimulator()
        try requireHinge()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }
        let matrix: [DuoPosture] = [
            .closedPortrait, .closedLandscape,
            // These labels and orientations follow the requested radian matrix.
            DuoPosture(name: "tabletop", angle: Double.pi / 2, orientation: .portrait,
                       window: CGSize(width: 951, height: 669), hinge: "2@1", layout: "landscape"),
            DuoPosture(name: "book", angle: Double.pi / 2, orientation: .landscapeLeft,
                       window: CGSize(width: 669, height: 951), hinge: "2@1", layout: "tabletop"),
            .openLandscape, .openPortrait,
        ]
        go(to: .closedPortrait)
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: TFUI.patience))
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertEqual(draft, "Draft from the UI test")

        app.buttons["tf.duolink.open"].tap()
        assertStatus("Ready to pair", in: app)
        app.buttons["tf.duolink.search"].tap()
        let peer = app.buttons["tf.duolink.peer"]
        XCTAssertTrue(peer.waitForExistence(timeout: TFUI.patience))
        assertStatus("Found", in: app)
        peer.tap()

        for posture in matrix {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            XCTAssertTrue(app.buttons["tf.duolink.accept"].waitForExistence(timeout: TFUI.patience), "\(posture.name): pairing card and peer selection")
            XCTAssertTrue(peer.isSelected, "\(posture.name): selected Demo iPad")
            attachScreenshot("duolink-duo-\(posture.name)")
        }

        app.buttons["tf.duolink.accept"].tap()
        assertStatus("Connected", in: app)
        XCTAssertTrue(app.staticTexts["Demo iPad"].exists)
        app.buttons["tf.duolink.ping"].tap()
        XCTAssertTrue(app.staticTexts["tf.duolink.latency"].waitForExistence(timeout: TFUI.patience))
        attachScreenshot("duolink-duo-connected")
        app.buttons["tf.duolink.close"].tap()
        XCTAssertTrue(composer.waitForExistence(timeout: TFUI.patience))
        XCTAssertEqual(composer.value as? String, draft)
        app.buttons["tf.duolink.open"].tap()
        assertStatus("Connected", in: app)
        app.buttons["tf.duolink.disconnect"].tap()
        assertStatus("Ready to pair", in: app)
    }

    @MainActor
    func testIPadAcceptsAndShowsAvatarCaptionsAndMuteAcrossRotation() throws {
        let app = try launchIPad()
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["tf.duolink.open"].tap()
        assertStatus("Ready to pair", in: app)
        XCTAssertTrue(app.staticTexts["Be the voice"].exists)
        app.buttons["tf.duolink.search"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["tf.duolink.accept"]))
        assertStatus("Found", in: app)
        app.buttons["tf.duolink.accept"].tap()
        assertStatus("Connected", in: app)

        let avatar = element("tf.duolink.avatar", in: app)
        let captions = app.staticTexts["tf.duolink.captions"]
        XCTAssertTrue(avatar.waitForExistence(timeout: TFUI.patience))
        XCTAssertTrue(captions.waitForExistence(timeout: TFUI.patience))
        let reply = "I’m here with you. The Duo sent this reply as it was written."
        let complete = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", reply), object: captions)
        XCTAssertEqual(XCTWaiter().wait(for: [complete], timeout: TFUI.patience), .completed)
        attachScreenshot("duolink-ipad-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: TFUI.settle)
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        XCTAssertTrue(avatar.exists)
        XCTAssertEqual(captions.label, reply)
        let mute = app.switches["tf.duolink.mute"]
        XCTAssertTrue(waitUntilHittable(mute))
        mute.tap()
        XCTAssertEqual(mute.value as? String, "1")
        XCTAssertEqual(captions.label, reply)
        XCTAssertTrue(app.staticTexts["Voice is muted."].exists)
        attachScreenshot("duolink-ipad-landscape-muted")
    }

    @MainActor
    func testIPadBackgroundReturnsToPairedStage() throws {
        let app = try launchIPad()
        app.buttons["tf.duolink.open"].tap()
        app.buttons["tf.duolink.search"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["tf.duolink.accept"]))
        app.buttons["tf.duolink.accept"].tap()
        assertStatus("Connected", in: app)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: TFUI.patience)
                      || app.state == .runningBackgroundSuspended)
        app.activate()
        assertStatus("Connected", in: app)
        XCTAssertTrue(element("tf.duolink.avatar", in: app).exists)
    }

    @MainActor
    private func launchIPad() throws -> XCUIApplication {
        try requireSimulator()
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        return launchDemoApp()
    }

    private func requireSimulator() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Requires a simulator.")
        #endif
    }

    @MainActor
    private func assertStatus(_ expected: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let status = app.staticTexts["tf.duolink.status"]
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", expected),
                                                object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [matches], timeout: TFUI.patience), .completed,
                       "Expected \(expected), found \(status.exists ? status.label : "no status")", file: file, line: line)
    }
}
