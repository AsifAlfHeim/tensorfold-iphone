import XCTest
@testable import LayoutCore

/// Place-keeping state across the 0 -> pi/2 -> pi -> 0 hinge sweep, anchor arithmetic, sample merging, the composer
/// draft and the status line.
final class PlaceStateCoverageTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()
    private let third = UUID()
    private let fourth = UUID()

    private func row(_ id: UUID, top: Double, height: Double = 400, length: Int = 60) -> TFScrollSample.Row {
        .init(id: id, top: top, height: height, length: length)
    }

    private func sample(width: Double, viewport: Double, top: Double, row: TFScrollSample.Row,
                        bottom: Double? = nil) -> TFScrollSample {
        TFScrollSample(
            row: row,
            content: .init(top: top, bottom: bottom ?? top + 6000, viewportHeight: viewport,
                           flow: .init(width: width, textSize: 0)))
    }

    private func restore(_ keeper: inout TFScrollKeeper, flowWidth: Double, viewport: Double,
                         rowHeight: Double, anchor: TFScrollAnchor) -> TFScrollPlace {
        // The new layout puts the same message at the top, with a different height.
        let row = TFScrollSample.Row(id: anchor.messageID, top: -anchor.fraction * rowHeight,
                                     height: rowHeight, length: anchor.length)
        _ = keeper.update(sample(width: flowWidth, viewport: viewport, top: -2000, row: row))
        while true {
            switch keeper.nextRestoreStep() {
            case .done:
                return keeper.place
            case .look:
                break
            case .scroll(let place):
                XCTAssertEqual(place, .message(anchor))
                _ = keeper.update(sample(width: flowWidth, viewport: viewport,
                                         top: -2000, row: row))
            }
        }
    }

    /// compact (466 x 678) -> book landscape (951 x 669) -> open landscape (951 x 669) -> compact.
    func testHingeSweepZeroHalfPiPiZeroKeepsScrollAnchorAndDraft() {
        var keeper = TFScrollKeeper()
        var draft = TFComposerDraft()
        draft.edit("Draft from the UI test")

        // Stay at the end, then go back to a reading place on message 2.
        XCTAssertEqual(keeper.update(sample(width: 418, viewport: 450, top: -5550,
                                            row: row(fourth, top: -300), bottom: 450)), .none)
        XCTAssertTrue(keeper.isFollowing)
        XCTAssertEqual(keeper.update(sample(width: 418, viewport: 450, top: -2000,
                                            row: row(second, top: -200, height: 400, length: 60))), .none)
        let anchor = TFScrollAnchor(messageID: second, fraction: 0.5, length: 60)
        XCTAssertEqual(keeper.place, .message(anchor))
        XCTAssertEqual(keeper.anchor, anchor)
        XCTAssertFalse(keeper.isFollowing)

        // 0 -> pi/2: compact -> book landscape. Width changes every line break.
        XCTAssertEqual(keeper.update(sample(width: 571, viewport: 480, top: -2000,
                                            row: row(third, top: -40))), .restore)
        XCTAssertEqual(restore(&keeper, flowWidth: 571, viewport: 480, rowHeight: 360, anchor: anchor),
                       .message(anchor))
        XCTAssertEqual(keeper.anchor, anchor)
        XCTAssertEqual(draft.text, "Draft from the UI test")

        // pi/2 -> pi: book landscape -> open landscape, same window shape and flow.
        XCTAssertEqual(keeper.update(sample(width: 571, viewport: 480, top: -2000,
                                            row: row(second, top: -180, height: 360))), .none)
        XCTAssertEqual(keeper.place, .message(anchor))
        XCTAssertEqual(draft.text, "Draft from the UI test")

        // pi -> 0: back to compact. The original width changes the line breaks back.
        XCTAssertEqual(keeper.update(sample(width: 418, viewport: 450, top: -2000,
                                            row: row(first, top: -50))), .restore)
        XCTAssertEqual(restore(&keeper, flowWidth: 418, viewport: 450, rowHeight: 400, anchor: anchor),
                       .message(anchor))
        XCTAssertEqual(keeper.anchor, anchor)
        XCTAssertEqual(draft.text, "Draft from the UI test")
        XCTAssertFalse(keeper.isRestoring)

        // The user's next scroll in compact is still recorded normally.
        XCTAssertEqual(keeper.update(sample(width: 418, viewport: 450, top: -1700,
                                            row: row(second, top: -100, height: 400))), .none)
        XCTAssertEqual(keeper.place, .message(TFScrollAnchor(messageID: second, fraction: 0.25, length: 60)))
    }

    func testRestoreEndsAfterTheBoundedPassesWhenThePlaceIsOutOfReach() {
        var keeper = TFScrollKeeper()
        let anchor = TFScrollAnchor(messageID: second, fraction: 0.5, length: 60)
        _ = keeper.update(sample(width: 418, viewport: 450, top: -5550,
                                 row: row(fourth, top: -300), bottom: 450))
        _ = keeper.update(sample(width: 418, viewport: 450, top: -2000,
                                 row: row(second, top: -200)))
        XCTAssertEqual(keeper.place, .message(anchor))
        XCTAssertEqual(keeper.update(sample(width: 571, viewport: 480, top: -2000,
                                            row: row(second, top: -200))), .restore)
        var steps = 0
        while keeper.nextRestoreStep() != .done { steps += 1 }
        XCTAssertEqual(steps, TFScrollKeeper.restorePasses - 1)
        XCTAssertFalse(keeper.isRestoring)
        XCTAssertEqual(keeper.place, .message(anchor))
    }

    func testAnchorFractionTracksStreamingGrowthOnly() {
        let anchor = TFScrollAnchor(messageID: first, fraction: 0.25, length: 100)
        XCTAssertEqual(anchor.fraction(forLength: 100), 0.25)
        XCTAssertEqual(anchor.fraction(forLength: 200), 0.125, accuracy: 0.0001)
        XCTAssertEqual(anchor.fraction(forLength: 50), 0.25, accuracy: 0.0001)
        let empty = TFScrollAnchor(messageID: first, fraction: 0.75, length: 0)
        XCTAssertEqual(empty.fraction(forLength: 200), 0.75, accuracy: 0.0001)
        let top = TFScrollAnchor(messageID: first, fraction: 0, length: 100)
        XCTAssertEqual(top.fraction(forLength: 1000), 0)
    }

    func testScrollSampleDropsScrolledOutRowsAndMergesTopmostRowAndLatestContent() {
        let hidden = TFScrollSample(row: row(first, top: -420, height: 400))
        XCTAssertNil(hidden.row)
        let edge = TFScrollSample(row: row(first, top: -399.6, height: 400))
        XCTAssertNil(edge.row, "bottom is 0.4 pt below the top edge")
        let barely = TFScrollSample(row: row(first, top: -399.4, height: 400))
        XCTAssertNotNil(barely.row)

        var merged = TFScrollSample(row: row(second, top: 10),
                                    content: .init(top: 0, bottom: 4000, viewportHeight: 450,
                                                   flow: .init(width: 418, textSize: 0)))
        merged.merge(TFScrollSample(row: row(first, top: 30)))
        XCTAssertEqual(merged.row?.id, second, "the higher row on screen wins")
        let newerContent = TFScrollSample.Content(top: -100, bottom: 3900, viewportHeight: 480,
                                                  flow: .init(width: 571, textSize: 1))
        merged.merge(TFScrollSample(content: newerContent))
        XCTAssertEqual(merged.content, newerContent)
        merged.merge(TFScrollSample(row: row(first, top: -450, height: 400)))
        XCTAssertEqual(merged.row?.id, second, "a row fully above the viewport does not replace the place")
    }

    func testKeeperReplacingViewportRestoresOnlyWhenNotAtPlace() {
        var keeper = TFScrollKeeper(startsAtTop: true)
        let atTop = sample(width: 418, viewport: 450, top: 0, row: row(first, top: 100))
        XCTAssertEqual(keeper.update(atTop, replacingViewport: true), .none)
        XCTAssertEqual(keeper.place, .start)

        let moved = sample(width: 418, viewport: 450, top: -300, row: row(second, top: -100, height: 400, length: 40))
        XCTAssertEqual(keeper.update(moved), .none)
        let anchor = TFScrollAnchor(messageID: second, fraction: 0.25, length: 40)
        XCTAssertEqual(keeper.place, .message(anchor))
        let offPlace = sample(width: 418, viewport: 450, top: -500,
                              row: row(second, top: -300, height: 400, length: 40))
        XCTAssertEqual(keeper.update(offPlace, replacingViewport: true), .restore)
        XCTAssertEqual(keeper.nextRestoreStep(), .scroll(.message(anchor)))
    }

    func testDraftKeepsTypedTextAcrossListeningTransitions() {
        var draft = TFComposerDraft()
        XCTAssertEqual(draft.text, "")
        draft.hear("ignored before listening")
        XCTAssertEqual(draft.text, "")

        draft.edit("typed")
        draft.listeningBegan()
        XCTAssertEqual(draft.text, "typed")
        draft.hear("heard")
        XCTAssertEqual(draft.text, "heard")
        draft.keepUnsent("heard")
        XCTAssertEqual(draft.text, "heard")
        draft.listeningEnded()
        XCTAssertEqual(draft.text, "typed heard")

        draft.listeningBegan()
        draft.listeningEnded()
        XCTAssertEqual(draft.text, "typed heard")
        draft.clear()
        XCTAssertEqual(draft.text, "")
    }

    func testStatusTextShortFormEdgeCases() {
        XCTAssertEqual(TFStatusText.short("decode 2 tok 4.0 tok/s"), "4.0 tok/s")
        XCTAssertEqual(TFStatusText.short("decode one"), "decode one")
        XCTAssertEqual(TFStatusText.short("decode 10 tok 5.0 tok/s · ctx 9"), "5.0 tok/s · ctx 9")
        XCTAssertEqual(TFStatusText.short("first · decode 10 tok 5.0 tok/s · ctx 9"),
                       "5.0 tok/s · ctx 9")
        XCTAssertEqual(TFStatusText.short("no separators here"), "no separators here")
        XCTAssertEqual(TFStatusText.short("a · b · c"), "a")
    }
}
