import XCTest
@testable import LayoutCore

final class LayoutPlanTests: XCTestCase {

    /// Status bar and navigation bar on top, home indicator below.
    private let bars = TFInsets(top: 106, leading: 0, bottom: 34, trailing: 0)
    private let keyboard = TFInsets(top: 106, leading: 0, bottom: 336, trailing: 0)

    private func plan(_ kind: TFLayoutKind, _ width: Double, _ height: Double, insets: TFInsets? = nil,
                      posture: TFHingePosture? = nil, largeText: Bool = false,
                      composer: Double = 60, status: Double = 40) -> (plan: TFLayoutPlan, room: TFWindowSize) {
        let insets = insets ?? bars
        let window = TFWindowSize(width: width, height: height)
        let room = TFWindowSize(width: width - insets.leading - insets.trailing,
                                height: height - insets.top - insets.bottom)
        let input = TFLayoutPlan.Input(kind: kind, room: room, insets: insets, window: window, posture: posture,
                                       largeText: largeText)
        return (TFLayoutPlan.make(input) { region, _ in region == .composer ? composer : status }, room)
    }

    private func overlap(_ a: TFRect, _ b: TFRect) -> Bool {
        !a.isEmpty && !b.isEmpty && a.x < b.maxX - 0.01 && b.x < a.maxX - 0.01
            && a.y < b.maxY - 0.01 && b.y < a.maxY - 0.01
    }

    // MARK: What each layout shows

    func testTheFourLayoutsAreDifferentArrangements() {
        let compact = plan(.compact, 466, 678).plan
        XCTAssertEqual(compact.status.y, 0)
        XCTAssertEqual(compact.conversation.y, compact.status.maxY)
        XCTAssertTrue(compact.side.isEmpty)

        let portrait = plan(.portrait, 669, 951).plan
        XCTAssertEqual(portrait.conversation.y, 0)
        XCTAssertEqual(portrait.status.y, portrait.conversation.maxY)
        XCTAssertEqual(portrait.composer.y, portrait.status.maxY)
        XCTAssertTrue(portrait.side.isEmpty)

        let landscape = plan(.landscape, 951, 669).plan
        XCTAssertTrue(landscape.status.isEmpty)
        XCTAssertEqual(landscape.side.x, landscape.divider.maxX)
        XCTAssertEqual(landscape.composer.width, landscape.conversation.width)

        let tabletop = plan(.tabletop, 669, 951, posture: .halfOpen).plan
        XCTAssertTrue(tabletop.status.isEmpty)
        XCTAssertGreaterThan(tabletop.composer.y, tabletop.conversation.maxY)
        XCTAssertEqual(tabletop.side.y, tabletop.composer.maxY)
    }

    func testAssistantTabsKeepTheReadingPanesAtFullColumnWidth() {
        for (kind, window) in [(TFLayoutKind.compact, TFWindowSize(width: 466, height: 678)),
                               (.portrait, TFWindowSize(width: 669, height: 951))] {
            let room = TFWindowSize(width: window.width, height: window.height - bars.top - bars.bottom)
            let plan = TFLayoutPlan.assistant(.init(kind: kind, room: room, insets: bars, window: window)) { region, _ in
                region == .composer ? 60 : 48
            }
            XCTAssertEqual(plan.side.width, room.width)
            XCTAssertEqual(plan.conversation.width, room.width)
            XCTAssertEqual(plan.conversation.y, plan.side.y)
            XCTAssertEqual(plan.composer.maxY, plan.side.maxY)
            XCTAssertEqual(plan.status.y, kind == .compact ? 0 : plan.side.maxY)
            XCTAssertFalse(overlap(plan.status, plan.side))
        }
    }

    func testAssistantLandscapeMemoryIsBesideChatAndTabletopMemoryIsBelowTheFold() {
        let window = TFWindowSize(width: 951, height: 669)
        let room = TFWindowSize(width: window.width, height: window.height - bars.top - bars.bottom)
        let landscape = TFLayoutPlan.assistant(.init(kind: .landscape, room: room, insets: bars, window: window)) { _, _ in 60 }
        XCTAssertGreaterThan(landscape.side.width, 0)
        XCTAssertEqual(landscape.side.y, landscape.conversation.y)
        XCTAssertEqual(landscape.side.x, landscape.conversation.maxX + landscape.divider.width)

        let tall = TFWindowSize(width: 669, height: 951)
        let tallRoom = TFWindowSize(width: tall.width, height: tall.height - bars.top - bars.bottom)
        let tabletop = TFLayoutPlan.assistant(.init(kind: .tabletop, room: tallRoom, insets: bars, window: tall,
                                                   posture: .halfOpen)) { _, _ in 60 }
        XCTAssertGreaterThan(tabletop.side.height, 0)
        XCTAssertEqual(tabletop.side.y, tabletop.composer.maxY)
        XCTAssertGreaterThan(tabletop.side.y + bars.top, tall.height / 2)
    }

