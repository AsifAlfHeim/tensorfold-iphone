import XCTest
@testable import LayoutCore

/// Which layout a window routes Assistant and Memory to: tabs, the workspace shelf, the landscape rail or the
/// tabletop deck. Also the avatar presentation thresholds that depend on the same routed regions.
final class AssistantRoutingTests: XCTestCase {
    private let insets = TFInsets(top: 88, leading: 0, bottom: 21, trailing: 0)

    private func input(_ window: TFWindowSize, posture: TFHingePosture? = nil,
                       largeText: Bool = false) -> TFLayoutPlan.Input {
        let room = TFWindowSize(width: window.width - insets.leading - insets.trailing,
                                height: window.height - insets.top - insets.bottom)
        return .init(kind: TFLayoutResolver.resolve(window: window, posture: posture),
                     room: room, insets: insets, window: window, posture: posture, largeText: largeText)
    }

    private let measure: (TFRegion, Double) -> Double = { region, _ in region == .composer ? 64 : 48 }

    func testAssistantUsesTabsOnlyOnCompactAndNonWorkspacePortrait() {
        let compact = input(.init(width: 466, height: 678))
        XCTAssertEqual(compact.kind, .compact)
        XCTAssertFalse(compact.isWorkspace)
        XCTAssertTrue(compact.assistantUsesTabs)

        let portrait = input(.init(width: 669, height: 951))
        XCTAssertEqual(portrait.kind, .portrait)
        XCTAssertFalse(portrait.isWorkspace)
        XCTAssertTrue(portrait.assistantUsesTabs)

        let iPadPortrait = input(.init(width: 1032, height: 1376))
        XCTAssertEqual(iPadPortrait.kind, .portrait)
        XCTAssertTrue(iPadPortrait.isWorkspace)
        XCTAssertFalse(iPadPortrait.assistantUsesTabs)

        let landscape = input(.init(width: 951, height: 669))
        XCTAssertEqual(landscape.kind, .landscape)
        XCTAssertFalse(landscape.assistantUsesTabs)

        let tabletop = input(.init(width: 669, height: 951), posture: .halfOpen)
        XCTAssertEqual(tabletop.kind, .tabletop)
        XCTAssertFalse(tabletop.assistantUsesTabs)

        let iPadLandscape = input(.init(width: 1376, height: 1032))
        XCTAssertEqual(iPadLandscape.kind, .landscape)
        XCTAssertTrue(iPadLandscape.isWorkspace)
        XCTAssertFalse(iPadLandscape.assistantUsesTabs)
    }

    func testAssistantPlanEqualsStandardPlanInWideLayouts() {
        let windows: [(TFWindowSize, TFHingePosture?)] = [
            (.init(width: 951, height: 669), nil),
            (.init(width: 669, height: 951), .halfOpen),
            (.init(width: 1376, height: 1032), nil),
        ]
        for (window, posture) in windows {
            let value = input(window, posture: posture)
            let standard = TFLayoutPlan.make(value, height: measure)
            let assistant = TFLayoutPlan.assistant(value, height: measure)
            XCTAssertEqual(assistant, standard, "\(window)")
        }
    }

    func testNarrowTabsKeepConversationAndMemoryAtTheSameFullWindowFrame() {
        for window in [TFWindowSize(width: 466, height: 678), .init(width: 669, height: 951)] {
            let value = input(window)
            let plan = TFLayoutPlan.assistant(value, height: measure)
            XCTAssertEqual(plan.side.x, plan.conversation.x)
            XCTAssertEqual(plan.side.y, plan.conversation.y)
            XCTAssertEqual(plan.side.width, value.room.width)
            XCTAssertEqual(plan.side.height, plan.conversation.height + plan.composer.height)
            XCTAssertEqual(plan.composer.x, 0)
            XCTAssertEqual(plan.composer.width, value.room.width)
            XCTAssertEqual(plan.composer.maxY, plan.side.maxY)
            XCTAssertEqual(plan.status.width, value.room.width)
            if value.kind == .compact {
                XCTAssertEqual(plan.status.y, 0)
                XCTAssertEqual(plan.side.y, plan.status.maxY)
                XCTAssertEqual(plan.composer.maxY, value.room.height)
            } else {
                XCTAssertEqual(plan.status.maxY, value.room.height)
                XCTAssertEqual(plan.side.maxY, plan.status.y)
                XCTAssertEqual(plan.composer.maxY, plan.status.y)
            }
            XCTAssertEqual(plan.avatar, .zero)
        }
    }

    func testAssistantTabsShowOnlyMemoryBelowTheTabsWhenRoomIsShort() {
        let value = TFLayoutPlan.Input(kind: .portrait, room: .init(width: 400, height: 260),
                                       insets: .zero, window: .init(width: 400, height: 260))
        let plan = TFLayoutPlan.assistant(value) { region, _ in region == .composer ? 80 : 48 }
        XCTAssertEqual(plan.status.height, 48)
        XCTAssertEqual(plan.composer.height, 80)
        XCTAssertEqual(plan.conversation.height, 260 - 48 - 80)
        XCTAssertEqual(plan.side.height, 260 - 48)
    }

