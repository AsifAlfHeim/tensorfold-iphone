# D16 UI test proposals: Duo posture and place, iPad 13-inch, Pro Max

Status: proposal only (docs). Nothing in `UITests/` or `Sources/` is changed by this branch; Claude's test lane
(`tf2/tests3`) owns those files. The code below is written against the existing helpers in
`UITests/TFUITestSupport.swift` (`DuoPosture`, `TFUI`, `requireHinge`, `go(to:)`, `assertWindow`, `assertHingeAngle`,
`assertReadout`, `element`, `demoMessage`, `waitUntilHittable`, `attachScreenshot`) and the identifiers in
`Sources/App/TFUITesting.swift`, `Sources/UI/ContentView.swift`, `Sources/UI/TFMemoryScreen.swift` and
`Sources/UI/TFWorkspaceViews.swift`. It has **not** been compiled or run: this lane is on Linux with no Xcode. The
first Mac step should be the `build-for-testing` command in the last section.

## How to adopt

1. Paste the whole Swift block below into a new file `UITests/TensorFoldD16PosturePlaceTests.swift`. No edits to
   `TFUITestSupport.swift` or `project.yml` are needed (the `TensorFoldUITests` target picks up `UITests/*.swift`), so
   it does not conflict with `tf2/tests3` edits to the existing test files.
2. Keep the locked rules: hinge angle in **radians** (`0`, `.pi / 2`, `.pi`), then orientation, with the `TFUI.settle`
   pause that `go(to:)` already does; assert `app.windows.firstMatch.frame` (0.5 pt tolerance) **and** the `tf.hinge`
   readout (`1@0`, `2@1`, `3@3`) plus `tf.layout`; leave the simulator closed and upright with `defer`.
3. `tf.hinge` is the app's settled posture (`TFPlaceState.posture`, half open after its 0.6 s hold), so the readout
   assertions run after `go(to:)` and `assertWindow`, exactly like `TensorFoldPostureTests`.

## Caveats to verify at runtime

- **Modal sheets hide the readouts behind them.** On iOS a presented `.sheet` removes the covered view hierarchy from
  accessibility, so `tf.hinge` / `tf.layout` may not be queryable while the Memory editor sheet (`tf.memory.text`) is
  open. The sheet tests therefore assert `windows.firstMatch.frame` and `XCUIDevice.shared.hinge.angle` at every
  posture while the sheet is open, check the sheet editor and its draft at every posture, and assert `tf.hinge` /
  `tf.layout` at the posture where the sheet is dismissed. The matrix test asserts both readouts at all six postures
  with no sheet open. If a run shows the readouts are still in the tree behind the sheet, they can be asserted in the
  loop too; do not make that assumption unverified.
- **Open sheet choice.** `ContentView.swift:83` and `:293` keep sheets and the model picker outside the layout that
  changes with posture. The Memory editor sheet (`tf.memory.text`, opened by tapping a `Memory NN ·` row on the
  Memory tab) is used because it already has identifiers and existing tests (`TensorFoldAssistantLayoutTests`,
  `TensorFoldIPadTests`) exercise its `Cancel`/`Save` and unsaved draft. The Models/About sheets from the "More" menu
  have no dedicated identifiers, so the Memory editor is the deterministic stand-in for "an open sheet".
- **Pro Max window sizes.** `Tests/LayoutCoreTests/LayoutResolverTests.swift:77` lists 430 × 932 and 440 × 956. The
  Pro Max test accepts either portrait size and checks the exact swap in landscape, instead of hardcoding one model.
  A different Pro Max Simulator size skips with a clear message rather than failing.
- **Offset tolerance.** Narrow reflowing widths (Duo cover, phone portrait/landscape) use an 8 pt tolerance only when
  returning to the same width, matching `TensorFoldPlaceTests` and `TensorFoldAssistantLayoutTests`. Full-size iPad
  portrait/landscape keep the same 720 pt transcript width (`docs/IPAD.md`), so returning to the same orientation uses
  2 pt, matching `TensorFoldIPadTests`.

