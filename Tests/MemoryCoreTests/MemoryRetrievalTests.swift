import Foundation
import XCTest
@testable import MemoryCore

final class MemoryRetrievalTests: XCTestCase {
    func testRanksByDistinctTermMatchesThenPinRecencyAndID() {
        let ids = (0..<2).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let twoTerms = MemoryItem(id: ids[1], text: "Coffee and glacier hike", kind: .fact,
                                  createdAt: Date(timeIntervalSince1970: 1))
        let oneTermNewer = MemoryItem(id: ids[0], text: "Glacier only", kind: .note,
                                      createdAt: Date(timeIntervalSince1970: 30))
        let oneTermPinned = MemoryItem(id: ids[0], text: "Glacier pinned", kind: .preference,
                                       createdAt: Date(timeIntervalSince1970: 10), pinned: true)
        let oneTermOlder = MemoryItem(id: ids[0], text: "Glacier old", kind: .result,
                                      createdAt: Date(timeIntervalSince1970: 5))
        let oneTermTiedLowID = MemoryItem(id: ids[0], text: "Glacier low", kind: .note,
                                          createdAt: Date(timeIntervalSince1970: 20))
        let oneTermTiedHighID = MemoryItem(id: ids[1], text: "Glacier high", kind: .note,
                                           createdAt: Date(timeIntervalSince1970: 20))
        let unrelated = MemoryItem(id: ids[1], text: "Weather only", kind: .fact,
                                   createdAt: Date(timeIntervalSince1970: 40), pinned: true)
        let items = [unrelated, oneTermTiedHighID, oneTermOlder, oneTermNewer, twoTerms, oneTermTiedLowID, oneTermPinned]

        let ranked = MemoryRetrieval.relevant(to: "glacier coffee", in: items, limit: 10)
        XCTAssertEqual(ranked, [twoTerms, oneTermPinned, oneTermNewer, oneTermTiedLowID, oneTermTiedHighID, oneTermOlder])
        XCTAssertEqual(ranked.map(\.id), [ids[1], ids[0], ids[0], ids[0], ids[1], ids[0]])
    }

    func testRepeatedQueryTermsDoNotInflateTheScore() {
        let repeated = MemoryItem(text: "glacier", kind: .note)
        let twoTerms = MemoryItem(text: "glacier coffee", kind: .note)
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier glacier glacier", in: [repeated]),
                       [repeated])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier glacier coffee", in: [repeated, twoTerms]),
                       [twoTerms, repeated])
    }

    func testMatchesIgnoreCaseDiacriticsAndWidth() {
        let cafe = MemoryItem(text: "Café reservation", kind: .fact, createdAt: Date(timeIntervalSince1970: 2))
        let munich = MemoryItem(text: "München trip", kind: .note, createdAt: Date(timeIntervalSince1970: 1))
        let fullWidth = MemoryItem(text: "ＣＡＦＥ", kind: .note, createdAt: Date(timeIntervalSince1970: 1))
        let items = [cafe, munich, fullWidth]

        XCTAssertEqual(MemoryRetrieval.relevant(to: "CAFE", in: items), [cafe, fullWidth])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "café", in: items), [cafe, fullWidth])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "MUENCHEN", in: items), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "munchen", in: items), [munich])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "MÜNCHEN", in: items), [munich])
    }

    func testPunctuationAndWhitespaceSeparateSearchTerms() {
        let item = MemoryItem(text: "Trip: Reykjavík, June; booked.", kind: .fact)
        XCTAssertEqual(MemoryRetrieval.relevant(to: "reykjavik\tjune...booked", in: [item]), [item])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "reykjavik,june", in: [item]), [item])
    }

    func testEmptyAndCommonOnlyQueriesReturnNothing() {
        let item = MemoryItem(text: "What is the answer to your question?", kind: .note, pinned: true)
        for query in ["", "   ", "\n\t", "?!", "  ...  ", "what is the", "Please tell me about this",
                      "a i x", "an", "to be or"] {
            XCTAssertEqual(MemoryRetrieval.relevant(to: query, in: [item]), [],
                           "Expected no matches for query: \(query)")
        }
    }

    func testEmptyMemoryAndZeroOrNegativeLimitReturnNothing() {
        let item = MemoryItem(text: "glacier", kind: .note)
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier", in: []), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier", in: [item], limit: 0), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier", in: [item], limit: -3), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier", in: [item], limit: 1), [item])
    }

    func testDefaultLimitCapsResultsAtFour() {
        let items = (0..<9).map {
            MemoryItem(text: "glacier \($0)", kind: .note,
                       createdAt: Date(timeIntervalSince1970: Double($0)))
        }
        let result = MemoryRetrieval.relevant(to: "glacier", in: items)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.map(\.createdAt), (5...8).reversed().map { Date(timeIntervalSince1970: Double($0)) })
        XCTAssertEqual(MemoryRetrieval.relevant(to: "glacier", in: items, limit: 100).count, 9)
    }

    func testCommonWordsNeverMatchOnTheirOwn() {
        let item = MemoryItem(text: "Please have my usual order", kind: .note)
        for query in ["please", "have", "my", "usual", "order"] {
            XCTAssertEqual(MemoryRetrieval.relevant(to: query, in: [item]),
                           query == "usual" || query == "order" ? [item] : [],
                           "Unexpected result for query: \(query)")
        }
        XCTAssertEqual(MemoryRetrieval.relevant(to: "what is my order", in: [item]), [item])
    }
}

