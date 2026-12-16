import XCTest
@testable import LayoutCore

/// A conversation that breaks lines by width like real text does, and a scroll view that stops at its ends.
private struct FakeConversation {
    struct Message {
        let id = UUID()
        var characters: Int
    }

    static let lineHeight = 22.0
    static let bubbleTop = 31.0     // padding and the model's name
    static let bubbleBottom = 11.0

    var messages: [Message]
    var width: Double
    var viewport: Double
    var spacing: Double
    private(set) var offset = 0.0

    init(_ characters: [Int], in window: Window) {
        messages = characters.map { Message(characters: $0) }
        width = window.width
        viewport = window.viewport
        spacing = window.spacing
    }

    var charactersPerLine: Double { (width / 8).rounded(.down) }

    func height(_ message: Message) -> Double {
        let lines = max(1, (Double(message.characters) / charactersPerLine).rounded(.up))
        return Self.bubbleTop + lines * Self.lineHeight + Self.bubbleBottom
    }

    /// A row is a bubble and the space above it, so that every offset lies in some row.
    func rowHeight(_ message: Message) -> Double { spacing + height(message) }

    /// Tops of the rows in content coordinates.
    var tops: [Double] {
        var y = 0.0
        return messages.map { message in
            defer { y += rowHeight(message) }
            return y
        }
    }

    var contentHeight: Double { messages.reduce(0) { $0 + rowHeight($1) } + 18 }
    var furthest: Double { max(0, contentHeight - viewport) }
    var isAtEnd: Bool { offset >= furthest - 1 }

    mutating func scroll(to y: Double) { offset = min(max(0, y), furthest) }

    /// UIKit keeps the offset when things change size, and pulls it back in when it ends up past the end.
    mutating func clamp() { scroll(to: offset) }

    mutating func go(to place: TFScrollPlace) {
        switch place {
        case .start: scroll(to: 0)
        case .end: scroll(to: furthest)
        case .message(let anchor):
            guard let index = messages.firstIndex(where: { $0.id == anchor.messageID }) else { return }
            let message = messages[index]
            scroll(to: tops[index] + anchor.fraction(forLength: message.characters) * rowHeight(message))
        }
    }

    func sample() -> TFScrollSample {
        var sample = TFScrollSample()
        for (message, top) in zip(messages, tops) {
            sample.merge(TFScrollSample(row: .init(id: message.id, top: top - offset, height: rowHeight(message),
                                                   length: message.characters)))
        }
        sample.merge(TFScrollSample(content: .init(top: -offset, bottom: contentHeight - offset,
                                                   viewportHeight: viewport, flow: .init(width: width, textSize: 0))))
        return sample
    }

    /// The first character of the line at the top edge: what the reader sees there.
    var characterAtTop: (message: Int, character: Double) {
        for (index, top) in tops.enumerated() where top + rowHeight(messages[index]) > offset {
            let intoText = max(0, offset - top - spacing - Self.bubbleTop)
            return (index, intoText / Self.lineHeight * charactersPerLine)
        }
        return (messages.count - 1, .infinity)
    }
}

/// Does what the conversation view does: hands every change to the keeper and scrolls where it says.
private struct Reader {
    var chat: FakeConversation
    var keeper = TFScrollKeeper()
    var scrolls = 0

    init(_ chat: FakeConversation) {
        self.chat = chat
        look()
    }

    /// - Parameter during: called between the passes of a restore, for things that do not wait for it.
    mutating func look(during: ((inout FakeConversation) -> Void)? = nil) {
        switch keeper.update(chat.sample()) {
        case .none: return
        case .follow:
            scrolls += 1
            chat.go(to: .end)
            look()
        case .restore:
            loop: while true {
                switch keeper.nextRestoreStep() {
                case .done: break loop
                case .look: break
                case .scroll(let place):
                    scrolls += 1
                    chat.go(to: place)
                }
                during?(&chat)
                XCTAssertEqual(keeper.update(chat.sample()), .none)
            }
        }
    }

    mutating func drag(by distance: Double) {
        chat.scroll(to: chat.offset + distance)
        look()
    }

