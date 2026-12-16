import XCTest
@testable import LayoutCore

final class IPadLayoutTests: XCTestCase {
    private let portraits = [TFWindowSize(width: 1032, height: 1376), TFWindowSize(width: 1024, height: 1366)]

    private func input(_ window: TFWindowSize, bottom: Double = 20, horizontalInset: Double = 0,
                       largeText: Bool = false) -> TFLayoutPlan.Input {
        let insets = TFInsets(top: 88, leading: horizontalInset, bottom: bottom, trailing: horizontalInset)
        return .init(kind: TFLayoutResolver.resolve(window: window),
                     room: .init(width: window.width - insets.leading - insets.trailing,
                                 height: window.height - insets.top - insets.bottom),
                     insets: insets, window: window, largeText: largeText)
    }

    func testSmallerIPadsKeepTheirTranscriptWidthInLandscape() {
        let sizes = [TFWindowSize(width: 768, height: 1024), .init(width: 810, height: 1080),
                     .init(width: 820, height: 1180), .init(width: 834, height: 1112),
                     .init(width: 834, height: 1194), .init(width: 834, height: 1210)]
        for size in sizes {
            for largeText in [false, true] {
                let tall = input(size, largeText: largeText)
                let wide = input(.init(width: size.height, height: size.width), horizontalInset: 24,
                                 largeText: largeText)
                XCTAssertTrue(tall.isWorkspace)
                XCTAssertTrue(wide.isWorkspace)
                let tallMetrics = TFLayoutMetrics.forLayout(tall.kind, workspace: tall.isWorkspace)
                let wideMetrics = TFLayoutMetrics.forLayout(wide.kind, workspace: wide.isWorkspace)
                XCTAssertEqual(tallMetrics, wideMetrics)
                for make in [TFLayoutPlan.make, TFLayoutPlan.assistant] {
                    let portrait = make(tall) { _, _ in 64 }
                    let landscape = make(wide) { _, _ in 64 }
                    XCTAssertEqual(tallMetrics.textWidth(in: portrait.conversation.width),
                                   wideMetrics.textWidth(in: landscape.conversation.width),
                                   "\(size.width) × \(size.height), accessibility text: \(largeText)")
                    XCTAssertGreaterThanOrEqual(landscape.side.width, 240)
                }
            }
        }
    }

    func testBothThirteenInchSizesUsePortraitShelfAndLandscapeRail() {
        for portrait in portraits {
            let tall = input(portrait)
            let wide = input(.init(width: portrait.height, height: portrait.width))
            XCTAssertEqual(tall.kind, .portrait)
            XCTAssertEqual(wide.kind, .landscape)
            for assistant in [false, true] {
                let make = assistant ? TFLayoutPlan.assistant : TFLayoutPlan.make
                let desk = make(tall) { region, _ in region == .composer ? 64 : 80 }
                let rail = make(wide) { region, _ in region == .composer ? 64 : 80 }
                XCTAssertTrue(tall.isWorkspace)
                XCTAssertFalse(tall.assistantUsesTabs)
                XCTAssertEqual(desk.status.y, 0)
                XCTAssertEqual(desk.conversation.y, desk.status.maxY)
                XCTAssertEqual(desk.composer.maxY, desk.divider.y)
                XCTAssertEqual(desk.side.y, desk.divider.maxY)
                XCTAssertGreaterThanOrEqual(desk.side.height, 240)
                XCTAssertEqual(rail.side.x, rail.divider.maxX)
                XCTAssertGreaterThan(rail.conversation.width, rail.side.width)
                XCTAssertEqual(rail.composer.width, rail.conversation.width)
                // Rotation does not change line breaks on either 13-inch iPad.
                let tallMetrics = TFLayoutMetrics.forLayout(tall.kind, workspace: tall.isWorkspace)
                let wideMetrics = TFLayoutMetrics.forLayout(wide.kind, workspace: wide.isWorkspace)
                XCTAssertEqual(tallMetrics, wideMetrics)
                XCTAssertEqual(tallMetrics.textWidth(in: desk.conversation.width),
                               wideMetrics.textWidth(in: rail.conversation.width))
            }
        }
    }

