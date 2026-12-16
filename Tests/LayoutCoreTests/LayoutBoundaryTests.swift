import XCTest
@testable import LayoutCore

/// Exact threshold values and half-point sizes around compact, portrait, landscape and tabletop, iPad Split View
/// widths, and the avatar layout thresholds. These tests pin the current `<=` / `<` / `>=` choices at each edge.
final class LayoutBoundaryTests: XCTestCase {
    private let measure: (TFRegion, Double) -> Double = { region, _ in region == .composer ? 60 : 40 }

    private func resolve(_ width: Double, _ height: Double, _ posture: TFHingePosture? = nil,
                         previous: TFLayoutKind? = nil) -> TFLayoutKind {
        TFLayoutResolver.resolve(window: TFWindowSize(width: width, height: height),
                                 posture: posture, previous: previous)
    }

    private func columnInput(_ kind: TFLayoutKind, width: Double, height: Double) -> TFLayoutPlan.Input {
        let window = TFWindowSize(width: width, height: height)
        return TFLayoutPlan.Input(kind: kind, room: window, insets: .zero, window: window)
    }

    private func workspaceInput(width: Double, roomHeight: Double, largeText: Bool = false) -> TFLayoutPlan.Input {
        let window = TFWindowSize(width: width, height: 1376)
        let insets = TFInsets(top: 88, bottom: 1376 - roomHeight - 88)
        return TFLayoutPlan.Input(kind: .portrait, room: TFWindowSize(width: width, height: roomHeight),
                                  insets: insets, window: window, largeText: largeText)
    }

    private func tabletopInput(width: Double, height: Double) -> TFLayoutPlan.Input {
        let window = TFWindowSize(width: width, height: height)
        return TFLayoutPlan.Input(kind: .tabletop, room: window, insets: .zero, window: window,
                                  posture: .halfOpen)
    }

    // MARK: Resolver thresholds

    func testCompactLongSideExactBoundaryAndHalfPoints() {
        XCTAssertEqual(resolve(500, 739.9), .compact)
        XCTAssertEqual(resolve(500, 739.5), .compact)
        XCTAssertEqual(resolve(500, 740), .portrait)       // long side must be strictly shorter than 740
        XCTAssertEqual(resolve(500, 740.5), .portrait)
        XCTAssertEqual(resolve(739.5, 500), .compact)
        XCTAssertEqual(resolve(740, 500), .landscape)      // maxSide == 740, width > height
        XCTAssertEqual(resolve(740, 740), .portrait)       // square is portrait, not compact
        XCTAssertEqual(resolve(739.5, 739.5), .compact)
        // Duo inner display sits clear of the threshold, half a point below it does not.
        XCTAssertEqual(resolve(669, 739.5), .compact)
        XCTAssertEqual(resolve(669, 740), .portrait)
        XCTAssertEqual(resolve(669.5, 740), .portrait)
    }

    func testCompactWidthExactBoundaryAndHalfPoints() {
        XCTAssertEqual(resolve(343.5, 1024), .compact)
        // The code uses `width <= compactWidth`, so exactly 344 is compact despite the doc comment saying "narrower".
        XCTAssertEqual(resolve(344, 1024), .compact)
        XCTAssertEqual(resolve(344.5, 1024), .portrait)
        XCTAssertEqual(resolve(344, 740), .compact)
        XCTAssertEqual(resolve(344.5, 740), .portrait)
        XCTAssertEqual(resolve(344, 739.5), .compact)
        XCTAssertEqual(resolve(344.5, 739.5), .compact)    // long-side rule still applies
        XCTAssertEqual(resolve(344.5, 344.5), .compact)
    }

