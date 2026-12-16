import XCTest
@testable import VoiceCore

final class SentenceChunkerEdgeCaseTests: XCTestCase {
    /// Pushes every piece in order and returns all emitted sentences, including the final flush.
    private func spoken(_ pieces: [String]) -> [String] {
        var chunker = SentenceChunker()
        var out: [String] = []
        for piece in pieces { out += chunker.push(piece) }
        if let rest = chunker.flush() { out.append(rest) }
        return out
    }

    private func spoken(_ text: String) -> [String] {
        var chunker = SentenceChunker()
        var out = chunker.push(text)
        if let rest = chunker.flush() { out.append(rest) }
        return out
    }

    // MARK: Empty and whitespace

    func testEmptyInputProducesNothing() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push(""), [])
        XCTAssertNil(chunker.flush())
    }

    func testWhitespaceOnlyInputProducesNothing() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("   \t\n  \r\n "), [])
        XCTAssertNil(chunker.flush())
    }

    func testWhitespaceBetweenSentencesIsTrimmedAndNotEmitted() {
        XCTAssertEqual(spoken("  \n\n  First one.   \n\n   Second two!  "),
                       ["First one.", "Second two!"])
    }

    func testFlushReturnsNilWhenNothingSpeakableRemains() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("---\n"), [])
        XCTAssertNil(chunker.flush())
    }

    // MARK: Abbreviations

    func testAbbreviationIsCurrentlyCutAtThePeriod() {
        // Suspected limitation: SentenceChunker.swift:30-31 has no abbreviation guard, so "Dr." ends a piece.
        XCTAssertEqual(spoken("Dr. Smith arrived. Then he left."),
                       ["Dr.", "Smith arrived.", "Then he left."])
    }

    func testMultiDotAbbreviationIsAlsoCut() {
        XCTAssertEqual(spoken("Use e.g. this one. Done."), ["Use e.g.", "this one.", "Done."])
    }

    func testListMarkerNumberIsNotTreatedAsASentence() {
        // Prefix "1." has no letter, so the list marker does not cut; flush keeps the line intact.
        XCTAssertEqual(spoken("1. First item"), ["1. First item"])
    }

    func testInitialsAreCutAtEachPeriod() {
        XCTAssertEqual(spoken("J. K. Rowling wrote it. Yes."), ["J.", "K.", "Rowling wrote it.", "Yes."])
    }

    // MARK: Decimals and version numbers

    func testDecimalNumberStaysIntact() {
        XCTAssertEqual(spoken("It is 3.5 metres long. Ok."), ["It is 3.5 metres long.", "Ok."])
    }

    func testVersionNumberWithSeveralDotsStaysIntact() {
        XCTAssertEqual(spoken("Version 1.2.3 shipped. Next."), ["Version 1.2.3 shipped.", "Next."])
    }

    func testSentenceEndingInADecimalNumberWaitsForWhitespaceOrFlush() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("It costs 3.5"), [])
        XCTAssertEqual(chunker.push("."), [])
        XCTAssertEqual(chunker.push(" "), ["It costs 3.5."])
        XCTAssertNil(chunker.flush())
    }

    func testDecimalPointDoesNotCountAsSentenceEnd() {
        XCTAssertEqual(spoken("The value is exactly 2.75 and stays that way. Done."),
                       ["The value is exactly 2.75 and stays that way.", "Done."])
    }

    // MARK: Quotes and repeated punctuation

    func testClosingQuoteAfterPeriodDoesNotCutEarly() {
        XCTAssertEqual(spoken("He said \"Hi.\" Then he left. Bye."),
                       ["He said \"Hi.\" Then he left.", "Bye."])
    }

    func testQuotesArePreservedInTheSpeakableOutput() {
        XCTAssertEqual(spoken("She asked \"Why?\" Twice."), ["She asked \"Why?\" Twice."])
    }

    func testEarlyWordCutCanLandBetweenQuotedSentenceAndItsAttribution() {
        XCTAssertEqual(spoken("She asked, \"Are you sure?\" He nodded."),
                       ["She asked, \"Are you sure?\" He", "nodded."])
    }

    func testPeriodFollowedBySpaceInsideAQuoteCutsInsideTheQuote() {
        // Suspected limitation: the scanner has no quote awareness, so a full stop inside quotes cuts there.
        XCTAssertEqual(spoken("She said \"Hello. World.\" Then left."),
                       ["She said \"Hello.", "World.\" Then left."])
    }

    func testRepeatedSentencePunctuationStaysTogether() {
        XCTAssertEqual(spoken("Wait... What?! Really?! Yes."),
                       ["Wait...", "What?!", "Really?!", "Yes."])
    }

    func testPunctuationWithoutFollowingWhitespaceDoesNotCut() {
        XCTAssertEqual(spoken("One.Two!Three?Four."), ["One.Two!Three?Four."])
    }

    // MARK: Emoji

    func testEmojiOnlyInputIsNotSpeakable() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("😀🎉🚀"), [])
        XCTAssertNil(chunker.flush())
    }

    func testEmojiOnlySentenceIsSkippedAndDoesNotConsumeTheFirstPiece() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("🎉🎉🎉\n"), [])
        XCTAssertEqual(chunker.push("One two three four five six seven "), ["One two three four five six"])
    }

    func testEmojiInsideTextIsKeptAndDoesNotCountAsAWord() {
        XCTAssertEqual(spoken("😀 😀 😀 😀 😀 😀 hello world"), ["😀 😀 😀 😀 😀 😀 hello world"])
    }

    func testEmojiSentenceWithWordsCutsAtItsPeriod() {
        XCTAssertEqual(spoken("Hi 😀 there. Bye 😀."), ["Hi 😀 there.", "Bye 😀."])
    }

    func testEmojiPrefixDoesNotMakePunctuationSpeakable() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("🎉. "), [])
        XCTAssertNil(chunker.flush())
    }

    // MARK: Very long sentences and streaming partial input

    func testVeryLongSentenceSinglePushEmitsWholeSentenceThenTail() {
        let words = (1...500).map { "word\($0)" }
        let sentence = words.joined(separator: " ") + "."
        let out = spoken(sentence + " End.")
        XCTAssertEqual(out, [sentence, "End."])
    }

    func testVeryLongSentenceStreamedWordByWordPreservesEveryWord() {
        let words = (1...500).map { "word\($0)" }
        var pieces = words.map { $0 + " " }
        pieces[words.count - 1] = words.last! + "."
        pieces.append(" End.")
        let out = spoken(pieces)
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0], words.prefix(6).joined(separator: " "))
        XCTAssertEqual(out[1], words.dropFirst(6).joined(separator: " ") + ".")
        XCTAssertEqual(out[2], "End.")
        XCTAssertEqual(out.joined(separator: " ").split(separator: " ").count, words.count + 1)
    }

    func testVeryLongSingleWordIsBufferedUntilFlush() {
        let word = String(repeating: "a", count: 50_000) + "."
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push(word), [])
        XCTAssertEqual(chunker.flush(), word)
    }

    func testStreamingPartialInputSplitsAcrossDecimalAndPunctuation() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("It is 3"), [])
        XCTAssertEqual(chunker.push(".5 met"), [])
        XCTAssertEqual(chunker.push("res long"), [])
        XCTAssertEqual(chunker.push("."), [])
        XCTAssertEqual(chunker.push(" "), ["It is 3.5 metres long."])
        XCTAssertEqual(chunker.push("Next"), [])
        XCTAssertEqual(chunker.push(" one!"), [])
        XCTAssertEqual(chunker.flush(), "Next one!")
    }

    func testStreamingCharacterByCharacterEmitsEarlyWordPieceThenSentences() {
        let text = "One two three four five six seven eight. \"Quoted.\" Done!"
        XCTAssertEqual(spoken(text.map(String.init)),
                       ["One two three four five six", "seven eight.", "\"Quoted.\" Done!"])
    }

    func testPunctuationAlreadyInTheFirstPushSkipsTheEarlyWordCut() {
        // The early-word cut runs only after the scan loop finds no boundary, so a whole first
        // sentence pushed at once stays whole even when it has more than six words.
        XCTAssertEqual(spoken("One two three four five six seven eight. Next."),
                       ["One two three four five six seven eight.", "Next."])
    }

    func testStreamingSplitAcrossSurrogatePairsDoesNotCrash() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("Hi 👨‍👩‍👧‍👦 fam"), [])
        XCTAssertEqual(chunker.push("ily. "), ["Hi 👨‍👩‍👧‍👦 family."])
        XCTAssertNil(chunker.flush())
    }

    func testLeadingWhitespaceFromEarlyWordCutIsTrimmedLater() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("One two three four five six   seven "), ["One two three four five six"])
        XCTAssertEqual(chunker.push("eight nine. "), ["seven eight nine."])
        XCTAssertNil(chunker.flush())
    }

    // MARK: First-piece rules across boundaries

    func testClauseCutOnlyAppliesToTheFirstPiece() {
        XCTAssertEqual(spoken("First sentence is here. Well then my friend, the rest follows now."),
                       ["First sentence is here.", "Well then my friend, the rest follows now."])
    }

    func testNumberOnlyWordsDoNotCountTowardEarlyWords() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("1 2 3 4 5 6 seven eight "), [])
        XCTAssertEqual(chunker.flush(), "1 2 3 4 5 6 seven eight")
    }

    func testFlushResetsTheChunkerForAReusedInstance() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.flush(), nil)
        XCTAssertEqual(chunker.push("One two three four five six seven "), ["One two three four five six"])
        XCTAssertEqual(chunker.flush(), "seven")
        XCTAssertEqual(chunker.push("One two three four five six seven "), ["One two three four five six"])
    }

    func testSpeakableStripsMarkdownAndRejectsSymbolOnlyText() {
        XCTAssertEqual(SentenceChunker.speakable("**bold** and `code`"), "bold and code")
        XCTAssertEqual(SentenceChunker.speakable("[label](https://example.com)"), "label")
        XCTAssertEqual(SentenceChunker.speakable("```swift\nlet x = 1\n```"), "let x = 1")
        XCTAssertEqual(SentenceChunker.speakable("snake_case name"), "snake case name")
        XCTAssertEqual(SentenceChunker.speakable("| a | b |"), "a b")
        XCTAssertEqual(SentenceChunker.speakable("*** --- ~~~"), "")
        XCTAssertEqual(SentenceChunker.speakable("   \n"), "")
    }
}
