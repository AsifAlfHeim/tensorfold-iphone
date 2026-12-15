import XCTest

final class TensorFoldPhoneOrientationTests: XCTestCase {
    @MainActor func testPortrait() throws {
        try check(.portrait, layout: "portrait")
    }

    @MainActor func testLandscape() throws {
        try check(.landscapeLeft, layout: "landscape")
    }

    @MainActor
    private func check(_ orientation: UIDeviceOrientation, layout: String) throws {
        if #available(iOS 27.3, *), XCUIDevice.shared.hinge != nil {
            throw XCTSkip("The Duo posture matrix covers this device.")
        }
        let app = launchDemoApp()
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: TFUI.patience))
        assertReadout("tf.hinge", in: app, is: "none", layout)
        assertReadout("tf.layout", in: app, is: layout, layout)
        let size = window.frame.size
        XCTAssertGreaterThan(min(size.width, size.height), 0)
        XCTAssertEqual(size.width > size.height, orientation.isLandscape, "\(layout): window \(size)")
        XCTAssertTrue(element("tf.conversation", in: app).exists)
        XCTAssertTrue(element("tf.composer", in: app).isHittable)
        attachScreenshot("phone-\(layout)", of: app)
    }
}
