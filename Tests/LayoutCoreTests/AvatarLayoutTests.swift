import XCTest
@testable import LayoutCore

final class AvatarLayoutTests: XCTestCase {
    func testAvatarHasFourDistinctArrangementsAndKeepsComposer() {
        for kind in TFLayoutKind.allCases {
            let window: TFWindowSize = kind == .tabletop ? .init(width: 669, height: 951) : .init(width: 951, height: 669)
            let input = TFLayoutPlan.Input(kind: kind, room: .init(width: window.width, height: window.height - 109),
                                           insets: .init(top: 88, bottom: 21),
                                           window: window,
                                           posture: kind == .tabletop ? .halfOpen : .open)
            let measure: (TFRegion, Double) -> Double = { region, _ in region == .composer ? 64 : 52 }
            let text = TFLayoutPlan.assistant(input, height: measure)
            let avatar = TFLayoutPlan.avatar(input, height: measure)
            XCTAssertEqual(avatar.composer, text.composer)
            XCTAssertFalse(avatar.avatar.isEmpty)
            switch kind {
            case .compact, .portrait:
                XCTAssertEqual(avatar.avatar.maxY, avatar.conversation.y)
                XCTAssertEqual(avatar.conversation.width, text.conversation.width)
                XCTAssertEqual(avatar.side, text.side)
            case .landscape:
                XCTAssertEqual(avatar.conversation, text.conversation)
                XCTAssertEqual(avatar.avatar.maxY, avatar.side.y)
                XCTAssertGreaterThan(avatar.avatar.x, avatar.conversation.maxX)
            case .tabletop:
                XCTAssertEqual(avatar.avatar.maxX, avatar.conversation.x)
                XCTAssertLessThanOrEqual(avatar.avatar.maxY, avatar.divider.y)
                XCTAssertEqual(avatar.side, text.side)
            }
        }
    }

    private let measure: (TFRegion, Double) -> Double = { region, _ in region == .composer ? 64 : 52 }

    private func input(_ width: Double, _ height: Double, posture: TFHingePosture? = nil,
                       keyboard: Double = 0) -> TFLayoutPlan.Input {
        let window = TFWindowSize(width: width, height: height)
        let insets = TFInsets(top: 88, bottom: 21 + keyboard)
        return .init(kind: TFLayoutResolver.resolve(window: window, posture: posture),
                     room: .init(width: width, height: height - insets.top - insets.bottom),
                     insets: insets, window: window, posture: posture)
    }

