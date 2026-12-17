import XCTest

final class TensorFoldPhoneOrientationTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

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
        restoreUprightAfterTest()
        let app = try launchReadyDemoApp()
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: TFUI.settle)

        try requireReadout("tf.hinge", in: app, is: "none", layout)
        try requireReadout("tf.layout", in: app, is: layout, layout)
        let size = try requireWindowFrame(app, layout).size
        try checkMoreThan(min(size.width, size.height), 0, "\(layout): window \(size)")
        try checkEqual(size.width > size.height, orientation.isLandscape, "\(layout): window \(size)")
        try ensure(element("tf.conversation", in: app).exists, "\(layout): no conversation")
        try requireHittable(element("tf.composer", in: app), "\(layout): composer")
        attachScreenshot("phone-\(layout)")
    }
}