## Proposed file: `UITests/TensorFoldD16PosturePlaceTests.swift`

```swift
import XCTest

// MARK: - Duo: posture matrix, scroll + draft + open sheet across posture changes

/// D16 proposals for the Duo inner display. Every posture change drives the hinge in radians and the orientation
/// through `go(to:)` (1.5 s settle after each), then checks the app window frame, the hinge angle, `tf.hinge`
/// (`1@0`, `2@1`, `3@3`) and `tf.layout`. Place checks carry a scrolled conversation, a composer draft and an open
/// Memory editor sheet across the handoffs. Skips on simulators without a hinge.
final class TensorFoldDuoPosturePlaceProposalTests: XCTestCase {
    private let middle = 20

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    /// Every row of `DuoPosture.matrix` in one launch: window, radians, hinge readout, layout readout, and both
    /// always-present containers. This is the full 0 / pi/2 / pi matrix with the readout assertion on every row.
    @MainActor
    func testEveryPostureShowsWindowHingeReadoutAndLayout() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        for posture in DuoPosture.matrix {
            go(to: posture)
            try assertPosture(posture, in: app)
            XCTAssertTrue(element("tf.conversation", in: app).exists, "\(posture.name): no conversation")
            XCTAssertTrue(element("tf.composer", in: app).exists, "\(posture.name): no composer")
            attachScreenshot("d16-posture-\(posture.name)")
        }
    }

    /// Swaps the two half-open layouts back and forth in one launch: each visit must re-read the hinge as `2@1`,
    /// select the matching layout (landscape 951x669 book, tabletop 669x951) and resize the window to match.
    @MainActor
    func testHalfOpenSwapUpdatesWindowHingeReadoutAndLayout() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        for posture in [DuoPosture.book, .tabletop, .book, .tabletop] {
            go(to: posture)
            try assertPosture(posture, in: app)
            attachScreenshot("d16-halfopen-\(posture.name)")
        }
    }

    /// Scrolls the conversation and types a draft on the folded cover, then visits all six postures without
    /// relaunching. At each posture the window, radians, hinge readout and layout readout must hold, the message
    /// must stay on screen and the composer draft must match exactly. The two visits to open landscape (951x669,
    /// same transcript width) must show the message at the same offset within 8 pt.
    @MainActor
    func testScrollAndDraftSurviveEveryPosture() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        assertWindow(app, is: .closedPortrait)
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "start")
        let conversation = element("tf.conversation", in: app)
        XCTAssertTrue(conversation.waitForExistence(timeout: TFUI.patience), "no conversation")
        let message = demoMessage(middle, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message \(middle)")
        bringNearTop(message, in: conversation)
        XCTAssertTrue(waitUntilHittable(message), "could not scroll to demo message \(middle)")

        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer), "no composer")
        composer.tap()
        composer.typeText(" kept across postures")
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertTrue(draft.hasSuffix(" kept across postures"), "typing did not reach the draft: \(draft)")
        XCTAssertTrue(waitUntilHittable(message), "the keyboard covered demo message \(middle)")

        var landscapeOffset: CGFloat?
        let visits: [DuoPosture] = [.openLandscape, .book, .tabletop, .openPortrait, .closedPortrait, .openLandscape]
        for posture in visits {
            go(to: posture)
            try assertPosture(posture, in: app)
            XCTAssertTrue(waitUntilHittable(message), "\(posture.name): demo message \(middle) is no longer visible")
            XCTAssertEqual(composer.value as? String, draft, "\(posture.name): the draft changed")
            if posture.name == DuoPosture.openLandscape.name {
                let offset = message.frame.minY - conversation.frame.minY
                if let landscapeOffset {
                    XCTAssertEqual(offset, landscapeOffset, accuracy: 8,
                                   "Reading position changed after returning to open landscape")
                } else {
                    landscapeOffset = offset
                }
            }
            attachScreenshot("d16-place-\(posture.name)")
        }
    }

    /// Opens the Memory editor sheet on the cover (Assistant > Memory > Memory 10 row), types into the sheet's
    /// draft, then carries the open sheet through open landscape, book, tabletop, open portrait and back to closed
    /// portrait without dismissing it. While the sheet is open: window frame, hinge radians, the editor staying
    /// hittable and the sheet draft staying exact. Then Cancel at closed portrait and check the readouts, row
    /// selection and Memory reading offset underneath.
    @MainActor
    func testOpenSheetSurvivesEveryPosture() throws {
        try requireHinge()
        restoreClosedPortrait()
        let app = launchDemoApp()
        defer { restoreClosedPortrait() }

        assertWindow(app, is: .closedPortrait)
        let open = app.buttons["tf.assistant.open"]
        XCTAssertTrue(waitUntilHittable(open), "no assistant button")
        open.tap()
        let memoryTab = app.buttons["tf.assistant.memoryTab"]
        XCTAssertTrue(waitUntilHittable(memoryTab), "no Memory tab")
        memoryTab.tap()

        let memory = element("tf.memory", in: app)
        let row = memoryRow(10, in: app)
        XCTAssertTrue(waitUntilHittable(memory), "no Memory list")
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience), "no Memory 10 row")
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row), "could not scroll to Memory 10")
        let rowOffset = row.frame.minY - memory.frame.minY

        row.tap()
        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor), "the Memory editor sheet did not open")
        editor.tap()
        editor.typeText(" — open sheet")
        let sheetText = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(sheetText.hasSuffix(" — open sheet"), "typing did not reach the sheet: \(sheetText)")

        for posture in [DuoPosture.openLandscape, .book, .tabletop, .openPortrait, .closedPortrait] {
            go(to: posture)
            assertWindow(app, is: posture)
            try assertHingeAngle(posture)
            XCTAssertTrue(waitUntilHittable(editor), "\(posture.name): the open sheet was dismissed")
            XCTAssertEqual(editor.value as? String, sheetText, "\(posture.name): the sheet draft changed")
            attachScreenshot("d16-sheet-\(posture.name)")
        }

        // Dismiss at closed portrait; readouts are asserted once the sheet no longer covers them.
        app.buttons["Cancel"].tap()
        assertReadout("tf.hinge", in: app, is: DuoPosture.closedPortrait.hinge, "sheet dismissed")
        assertReadout("tf.layout", in: app, is: DuoPosture.closedPortrait.layout, "sheet dismissed")
        XCTAssertTrue(waitUntilHittable(row), "Memory 10 row not back after cancelling the sheet")
        XCTAssertTrue(row.isSelected, "Memory 10 selection was lost")
        XCTAssertEqual(row.frame.minY - memory.frame.minY, rowOffset, accuracy: 8,
                       "Memory reading position changed after the sheet round trip")
    }

    @MainActor
    private func assertPosture(_ posture: DuoPosture, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        assertWindow(app, is: posture, file: file, line: line)
        try assertHingeAngle(posture, file: file, line: line)
        assertReadout("tf.hinge", in: app, is: posture.hinge, posture.name, file: file, line: line)
        assertReadout("tf.layout", in: app, is: posture.layout, posture.name, file: file, line: line)
    }

    private func memoryRow(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory \(number) ·")).firstMatch
    }

    /// Positions an element near the top of its scroll view with short drags, so no drag becomes a fling.
    @MainActor
    private func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<16 {
            let viewport = scroll.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 20, row.isHittable { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.4)
        }
    }
}

// MARK: - iPhone Pro Max: portrait/landscape place and open sheet (no hinge)

/// D16 proposals for a Pro Max Simulator (430x932 or 440x956 portrait; swaps in landscape). Skips on iPads and on a
/// Duo (a hinge device is covered by the posture matrix). `tf.hinge` must read `none`; window size is asserted at
/// every rotation with the same 0.5 pt tolerance as `assertWindow`.
final class TensorFoldProMaxPlaceProposalTests: XCTestCase {
    private static let proMaxPortrait = [CGSize(width: 430, height: 932), CGSize(width: 440, height: 956)]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testProMaxPortraitLandscapeScrollDraftAndOpenSheet() throws {
        try requirePhoneWithoutHinge()
        XCUIDevice.shared.orientation = .portrait
        let app = launchDemoApp()
        defer { XCUIDevice.shared.orientation = .portrait }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience), "no window")
        let portraitSize = window.frame.size
        XCTAssertTrue(Self.proMaxPortrait.contains {
            abs($0.width - portraitSize.width) <= TFUI.tolerance && abs($0.height - portraitSize.height) <= TFUI.tolerance
        }, "Not a Pro Max window; expected 430x932 or 440x956 portrait, got \(portraitSize)")
        assertReadout("tf.hinge", in: app, is: "none", "Pro Max portrait")
        assertReadout("tf.layout", in: app, is: "portrait", "Pro Max portrait")

        // Scroll and type in portrait.
        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message 20")
        bringNearTop(message, in: conversation)
        XCTAssertTrue(waitUntilHittable(message), "could not scroll to demo message 20")
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer), "no composer")
        composer.tap()
        composer.typeText(" kept on Pro Max")
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertTrue(draft.hasSuffix(" kept on Pro Max"), "typing did not reach the draft: \(draft)")
        let portraitOffset = message.frame.minY - conversation.frame.minY

        // Portrait -> landscape -> portrait -> landscape -> portrait (both landscape directions).
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: TFUI.settle)
            let expected = orientation.isLandscape
                ? CGSize(width: portraitSize.height, height: portraitSize.width) : portraitSize
            assertWindowSize(expected, in: app, name: "Pro Max \(orientation.rawValue)")
            assertReadout("tf.hinge", in: app, is: "none", "Pro Max \(orientation.rawValue)")
            assertReadout("tf.layout", in: app, is: orientation.isLandscape ? "landscape" : "portrait",
                          "Pro Max \(orientation.rawValue)")
            XCTAssertTrue(waitUntilHittable(message),
                          "Pro Max \(orientation.rawValue): demo message 20 is not visible")
            XCTAssertEqual(composer.value as? String, draft, "Pro Max \(orientation.rawValue): the draft changed")
            if orientation.isPortrait {
                // Returning to the same width must bring the reading position back (reflow tolerance 8 pt).
                XCTAssertEqual(message.frame.minY - conversation.frame.minY, portraitOffset, accuracy: 8,
                               "Pro Max: reading position changed after rotation")
            }
            attachScreenshot("d16-promax-\(orientation.rawValue)")
        }
        // A retained draft is not enough: the composer must still own the keyboard/caret.
        composer.typeText(" still focused")
        XCTAssertEqual(composer.value as? String, draft + " still focused")

        // Open the Memory editor sheet and rotate under it.
        let open = app.buttons["tf.assistant.open"]
        XCTAssertTrue(waitUntilHittable(open), "no assistant button")
        open.tap()
        let memoryTab = app.buttons["tf.assistant.memoryTab"]
        XCTAssertTrue(waitUntilHittable(memoryTab), "no Memory tab")
        memoryTab.tap()
        let memory = element("tf.memory", in: app)
        let row = memoryRow(10, in: app)
        XCTAssertTrue(waitUntilHittable(memory), "no Memory list")
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience), "no Memory 10 row")
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row), "could not scroll to Memory 10")
        row.tap()
        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor), "the Memory editor sheet did not open")
        editor.tap()
        editor.typeText(" — Pro Max sheet")
        let sheetText = try XCTUnwrap(editor.value as? String)

        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: TFUI.settle)
            let expected = orientation.isLandscape
                ? CGSize(width: portraitSize.height, height: portraitSize.width) : portraitSize
            assertWindowSize(expected, in: app, name: "Pro Max sheet \(orientation.rawValue)")
            XCTAssertTrue(waitUntilHittable(editor), "Pro Max sheet \(orientation.rawValue): the sheet closed")
            XCTAssertEqual(editor.value as? String, sheetText, "Pro Max sheet \(orientation.rawValue): draft changed")
        }
        app.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilHittable(row), "Memory 10 row not back after cancelling the sheet")
        XCTAssertTrue(row.isSelected, "Memory 10 selection was lost")
    }

    @MainActor
    private func requirePhoneWithoutHinge() throws {
        if #available(iOS 27.3, *), XCUIDevice.shared.hinge != nil {
            throw XCTSkip("The Duo posture matrix covers this device.")
        }
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires an iPhone Pro Max Simulator.") }
    }

    @MainActor
    private func assertWindowSize(_ expected: CGSize, in app: XCUIApplication, name: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience), "\(name): no window", file: file, line: line)
        let deadline = Date().addingTimeInterval(TFUI.patience)
        var size = window.frame.size
        while !(abs(size.width - expected.width) <= TFUI.tolerance && abs(size.height - expected.height) <= TFUI.tolerance),
              Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            size = window.frame.size
        }
        XCTAssertEqual(size.width, expected.width, accuracy: TFUI.tolerance, "\(name): window width", file: file, line: line)
        XCTAssertEqual(size.height, expected.height, accuracy: TFUI.tolerance, "\(name): window height", file: file, line: line)
    }

    private func memoryRow(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory \(number) ·")).firstMatch
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<16 {
            let viewport = scroll.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 20, row.isHittable { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
}

// MARK: - iPad 13-inch: window sizes, orientation and open sheet

/// D16 proposals for an exclusively reserved 13-inch iPad Simulator only (1024x1366 or 1032x1376 portrait, swapped in
/// landscape). Skips on every other device, like `TensorFoldIPadTests`.
final class TensorFoldIPad13PlaceProposalTests: XCTestCase {
    private static let fullSizePortrait = [CGSize(width: 1024, height: 1366), CGSize(width: 1032, height: 1376)]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// All four orientations with the exact window size, layout, expanded workspace, and the same shelf/rail
    /// geometry as `TensorFoldIPadTests`.
    @MainActor
    func testFullSizeIPadWindowLayoutAndWorkspaceInAllOrientations() throws {
        let app = try launchFullSizeIPad()
        defer { XCUIDevice.shared.orientation = .portrait }
        let portraitSize = app.windows.firstMatch.frame.size

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .portraitUpsideDown, .landscapeRight] {
            let expected = orientation.isPortrait
                ? portraitSize : CGSize(width: portraitSize.height, height: portraitSize.width)
            rotate(orientation, in: app, expectedWindow: expected)
            let conversation = element("tf.conversation", in: app)
            let composer = element("tf.composer", in: app)
            XCTAssertTrue(waitUntilHittable(composer), "iPad \(orientation.rawValue): composer not hittable")
            XCTAssertTrue(conversation.exists, "iPad \(orientation.rawValue): no conversation")
            XCTAssertTrue(app.buttons["tf.workspace.memory"].isHittable, "iPad \(orientation.rawValue): no Memory button")
            if orientation.isPortrait {
                let shelf = element("tf.workspace.shelf", in: app)
                XCTAssertTrue(shelf.exists, "iPad \(orientation.rawValue): no shelf")
                XCTAssertLessThanOrEqual(composer.frame.maxY, shelf.frame.minY + 1,
                                         "iPad \(orientation.rawValue): composer overlaps shelf")
            } else {
                XCTAssertGreaterThan(app.buttons["tf.workspace.memory"].frame.minX, conversation.frame.maxX,
                                     "iPad \(orientation.rawValue): Memory button is not in the right rail")
            }
            attachScreenshot("d16-ipad-layout-\(orientation.rawValue)")
        }
    }

    /// Draft, reading position and an open Memory editor sheet across all four orientations. Full-size portrait and
    /// landscape share the same 720 pt transcript width (`docs/IPAD.md`), so a return to the same orientation restores
    /// the offset within 2 pt.
    @MainActor
    func testIPadDraftPlaceAndOpenSheetSurviveOrientation() throws {
        let app = try launchFullSizeIPad()
        defer { XCUIDevice.shared.orientation = .portrait }

        let conversation = element("tf.conversation", in: app)
        let message = demoMessage(20, in: app)
        XCTAssertTrue(message.waitForExistence(timeout: TFUI.patience), "no demo message 20")
        bringNearTop(message, in: conversation)
        XCTAssertTrue(waitUntilHittable(message), "could not scroll to demo message 20")
        let composer = element("tf.composer", in: app)
        XCTAssertTrue(waitUntilHittable(composer), "no composer")
        composer.tap()
        composer.typeText(" kept on iPad")
        let draft = try XCTUnwrap(composer.value as? String)
        XCTAssertTrue(draft.hasSuffix(" kept on iPad"))
        let offset = message.frame.minY - conversation.frame.minY

        let portraitSize = app.windows.firstMatch.frame.size
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            let expected = orientation.isPortrait
                ? portraitSize : CGSize(width: portraitSize.height, height: portraitSize.width)
            rotate(orientation, in: app, expectedWindow: expected)
            XCTAssertTrue(waitUntilHittable(message), "iPad \(orientation.rawValue): demo message 20 is not visible")
            XCTAssertEqual(composer.value as? String, draft, "iPad \(orientation.rawValue): the draft changed")
            if orientation.isPortrait {
                XCTAssertEqual(message.frame.minY - conversation.frame.minY, offset, accuracy: 2,
                               "iPad: reading position changed after rotation")
            }
            attachScreenshot("d16-ipad-place-\(orientation.rawValue)")
        }
        composer.typeText(" still focused")
        XCTAssertEqual(composer.value as? String, draft + " still focused")

        // Open the Memory editor sheet in portrait and rotate under it.
        let memoryButton = app.buttons["tf.workspace.memory"]
        XCTAssertTrue(waitUntilHittable(memoryButton), "no workspace Memory button")
        memoryButton.tap()
        let memory = element("tf.memory", in: app)
        let row = memoryRow(10, in: app)
        XCTAssertTrue(waitUntilHittable(memory), "no Memory list")
        XCTAssertTrue(row.waitForExistence(timeout: TFUI.patience), "no Memory 10 row")
        bringNearTop(row, in: memory)
        XCTAssertTrue(waitUntilHittable(row), "could not scroll to Memory 10")
        row.tap()
        let editor = app.textViews["tf.memory.text"]
        XCTAssertTrue(waitUntilHittable(editor), "the Memory editor sheet did not open")
        editor.tap()
        editor.typeText(" — iPad sheet")
        let sheetText = try XCTUnwrap(editor.value as? String)

        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            let expected = orientation.isPortrait
                ? portraitSize : CGSize(width: portraitSize.height, height: portraitSize.width)
            rotate(orientation, in: app, expectedWindow: expected)
            XCTAssertTrue(waitUntilHittable(editor), "iPad sheet \(orientation.rawValue): the sheet closed")
            XCTAssertEqual(editor.value as? String, sheetText, "iPad sheet \(orientation.rawValue): draft changed")
        }
        app.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilHittable(row), "Memory 10 row not back after cancelling the sheet")
        XCTAssertTrue(row.isSelected, "Memory 10 selection was lost")
    }

    @MainActor
    private func launchFullSizeIPad() throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests are Simulator-only.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad Simulator.") }
        XCUIDevice.shared.orientation = .portrait
        let app = launchDemoApp()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience), "no window")
        let size = window.frame.size
        guard Self.fullSizePortrait.contains(where: {
            abs($0.width - size.width) <= TFUI.tolerance && abs($0.height - size.height) <= TFUI.tolerance
        }) else {
            throw XCTSkip("Requires a full-size 13-inch iPad window (1024x1366 or 1032x1376); got \(size).")
        }
        assertReadout("tf.workspace", in: app, is: "expanded", "iPad")
        assertReadout("tf.layout", in: app, is: "portrait", "iPad launch")
        return app
        #endif
    }

    @MainActor
    private func rotate(_ orientation: UIDeviceOrientation, in app: XCUIApplication, expectedWindow: CGSize,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience), file: file, line: line)
        let deadline = Date().addingTimeInterval(TFUI.patience)
        var size = window.frame.size
        while !(abs(size.width - expectedWindow.width) <= TFUI.tolerance
                && abs(size.height - expectedWindow.height) <= TFUI.tolerance), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            size = window.frame.size
        }
        XCTAssertEqual(size.width, expectedWindow.width, accuracy: TFUI.tolerance, file: file, line: line)
        XCTAssertEqual(size.height, expectedWindow.height, accuracy: TFUI.tolerance, file: file, line: line)
        assertReadout("tf.layout", in: app, is: orientation.isLandscape ? "landscape" : "portrait", "iPad rotation")
        assertReadout("tf.workspace", in: app, is: "expanded", "iPad rotation")
    }

    private func memoryRow(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory \(number) ·")).firstMatch
    }

    @MainActor
    private func bringNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<16 {
            let viewport = scroll.frame
            let distance = row.frame.minY - viewport.minY - 28
            if abs(distance) < 20, row.isHittable { return }
            let step = max(-viewport.height * 0.55, min(viewport.height * 0.55, distance))
            let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.withOffset(CGVector(dx: 0, dy: step / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -step / 2)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
}
```

