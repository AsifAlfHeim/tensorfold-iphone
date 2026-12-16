import XCTest
@testable import LayoutCore

/// The portrait workspace already gives part of its height to the companion shelf. The avatar must not take
/// a second slice out of the transcript once a window crosses into it.
final class AvatarThresholdTests: XCTestCase {
    private func input(_ width: Double, _ height: Double, bottom: Double = 20) -> TFLayoutPlan.Input {
        let window = TFWindowSize(width: width, height: height)
        let insets = TFInsets(top: 88, bottom: bottom)
        return .init(kind: TFLayoutResolver.resolve(window: window),
                     room: .init(width: width, height: height - insets.top - insets.bottom),
                     insets: insets, window: window)
    }

    private let measure: (TFRegion, Double) -> Double = { region, _ in region == .composer ? 64 : 52 }

    func testPortraitWorkspaceAvatarLeavesTheTranscriptFrameAlone() {
        for width in [760.0, 761, 780, 834, 900] {
            for height in [width * 1.1, width * 1.25, 1194, 1376] {
                for bottom in [20.0, 360, 480] {
                    let value = input(width, height, bottom: bottom)
                    XCTAssertEqual(value.kind, .portrait)
                    XCTAssertTrue(value.isWorkspace)
                    XCTAssertEqual(TFLayoutPlan.avatar(value, height: measure).conversation,
                                   TFLayoutPlan.assistant(value, height: measure).conversation,
                                   "\(width) × \(height), bottom \(bottom)")
                }
            }
        }
    }

    func testCrossingTheWorkspaceThresholdDoesNotCollapseTheTranscript() {
        for height in [850.0, 900, 1032] {
            let below = TFLayoutPlan.avatar(input(759, height), height: measure).conversation
            let above = TFLayoutPlan.avatar(input(760, height), height: measure).conversation
            XCTAssertGreaterThanOrEqual(above.height, below.height * 0.75, "height \(height)")
        }
    }
}