    func testClosedShortSideExactBoundaryAndHalfPoints() {
        XCTAssertEqual(resolve(800, 599.5, .closed), .compact)
        XCTAssertEqual(resolve(800, 600, .closed), .landscape)   // 600 is not strictly shorter
        XCTAssertEqual(resolve(800, 600.5, .closed), .landscape)
        XCTAssertEqual(resolve(599.5, 800, .closed), .compact)
        XCTAssertEqual(resolve(600, 800, .closed), .portrait)
        XCTAssertEqual(resolve(600.5, 800, .closed), .portrait)
        // Only a closed hinge applies the rule; the same outer-display-sized window stays landscape when open.
        XCTAssertEqual(resolve(800, 599.5), .landscape)
        XCTAssertEqual(resolve(800, 599.5, .closed, previous: .landscape), .compact)
    }

    func testSizeSlackBoundariesAroundCompactWithCompactPrevious() {
        // previous == .compact widens the compact region by sizeSlack (24): long side < 764, width <= 368.
        XCTAssertEqual(resolve(500, 763.5, previous: .compact), .compact)
        XCTAssertEqual(resolve(500, 764, previous: .compact), .portrait)
        XCTAssertEqual(resolve(500, 764.5, previous: .compact), .portrait)
        XCTAssertEqual(resolve(367.5, 1024, previous: .compact), .compact)
        XCTAssertEqual(resolve(368, 1024, previous: .compact), .compact)
        XCTAssertEqual(resolve(368.5, 1024, previous: .compact), .portrait)
    }

    func testSizeSlackBoundariesAroundCompactWithNonCompactPrevious() {
        // previous non-compact narrows the compact region by 24: long side < 716, width <= 320.
        XCTAssertEqual(resolve(500, 715.5, previous: .portrait), .compact)
        XCTAssertEqual(resolve(500, 716, previous: .portrait), .portrait)
        XCTAssertEqual(resolve(500, 716.5, previous: .portrait), .portrait)
        XCTAssertEqual(resolve(319.5, 1024, previous: .portrait), .compact)
        XCTAssertEqual(resolve(320, 1024, previous: .portrait), .compact)
        XCTAssertEqual(resolve(320.5, 1024, previous: .portrait), .portrait)
        // Landscape previous uses the same compact slack; a tall 500-wide window is not wide, so it becomes portrait.
        XCTAssertEqual(resolve(500, 715.5, previous: .landscape), .compact)
        XCTAssertEqual(resolve(500, 716, previous: .landscape), .portrait)
        XCTAssertEqual(resolve(368.5, 1024, previous: .landscape), .portrait)
        // Tabletop previous also uses the negative slack.
        XCTAssertEqual(resolve(500, 715.5, .halfOpen, previous: .tabletop), .compact)
        XCTAssertEqual(resolve(320.5, 1024, previous: .tabletop), .portrait)
    }

    func testSquareBoundaryWithoutPrevious() {
        XCTAssertEqual(resolve(800, 800.5), .portrait)
        XCTAssertEqual(resolve(800, 800), .portrait)       // strict >, so square is not landscape
        XCTAssertEqual(resolve(800, 799.5), .landscape)
        XCTAssertEqual(resolve(799.5, 800), .portrait)
        XCTAssertEqual(resolve(800, 800, .halfOpen), .tabletop)
        XCTAssertEqual(resolve(800, 800.5, .halfOpen), .tabletop)
        XCTAssertEqual(resolve(800.5, 800, .halfOpen), .landscape)
        // previous .compact gets the same unbiased square rule.
        XCTAssertEqual(resolve(800, 800, previous: .compact), .portrait)
        XCTAssertEqual(resolve(800.5, 800, previous: .compact), .landscape)
    }

    func testSquareSlackWithLandscapePrevious() {
        // previous == .landscape bias is 1 - 0.06 = 0.94: landscape while width > height * 0.94.
        XCTAssertEqual(resolve(939.5, 1000, previous: .landscape), .portrait)
        XCTAssertEqual(resolve(940, 1000, previous: .landscape), .portrait)   // 940 > 940.0 is false
        XCTAssertEqual(resolve(940.5, 1000, previous: .landscape), .landscape)
        XCTAssertEqual(resolve(939.5, 1000, .halfOpen, previous: .landscape), .tabletop)
        XCTAssertEqual(resolve(940, 1000, .halfOpen, previous: .landscape), .tabletop)
        XCTAssertEqual(resolve(940.5, 1000, .halfOpen, previous: .landscape), .landscape)
    }

