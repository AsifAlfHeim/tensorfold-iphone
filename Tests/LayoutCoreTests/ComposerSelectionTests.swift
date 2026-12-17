import XCTest
@testable import LayoutCore

final class ComposerSelectionTests: XCTestCase {
    func testLastWordOfTheGateDraft() {
        let text = "Draft from the UI test kept across folds"
        let range = TFComposerSelection.lastWord(in: text)
        XCTAssertEqual(range, 35..<40)
        XCTAssertEqual(range.map { TFComposerSelection.readout(text: text, selection: $0) }, "35+5:folds")
    }

    func testOneWordIsSelectedWhole() {
        XCTAssertEqual(TFComposerSelection.lastWord(in: "folds"), 0..<5)
    }

    func testNothingToSelect() {
        XCTAssertNil(TFComposerSelection.lastWord(in: ""))
        XCTAssertNil(TFComposerSelection.lastWord(in: "   "))
        XCTAssertNil(TFComposerSelection.lastWord(in: "trailing space "))
        XCTAssertNil(TFComposerSelection.lastWord(in: "trailing line\n"))
    }

    func testNewlineEndsAWord() {
        XCTAssertEqual(TFComposerSelection.lastWord(in: "first\nsecond"), 6..<12)
    }

    func testOffsetsAreUTF16UnitsAfterEmoji() {
        // The family is one Character and eight UTF-16 units.
        let text = "👨‍👩‍👧 folds"
        XCTAssertEqual(TFComposerSelection.lastWord(in: text), 9..<14)
    }

    func testLengthIsUTF16UnitsInsideTheWord() {
        XCTAssertEqual(TFComposerSelection.lastWord(in: "go 🚀up"), 3..<7)
    }

    func testCombiningMark() {
        XCTAssertEqual(TFComposerSelection.lastWord(in: "a cafe\u{301}"), 2..<7)
    }

    func testCaretMovesToEndOfAPrefilledDraft() {
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft", fieldText: "Draft", selectedLength: 0),
                       .moveCaretToEnd)
    }

    func testSelectionMadeBeforeTheDelayedCallbackIsKept() {
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft words", fieldText: "Draft words", selectedLength: 5),
                       .keepSelection)
    }

    func testAnotherFieldOrAnUnsyncedOneIsLeftAlone() {
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft", fieldText: "A memory", selectedLength: 0), .wait)
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft", fieldText: "", selectedLength: 0), .wait)
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft", fieldText: nil, selectedLength: 0), .wait)
        XCTAssertEqual(TFComposerSelection.editingBegan(draft: "Draft", fieldText: "Other", selectedLength: 3), .wait)
    }

    func testReadoutTellsACaretFromASelection() {
        let text = "kept across folds"
        XCTAssertEqual(TFComposerSelection.readout(text: text, selection: 17..<17), "17+0:")
        XCTAssertEqual(TFComposerSelection.readout(text: text, selection: 12..<17), "12+5:folds")
    }

    func testReadoutOutOfRange() {
        XCTAssertEqual(TFComposerSelection.readout(text: "abc", selection: 2..<9), "invalid")
    }
}
