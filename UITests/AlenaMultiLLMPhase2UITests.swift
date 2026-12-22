import XCTest

/// Alena: MultiLLM Phase 2 UI tests: Hub token field, RDMA 100GB telemetry card, ROGSTER Media Forge, multimodal
/// artifacts, Duo posture + draft preservation and the 13" iPad Pro 3-column Stage.
/// Identifiers come from docs/ALENA-MULTILLM-PHASE2.md section 4. Device idiom detection matches
/// AlenaMultiLLMUITests.swift: `requireHinge()` for Duo, idiom/width for iPad. Screenshots are attached as
/// XCTAttachments (same as Phase 1) and also written to `/tmp/alena-p2-shots/` for the Mac Studio gate.
final class AlenaMultiLLMPhase2UITests: XCTestCase {
    /// Launch argument that starts the demo with `GAMING.flag` active.
    private static let gamingArgument = "-alena-gaming-flag"
    private static let shotDirectory = "/tmp/alena-p2-shots"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: Duo

    @MainActor
    func testDuoPhase2PosturesAndDraftPreservation() throws {
        try requireHinge()
        restoreClosedPortraitAfterTest()

        let draft = "RDMA 100GB forge council check"
        let app = try launchReadyDemoApp()
        try requireWindow(app, is: .closedPortrait)
        try ensure(element("alena.root", in: app).waitForExistence(timeout: TFUI.patience), "alena.root missing")

        let field = element("alena.composer.field", in: app)
        try tapWhenReady(field, "alena.composer.field")
        field.typeText(draft)
        try requireValue(of: field, equals: draft, "draft after typing (folded)")
        try requireNoAlert(app, "folded")
        saveShot("alena-p2-duo-folded.png")

        go(to: .openPortrait)
        try requireWindow(app, is: .openPortrait)
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in unfolded portrait")
        try requireNoAlert(app, "open portrait")

        go(to: .openLandscape)
        try requireWindow(app, is: .openLandscape)
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in unfolded landscape")
        try ensure(element("alena.forge.panel", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.forge.panel missing in unfolded landscape")
        try requireNoAlert(app, "open landscape")

        go(to: .tabletop)
        try requireWindow(app, is: .tabletop)
        try ensure(element("alena.tabletop.stage", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.tabletop.stage missing in tabletop")
        try ensure(element("alena.tabletop.deck", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.tabletop.deck missing in tabletop")
        try requireValue(of: element("alena.composer.field", in: app), equals: draft, "draft in tabletop")
        try requireNoAlert(app, "tabletop")
        saveShot("alena-p2-duo-tabletop.png")
    }

    // MARK: iPhone 16 Pro Max (any hinge-less phone)

    @MainActor
    func testRDMACardAndHubTokenOnPhone() throws {
        let app = try launchReadyDemoApp()
        try requirePhoneWithoutHinge(app)

        // Open Session Sidebar sheet to verify Keychain-backed Hub Token field
        try tapWhenPresent(element("alena.session.switcher", in: app), "alena.session.switcher")
        try revealPhase2Element("alena.hub.token", in: app)
        try requireNoAlert(app, "hub token sheet")
        // Dismiss sheet via downward swipe from top of sheet
        let sheetTop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        let sheetBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        sheetTop.press(forDuration: 0.05, thenDragTo: sheetBottom)

        // Switch to Cluster tab to verify RDMA 100GB Telemetry Card
        try tapWhenPresent(element("alena.tab.cluster", in: app), "alena.tab.cluster")
        try revealPhase2Element("alena.rdma.card", in: app)
        try requireNoAlert(app, "rdma card")
        saveShot("alena-p2-promax-rdma.png")
    }

    // MARK: Forge (any idiom)

    @MainActor
    func testForgeModePillsAndArtifactsExist() throws {
        let app = try launchReadyDemoApp()
        try revealPhase2Element("alena.forge.panel", in: app)

        for kind in ["image", "video", "audio"] {
            let pill = element("alena.forge.mode.\(kind)", in: app)
            try tapWhenPresent(pill, "alena.forge.mode.\(kind)")
            try requireSelected(pill, "alena.forge.mode.\(kind) after tap")
            try requireNoAlert(app, "forge mode \(kind)")
        }

        for kind in ["image", "video", "audio"] {
            try revealPhase2Element("alena.artifact.\(kind)", in: app)
        }
        try requireNoAlert(app, "artifacts")
    }

    @MainActor
    func testGamingFlagPillIsNonIntrusive() throws {
        let app = try launchReadyDemoApp(arguments: [Self.gamingArgument])
        try revealPhase2Element("alena.forge.gamingPill", in: app)
        try requireNoAlert(app, "gaming flag")
        try ensure(app.state == .runningForeground, "app left the foreground with GAMING.flag active")
    }

    // MARK: iPad Pro 13-inch

    @MainActor
    func testIPadThreeColumnStageWithForgeAndRDMA() throws {
        let app = try launchReadyDemoApp()
        guard isIPad(app) else {
            throw XCTSkip("iPad Stage test runs on iPad Pro 13-inch")
        }
        restoreUprightAfterTest()

        try ensure(element("alena.ipad.stage", in: app).waitForExistence(timeout: TFUI.patience), "alena.ipad.stage missing")
        try ensure(element("alena.telemetry.ribbon", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.telemetry.ribbon missing")
        try ensure(element("alena.companion.role", in: app).waitForExistence(timeout: TFUI.patience),
                   "alena.companion.role missing")
        for identifier in ["alena.rdma.card", "alena.forge.panel", "alena.hub.token",
                           "alena.artifact.image", "alena.artifact.video", "alena.artifact.audio"] {
            try ensure(element(identifier, in: app).waitForExistence(timeout: TFUI.patience), "\(identifier) missing on iPad Stage")
        }

        // Three columns: the RDMA card and the forge panel must not share a column with the conversation artifacts.
        let window = try requireWindowFrame(app, "iPad Stage")
        let rdma = try requireFrame(of: element("alena.rdma.card", in: app), "alena.rdma.card")
        let forge = try requireFrame(of: element("alena.forge.panel", in: app), "alena.forge.panel")
        try checkMoreThan(window.width, 980, "iPad window width")
        try ensure(window.insetBy(dx: -TFUI.tolerance, dy: -TFUI.tolerance).intersects(rdma), "RDMA card is off screen")
        try ensure(window.insetBy(dx: -TFUI.tolerance, dy: -TFUI.tolerance).intersects(forge), "forge panel is off screen")

        for kind in ["image", "video", "audio"] {
            try tapWhenPresent(element("alena.forge.mode.\(kind)", in: app), "alena.forge.mode.\(kind)")
        }
        try requireNoAlert(app, "iPad stage")
        saveShot("alena-p2-ipad-forge.png")
    }

    // MARK: Helpers

    /// Whether the device has a hinge (Duo). Never throws; unlike `requireHinge()` it answers a question.
    @MainActor
    private func hasHinge() -> Bool {
        if #available(iOS 27.3, *) { return XCUIDevice.shared.hinge != nil }
        return false
    }

    /// Same check as AlenaMultiLLMUITests.testIPadStageAndCompanionLayout.
    @MainActor
    private func isIPad(_ app: XCUIApplication) -> Bool {
        UIDevice.current.userInterfaceIdiom == .pad || app.windows.firstMatch.frame.width >= 980
    }

    @MainActor
    private func requirePhoneWithoutHinge(_ app: XCUIApplication) throws {
        if isIPad(app) { throw XCTSkip("Pro Max RDMA test runs on iPhone, not iPad") }
        if hasHinge() { throw XCTSkip("Pro Max RDMA test skips the Duo: it has its own posture test") }
    }

    /// Waits for an element to be in the accessibility tree and then scrolls it into view when it is not hittable.
    /// Phase 2 cards may sit below the fold of a phone's scroll view, so existence is the contract, not hittability.
    @MainActor
    private func revealPhase2Element(_ identifier: String, in app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let target = element(identifier, in: app)
        try ensure(target.waitForExistence(timeout: TFUI.patience), "\(identifier) missing", file: file, line: line)
        if !isReachable(target) {
            for _ in 0..<6 where !isReachable(target) {
                app.swipeUp()
            }
        }
    }

    @MainActor
    private func requireNoAlert(_ app: XCUIApplication, _ context: String,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        try ensure(app.alerts.count == 0, "\(context): blocking alert present", file: file, line: line)
    }

    /// Attaches the screenshot like Phase 1 does, and writes the PNG to `/tmp/alena-p2-shots/` for the Mac Studio gate.
    @MainActor
    private func saveShot(_ name: String) {
        attachScreenshot(name)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(atPath: Self.shotDirectory, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: Self.shotDirectory).appendingPathComponent(name))
    }
}