    func testSquareSlackWithPortraitAndTabletopPrevious() {
        // previous portrait/tabletop bias is 1 + 0.06 = 1.06: landscape while width > height * 1.06.
        XCTAssertEqual(resolve(847.5, 800, previous: .portrait), .portrait)
        XCTAssertEqual(resolve(848, 800, previous: .portrait), .portrait)     // 848 > 848.0 is false
        XCTAssertEqual(resolve(848.5, 800, previous: .portrait), .landscape)
        XCTAssertEqual(resolve(847.5, 800, .halfOpen, previous: .tabletop), .tabletop)
        XCTAssertEqual(resolve(848, 800, .halfOpen, previous: .tabletop), .tabletop)
        XCTAssertEqual(resolve(848.5, 800, .halfOpen, previous: .tabletop), .landscape)
        // A portrait previous with a half-open hinge still yields tabletop, not portrait.
        XCTAssertEqual(resolve(800, 800, .halfOpen, previous: .portrait), .tabletop)
    }

    func testDuoPriorityWindowsAndHalfPointsStayInTheirLayoutClass() {
        XCTAssertEqual(resolve(466, 678), .compact)
        XCTAssertEqual(resolve(466.5, 678.5), .compact)
        XCTAssertEqual(resolve(950.5, 669), .landscape)
        XCTAssertEqual(resolve(951, 669, .halfOpen), .landscape)
        XCTAssertEqual(resolve(951.5, 669, .halfOpen), .landscape)
        XCTAssertEqual(resolve(669, 950.5), .portrait)
        XCTAssertEqual(resolve(669, 951), .portrait)
        XCTAssertEqual(resolve(669, 951.5), .portrait)
        XCTAssertEqual(resolve(669, 950.5, .halfOpen), .tabletop)
        XCTAssertEqual(resolve(669, 951, .halfOpen), .tabletop)
        XCTAssertEqual(resolve(669.5, 951, .halfOpen), .tabletop)
        XCTAssertEqual(resolve(951, 669.5, .halfOpen), .landscape)
    }

    // MARK: iPad Split View widths

    func testIPadSplitWidthsClassifyAcrossCompactAndPortrait() {
        for screenWidth in [1024.0, 1032.0, 1366.0] {
            let quarter = screenWidth / 4
            let third = screenWidth / 3
            let half = screenWidth / 2
            let twoThirds = screenWidth * 2 / 3
            let threeQuarters = screenWidth * 3 / 4
            XCTAssertEqual(resolve(quarter, 1366), .compact, "\(screenWidth) / 4")
            XCTAssertEqual(resolve(third, 1366), third <= 344 ? .compact : .portrait, "\(screenWidth) / 3")
            XCTAssertEqual(resolve(half, 1366), .portrait, "\(screenWidth) / 2")
            XCTAssertEqual(resolve(twoThirds, 1366), .portrait, "\(screenWidth) * 2/3")
            XCTAssertEqual(resolve(threeQuarters, 1366), .portrait, "\(screenWidth) * 3/4")
        }
        // 1024/3 = 341.33 is compact; 1032/3 = 344 is exactly on compactWidth and stays compact.
        XCTAssertEqual(resolve(1024.0 / 3, 1366), .compact)
        XCTAssertEqual(resolve(1032.0 / 3, 1366), .compact)
        XCTAssertEqual(resolve(344, 1366), .compact)
        XCTAssertEqual(resolve(344.5, 1366), .portrait)
    }

