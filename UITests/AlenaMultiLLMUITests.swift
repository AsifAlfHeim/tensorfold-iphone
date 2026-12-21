import XCTest

/// Alena: MultiLLM Phase 1 UI tests: Duo postures with place preservation, phone core flows and the iPad Stage.
/// Hinge angles are radians only; postures come from `DuoPosture` in TFUITestSupport.swift.
final class AlenaMultiLLMUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDuoFourPosturesAndPlacePreservation() throws {
        try requireHinge()
        restoreClosedPortraitAfterTest()

        let draft = "RDMA 100GB council check"
        let app = try launchDemo()
        try requireWindow(app, is: .closedPortrait)
        try ensure(element("alena.root", in: app).waitForExistence(timeout: TFUI.patience), "alena.root missing")
        try ensure(element("alena.telemetry.ribbon", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.telemetry.ribbon missing")

        let field = element("alena.composer.field", in: app)
        try tapWhenReady(field, "alena.composer.field")
        field.typeText(draft)
        try requireValue(of: field, equals: draft, "draft after typing (folded)")
        attachScreenshot("alena-duo-folded.png")

        go(to: .openPortrait)
        try requireWindow(app, is: .openPortrait)
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in unfolded portrait")

        go(to: .openLandscape)
        try requireWindow(app, is: .openLandscape)
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in unfolded landscape")

        go(to: .tabletop)
        try requireWindow(app, is: .tabletop)
        try ensure(element("alena.tabletop.stage", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.tabletop.stage missing in tabletop")
        try ensure(element("alena.tabletop.deck", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.tabletop.deck missing in tabletop")
        attachScreenshot("alena-duo-tabletop.png")
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in tabletop")
    }

    @MainActor
    func testMultiLLMCoreFlowsOnPhone() throws {
        let app = try launchDemo()
        try ensure(element("alena.telemetry.ribbon", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.telemetry.ribbon missing")
        try ensure(element("alena.node.node_studio", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.node.node_studio missing")

        // Local-only lock: an inline banner or a changed toggle state, never a blocking alert.
        let localOnly = element("alena.localOnly.toggle", in: app)
        try tapWhenReady(localOnly, "alena.localOnly.toggle")
        let before = stringValue(of: localOnly)
        let banner = element("alena.banner.inline", in: app)
        try ensure(banner.waitForExistence(timeout: TFUI.patience) || waitFor(timeout: 2) { stringValue(of: localOnly) != before },
                   "local-only toggle changed neither banner nor state")
        try ensure(app.alerts.count == 0, "local-only toggle raised a blocking alert")

        // Orchestrated -> Race -> Orchestrated.
        let mode = element("alena.mode.toggle", in: app)
        try tapWhenReady(mode, "alena.mode.toggle")
        try ensure(element("alena.race.stage", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.race.stage missing in race mode")
        try tapWhenReady(element("alena.mode.toggle", in: app), "alena.mode.toggle (back)")
        try ensure(waitUntilGone(element("alena.race.stage", in: app)), "alena.race.stage still visible after toggling back")

        // Soft pause and resume.
        let pause = element("alena.session.pauseToggle", in: app)
        try tapWhenReady(pause, "alena.session.pauseToggle (pause)")
        try tapWhenReady(element("alena.session.pauseToggle", in: app), "alena.session.pauseToggle (resume)")
        try ensure(app.state == .runningForeground, "app left the foreground after pause/resume")

        let provenance = element("alena.provenance.pill", in: app)
        if provenance.exists, isReachable(provenance) { provenance.tap() }

        try tapWhenReady(element("alena.tab.memory", in: app), "alena.tab.memory")
        try ensure(element("alena.memory.vault", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.memory.vault missing")
        try ensure(app.alerts.count == 0, "blocking alert present")
        attachScreenshot("alena-phone-main.png")
    }

    @MainActor
    func testIPadStageAndCompanionLayout() throws {
        let app = try launchDemo()
        guard UIDevice.current.userInterfaceIdiom == .pad || app.windows.firstMatch.frame.width >= 980 else {
            throw XCTSkip("iPad Stage test runs on iPad Pro 13-inch")
        }
        try ensure(element("alena.ipad.stage", in: app).waitForExistence(timeout: TFUI.patience), "alena.ipad.stage missing")
        try ensure(element("alena.telemetry.ribbon", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.telemetry.ribbon missing")
        try ensure(element("alena.companion.role", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.companion.role missing")
        attachScreenshot("alena-ipad-stage.png")
    }

    /// Launches the demo app through the shared helper and returns once the workspace is laid out.
    @MainActor
    private func launchDemo() throws -> XCUIApplication {
        try launchReadyDemoApp()
    }
}