## Coverage map against the D16 test ask

| Ask | Test | Assertions |
|---|---|---|
| Hinge radians 0 / pi/2 / pi | `testEveryPostureShowsWindowHingeReadoutAndLayout`, `testHalfOpenSwap…` | `go(to:)` sets `hinge.angle` in radians (`DuoPosture` rows), `assertHingeAngle` checks the device value within 0.01 rad |
| Window frame + hinge readout `1@0` / `2@1` / `3@3` | same tests, all six rows | `assertWindow` (0.5 pt) plus `tf.hinge` and `tf.layout` readouts |
| Conversation scroll kept | `testScrollAndDraftSurviveEveryPosture` | message 20 hittable at every posture; open-landscape offset within 8 pt across the round trip |
| Draft text kept | same | composer value equals the captured draft at every posture |
| Open sheet kept | `testOpenSheetSurvivesEveryPosture` | Memory editor sheet stays hittable and its text exact through open landscape, book, tabletop, open portrait, closed portrait; row selection/offset restored after Cancel |
| iPad 13 inch | `TensorFoldIPad13PlaceProposalTests` | 1024x1366 / 1032x1376 exact sizes in four orientations, shelf/rail geometry, draft + offset (2 pt) + open sheet across rotation |
| Pro Max | `TensorFoldProMaxPlaceProposalTests` | 430x932 / 440x956 exact sizes and landscape swap, `tf.hinge == none`, draft + offset (8 pt on same-width return) + focused composer + open sheet across rotation |

## Validation to run on the Mac (not run here)

```sh
# Build only (no Simulator boot):
cd /path/to/tensorfold-iphone && git checkout <branch>
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate --quiet
xcodebuild build-for-testing -project TensorFold.xcodeproj -scheme TensorFold -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/d16/dd CODE_SIGNING_ALLOWED=NO

# Runtime, only on reserved, already available Simulators:
scripts/ui_tests.sh "<Duo simulator name or UDID>" build/d16/duo \
  -only-testing:TensorFoldUITests/TensorFoldDuoPosturePlaceProposalTests
scripts/ui_tests.sh "<Pro Max simulator name or UDID>" build/d16/promax \
  -only-testing:TensorFoldUITests/TensorFoldProMaxPlaceProposalTests
scripts/ui_tests.sh "<13-inch iPad simulator name or UDID>" build/d16/ipad \
  -only-testing:TensorFoldUITests/TensorFoldIPad13PlaceProposalTests
```

Not verified in this lane: compilation, any Simulator run, whether the readouts stay in the accessibility tree behind
a presented sheet, whether SwiftUI keeps the Memory editor sheet presented across every Duo orientation/angle
handoff, and exact Pro Max Simulator window sizes on the Mac's Xcode 27.3 runtime.