    func testIPadSplitWidthsWorkspaceThresholdHalfPoints() {
        func input(_ width: Double, _ height: Double, inset: Double = 0) -> TFLayoutPlan.Input {
            let window = TFWindowSize(width: width, height: height)
            let insets = TFInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
            let room = TFWindowSize(width: width - insets.leading - insets.trailing, height: height)
            return .init(kind: TFLayoutResolver.resolve(window: window), room: room, insets: insets, window: window)
        }
        let below = input(759.5, 1366)
        XCTAssertEqual(below.kind, .portrait)
        XCTAssertFalse(below.isWorkspace)                  // window.minSide 759.5 < 760
        XCTAssertTrue(below.assistantUsesTabs)
        let exact = input(760, 1366)
        XCTAssertEqual(exact.kind, .portrait)
        XCTAssertTrue(exact.isWorkspace)                   // both sides exactly 760
        XCTAssertFalse(exact.assistantUsesTabs)
        XCTAssertTrue(input(760.5, 1366).isWorkspace)

        // Vertical size boundary: 1000 x 760 is workspace, 1000 x 759.5 is not.
        XCTAssertTrue(input(1000, 760).isWorkspace)
        XCTAssertFalse(input(1000, 759.5).isWorkspace)
        XCTAssertEqual(input(1000, 759.5).kind, .landscape)

        // Room width boundary after horizontal insets: 808 - 48 = 760 is workspace, 807.5 - 48 = 759.5 is not.
        XCTAssertTrue(input(808, 1366, inset: 24).isWorkspace)
        XCTAssertFalse(input(807.5, 1366, inset: 24).isWorkspace)
        XCTAssertEqual(input(807.5, 1366, inset: 24).kind, .portrait)

        // The window minimum side is checked too: room width 760 but window height 759.5 is not workspace.
        XCTAssertFalse(input(808, 759.5, inset: 24).isWorkspace)

        // Real split widths: half panes stay tabs; 2/3 of 1366 and 3/4 of 1024/1032 become workspaces.
        XCTAssertFalse(input(1024 / 2, 1366).isWorkspace)
        XCTAssertFalse(input(1032 / 2, 1366).isWorkspace)
        XCTAssertFalse(input(1366 / 2, 1366).isWorkspace)
        XCTAssertTrue(input(1366.0 * 2 / 3, 1366).isWorkspace)
        XCTAssertTrue(input(1024.0 * 3 / 4, 1366).isWorkspace)
        XCTAssertTrue(input(1032.0 * 3 / 4, 1366).isWorkspace)
        XCTAssertFalse(input(1032.0 * 2 / 3, 1366).isWorkspace)
    }

    // MARK: Plan thresholds

    func testLeastConversationBoundaryInColumn() {
        for kind in [TFLayoutKind.compact, .portrait] {
            // composer 60 + status 40 leaves 96.5 / 96 / 95.5 for the transcript.
            let below = TFLayoutPlan.make(columnInput(kind, width: 669, height: 195.5), height: measure)
            XCTAssertTrue(below.status.isEmpty, "\(kind)")
            XCTAssertEqual(below.conversation.height, 135.5, accuracy: 0.001, "\(kind)")
            XCTAssertEqual(below.composer.y, 135.5, accuracy: 0.001, "\(kind)")

            let exact = TFLayoutPlan.make(columnInput(kind, width: 669, height: 196), height: measure)
            XCTAssertEqual(exact.status.height, 40, "\(kind)")
            XCTAssertEqual(exact.conversation.height, 96, accuracy: 0.001, "\(kind)")
            XCTAssertEqual(exact.composer.y, 136, accuracy: 0.001, "\(kind)")

            let above = TFLayoutPlan.make(columnInput(kind, width: 669, height: 196.5), height: measure)
            XCTAssertEqual(above.status.height, 40, "\(kind)")
            XCTAssertEqual(above.conversation.height, 96.5, accuracy: 0.001, "\(kind)")
        }
    }