    func testTheRailLeavesMostOfTheWindowToTheConversation() {
        for width in stride(from: 740.0, through: 1400, by: 20) {
            for largeText in [false, true] {
                let landscape = plan(.landscape, width, 600, largeText: largeText).plan
                XCTAssertGreaterThan(landscape.conversation.width, landscape.side.width)
                XCTAssertGreaterThanOrEqual(landscape.side.width, 264)
                XCTAssertEqual(landscape.side.width.truncatingRemainder(dividingBy: 4), 0)
            }
        }
    }

    // MARK: The fold

    func testTabletopPutsTheFoldStripOnTheHinge() {
        let tabletop = plan(.tabletop, 669, 951, posture: .halfOpen).plan
        let middle = tabletop.divider.y + tabletop.divider.height / 2
        XCTAssertEqual(middle + bars.top, 951.0 / 2)
        XCTAssertEqual(tabletop.divider.height, TFLayoutPlan.foldGap)
    }

    func testHeldLikeABookTheDividerIsOnTheHinge() {
        let sides = TFInsets(top: 80, leading: 59, bottom: 21, trailing: 59)
        let book = plan(.landscape, 951, 669, insets: sides, posture: .halfOpen).plan
        XCTAssertEqual(book.divider.x + book.divider.width / 2 + sides.leading, 951.0 / 2)
        XCTAssertEqual(book.divider.width, TFLayoutPlan.foldGap)
        let flat = plan(.landscape, 951, 669, insets: sides, posture: .open).plan
        XCTAssertEqual(flat.divider.width, 1)
    }

    /// The composer and everything above it hold still: the keyboard only covers the controls.
    func testTypingInTabletopMovesNothing() {
        let before = plan(.tabletop, 669, 951, posture: .halfOpen).plan
        var smallKeyboard = keyboard
        smallKeyboard.bottom = 340
        let typing = plan(.tabletop, 669, 951, insets: smallKeyboard, posture: .halfOpen).plan
        XCTAssertEqual(typing.conversation, before.conversation)
        XCTAssertEqual(typing.divider, before.divider)
        XCTAssertEqual(typing.composer, before.composer)
        XCTAssertTrue(typing.side.isEmpty)
    }

    func testALongDraftRisesOverTheFoldRatherThanUnderTheKeyboard() {
        let tall = plan(.tabletop, 669, 951, insets: keyboard, posture: .halfOpen, composer: 160)
        XCTAssertEqual(tall.plan.composer.maxY, tall.room.height, accuracy: 0.01)
        XCTAssertEqual(tall.plan.composer.height, 160)
        XCTAssertTrue(tall.plan.divider.isEmpty)
        XCTAssertFalse(overlap(tall.plan.conversation, tall.plan.composer))
    }

    // MARK: Whatever the window

    func testPartsStayInsideTheRoomAndNeverOverlap() {
        let sizes: [(Double, Double)] = [(466, 678), (669, 951), (951, 669), (375, 667), (393, 852), (852, 393),
                                         (320, 693), (1024, 1366), (1366, 1024), (320, 1024), (740, 320)]
        for (width, height) in sizes {
            for kind in TFLayoutKind.allCases {
                for insets in [bars, keyboard, TFInsets(top: 32, leading: 59, bottom: 221, trailing: 59)] {
                    for posture in [TFHingePosture.open, .halfOpen] {
                        for composer in [60.0, 160, 400] {
                            let (plan, room) = plan(kind, width, height, insets: insets, posture: posture,
                                                    composer: composer)
                            let name = "\(kind) in \(width) x \(height), composer \(composer), \(posture)"
                            for region in TFRegion.allCases {
                                let rect = plan[region]
                                XCTAssertGreaterThanOrEqual(rect.width, 0, "\(region), \(name)")
                                XCTAssertGreaterThanOrEqual(rect.height, 0, "\(region), \(name)")
                                guard !rect.isEmpty else { continue }
                                XCTAssertGreaterThanOrEqual(rect.x, 0, "\(region), \(name)")
                                XCTAssertGreaterThanOrEqual(rect.y, -0.01, "\(region), \(name)")
                                XCTAssertLessThanOrEqual(rect.maxX, room.width + 0.01, "\(region), \(name)")
                                XCTAssertLessThanOrEqual(rect.maxY, max(0, room.height) + 0.01, "\(region), \(name)")
                                for other in TFRegion.allCases where other != region {
                                    XCTAssertFalse(overlap(rect, plan[other]), "\(region) on \(other), \(name)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheComposerIsNeverSquashedWhileItFits() {
        for kind in TFLayoutKind.allCases {
            for insets in [bars, keyboard] {
                let (plan, _) = plan(kind, 466, 678, insets: insets, posture: .halfOpen)
                XCTAssertEqual(plan.composer.height, 60, "\(kind)")
            }
        }
    }

    func testTheStatusStripGivesWayBeforeTheConversationGetsTooShort() {
        let low = TFInsets(top: 60, leading: 0, bottom: 230, trailing: 0)
        let short = plan(.compact, 440, 440, insets: low).plan
        XCTAssertTrue(short.status.isEmpty)
        XCTAssertEqual(short.conversation.height, 90)
    }

    // MARK: Text flow

    func testPortraitAndTabletopUseTheSameTextMetrics() {
        XCTAssertEqual(TFLayoutMetrics.forLayout(.portrait), TFLayoutMetrics.forLayout(.tabletop))
    }
}