    func testLiveWindowsGetFourDistinctPresentations() {
        let windows: [(TFLayoutPlan.Input, TFLayoutKind, TFAvatarPresentation)] = [
            (input(466, 678), .compact, .strip),
            (input(669, 951), .portrait, .stage),
            (input(1032, 1376), .portrait, .card),
            (input(951, 669), .landscape, .card),
            (input(1376, 1032), .landscape, .card),
            (input(669, 951, posture: .halfOpen), .tabletop, .standing),
        ]
        for (value, kind, expected) in windows {
            XCTAssertEqual(value.kind, kind)
            let plan = TFLayoutPlan.avatar(value, height: measure)
            XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: value.isWorkspace, height: plan.avatar.height),
                           expected, "\(value.window)")
        }
    }

    func testAShortRoomIsAlwaysAStrip() {
        for kind in TFLayoutKind.allCases {
            for workspace in [false, true] {
                XCTAssertEqual(TFAvatarPresentation.choose(kind: kind, workspace: workspace, height: 120), .strip)
            }
        }
    }

    func testAStageTooShortToShowTakesNoRoomFromTheTranscript() {
        for window in [TFWindowSize(width: 466, height: 678), .init(width: 669, height: 951),
                       .init(width: 951, height: 669)] {
            for keyboard in stride(from: 0.0, through: window.height - 140, by: 7) {
                let value = input(window.width, window.height, keyboard: keyboard)
                let text = TFLayoutPlan.assistant(value, height: measure)
                let plan = TFLayoutPlan.avatar(value, height: measure)
                if plan.avatar.isEmpty {
                    XCTAssertEqual(plan.conversation, text.conversation)
                    XCTAssertEqual(plan.side, text.side)
                } else {
                    XCTAssertGreaterThanOrEqual(plan.avatar.height, TFLayoutPlan.leastAvatar)
                }
            }
        }
    }

    func testPortraitWorkspaceSharesTheShelfWithMemory() {
        let value = input(1032, 1376)
        let text = TFLayoutPlan.assistant(value, height: measure)
        let plan = TFLayoutPlan.avatar(value, height: measure)
        XCTAssertEqual(plan.avatar.x, text.side.x)
        XCTAssertEqual(plan.avatar.y, text.side.y)
        XCTAssertEqual(plan.avatar.height, text.side.height)
        XCTAssertEqual(plan.avatar.maxX, plan.side.x)
        XCTAssertEqual(plan.side.maxX, text.side.maxX)
    }

    func testTheKeyboardNeverChangesTabletopLineBreaks() {
        let open = TFLayoutPlan.avatar(input(669, 951, posture: .halfOpen), height: measure)
        for keyboard in stride(from: 0.0, through: 520, by: 13) {
            let plan = TFLayoutPlan.avatar(input(669, 951, posture: .halfOpen, keyboard: keyboard), height: measure)
            XCTAssertEqual(plan.conversation.x, open.conversation.x, "keyboard \(keyboard)")
            XCTAssertEqual(plan.conversation.width, open.conversation.width, "keyboard \(keyboard)")
        }
    }

    /// Feeds the scroll keeper the viewports the avatar plans produce, the way the conversation pane would.
    func testReadingPlaceSurvivesEveryAvatarLayoutAndTheReturn() {
        func content(_ value: TFLayoutPlan.Input, avatar: Bool, top: Double) -> TFScrollSample.Content {
            let plan = avatar ? TFLayoutPlan.avatar(value, height: measure) : TFLayoutPlan.assistant(value, height: measure)
            let metrics = TFLayoutMetrics.forLayout(value.kind, workspace: value.isWorkspace)
            return .init(top: top, bottom: top + 9000, viewportHeight: plan.conversation.height,
                         flow: .init(width: metrics.textWidth(in: plan.conversation.width), textSize: 3))
        }
        let id = UUID()
        let start = input(669, 951)
        var keeper = TFScrollKeeper(startsAtTop: true)
        _ = keeper.update(.init(content: content(start, avatar: true, top: 0)))
        _ = keeper.update(.init(row: .init(id: id, top: -125, height: 500, length: 900),
                                content: content(start, avatar: true, top: -1200)))
        let reading = TFScrollPlace.message(.init(messageID: id, fraction: 0.25, length: 900))
        XCTAssertEqual(keeper.place, reading)

        let journey: [(TFLayoutPlan.Input, Bool)] = [
            (input(951, 669), true), (input(669, 951, posture: .halfOpen), true), (input(466, 678), true),
            (input(759, 900), true), (input(760, 900), true), (input(1032, 1376), true),
            (input(1376, 1032), true), (input(669, 951, keyboard: 340), true), (input(669, 951), false),
            (start, true),
        ]
        for (index, step) in journey.enumerated() {
            // Whatever row the new line breaks put at the top must not become the place.
            _ = keeper.update(.init(row: .init(id: UUID(), top: -10, height: 80, length: 20),
                                    content: content(step.0, avatar: step.1, top: -700 - Double(index))))
            while keeper.nextRestoreStep() != .done {}
            XCTAssertEqual(keeper.place, reading, "step \(index)")
        }
    }

    func testAvatarFitsLiveWindowsKeyboardAndLargeDrafts() {
        for width in [320.0, 466, 507, 669, 760, 951, 1032, 1376] {
            for height in [200.0, 360, 669, 951, 1376] {
                for keyboard in [0.0, 150, 350] {
                    for kind in TFLayoutKind.allCases {
                        let roomHeight = max(0, height - keyboard)
                        let input = TFLayoutPlan.Input(kind: kind, room: .init(width: width, height: roomHeight),
                                                       window: .init(width: width, height: height),
                                                       posture: kind == .tabletop ? .halfOpen : .open, largeText: true)
                        let plan = TFLayoutPlan.avatar(input) { region, _ in region == .composer ? 180 : 100 }
                        for region in TFRegion.allCases {
                            let rect = plan[region]
                            XCTAssertGreaterThanOrEqual(rect.x, 0)
                            XCTAssertGreaterThanOrEqual(rect.y, 0)
                            XCTAssertGreaterThanOrEqual(rect.width, 0)
                            XCTAssertGreaterThanOrEqual(rect.height, 0)
                            XCTAssertLessThanOrEqual(rect.maxX, width + 0.01)
                            XCTAssertLessThanOrEqual(rect.maxY, roomHeight + 0.01)
                            for other in TFRegion.allCases where other != region {
                                // Narrow Memory is an inactive tab, laid out behind chat to retain its anchor.
                                if input.assistantUsesTabs && (region == .side || other == .side) { continue }
                                let rhs = plan[other]
                                XCTAssertFalse(!rect.isEmpty && !rhs.isEmpty
                                    && rect.x < rhs.maxX - 0.01 && rhs.x < rect.maxX - 0.01
                                    && rect.y < rhs.maxY - 0.01 && rhs.y < rect.maxY - 0.01,
                                               "\(kind): \(region) overlaps \(other)")
                            }
                        }
                    }
                }
            }
        }
    }
}
