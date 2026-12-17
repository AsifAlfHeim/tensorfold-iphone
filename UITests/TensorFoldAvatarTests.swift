import XCTest

/// Compile with build-for-testing; execute only on an exclusively reserved simulator.
final class TensorFoldAvatarTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAvatarRetainsDraftAndModeAcrossDuoLayoutsAndMemory() throws {
        try requireHinge()
        restoreClosedPortrait()
        restoreClosedPortraitAfterTest()
        let app = try launchReadyDemoApp()
        try requireWindow(app, is: .closedPortrait)
        try assertHingeAngle(.closedPortrait)
        try requireReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "Avatar start")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let toggle = app.buttons["tf.avatar.toggle"]
        try tapWhenReady(toggle, "Avatar toggle")
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" with TensorFold")
        let draft = try requireText(of: composer, "composer")
        try tapWhenReady(app.buttons["tf.assistant.memoryTab"], "Memory tab")
        try requireHittable(element("tf.memory", in: app), "Memory list on the Memory tab")
        try tapWhenReady(app.buttons["tf.assistant.chatTab"], "Assistant tab")
        for posture in [DuoPosture.openPortrait, .openLandscape, .tabletop, .book, .closedPortrait] {
            go(to: posture)
            try requireWindow(app, is: posture)
            try assertHingeAngle(posture)
            try requireReadout("tf.hinge", in: app, is: posture.hinge, posture.name)
            try requireReadout("tf.layout", in: app, is: posture.layout, "Avatar layout in \(posture.name)")
            try ensure(toggle.waitForExistence(timeout: TFUI.patience), "\(posture.name): no avatar toggle")
            try requireValue(of: toggle, equals: "Avatar on", "\(posture.name): avatar toggle")
            try ensure(element("tf.conversation", in: app).exists, "\(posture.name): no conversation")
            try requireHittable(composer, "\(posture.name): composer")
            try requireValue(of: composer, equals: draft, "\(posture.name): draft")
            try ensure(!app.buttons["Talk"].exists, "\(posture.name): a Talk button is showing")
        }
        try tapWhenReady(toggle, "Avatar toggle")
        try requireValue(of: toggle, equals: "Avatar off", "avatar toggle after turning it off")
        try requireValue(of: composer, equals: draft, "draft after turning the avatar off")
    }

    @MainActor
    func testAvatarIPadRotationKeepsReadingAnchorAndFocusedDraft() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires a 13-inch iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        restoreUprightAfterTest()
        let app = try launchReadyDemoApp()
        let window = try requireWindowFrame(app, "iPad launch")
        guard min(window.width, window.height) >= 1024 else { throw XCTSkip("Requires full-size iPad window.") }
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button")
        let toggle = app.buttons["tf.avatar.toggle"]
        try tapWhenReady(toggle, "Avatar toggle")
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        try ensure(message.waitForExistence(timeout: TFUI.patience), "demo message 20 is missing")
        try bringNearTop(message, in: conversation)
        let composer = element("tf.composer", in: app)
        try tapWhenReady(composer, "composer")
        composer.typeText(" avatar draft")
        let draft = try requireText(of: composer, "composer")
        let offset = try requireFrame(of: message, "demo message 20").minY - requireFrame(of: conversation, "conversation").minY
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: TFUI.settle)
            try requireValue(of: toggle, equals: "Avatar on", "avatar toggle after rotating to \(orientation.rawValue)")
            try requireHittable(message, "demo message 20 after rotating to \(orientation.rawValue)")
            try checkClose(try requireFrame(of: message, "demo message 20").minY - requireFrame(of: conversation, "conversation").minY,
                           offset, accuracy: 2, "reading offset after rotating to \(orientation.rawValue)")
            try requireValue(of: composer, equals: draft, "draft after rotating to \(orientation.rawValue)")
            try ensure(element("tf.avatar", in: app).exists, "avatar is gone after rotating to \(orientation.rawValue)")
            try ensure(!app.buttons["Talk"].exists, "a Talk button is showing after rotating to \(orientation.rawValue)")
        }
        composer.typeText(" still focused")
        try requireValue(of: composer, equals: draft + " still focused", "draft after typing again")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button, to close")
        try tapWhenReady(app.buttons["tf.assistant.open"], "Assistant button, to reopen")
        try requireValue(of: toggle, equals: "Avatar on", "avatar toggle after reopening the Assistant")
        try tapWhenReady(toggle, "Avatar toggle")
        try requireValue(of: toggle, equals: "Avatar off", "avatar toggle after turning it off")
        try ensure(conversation.exists, "conversation is missing")
    }
}