    func testDuoDimensionsKeepTheirOriginalArrangements() {
        for (window, expected) in [(TFWindowSize(width: 466, height: 678), TFLayoutKind.compact),
                                   (.init(width: 951, height: 669), .landscape),
                                   (.init(width: 669, height: 951), .portrait)] {
            let value = input(window)
            XCTAssertEqual(value.kind, expected)
            XCTAssertFalse(value.isWorkspace)
            XCTAssertEqual(value.assistantUsesTabs, expected != .landscape)
            let plan = TFLayoutPlan.make(value) { _, _ in 60 }
            if expected == .landscape {
                XCTAssertEqual(plan.conversation.y, 0)
                XCTAssertTrue(plan.status.isEmpty)
                XCTAssertEqual(plan.side.width, 324)
            } else {
                XCTAssertTrue(plan.side.isEmpty)
            }
        }
    }

    func testResizingUsesTheLiveWindowEvenWhileTyping() {
        var tracker = TFLayoutTracker()
        for (window, expected) in [(TFWindowSize(width: 1032, height: 1376), TFLayoutKind.portrait),
                                   (.init(width: 1032, height: 780), .landscape),
                                   (.init(width: 1032, height: 1376), .portrait),
                                   (.init(width: 320, height: 1000), .compact),
                                   (.init(width: 1376, height: 1032), .landscape)] {
            let choice = tracker.choose(window: window, posture: nil, isTyping: true, windowIsAuthoritative: true)
            XCTAssertEqual(choice.window, window)
            XCTAssertEqual(choice.kind, expected)
            tracker.settle(choice)
        }
    }

    func testNarrowWindowsReturnToTabsWithoutDeviceChecks() {
        for size in [TFWindowSize(width: 320, height: 1376), .init(width: 507, height: 1032),
                     .init(width: 744, height: 1032)] {
            let value = input(size)
            XCTAssertFalse(value.isWorkspace)
            XCTAssertTrue(value.assistantUsesTabs)
        }
    }

    func testKeyboardDoesNotChangeTheWorkspaceOrCoverItsComposer() {
        for portrait in portraits {
            for window in [portrait, .init(width: portrait.height, height: portrait.width)] {
                for bottom in [20.0, 360, 480, 660] {
                    let value = input(window, bottom: bottom)
                    XCTAssertTrue(value.isWorkspace)
                    let plan = TFLayoutPlan.assistant(value) { region, _ in region == .composer ? 160 : 80 }
                    XCTAssertEqual(plan.composer.height, 160)
                    XCTAssertLessThanOrEqual(plan.composer.maxY, value.room.height)
                    XCTAssertGreaterThanOrEqual(plan.conversation.height, TFLayoutPlan.leastConversation)
                }
            }
        }
    }

    func testWorkspaceGeometryFitsThroughContinuousResizeAndLargeText() {
        for width in stride(from: 760.0, through: 1400, by: 37) {
            for height in stride(from: 760.0, through: 1400, by: 53) {
                for bottom in [20.0, 400, 600] {
                    for assistant in [false, true] {
                        let value = input(.init(width: width, height: height), bottom: bottom, largeText: true)
                        let make = assistant ? TFLayoutPlan.assistant : TFLayoutPlan.make
                        let plan = make(value) { region, _ in region == .composer ? 180 : 140 }
                        for region in TFRegion.allCases {
                            let rect = plan[region]
                            XCTAssertGreaterThanOrEqual(rect.width, 0)
                            XCTAssertGreaterThanOrEqual(rect.height, 0)
                            XCTAssertGreaterThanOrEqual(rect.x, 0)
                            XCTAssertGreaterThanOrEqual(rect.y, 0)
                            XCTAssertLessThanOrEqual(rect.maxX, value.room.width + 0.01)
                            XCTAssertLessThanOrEqual(rect.maxY, value.room.height + 0.01)
                            for other in TFRegion.allCases where other != region {
                                let rhs = plan[other]
                                let overlap = !rect.isEmpty && !rhs.isEmpty
                                    && rect.x < rhs.maxX - 0.01 && rhs.x < rect.maxX - 0.01
                                    && rect.y < rhs.maxY - 0.01 && rhs.y < rect.maxY - 0.01
                                XCTAssertFalse(overlap, "\(region) overlaps \(other) at \(width) × \(height)")
                            }
                        }
                    }
                }
            }
        }
    }
}
