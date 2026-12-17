import XCTest

/// Exercises the real SwiftUI states with fixed snapshots and no engine or transfer.
final class TensorFoldStateTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEmptyChatShowsStarterPrompts() throws {
        let app = launchDemoApp(arguments: ["-tfUIDemoScreen", "empty"])
        try ensure(app.staticTexts["Start a conversation"].waitForExistence(timeout: TFUI.patience), "no empty-chat heading")
        try ensure(app.buttons["Explain why the sky is blue in 3 simple sentences."].exists, "no starter prompt")
        try requireHittable(element("tf.composer", in: app), "composer")
        attachScreenshot("state-empty-chat")
    }

    @MainActor
    func testTransferAndStallKeepProgressAndRecoveryVisible() throws {
        for scenario in ["downloading", "stalled"] {
            let app = launchDemoApp(arguments: ["-tfUIDemoScreen", scenario])
            let progress = element("tf.download.progress", in: app)
            try ensure(progress.waitForExistence(timeout: TFUI.patience), "\(scenario): no download progress")
            try ensure(stringValue(of: progress)?.hasPrefix("38 percent.") == true,
                       "\(scenario): progress reads \(stringValue(of: progress) ?? "nothing")")
            let heading = scenario == "downloading" ? "Downloading" : "Waiting for data"
            try ensure(app.staticTexts[heading].exists, "\(scenario): no \"\(heading)\" heading")
            try requireHittable(app.buttons["Pause"], "\(scenario): Pause")
            attachScreenshot("state-\(scenario)")

            try tapWhenReady(app.buttons["Download Options"], "\(scenario): Download Options")
            let cancel = app.buttons["Cancel download"]
            try ensure(cancel.waitForExistence(timeout: TFUI.patience), "\(scenario): no Cancel download")
            try ensure(app.staticTexts[heading].exists, "\(scenario): heading gone with the options open")
            try ensure(element("tf.download.progress", in: app).exists, "\(scenario): progress gone with the options open")
            attachScreenshot("state-\(scenario)-options")
            app.terminate()
        }
    }
}
