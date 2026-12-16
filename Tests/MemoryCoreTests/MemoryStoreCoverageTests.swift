import Foundation
import XCTest
@testable import MemoryCore

final class MemoryStoreCoverageTests: XCTestCase {
    private func temporaryURL(named name: String = "memory.json") throws -> URL {
        let root = ProcessInfo.processInfo.environment["TF_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = root.appendingPathComponent("memory-coverage-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("nested").appendingPathComponent(name)
    }

    // MARK: Store

    func testEveryMemoryKindRoundTripsThroughFileStoreAndExport() throws {
        let url = try temporaryURL()
        let store = FileMemoryStore(url: url)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let items = MemoryItem.Kind.allCases.enumerated().map { index, kind in
            MemoryItem(text: "\(kind.rawValue) note", kind: kind,
                       createdAt: base.addingTimeInterval(Double(index)),
                       pinned: kind == .preference)
        }
        for item in items { _ = try store.apply(.save(item)) }

        let reopened = try FileMemoryStore(url: url).items()
        XCTAssertEqual(Set(reopened.map(\.id)), Set(items.map(\.id)))
        for item in items {
            let saved = try XCTUnwrap(reopened.first { $0.id == item.id })
            XCTAssertEqual(saved.text, item.text)
            XCTAssertEqual(saved.kind, item.kind)
            XCTAssertEqual(saved.createdAt, item.createdAt)
            XCTAssertEqual(saved.pinned, item.pinned)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let exported = try decoder.decode([MemoryItem].self, from: store.export())
        XCTAssertEqual(exported, reopened.sorted(by: MemoryItem.comesFirst))
        XCTAssertEqual(Set(exported.map(\.kind)), Set(MemoryItem.Kind.allCases))
    }

    func testCanSaveBoundariesAndSaveTrimsTheStoredText() throws {
        XCTAssertFalse(MemoryItem(text: "", kind: .fact).canSave)
        XCTAssertFalse(MemoryItem(text: " \n\t ", kind: .fact).canSave)
        XCTAssertTrue(MemoryItem(text: "a", kind: .fact).canSave)
        XCTAssertTrue(MemoryItem(text: String(repeating: "x", count: MemoryItem.maximumTextLength),
                                 kind: .note).canSave)
        XCTAssertFalse(MemoryItem(text: String(repeating: "x", count: MemoryItem.maximumTextLength + 1),
                                  kind: .note).canSave)
        // The limit is on the supplied text, before trimming.
        let padded = " " + String(repeating: "x", count: MemoryItem.maximumTextLength) + " "
        XCTAssertFalse(MemoryItem(text: padded, kind: .note).canSave)

        let store = InMemoryStore()
        let saved = try XCTUnwrap(store.apply(.save(MemoryItem(text: " \n trimmed \t", kind: .fact))).first)
        XCTAssertEqual(saved.text, "trimmed")
    }

    func testSavingAnExistingIDUpdatesInPlaceAndPreservesCreationTime() throws {
        let store = InMemoryStore()
        let id = UUID()
        let first = MemoryItem(id: id, text: "  first  ", kind: .note,
                               createdAt: Date(timeIntervalSince1970: 100), pinned: false)
        let inserted = try XCTUnwrap(store.apply(.save(first)).first)
        XCTAssertEqual(inserted.text, "first")
        XCTAssertEqual(inserted.createdAt, first.createdAt)

        let update = MemoryItem(id: id, text: "  second  ", kind: .fact,
                                createdAt: Date(timeIntervalSince1970: 999), pinned: true)
        let updated = try store.apply(.save(update))
        XCTAssertEqual(updated.count, 1)
        let item = try XCTUnwrap(updated.first)
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.text, "second")
        XCTAssertEqual(item.kind, .fact)
        XCTAssertTrue(item.pinned)
        XCTAssertEqual(item.createdAt, first.createdAt)
    }

    func testDistinctIDsWithTheSameTextAreStoredIndependentlyAndDeleteMissingIsNoOp() throws {
        let store = InMemoryStore()
        let first = MemoryItem(text: "Same words", kind: .fact)
        let second = MemoryItem(text: "Same words", kind: .note)
        _ = try store.apply(.save(first))
        _ = try store.apply(.save(second))
        XCTAssertEqual(try store.items().count, 2)
        XCTAssertEqual(Set(try store.items().map(\.id)), [first.id, second.id])

        let before = try store.items()
        XCTAssertEqual(try store.apply(.delete(UUID())), before)
        XCTAssertEqual(try store.items().count, 2)
    }

    func testComesFirstOrdersPinnedThenNewestThenID() {
        let older = Date(timeIntervalSince1970: 10)
        let newer = Date(timeIntervalSince1970: 20)
        let lowID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let highID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let pinnedOld = MemoryItem(text: "pinned old", kind: .note, createdAt: older, pinned: true)
        let pinnedNew = MemoryItem(text: "pinned new", kind: .note, createdAt: newer, pinned: true)
        let unpinnedNewLowID = MemoryItem(id: lowID, text: "new low", kind: .fact, createdAt: newer)
        let unpinnedNewHighID = MemoryItem(id: highID, text: "new high", kind: .fact, createdAt: newer)
        let unpinnedOld = MemoryItem(text: "old", kind: .fact, createdAt: older)

        let sorted = [unpinnedOld, unpinnedNewHighID, pinnedOld, unpinnedNewLowID, pinnedNew]
            .sorted(by: MemoryItem.comesFirst)
        XCTAssertEqual(sorted.map(\.text), ["pinned new", "pinned old", "new low", "new high", "old"])
    }

    func testOversizedAndBlankFileChangesLeaveThePreviousSnapshotOnDisk() throws {
        let url = try temporaryURL()
        let store = FileMemoryStore(url: url)
        let kept = MemoryItem(text: "Kept", kind: .fact)
        _ = try store.apply(.save(kept))

        for bad in ["", " \n ", String(repeating: "x", count: MemoryItem.maximumTextLength + 1)] {
            XCTAssertThrowsError(try store.apply(.save(MemoryItem(text: bad, kind: .note))))
        }
        XCTAssertEqual(try FileMemoryStore(url: url).items().map(\.id), [kept.id])
    }

    func testFileStoreWritesIntoMissingNestedDirectoriesAndDeleteAllRemovesTheFile() throws {
        let url = try temporaryURL(named: "deep.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
        let store = FileMemoryStore(url: url)
        _ = try store.apply(.save(MemoryItem(text: "Nested", kind: .result)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

final class MemoryAssistantRoutingTests: XCTestCase {
    func testRetrievalNormalizesTextIgnoresCommonAndSingleCharacterWords() {
        let memory = [
            MemoryItem(text: "Café reservation in Malmö", kind: .fact),
            MemoryItem(text: "A cat named Miso", kind: .note),
            MemoryItem(text: "Category theory notes", kind: .note),
            MemoryItem(text: "Catalogue of tables", kind: .note),
        ]
        // Full-width letters fold, diacritics fold, case folds; "where", "is", "my" are common words.
        let matches = MemoryRetrieval.relevant(to: "ＷＨＥＲＥ is my CAFE?", in: memory)
        XCTAssertEqual(matches.map(\.text), ["Café reservation in Malmö"])

        XCTAssertEqual(MemoryRetrieval.relevant(to: "a", in: memory), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "where is it", in: memory), [])
        // Whole words only: "cat" does not match "Category" or "Catalogue".
        XCTAssertEqual(MemoryRetrieval.relevant(to: "cat", in: memory).map(\.text), ["A cat named Miso"])
    }

    func testRetrievalLimitZeroOrNegativeReturnsNothing() {
        let memory = [MemoryItem(text: "Hinge notes", kind: .fact)]
        XCTAssertTrue(MemoryRetrieval.relevant(to: "hinge", in: memory, limit: 0).isEmpty)
        XCTAssertTrue(MemoryRetrieval.relevant(to: "hinge", in: memory, limit: -3).isEmpty)
    }

    func testRetrievalTieBreakersFollowPinRecencyThenID() {
        let older = Date(timeIntervalSince1970: 10)
        let newer = Date(timeIntervalSince1970: 20)
        let lowID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let highID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let pinned = MemoryItem(text: "hinge pinned", kind: .preference, createdAt: older, pinned: true)
        let newerLow = MemoryItem(id: lowID, text: "hinge newer low", kind: .fact, createdAt: newer)
        let newerHigh = MemoryItem(id: highID, text: "hinge newer high", kind: .fact, createdAt: newer)
        let olderItem = MemoryItem(text: "hinge older", kind: .note, createdAt: older)
        let items = [olderItem, newerHigh, pinned, newerLow]

        XCTAssertEqual(MemoryRetrieval.relevant(to: "hinge", in: items, limit: 4).map(\.text),
                       ["hinge pinned", "hinge newer low", "hinge newer high", "hinge older"])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "hinge", in: items, limit: 2).map(\.text),
                       ["hinge pinned", "hinge newer low"])
    }

    func testComposeReplacesNULAndRejectsBlankMessages() throws {
        let request = try MemoryAssistant.compose(message: "  hi\0there  ", memory: [])
        XCTAssertEqual(request.userMessage, "hi\u{FFFD}there")
        XCTAssertEqual(request.memoryIDs, [])

        for blank in ["", "   ", "\n\t \n"] {
            XCTAssertThrowsError(try MemoryAssistant.compose(message: blank, memory: [])) { error in
                guard case AssistantError.emptyMessage = error else {
                    return XCTFail("expected emptyMessage, got \(error)")
                }
            }
        }
    }

    func testComposeSkipsAnEntryWhoseEscapedLineWouldExceedTheBudget() throws {
        // The raw excerpt is 190 bytes, but each "<" is escaped to six bytes in the prompt. The pinned item ranks
        // first and is skipped; the second item still fits and supplies the memory ID.
        let huge = MemoryItem(text: "hinge " + String(repeating: "<", count: 184), kind: .note, pinned: true)
        let small = MemoryItem(text: "hinge table", kind: .fact)
        let request = try MemoryAssistant.compose(message: "hinge", memory: [huge, small])
        XCTAssertEqual(request.memoryIDs, [small.id])
        XCTAssertFalse(request.prompt.contains(String(repeating: "<", count: 184)))
        XCTAssertTrue(request.prompt.contains("hinge table"))
        let suffix = "\nCurrent user message:\nhinge"
        XCTAssertTrue(request.prompt.hasSuffix(suffix))
        XCTAssertLessThanOrEqual(request.prompt.utf8.count - suffix.utf8.count,
                                 MemoryAssistant.maximumMemoryBytes)
    }

    func testExcerptBoundaryRespectsUTF8CharactersAndByteCap() throws {
        let exact = MemoryItem(text: "tone " + String(repeating: "a", count: 185), kind: .fact)
        let over = MemoryItem(text: "tofu " + String(repeating: "b", count: 186), kind: .fact)
        let emoji = MemoryItem(text: "tea " + String(repeating: "🍵", count: 60), kind: .fact)

        let exactRequest = try MemoryAssistant.compose(message: "tone", memory: [exact])
        XCTAssertTrue(exactRequest.prompt.contains("\"text\":\"tone " + String(repeating: "a", count: 185) + "\""))
        XCTAssertFalse(exactRequest.prompt.contains("…"))

        let overRequest = try MemoryAssistant.compose(message: "tofu", memory: [over])
        XCTAssertTrue(overRequest.prompt.contains("tofu " + String(repeating: "b", count: 182) + "…"))
        XCTAssertEqual(overRequest.memoryIDs, [over.id])

        let emojiRequest = try MemoryAssistant.compose(message: "tea", memory: [emoji])
        XCTAssertEqual(emojiRequest.memoryIDs, [emoji.id])
        XCTAssertTrue(emojiRequest.prompt.contains("tea " + String(repeating: "🍵", count: 45) + "…"))
        let suffix = "\nCurrent user message:\ntea"
        XCTAssertTrue(emojiRequest.prompt.hasSuffix(suffix))
        XCTAssertLessThanOrEqual(emojiRequest.prompt.utf8.count - suffix.utf8.count,
                                 MemoryAssistant.maximumMemoryBytes)
    }

    func testTensorFoldPersonalityAddsInstructionWithoutChangingMessageOrMemoryIDs() throws {
        let item = MemoryItem(text: "My telescope is a Dobsonian.", kind: .fact)
        let standard = try MemoryAssistant.compose(message: "What is my telescope?", memory: [item],
                                                   personality: .standard)
        let fold = try MemoryAssistant.compose(message: "What is my telescope?", memory: [item],
                                               personality: .tensorFold)
        XCTAssertEqual(standard.userMessage, fold.userMessage)
        XCTAssertEqual(standard.memoryIDs, fold.memoryIDs)
        XCTAssertFalse(standard.prompt.hasPrefix("You are TensorFold"))
        XCTAssertTrue(fold.prompt.hasPrefix("You are TensorFold"))
        XCTAssertTrue(fold.prompt.contains("You have no senses or awareness"))
        XCTAssertTrue(fold.prompt.hasSuffix("\nCurrent user message:\nWhat is my telescope?"))
    }

    @MainActor
    func testSendPassesPersonalityAndPropagatesEngineFailure() throws {
        let engine = StubEngine()
        let item = MemoryItem(text: "My telescope is a Dobsonian.", kind: .fact)
        let request = try MemoryAssistant.send(message: "What is my telescope?", memory: [item],
                                               engine: engine, personality: .tensorFold)
        XCTAssertEqual(engine.requests, [request])
        XCTAssertTrue(request.prompt.hasPrefix("You are TensorFold"))

        engine.failure = StubError.failed
        XCTAssertThrowsError(try MemoryAssistant.send(message: "Again", memory: [], engine: engine)) { error in
            guard case StubError.failed = error else { return XCTFail("unexpected error \(error)") }
        }
        XCTAssertEqual(engine.requests.count, 1)
    }

    private enum StubError: Error { case failed }

    @MainActor
    private final class StubEngine: AssistantEngine {
        var requests: [AssistantRequest] = []
        var failure: Error?

        func submit(_ request: AssistantRequest) throws {
            if let failure { throw failure }
            requests.append(request)
        }
    }
}
