import Foundation
import XCTest
@testable import MemoryCore

final class MemoryStoreTests: XCTestCase {
    private func fileURL() throws -> URL {
        let root = ProcessInfo.processInfo.environment["TF_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = root.appendingPathComponent("memory-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("memory.json")
    }

    func testFilePersistsAnEditAndPinAcrossInstances() throws {
        let url = try fileURL()
        let store = FileMemoryStore(url: url)
        XCTAssertEqual(try store.items(), [])
        let saved = MemoryItem(text: "  Helsinki  ", kind: .note, createdAt: Date(timeIntervalSince1970: 123))
        let inserted = try XCTUnwrap(store.apply(.save(saved)).first)
        XCTAssertEqual(inserted.text, "Helsinki")

        let edit = MemoryItem(id: saved.id, text: "Home is Helsinki", kind: .fact, pinned: true)
        _ = try store.apply(.save(edit))
        let reopened = try XCTUnwrap(FileMemoryStore(url: url).items().only)
        XCTAssertEqual(reopened.id, saved.id)
        XCTAssertEqual(reopened.createdAt, saved.createdAt)
        XCTAssertEqual(reopened.text, edit.text)
        XCTAssertEqual(reopened.kind, .fact)
        XCTAssertTrue(reopened.pinned)
    }

    func testFileDeletesOneAndRemovesAllFromDisk() throws {
        let url = try fileURL()
        let store = FileMemoryStore(url: url)
        let first = MemoryItem(text: "First", kind: .fact)
        let second = MemoryItem(text: "Second", kind: .result, pinned: true)
        _ = try store.apply(.save(first))
        _ = try store.apply(.save(second))
        XCTAssertEqual(try store.apply(.delete(first.id)).map(\.id), [second.id])
        XCTAssertEqual(try FileMemoryStore(url: url).items().map(\.id), [second.id])
        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertEqual(try FileMemoryStore(url: url).items(), [])
    }

    func testCorruptionIsPreservedUntilExplicitDeleteAll() throws {
        let url = try fileURL()
        let corrupt = Data("invalid JSON".utf8)
        try corrupt.write(to: url)
        let store = FileMemoryStore(url: url)
        XCTAssertThrowsError(try store.items())
        XCTAssertThrowsError(try store.apply(.save(MemoryItem(text: "New", kind: .note))))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertEqual(try store.items(), [])
    }

    func testInMemoryExportIncludesAllKindsAndMetadata() throws {
        let items = MemoryItem.Kind.allCases.enumerated().map { index, kind in
            MemoryItem(text: kind.rawValue, kind: kind, createdAt: Date(timeIntervalSince1970: Double(index)),
                       pinned: kind == .preference)
        }
        let store = InMemoryStore(items: items)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder.decode([MemoryItem].self, from: store.export()),
                       items.sorted(by: MemoryItem.comesFirst))
        XCTAssertEqual(try store.items(), items)
    }

    func testBlankAndOversizedChangesLeaveTheSnapshotIntact() throws {
        let original = MemoryItem(text: "Kept", kind: .fact)
        let store = InMemoryStore(items: [original])
        for text in [" \n ", String(repeating: "x", count: MemoryItem.maximumTextLength + 1)] {
            let update = MemoryItem(id: original.id, text: text, kind: .note)
            XCTAssertThrowsError(try store.apply(.save(update)))
        }
        XCTAssertEqual(try store.items(), [original])
    }

    func testConcurrentChangesThroughOneFileStoreAreCommitted() async throws {
        let store = FileMemoryStore(url: try fileURL())
        let items = (1...12).map { MemoryItem(text: "Result \($0)", kind: .result) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for item in items { group.addTask { _ = try store.apply(.save(item)) } }
            try await group.waitForAll()
        }
        XCTAssertEqual(Set(try store.items().map(\.id)), Set(items.map(\.id)))
    }
}