    func testLandscapeWorkspaceStatusBoundary() {
        let window = TFWindowSize(width: 1000, height: 800)
        func input(_ height: Double) -> TFLayoutPlan.Input {
            .init(kind: .landscape, room: TFWindowSize(width: 951, height: height), insets: .zero, window: window)
        }
        XCTAssertTrue(input(196).isWorkspace)
        // composer 60 + status 40 leaves exactly 96 for the transcript at room height 196.
        let below = TFLayoutPlan.make(input(195.5), height: measure)
        XCTAssertTrue(below.status.isEmpty)
        XCTAssertEqual(below.conversation.height, 135.5, accuracy: 0.001)
        let exact = TFLayoutPlan.make(input(196), height: measure)
        XCTAssertEqual(exact.status.height, 40)
        XCTAssertEqual(exact.conversation.height, 96, accuracy: 0.001)
        let above = TFLayoutPlan.make(input(196.5), height: measure)
        XCTAssertEqual(above.status.height, 40)
        XCTAssertEqual(above.conversation.height, 96.5, accuracy: 0.001)
    }

    func testWorkspaceShelvesRespectLeastControlsAtHalfPoints() {
        // shelf = min(preferred, 30% of room height, available); it is dropped when below leastControls (96).
        let below = TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 319.5), height: measure)
        XCTAssertTrue(below.side.isEmpty)
        XCTAssertTrue(below.divider.isEmpty)
        XCTAssertEqual(below.conversation.height, 219.5, accuracy: 0.001)

        let exact = TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 320), height: measure)
        XCTAssertEqual(exact.side.height, 96, accuracy: 0.001)
        XCTAssertEqual(exact.side.maxY, 320, accuracy: 0.001)
        XCTAssertEqual(exact.divider.height, 1, accuracy: 0.001)
        XCTAssertEqual(exact.divider.y, exact.side.y - 1, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.height, 123, accuracy: 0.001)

        let above = TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 320.5), height: measure)
        XCTAssertEqual(above.side.height, 96.15, accuracy: 0.001)
        XCTAssertEqual(above.conversation.height, 123.35, accuracy: 0.001)
    }

    func testWorkspaceShelfPreferredCapsAtHalfPoints() {
        // Standard shelf caps at 240 when room height reaches 800 (30% of 800).
        XCTAssertEqual(TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 799.5), height: measure)
                        .side.height, 239.85, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 800), height: measure)
                        .side.height, 240, accuracy: 0.001)
        // Accessibility text raises the cap to 280 at 933.33...
        XCTAssertEqual(TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 933, largeText: true), height: measure)
                        .side.height, 279.9, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.make(workspaceInput(width: 834, roomHeight: 933.5, largeText: true), height: measure)
                        .side.height, 280, accuracy: 0.001)
        // Assistant workspace raises the cap to 320 at 1066.67.
        XCTAssertEqual(TFLayoutPlan.avatar(workspaceInput(width: 834, roomHeight: 1066.5), height: measure)
                        .side.height, 319.95, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(workspaceInput(width: 834, roomHeight: 1067), height: measure)
                        .side.height, 320, accuracy: 0.001)
    }

    // MARK: Avatar thresholds

    func testPortraitWorkspaceAvatarWidthCapAtHalfPoints() {
        let below = TFLayoutPlan.avatar(workspaceInput(width: 874.5, roomHeight: 800), height: measure)
        XCTAssertEqual(below.avatar.width, 279, accuracy: 0.001)
        XCTAssertEqual(below.avatar.height, 240, accuracy: 0.001)
        XCTAssertEqual(below.side.x, 279, accuracy: 0.001)
        XCTAssertEqual(below.side.width, 595.5, accuracy: 0.001)
        XCTAssertEqual(below.avatar.maxX, below.side.x, accuracy: 0.001)

        let exact = TFLayoutPlan.avatar(workspaceInput(width: 875, roomHeight: 800), height: measure)
        XCTAssertEqual(exact.avatar.width, 280, accuracy: 0.001)
        XCTAssertEqual(exact.side.x, 280, accuracy: 0.001)
        XCTAssertEqual(exact.side.width, 595, accuracy: 0.001)

        let above = TFLayoutPlan.avatar(workspaceInput(width: 875.5, roomHeight: 800), height: measure)
        XCTAssertEqual(above.avatar.width, 280, accuracy: 0.001)
        XCTAssertEqual(above.side.width, 595.5, accuracy: 0.001)
    }

    func testCompactAvatarLeastAvatarBoundaryAtHalfPoints() {
        // Avatar stage = min(84, conversation.height - 96); carveTop needs stage >= leastAvatar (56).
        // In the compact tabs plan, conversation height is room height - 100 for room heights >= 100.
        let below = TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 251.5), height: measure)
        XCTAssertTrue(below.avatar.isEmpty)
        XCTAssertEqual(below.conversation.height, 151.5, accuracy: 0.001)
        XCTAssertEqual(below.conversation, TFLayoutPlan.assistant(columnInput(.compact, width: 466, height: 251.5),
                                                                  height: measure).conversation)

        let exact = TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 252), height: measure)
        XCTAssertEqual(exact.avatar.height, 56, accuracy: 0.001)
        XCTAssertEqual(exact.avatar.maxY, exact.conversation.y, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.height, 96, accuracy: 0.001)

        let above = TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 252.5), height: measure)
        XCTAssertEqual(above.avatar.height, 56.5, accuracy: 0.001)
        XCTAssertEqual(above.conversation.height, 96, accuracy: 0.001)
    }

    func testCompactAvatarCapAt84AtHalfPoints() {
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 279.5), height: measure)
                        .avatar.height, 83.5, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 280), height: measure)
                        .avatar.height, 84, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.compact, width: 466, height: 300), height: measure)
                        .avatar.height, 84, accuracy: 0.001)
    }

    func testPortraitAvatarLeastAvatarBoundaryAtHalfPoints() {
        // Non-workspace portrait stage = min(208, floor(conversation.height * 0.30), conversation.height - 96).
        // The 30% term first reaches 56 at conversation height 186.67.
        let below = TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 286.5), height: measure)
        XCTAssertTrue(below.avatar.isEmpty)                // floor(186.5 * 0.30) = 55
        XCTAssertEqual(below.conversation.height, 186.5, accuracy: 0.001)

        let exact = TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 287), height: measure)
        XCTAssertEqual(exact.avatar.height, 56, accuracy: 0.001)   // floor(187 * 0.30) = 56
        XCTAssertEqual(exact.avatar.maxY, exact.conversation.y, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.height, 131, accuracy: 0.001)

        let above = TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 287.5), height: measure)
        XCTAssertEqual(above.avatar.height, 56, accuracy: 0.001)   // floor(187.5 * 0.30) = 56
        XCTAssertEqual(above.conversation.height, 131.5, accuracy: 0.001)
    }

    func testPortraitAvatarCapAt208AtHalfPoints() {
        // floor(693 * 0.30) = 207, floor(693.5 * 0.30) = 208, then capped at 208.
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 793), height: measure)
                        .avatar.height, 207, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 793.5), height: measure)
                        .avatar.height, 208, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 900), height: measure)
                        .avatar.height, 208, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.portrait, width: 669, height: 900), height: measure)
                        .conversation.height, 592, accuracy: 0.001)
    }

    func testLandscapeAvatarLeastAvatarBoundaryAtHalfPoints() {
        // Landscape stage = min(320, side.height * 0.45) and is dropped below leastAvatar (56).
        // 56 / 0.45 = 124.44..., so 124 is too short and 124.5 just qualifies.
        let below = TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 124), height: measure)
        XCTAssertTrue(below.avatar.isEmpty)
        XCTAssertEqual(below.side.height, 124, accuracy: 0.001)
        XCTAssertEqual(below.side, TFLayoutPlan.assistant(columnInput(.landscape, width: 951, height: 124),
                                                          height: measure).side)

        let above = TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 124.5), height: measure)
        XCTAssertEqual(above.avatar.height, 56.025, accuracy: 0.0010)
        XCTAssertEqual(above.avatar.maxY, above.side.y, accuracy: 0.001)
        XCTAssertEqual(above.side.height, 124.5 - 56.025, accuracy: 0.0010)

        let justBelow = TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 124.4), height: measure)
        XCTAssertTrue(justBelow.avatar.isEmpty)
    }

    func testLandscapeAvatarCapAt320AtHalfPoints() {
        // 320 / 0.45 = 711.11...
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 711), height: measure)
                        .avatar.height, 319.95, accuracy: 0.001)
        XCTAssertEqual(TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 711.5), height: measure)
                        .avatar.height, 320, accuracy: 0.001)
        let capped = TFLayoutPlan.avatar(columnInput(.landscape, width: 951, height: 711.5), height: measure)
        XCTAssertEqual(capped.side.height, 711.5 - 320, accuracy: 0.001)
    }

    func testTabletopAvatarWidthThresholdAtHalfPoints() {
        // The tabletop avatar appears only when conversation.width >= leastTabletopAvatarRoom (480).
        let below = TFLayoutPlan.avatar(tabletopInput(width: 479.5, height: 951), height: measure)
        XCTAssertTrue(below.avatar.isEmpty)
        XCTAssertEqual(below.conversation.x, 0)
        XCTAssertEqual(below.conversation.width, 479.5, accuracy: 0.001)
        XCTAssertEqual(below.conversation, TFLayoutPlan.assistant(tabletopInput(width: 479.5, height: 951),
                                                                  height: measure).conversation)

        let exact = TFLayoutPlan.avatar(tabletopInput(width: 480, height: 951), height: measure)
        XCTAssertEqual(exact.avatar.x, 0)
        XCTAssertEqual(exact.avatar.width, 144, accuracy: 0.001)       // min(300, 480 * 0.30)
        XCTAssertEqual(exact.avatar.height, 463.5, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.x, 144, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.width, 336, accuracy: 0.001)
        XCTAssertEqual(exact.avatar.maxX, exact.conversation.x, accuracy: 0.001)

        let above = TFLayoutPlan.avatar(tabletopInput(width: 480.5, height: 951), height: measure)
        XCTAssertEqual(above.avatar.width, 144.15, accuracy: 0.001)
        XCTAssertEqual(above.conversation.x, 144.15, accuracy: 0.001)
        XCTAssertEqual(above.conversation.width, 336.35, accuracy: 0.001)
    }

    func testTabletopAvatarCapAt300AtHalfPoints() {
        // 300 / 0.30 = 1000.
        let below = TFLayoutPlan.avatar(tabletopInput(width: 999.5, height: 951), height: measure)
        XCTAssertEqual(below.avatar.width, 299.85, accuracy: 0.001)
        XCTAssertEqual(below.conversation.x, 299.85, accuracy: 0.001)
        XCTAssertEqual(below.conversation.width, 699.65, accuracy: 0.001)

        let exact = TFLayoutPlan.avatar(tabletopInput(width: 1000, height: 951), height: measure)
        XCTAssertEqual(exact.avatar.width, 300, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.x, 300, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.width, 700, accuracy: 0.001)

        let above = TFLayoutPlan.avatar(tabletopInput(width: 1000.5, height: 951), height: measure)
        XCTAssertEqual(above.avatar.width, 300, accuracy: 0.001)
        XCTAssertEqual(above.conversation.width, 700.5, accuracy: 0.001)
    }

    func testTabletopAvatarHeightThresholdAtHalfPoints() {
        // conversation.height = min(stageEnd, composerTop); the avatar itself needs height >= leastAvatar (56).
        // At room height 135.5 the stage ends at 55.75; at 136 it is exactly 56.
        let below = TFLayoutPlan.avatar(tabletopInput(width: 669, height: 135.5), height: measure)
        XCTAssertEqual(below.conversation.height, 55.75, accuracy: 0.001)
        XCTAssertTrue(below.avatar.isEmpty)
        // A window too short to ever show the character gives up no column to it.
        XCTAssertEqual(below.conversation.x, 0, accuracy: 0.001)
        XCTAssertEqual(below.conversation.width, 669, accuracy: 0.001)
        XCTAssertEqual(below.conversation, TFLayoutPlan.assistant(tabletopInput(width: 669, height: 135.5),
                                                                  height: measure).conversation)

        let exact = TFLayoutPlan.avatar(tabletopInput(width: 669, height: 136), height: measure)
        XCTAssertEqual(exact.avatar.height, 56, accuracy: 0.001)
        XCTAssertEqual(exact.avatar.width, 200.7, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.height, 56, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.x, 200.7, accuracy: 0.001)
        XCTAssertEqual(exact.conversation.width, 468.3, accuracy: 0.001)
    }

    func testTabletopAvatarColumnStaysWhenOnlyTheKeyboardMakesTheStageTooShort() {
        // Same window, room cut down by a keyboard: the character goes, the line breaks don't move.
        let window = TFWindowSize(width: 669, height: 951)
        func input(room: Double) -> TFLayoutPlan.Input {
            TFLayoutPlan.Input(kind: .tabletop, room: .init(width: 669, height: room),
                               insets: .init(top: 88, bottom: 863 - room), window: window, posture: .halfOpen)
        }
        let open = TFLayoutPlan.avatar(input(room: 842), height: measure)
        let squeezed = TFLayoutPlan.avatar(input(room: 110), height: measure)
        XCTAssertFalse(open.avatar.isEmpty)
        XCTAssertTrue(squeezed.avatar.isEmpty)
        XCTAssertLessThan(squeezed.conversation.height, TFLayoutPlan.leastAvatar)
        XCTAssertEqual(squeezed.conversation.x, open.conversation.x, accuracy: 0.001)
        XCTAssertEqual(squeezed.conversation.width, open.conversation.width, accuracy: 0.001)
    }

    func testTabletopDividerAndSideLeastControlsBoundaries() {
        // Divider requires composerTop >= deckTop, which holds from room height 144.
        let dividerBelow = TFLayoutPlan.make(tabletopInput(width: 669, height: 143.5), height: measure)
        XCTAssertTrue(dividerBelow.divider.isEmpty)
        XCTAssertEqual(dividerBelow.conversation.height, 59.75, accuracy: 0.001)
        let dividerExact = TFLayoutPlan.make(tabletopInput(width: 669, height: 144), height: measure)
        XCTAssertEqual(dividerExact.divider.y, 60, accuracy: 0.001)
        XCTAssertEqual(dividerExact.divider.height, 24, accuracy: 0.001)

        // Side panel needs at least leastControls (96) below the composer: 96 appears at room height 336.
        let sideBelow = TFLayoutPlan.make(tabletopInput(width: 669, height: 335.5), height: measure)
        XCTAssertTrue(sideBelow.side.isEmpty)
        XCTAssertEqual(sideBelow.composer.maxY, 239.75, accuracy: 0.001)
        XCTAssertEqual(sideBelow.divider.height, 24, accuracy: 0.001)
        let sideExact = TFLayoutPlan.make(tabletopInput(width: 669, height: 336), height: measure)
        XCTAssertEqual(sideExact.side.y, 240, accuracy: 0.001)
        XCTAssertEqual(sideExact.side.height, 96, accuracy: 0.001)
        XCTAssertEqual(sideExact.side.maxY, 336, accuracy: 0.001)
    }

    func testAvatarPresentationUprightHeightBoundaryAtHalfPoints() {
        for kind in TFLayoutKind.allCases {
            for workspace in [false, true] {
                XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: workspace, height: 187.5), .strip,
                               "\(kind) workspace \(workspace)")
                XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: workspace, height: 187.999), .strip,
                               "\(kind) workspace \(workspace)")
            }
        }
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .portrait, workspace: false, height: 188), .stage)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .portrait, workspace: true, height: 188), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .landscape, workspace: false, height: 188), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .landscape, workspace: true, height: 188), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .tabletop, workspace: false, height: 188), .standing)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .tabletop, workspace: true, height: 188), .standing)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .portrait, workspace: false, height: 188.5), .stage)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .portrait, workspace: true, height: 188.5), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .landscape, workspace: false, height: 188.5), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .tabletop, workspace: false, height: 188.5), .standing)
        // Compact is always a strip, however tall.
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .compact, workspace: false, height: 500), .strip)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .compact, workspace: true, height: 500), .strip)
    }
}
