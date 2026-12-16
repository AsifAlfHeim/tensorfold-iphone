import XCTest

/// Exercises the real SwiftUI states with fixed snapshots and no engine or transfer.
final class TensorFoldStateTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEmptyChatShowsStarterPrompts() {
        let app = launchDemoApp(arguments: ["-tfUIDemoScreen", "empty"])
        XCTAssertTrue(app.staticTexts["Start a conversation"].waitForExistence(timeout: TFUI.patience))
        XCTAssertTrue(app.buttons["Explain why the sky is blue in 3 simple sentences."].exists)
        XCTAssertTrue(waitUntilHittable(element("tf.composer", in: app)))
        attachScreenshot("state-empty-chat")
    }

    @MainActor
    func testTransferAndStallKeepProgressAndRecoveryVisible() {
        for scenario in ["downloading", "stalled"] {
            let app = launchDemoApp(arguments: ["-tfUIDemoScreen", scenario])
            let progress = element("tf.download.progress", in: app)
            XCTAssertTrue(progress.waitForExistence(timeout: TFUI.patience))
            XCTAssertTrue((progress.value as? String)?.hasPrefix("38 percent.") == true)
            let heading = scenario == "downloading" ? "Downloading" : "Waiting for data"
            XCTAssertTrue(app.staticTexts[heading].exists)
            XCTAssertTrue(app.buttons["Pause"].isHittable)
            attachScreenshot("state-\(scenario)")

            app.buttons["Download Options"].tap()
            let cancel = app.buttons["Cancel download"]
            XCTAssertTrue(cancel.waitForExistence(timeout: TFUI.patience))
            XCTAssertTrue(app.staticTexts[heading].exists)
            XCTAssertTrue(element("tf.download.progress", in: app).exists)
            attachScreenshot("state-\(scenario)-options")
            app.terminate()
        }
    }
}