    func testPortraitWorkspaceShelfAndLargeTextGrowTheMemoryShelf() {
        let window = TFWindowSize(width: 1032, height: 1376)
        let regular = input(window, largeText: false)
        let large = input(window, largeText: true)
        let regularAssistant = TFLayoutPlan.assistant(regular, height: measure)
        let regularChat = TFLayoutPlan.make(regular, height: measure)
        XCTAssertTrue(regular.isWorkspace)
        XCTAssertGreaterThan(regularAssistant.side.height, regularChat.side.height)
        XCTAssertEqual(regularAssistant.composer.maxY, regularAssistant.divider.y)
        XCTAssertEqual(regularChat.composer.maxY, regularChat.divider.y)
        XCTAssertEqual(regularAssistant.divider.maxY, regularAssistant.side.y)
        XCTAssertEqual(regularAssistant.side.maxX, regular.room.width)
        XCTAssertEqual(large.room, regular.room)

        // Both assistant shelves are capped by the room and its 30 percent share.
        let expectedShelf = min(320.0, min(regular.room.height * 0.30,
                                           regular.room.height - 64 - TFLayoutPlan.leastConversation))
        XCTAssertEqual(regularAssistant.side.height, expectedShelf, accuracy: 0.001)
        XCTAssertEqual(regularChat.side.height, min(240.0, expectedShelf), accuracy: 0.001)
    }

    func testPortraitWorkspaceDropsAShelfShorterThanTheControlsMinimum() {
        let value = TFLayoutPlan.Input(kind: .portrait, room: .init(width: 800, height: 860),
                                       insets: .zero, window: .init(width: 800, height: 860))
        XCTAssertTrue(value.isWorkspace)
        // 860 - 180 composer - 96 leastConversation = 584; 30% = 258 >= leastControls, shelf is shown.
        let shown = TFLayoutPlan.assistant(value) { region, _ in region == .composer ? 180 : 48 }
        XCTAssertGreaterThanOrEqual(shown.side.height, TFLayoutPlan.leastControls)

        let cramped = TFLayoutPlan.Input(kind: .portrait, room: .init(width: 800, height: 691),
                                         insets: .zero, window: .init(width: 800, height: 800))
        XCTAssertTrue(cramped.isWorkspace)
        // 691 - 500 - 96 = 95 free; the shelf wants 95, below leastControls, so it hides instead of squeezing.
        let hidden = TFLayoutPlan.assistant(cramped) { region, _ in region == .composer ? 500 : 48 }
        XCTAssertEqual(hidden.side, .zero)
        XCTAssertEqual(hidden.divider, .zero)
    }

    func testTabletopAndLandscapeAssistantPlaceMemoryBesideOrBelowTheChat() {
        let landscape = input(.init(width: 951, height: 669))
        let landPlan = TFLayoutPlan.assistant(landscape, height: measure)
        XCTAssertGreaterThan(landPlan.side.width, 0)
        XCTAssertEqual(landPlan.side.y, 0)
        XCTAssertEqual(landPlan.side.x, landPlan.divider.maxX)
        XCTAssertEqual(landPlan.conversation.maxX, landPlan.divider.x)

        let tabletop = input(.init(width: 669, height: 951), posture: .halfOpen)
        let tablePlan = TFLayoutPlan.assistant(tabletop, height: measure)
        XCTAssertGreaterThan(tablePlan.side.height, 0)
        XCTAssertEqual(tablePlan.side.y, tablePlan.composer.maxY)
        XCTAssertEqual(tablePlan.side.x, 0)
        XCTAssertEqual(tablePlan.side.width, tabletop.room.width)
        XCTAssertLessThanOrEqual(tablePlan.conversation.maxY, tablePlan.divider.y)
        XCTAssertGreaterThanOrEqual(tablePlan.composer.y + insets.top, 951.0 / 2)
    }

    func testAvatarPresentationThresholdBoundaries() {
        XCTAssertEqual(TFAvatarPresentation.leastUprightHeight, 188)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .compact, workspace: false, height: 500), .strip)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .compact, workspace: true, height: 500), .strip)
        let upright: [(TFLayoutKind, TFAvatarPresentation)] = [
            (.portrait, .stage), (.landscape, .card), (.tabletop, .standing),
        ]
        for (kind, expected) in upright {
            XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: false, height: 187.9), .strip,
                           "\(kind)")
            XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: false, height: 188), expected,
                           "\(kind)")
        }
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .portrait, workspace: true, height: 188), .card)
        XCTAssertEqual(TFAvatarPresentation.choose(kind: .tabletop, workspace: true, height: 500), .standing)
    }

    func testAssistantPlanRoutesAvatarIntoCompanionSpace() {
        let compact = input(.init(width: 466, height: 678))
        let compactAvatar = TFLayoutPlan.avatar(compact, height: measure)
        XCTAssertFalse(compactAvatar.avatar.isEmpty)
        XCTAssertEqual(compactAvatar.avatar.maxY, compactAvatar.conversation.y)
        XCTAssertEqual(compactAvatar.side, TFLayoutPlan.assistant(compact, height: measure).side)

        let landscape = input(.init(width: 951, height: 669))
        let landscapeAvatar = TFLayoutPlan.avatar(landscape, height: measure)
        XCTAssertEqual(landscapeAvatar.conversation, TFLayoutPlan.assistant(landscape, height: measure).conversation)
        XCTAssertGreaterThan(landscapeAvatar.avatar.height, 0)
        XCTAssertLessThanOrEqual(landscapeAvatar.avatar.maxY, landscapeAvatar.side.y)

        let tabletop = input(.init(width: 669, height: 951), posture: .halfOpen)
        let tabletopAvatar = TFLayoutPlan.avatar(tabletop, height: measure)
        XCTAssertEqual(tabletopAvatar.avatar.maxX, tabletopAvatar.conversation.x)
        XCTAssertLessThanOrEqual(tabletopAvatar.avatar.maxY, tabletopAvatar.divider.y)
    }
}