final class MemoryComposeLimitTests: XCTestCase {
    func testMemoryItemCharacterLimitIsEnforcedAtTheBoundary() throws {
        let exact = MemoryItem(text: String(repeating: "x", count: MemoryItem.maximumTextLength), kind: .note)
        XCTAssertTrue(exact.canSave)
        let store = InMemoryStore()
        XCTAssertEqual(try store.apply(.save(exact)).count, 1)

        let over = MemoryItem(text: String(repeating: "x", count: MemoryItem.maximumTextLength + 1), kind: .note)
        XCTAssertFalse(over.canSave)
        XCTAssertThrowsError(try store.apply(.save(over))) { error in
            guard case MemoryStoreError.invalidText = error else {
                return XCTFail("Expected invalidText, got \(error)")
            }
        }
        XCTAssertEqual(try store.items().count, 1)
        XCTAssertEqual(try store.items().only?.text, exact.text)
    }

    func testMemoryItemLimitCountsExtendedGraphemesNotBytes() throws {
        let emoji = String(repeating: "🍵", count: MemoryItem.maximumTextLength)
        XCTAssertGreaterThan(emoji.utf8.count, MemoryItem.maximumTextLength)
        XCTAssertTrue(MemoryItem(text: emoji, kind: .note).canSave)
        let combining = "e" + String(repeating: "\u{0301}", count: 1)
        XCTAssertTrue(MemoryItem(text: combining, kind: .note).canSave)
        let overEmoji = String(repeating: "🍵", count: MemoryItem.maximumTextLength + 1)
        XCTAssertFalse(MemoryItem(text: overEmoji, kind: .note).canSave)
    }

    func testTrimmedSaveRejectsInputThatOnlyFitsBeforeTrimming() throws {
        let padded = "  " + String(repeating: "x", count: MemoryItem.maximumTextLength) + "\n"
        let store = InMemoryStore()
        XCTAssertThrowsError(try store.apply(.save(MemoryItem(text: padded, kind: .note)))) { error in
            guard case MemoryStoreError.invalidText = error else {
                return XCTFail("Expected invalidText, got \(error)")
            }
        }
        XCTAssertEqual(try store.items(), [])
    }

    func testRelevantCapsInjectedCandidatesAndComposeBoundsMemoryBytes() throws {
        let huge = String(repeating: "café ", count: 2_000)
        let memory = (0..<12).map {
            MemoryItem(text: huge + "item\($0)", kind: .preference, pinned: true)
        }
        let request = try MemoryAssistant.compose(message: "Where is the cafe?", memory: memory)
        XCTAssertLessThanOrEqual(request.memoryIDs.count, 4)
        XCTAssertEqual(request.memoryIDs, MemoryRetrieval.relevant(to: "Where is the cafe?", in: memory).map(\.id))
        let suffix = "\nCurrent user message:\nWhere is the cafe?"
        XCTAssertTrue(request.prompt.hasSuffix(suffix))
        XCTAssertLessThanOrEqual(request.prompt.utf8.count - suffix.utf8.count, MemoryAssistant.maximumMemoryBytes)
        XCTAssertTrue(request.prompt.contains("…"))
        XCTAssertFalse(request.prompt.contains(huge))
    }

    func testComposeTruncatesMultibyteExcerptsWithoutSplittingCharacters() throws {
        let text = "tea " + String(repeating: "🍵", count: 100) + " TAIL"
        let item = MemoryItem(text: text, kind: .note)
        let request = try MemoryAssistant.compose(message: "tea", memory: [item])
        XCTAssertEqual(request.memoryIDs, [item.id])
        let expected = "tea " + String(repeating: "🍵", count: 45) + "…"
        XCTAssertTrue(request.prompt.contains(expected))
        XCTAssertFalse(request.prompt.contains("TAIL"))
    }

    func testComposeWithLargeIrrelevantMemoryLeavesMessageAlone() throws {
        let memory = (0..<200).map {
            MemoryItem(text: String(repeating: "unrelated ", count: 100) + "\($0)", kind: .note)
        }
        let request = try MemoryAssistant.compose(message: "Where is the cafe?", memory: memory)
        XCTAssertEqual(request.memoryIDs, [])
        XCTAssertEqual(request.prompt, request.userMessage)
        XCTAssertEqual(request.userMessage, "Where is the cafe?")
    }

    func testComposeRejectsBlankMessageEvenWithMatchingMemory() {
        let item = MemoryItem(text: "glacier", kind: .fact)
        XCTAssertThrowsError(try MemoryAssistant.compose(message: " \n\t ", memory: [item])) { error in
            XCTAssertEqual(error as? AssistantError, .emptyMessage)
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