    mutating func drag(to offset: Double) { drag(by: offset - chat.offset) }

    mutating func turn(_ layout: Window, during: ((inout FakeConversation) -> Void)? = nil) {
        chat.width = layout.width
        chat.viewport = layout.viewport
        chat.spacing = layout.spacing
        chat.clamp()
        look(during: during)
    }

    mutating func write(_ characters: Int) {
        chat.messages[chat.messages.count - 1].characters += characters
        look()
    }
}

/// Text width and viewport height of the conversation in the four layouts on the Duo. Tabletop is the upper half of
/// the 669 x 951 window.
private struct Window {
    let width: Double, viewport: Double, spacing: Double
    static let compact = Window(width: 418, viewport: 450, spacing: 8)
    static let portrait = Window(width: 613, viewport: 710, spacing: 12)
    static let landscape = Window(width: 571, viewport: 480, spacing: 12)
    static let tabletop = Window(width: 613, viewport: 357, spacing: 12)
}

/// Repeatable random numbers.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class ScrollKeeperTests: XCTestCase {

    private let talk = [40, 900, 60, 4200, 25, 1500, 80, 2600, 30, 3100]

    private func reader(_ window: Window = .portrait) -> Reader {
        Reader(FakeConversation(talk, in: window))
    }

    // MARK: Folding

    /// The draft this replaces recorded the first message of the conversation, so every fold jumped to the top.
    func testThePlaceIsTheMessageAtTheTopEdgeNotTheFirstOne() {
        var reader = reader()
        reader.drag(to: reader.chat.tops[3] + 700)
        guard case .message(let anchor) = reader.keeper.place else { return XCTFail("\(reader.keeper.place)") }
        XCTAssertEqual(anchor.messageID, reader.chat.messages[3].id)
        XCTAssertGreaterThan(anchor.fraction, 0.3)
    }

    /// Two hundred places in the conversation, each through all four layouts: the same words stay at the top, to
    /// within two lines, and back in the first layout it is the same place to the point.
    func testFoldingKeepsTheSameWordsAtTheTop() {
        var dice = Dice(state: 7)
        for _ in 0..<200 {
            var reader = reader()
            reader.drag(to: Double.random(in: 0...(reader.chat.furthest - 60), using: &dice))
            let before = reader.chat.characterAtTop
            let offset = reader.chat.offset

            for window in [Window.compact, .landscape, .tabletop, .portrait] {
                reader.turn(window)
                XCTAssertFalse(reader.keeper.isRestoring)
                let now = reader.chat.characterAtTop
                if reader.chat.isAtEnd { continue }   // a short rest of the conversation cannot reach the top edge
                XCTAssertEqual(now.message, before.message)
                XCTAssertEqual(now.character, before.character, accuracy: 2 * reader.chat.charactersPerLine)
            }
            XCTAssertEqual(reader.chat.offset, offset, accuracy: 1.6)
        }
    }

    func testFoldingTwentyTimesDoesNotDrift() {
        var reader = reader()
        reader.drag(to: reader.chat.tops[7] + 333)
        let offset = reader.chat.offset
        for _ in 0..<20 {
            reader.turn(.compact)
            reader.turn(.portrait)
        }
        XCTAssertEqual(reader.chat.offset, offset, accuracy: 1.6)
    }

    func testTheBeginningStaysTheBeginning() {
        var reader = reader()
        reader.drag(to: 0)
        XCTAssertEqual(reader.keeper.place, .start)
        reader.turn(.compact)
        XCTAssertEqual(reader.chat.offset, 0)
    }

    func testTheEndStaysTheEnd() {
        var reader = reader()
        XCTAssertTrue(reader.chat.isAtEnd)
        for window in [Window.compact, .portrait, .landscape, .tabletop, .compact] {
            reader.turn(window)
            XCTAssertTrue(reader.chat.isAtEnd)
            XCTAssertTrue(reader.keeper.isFollowing)
        }
    }

    /// Unfolded, the rest of the conversation may fit on the screen. That must not turn reading into following.
    func testAPlaceNearTheEndSurvivesALargerWindow() {
        var reader = reader(.compact)
        reader.drag(to: reader.chat.furthest - 200)
        let offset = reader.chat.offset
        reader.turn(.portrait)
        XCTAssertTrue(reader.chat.isAtEnd)
        reader.turn(.compact)
        XCTAssertEqual(reader.chat.offset, offset, accuracy: 1.6)
    }

    func testIPadHeightOnlyResizeRestoresTheExactOffsetAfterClamping() {
        let short = Window(width: 680, viewport: 420, spacing: 12)
        let tall = Window(width: 680, viewport: 960, spacing: 12)
        var reader = reader(short)
        reader.drag(to: reader.chat.furthest - 200)
        let offset = reader.chat.offset
        let place = reader.keeper.place
        for _ in 0..<20 {
            reader.turn(tall)
            XCTAssertTrue(reader.chat.isAtEnd)
            XCTAssertEqual(reader.keeper.place, place)
            XCTAssertFalse(reader.keeper.isFollowing)
            reader.turn(short)
            XCTAssertEqual(reader.chat.offset, offset, accuracy: 0.01)
        }
    }

    func testIPadPortraitLandscapeAndKeyboardPreserveTheSameWordsAndOffset() {
        let portrait = Window(width: 680, viewport: 760, spacing: 12)
        var reader = reader(portrait)
        reader.drag(to: reader.chat.tops[3] + 333)
        let offset = reader.chat.offset
        let before = reader.chat.characterAtTop
        for viewport in [600.0, 250, 760, 320, 900, 760] {
            reader.turn(Window(width: 680, viewport: viewport, spacing: 12))
            XCTAssertEqual(reader.chat.offset, offset, accuracy: 0.01)
            XCTAssertEqual(reader.chat.characterAtTop.message, before.message)
            XCTAssertEqual(reader.chat.characterAtTop.character, before.character, accuracy: 0.01)
        }
    }

    func testHalfFoldingMovesNothingAtAll() {
        var reader = reader()
        reader.drag(to: reader.chat.tops[5] + 120)
        let offset = reader.chat.offset
        let scrolls = reader.scrolls
        reader.turn(.tabletop)
        XCTAssertEqual(reader.chat.offset, offset)
        XCTAssertEqual(reader.scrolls, scrolls)
    }

    func testAFoldInTheMiddleOfAFoldStillComesBack() {
        var reader = reader()
        reader.drag(to: reader.chat.tops[3] + 900)
        let offset = reader.chat.offset
        reader.turn(.compact, during: { chat in
            chat.width = Window.landscape.width   // the window is still changing while the place is being restored
        })
        reader.turn(.portrait)
        XCTAssertEqual(reader.chat.offset, offset, accuracy: 1.6)
    }

    /// Closed to tabletop arrives in steps: the inner display first shows its old landscape window, and tabletop only
    /// follows once the hinge has settled. That can be after the last scrolling pass of the restore for the first step.
    func testAReflowAfterTheLastScrollingPassIsStillRestored() {
        var reader = reader(.compact)
        reader.drag(to: reader.chat.tops[3] + 900)
        let before = reader.chat.characterAtTop
        let place = reader.keeper.place
        var passes = 0
        reader.turn(.landscape, during: { chat in
            passes += 1
            guard passes == TFScrollKeeper.restorePasses - 1 else { return }
            chat.width = Window.tabletop.width
            chat.viewport = Window.tabletop.viewport
            chat.clamp()
        })
        XCTAssertFalse(reader.keeper.isRestoring)
        XCTAssertEqual(reader.keeper.place, place)
        XCTAssertEqual(reader.chat.characterAtTop.message, before.message)
        XCTAssertEqual(reader.chat.characterAtTop.character, before.character, accuracy: 2 * reader.chat.charactersPerLine)
    }

    // MARK: Streaming

    func testFollowsAReplyThatGrowsByManyLinesAtOnce() {
        var reader = reader()
        for _ in 0..<30 {
            reader.write(600)
            XCTAssertTrue(reader.chat.isAtEnd)
        }
    }

    func testFoldingWhileAReplyStreamsKeepsFollowing() {
        var reader = reader()
        reader.write(500)
        reader.turn(.compact, during: { $0.messages[$0.messages.count - 1].characters += 90 })
        reader.write(10)
        XCTAssertTrue(reader.keeper.isFollowing)
        XCTAssertTrue(reader.chat.isAtEnd)
    }

    /// Reading the beginning of a long reply while the rest of it is still being written, and folding then.
    func testFoldingWhileReadingInsideTheStreamingReply() {
        var reader = reader()
        let last = reader.chat.messages.count - 1
        reader.write(2000)
        reader.drag(to: reader.chat.tops[last] + 420)
        let before = reader.chat.characterAtTop
        for _ in 0..<10 { reader.write(250) }
        XCTAssertEqual(reader.chat.characterAtTop.character, before.character, "new text must not move the old")

        reader.turn(.compact, during: { $0.messages[last].characters += 120 })
        let now = reader.chat.characterAtTop
        XCTAssertEqual(now.message, last)
        XCTAssertEqual(now.character, before.character, accuracy: 2 * reader.chat.charactersPerLine)
    }

    /// A slow finger has to be able to leave the end while tokens keep arriving.
    func testASlowDragLeavesTheEndOfAStreamingReply() {
        var reader = reader()
        for _ in 0..<12 {
            reader.drag(by: -4)
            reader.write(3)
        }
        XCTAssertFalse(reader.keeper.isFollowing)
        XCTAssertFalse(reader.chat.isAtEnd)
    }

    func testScrollingBackToTheEndFollowsAgain() {
        var reader = reader()
        reader.drag(by: -400)
        XCTAssertFalse(reader.keeper.isFollowing)
        reader.drag(by: 390)
        XCTAssertTrue(reader.keeper.isFollowing)
        reader.write(400)
        XCTAssertTrue(reader.chat.isAtEnd)
    }

    func testBouncingOffTheEndKeepsFollowing() {
        var keeper = TFScrollKeeper()
        let flow = TFScrollSample.Flow(width: 600, textSize: 0)
        let row = TFScrollSample.Row(id: UUID(), top: -900, height: 1500, length: 800)
        for bottom in [700.0, 640, 615, 660, 700] {   // pulled past the end and let go
            let content = TFScrollSample.Content(top: bottom - 2000, bottom: bottom, viewportHeight: 700, flow: flow)
            XCTAssertEqual(keeper.update(TFScrollSample(row: row, content: content)), .none)
        }
        XCTAssertTrue(keeper.isFollowing)
    }

    func testSendingGoesToTheEnd() {
        var reader = reader()
        reader.drag(to: 500)
        reader.chat.messages += [.init(characters: 50), .init(characters: 0)]
        reader.keeper.follow()
        reader.look()
        XCTAssertTrue(reader.chat.isAtEnd)
    }

    // MARK: The keyboard

    func testTheKeyboardKeepsTheEndInView() {
        var reader = reader(.compact)
        reader.chat.viewport = 150
        reader.look()
        XCTAssertTrue(reader.chat.isAtEnd)
        reader.chat.viewport = 450
        reader.chat.clamp()
        reader.look()
        XCTAssertTrue(reader.chat.isAtEnd)
        XCTAssertTrue(reader.keeper.isFollowing)
    }

    func testTheKeyboardLeavesAReadingPlaceAlone() {
        var reader = reader(.compact)
        reader.drag(to: reader.chat.tops[3] + 500)
        let offset = reader.chat.offset
        let place = reader.keeper.place
        for viewport in [150.0, 450] {
            reader.chat.viewport = viewport
            reader.look()
        }
        XCTAssertEqual(reader.chat.offset, offset)
        XCTAssertEqual(reader.keeper.place, place)
    }

    func testContentPushedUpByTheKeyboardIsNotTheReaderScrolling() {
        var reader = reader(.compact)
        reader.drag(to: 900)
        let place = reader.keeper.place
        for (viewport, push) in [(150.0, 300.0), (450, -300)] {
            reader.chat.viewport = viewport
            reader.chat.scroll(to: reader.chat.offset + push)
            reader.look()
            XCTAssertEqual(reader.keeper.place, place)
        }
    }

    // MARK: Ends

    func testAnEmptyConversationAsksForNothing() {
        var keeper = TFScrollKeeper()
        XCTAssertEqual(keeper.update(TFScrollSample()), .none)
        XCTAssertEqual(keeper.nextRestoreStep(), .done)
    }

    func testScrollablePlaceholderStartsAtTopAndRestoresItsPlaceAfterReflow() {
        let id = UUID()
        var keeper = TFScrollKeeper(startsAtTop: true)
        func sample(width: Double, top: Double, height: Double) -> TFScrollSample {
            TFScrollSample(
                row: .init(id: id, top: top, height: height, length: 0),
                content: .init(top: top, bottom: top + height, viewportHeight: 300,
                               flow: .init(width: width, textSize: 0)))
        }

        XCTAssertEqual(keeper.update(sample(width: 400, top: 0, height: 800)), .none)
        XCTAssertEqual(keeper.place, .start)
        XCTAssertEqual(keeper.update(sample(width: 400, top: -200, height: 800)), .none)
        let anchor = TFScrollAnchor(messageID: id, fraction: 0.25, length: 0)
        XCTAssertEqual(keeper.place, .message(anchor))

        XCTAssertEqual(keeper.update(sample(width: 600, top: 0, height: 600)), .restore)
        XCTAssertEqual(keeper.nextRestoreStep(), .scroll(.message(anchor)))
        XCTAssertEqual(keeper.update(sample(width: 600, top: -150, height: 600)), .none)
        XCTAssertEqual(keeper.nextRestoreStep(), .look)
    }

    func testANewChatForgetsThePlace() {
        var reader = reader()
        reader.drag(to: 800)
        reader.keeper.reset()
        XCTAssertTrue(reader.keeper.isFollowing)
        XCTAssertEqual(reader.keeper, TFScrollKeeper())
    }

    func testReopeningMemoryAtTheSameSizeRestoresBeforeRecordingMovement() {
        var keeper = TFScrollKeeper(startsAtTop: true)
        let id = UUID()
        func sample(top: Double) -> TFScrollSample {
            TFScrollSample(row: .init(id: id, top: top, height: 800, length: 300),
                           content: .init(top: top, bottom: top + 1200, viewportHeight: 300,
                                          flow: .init(width: 600, textSize: 0)))
        }

        XCTAssertEqual(keeper.update(sample(top: 0)), .none)
        XCTAssertEqual(keeper.update(sample(top: -200)), .none)
        let place = TFScrollPlace.message(.init(messageID: id, fraction: 0.25, length: 300))
        XCTAssertEqual(keeper.place, place)

        XCTAssertEqual(keeper.update(sample(top: 0), replacingViewport: true), .restore)
        XCTAssertEqual(keeper.nextRestoreStep(), .scroll(place))
        XCTAssertEqual(keeper.update(sample(top: -200)), .none)
        for _ in 2..<TFScrollKeeper.restorePasses {
            XCTAssertEqual(keeper.nextRestoreStep(), .look)
        }
        XCTAssertEqual(keeper.nextRestoreStep(), .done)
        XCTAssertEqual(keeper.place, place)
        XCTAssertFalse(keeper.isRestoring)

        XCTAssertEqual(keeper.update(sample(top: -100)), .none)
        XCTAssertEqual(keeper.place, .message(.init(messageID: id, fraction: 0.125, length: 300)))
    }

    func testViewportHeightChangesUseTheRemainingRestorePasses() {
        var keeper = TFScrollKeeper(startsAtTop: true)
        let id = UUID()
        func sample(top: Double, viewport: Double) -> TFScrollSample {
            TFScrollSample(row: .init(id: id, top: top, height: 800, length: 300),
                           content: .init(top: top, bottom: top + 1200, viewportHeight: viewport,
                                          flow: .init(width: 600, textSize: 0)))
        }

        _ = keeper.update(sample(top: 0, viewport: 300))
        _ = keeper.update(sample(top: -200, viewport: 300))
        let place = keeper.place
        XCTAssertEqual(keeper.update(sample(top: -180, viewport: 320)), .restore)
        for pass in 1..<TFScrollKeeper.restorePasses {
            XCTAssertEqual(keeper.nextRestoreStep(), .scroll(place))
            XCTAssertEqual(keeper.update(sample(top: -180, viewport: 320 + Double(pass))), .none)
        }
        XCTAssertEqual(keeper.nextRestoreStep(), .done)
        XCTAssertEqual(keeper.place, place)
        XCTAssertFalse(keeper.isRestoring)
    }

    func testARestoreEndsEvenIfThePlaceCannotBeReached() {
        var keeper = TFScrollKeeper()
        let flow = TFScrollSample.Flow(width: 600, textSize: 0)
        func sample(_ width: Double, top: Double) -> TFScrollSample {
            var flow = flow
            flow.width = width
            return TFScrollSample(row: .init(id: UUID(), top: top, height: 900, length: 10),
                                  content: .init(top: top, bottom: top + 5000, viewportHeight: 700, flow: flow))
        }
        _ = keeper.update(sample(600, top: 0))
        _ = keeper.update(sample(600, top: 100))
        _ = keeper.update(sample(600, top: -300))
        XCTAssertEqual(keeper.update(sample(400, top: -300)), .restore)
        var steps = 0
        while keeper.nextRestoreStep() != .done { steps += 1 }
        XCTAssertEqual(steps, TFScrollKeeper.restorePasses - 1)
        XCTAssertFalse(keeper.isRestoring)
    }
}