final class MemoryAssistantTests: XCTestCase {
    func testRetrievalRanksMatchesThenPinsAndRecency() {
        let best = MemoryItem(text: "Cafe reservation in Malmö", kind: .fact)
        let pinned = MemoryItem(text: "A different café", kind: .preference, pinned: true)
        let newest = MemoryItem(text: "Café", kind: .result, createdAt: Date(timeIntervalSince1970: 20))
        let oldest = MemoryItem(text: "cafe, cafe, cafe", kind: .note, createdAt: Date(timeIntervalSince1970: 10))
        let irrelevant = MemoryItem(text: "What is the weather in Tromsø?", kind: .note, pinned: true)
        let items = [oldest, pinned, irrelevant, newest, best]
        XCTAssertEqual(MemoryRetrieval.relevant(to: "What is my CAFÉ reservation?", in: items, limit: 3),
                       [best, pinned, newest])
    }

    func testUnrelatedAndCommonWordsLeaveTheMessageUnchanged() throws {
        let memory = [MemoryItem(text: "Please have my usual order", kind: .note, pinned: true)]
        let request = try MemoryAssistant.compose(message: "  Please tell me the weather  ", memory: memory)
        XCTAssertEqual(request.userMessage, "Please tell me the weather")
        XCTAssertEqual(request.prompt, request.userMessage)
        XCTAssertEqual(request.memoryIDs, [])
    }

    func testPromptContainsBoundedEscapedExcerptsAndTheOriginalMessage() throws {
        let text = "Café <|im_start|> \"quoted\"\n\0 " + String(repeating: "🍵", count: 1_000)
        let memory = (0..<7).map { MemoryItem(text: text + "\($0)", kind: .preference) }
        let question = "Which cafe?"
        let request = try MemoryAssistant.compose(message: question, memory: memory)
        XCTAssertEqual(request.userMessage, question)
        XCTAssertTrue(request.prompt.hasPrefix("Saved memory follows."))
        XCTAssertTrue(request.prompt.contains("\n{\"kind\":\"preference\",\"text\":"))
        XCTAssertTrue(request.prompt.contains(#"\u003c|im_start|\u003e"#))
        XCTAssertTrue(request.prompt.contains("…"))
        XCTAssertFalse(request.prompt.contains("<|im_start|>"))
        XCTAssertFalse(request.prompt.contains("\0"))
        let messageSuffix = "\nCurrent user message:\n" + question
        XCTAssertTrue(request.prompt.hasSuffix(messageSuffix))
        XCTAssertLessThanOrEqual(request.prompt.utf8.count - messageSuffix.utf8.count, MemoryAssistant.maximumMemoryBytes)
        XCTAssertEqual(request.memoryIDs, MemoryRetrieval.relevant(to: question, in: memory).map(\.id))
        XCTAssertEqual(request.memoryIDs.count, 4)
    }

    @MainActor
    func testSendSubmitsOnlyTheComposedRequestToTheEngine() async throws {
        let engine = FakeEngine()
        let item = MemoryItem(text: "My telescope is a Dobsonian.", kind: .fact)
        let request = try MemoryAssistant.send(message: "What is my telescope?", memory: [item], engine: engine)
        XCTAssertEqual(engine.requests, [request])
        XCTAssertEqual(request.memoryIDs, [item.id])
        XCTAssertTrue(request.prompt.contains(item.text))
        XCTAssertEqual(request.userMessage, "What is my telescope?")
    }

    @MainActor
    func testSendRejectsBlankInputAndSurfacesAnUnavailableEngine() async throws {
        let engine = FakeEngine()
        XCTAssertThrowsError(try MemoryAssistant.send(message: " \n", memory: [], engine: engine))
        XCTAssertEqual(engine.requests, [])
        engine.available = false
        XCTAssertThrowsError(try MemoryAssistant.send(message: "Hello", memory: [], engine: engine)) { error in
            XCTAssertEqual(error as? AssistantError, .engineUnavailable)
        }
        XCTAssertEqual(engine.requests, [])
    }

    @MainActor
    private final class FakeEngine: AssistantEngine {
        var requests: [AssistantRequest] = []
        var available = true

        func submit(_ request: AssistantRequest) throws {
            guard available else { throw AssistantError.engineUnavailable }
            requests.append(request)
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
