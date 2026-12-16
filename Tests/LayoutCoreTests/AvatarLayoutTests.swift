import XCTest
@testable import LayoutCore

final class AvatarLayoutTests: XCTestCase {
    func testAvatarHasFourDistinctArrangementsAndKeepsComposer() {
        for kind in TFLayoutKind.allCases {
            let input = TFLayoutPlan.Input(kind: kind, room: .init(width: 951, height: 560),
                                           insets: .init(top: 88, bottom: 21),
                                           window: .init(width: 951, height: 669),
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