final class ComposerDraftTests: XCTestCase {

    func testTypedTextComesBackAfterASpokenQuestion() {
        var draft = TFComposerDraft()
        draft.edit("half a thought")
        draft.listeningBegan()
        XCTAssertEqual(draft.text, "half a thought")
        draft.hear("what is")
        draft.hear("what is the time")
        XCTAssertEqual(draft.text, "what is the time")
        draft.listeningEnded()
        draft.hear("")   // the voice layer clears its transcript after it has stopped
        XCTAssertEqual(draft.text, "half a thought")
    }

    func testWordsThatWereNotSentStayInTheComposer() {
        var draft = TFComposerDraft()
        draft.listeningBegan()
        draft.hear("remind me to")
        draft.listeningEnded()
        draft.keepUnsent("remind me to")
        XCTAssertEqual(draft.text, "remind me to")
        draft.keepUnsent("buy milk")
        XCTAssertEqual(draft.text, "remind me to buy milk")
    }

    func testSendingClearsTheComposer() {
        var draft = TFComposerDraft()
        draft.edit("  hello\n")
        XCTAssertEqual(draft.text, "  hello\n")
        draft.clear()
        XCTAssertEqual(draft.text, "")
    }

    func testEditingWhileListeningLeavesTheTypedTextAlone() {
        var draft = TFComposerDraft()
        draft.edit("typed")
        draft.listeningBegan()
        draft.hear("herd")
        draft.edit("heard")
        XCTAssertEqual(draft.text, "heard")
        draft.listeningEnded()
        XCTAssertEqual(draft.text, "typed")
    }
}

final class StatusTextTests: XCTestCase {

    func testShortStatusKeepsSpeedAndContext() {
        XCTAssertEqual(TFStatusText.short("prefill 23 tok 31.2 tok/s · decode 120 tok 11.0 tok/s · ctx 143 · peak 4.3 GB"),
                       "11.0 tok/s · ctx 143")
        XCTAssertEqual(TFStatusText.short("prefill 23 tok 31.2 tok/s · decode 120 tok 11.0 tok/s · ctx 143 · peak 4.3 GB · stopped"),
                       "11.0 tok/s · ctx 143")
    }

    func testShortStatusKeepsTheFirstPartOfAnythingElse() {
        XCTAssertEqual(TFStatusText.short("loaded Qwen4-35B-A3B-NVFP4 in 4.8 s · cache 1536 MB · peak 4.3 GB"),
                       "loaded Qwen4-35B-A3B-NVFP4 in 4.8 s")
        XCTAssertEqual(TFStatusText.short("limit 5.1 GB available"), "limit 5.1 GB available")
        XCTAssertEqual(TFStatusText.short(""), "")
        XCTAssertEqual(TFStatusText.short("decode"), "decode")
    }
}
