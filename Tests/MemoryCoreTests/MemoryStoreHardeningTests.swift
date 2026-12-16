import Foundation
import XCTest
@testable import MemoryCore

final class MemoryStoreHardeningTests: XCTestCase {
    private func scratchFile(named name: String = "memory.json") throws -> URL {
        let root = ProcessInfo.processInfo.environment["TF_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = root.appendingPathComponent("memory-hardening-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(name)
    }

    private func encoded(_ items: [MemoryItem]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(items)
    }

    // MARK: - Persistence round trip

    func testRoundTripAcrossReloadPreservesEveryFieldAndKind() throws {
        let url = try scratchFile(named: "nested/deeper/memory.json")
        let items = [
            MemoryItem(text: "Fact text", kind: .fact, createdAt: Date(timeIntervalSince1970: 1_000)),
            MemoryItem(text: "Pref text", kind: .preference, createdAt: Date(timeIntervalSince1970: 2_000), pinned: true),
            MemoryItem(text: "Result text", kind: .result, createdAt: Date(timeIntervalSince1970: 3_000)),
            MemoryItem(text: "Note text", kind: .note, createdAt: Date(timeIntervalSince1970: 4_000), pinned: true),
        ]
        let store = FileMemoryStore(url: url)
        for item in items { _ = try store.apply(.save(item)) }

        let reopened = FileMemoryStore(url: url)
        XCTAssertEqual(try reopened.items(), items)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder.decode([MemoryItem].self, from: reopened.export()),
                       items.sorted(by: MemoryItem.comesFirst))
        // Export is deterministic across instances.
        let fresh = FileMemoryStore(url: url)
        XCTAssertEqual(try fresh.export(), try reopened.export())
    }

    func testEditPreservesIdentityAndCreationDateAcrossReload() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        let original = MemoryItem(text: "Draft", kind: .note, createdAt: Date(timeIntervalSince1970: 500))
        _ = try store.apply(.save(original))
        let edit = MemoryItem(id: original.id, text: "  Final  ", kind: .preference,
                              createdAt: Date(timeIntervalSince1970: 9_999), pinned: true)
        _ = try store.apply(.save(edit))

        let reloaded = try FileMemoryStore(url: url).items()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.id, original.id)
        XCTAssertEqual(reloaded.first?.createdAt, original.createdAt)
        XCTAssertEqual(reloaded.first?.text, "Final")
        XCTAssertEqual(reloaded.first?.kind, .preference)
        XCTAssertEqual(reloaded.first?.pinned, true)
    }

    // MARK: - Corrupt / truncated file recovery

    func testTruncatedStoreFileThrowsPreservesBytesAndRecoversOnDeleteAll() throws {
        let url = try scratchFile()
        let valid = try encoded([
            MemoryItem(text: "First", kind: .fact, createdAt: Date(timeIntervalSince1970: 10)),
            MemoryItem(text: "Second", kind: .note, createdAt: Date(timeIntervalSince1970: 20)),
        ])
        XCTAssertGreaterThan(valid.count, 8)
        let truncated = valid.prefix(valid.count / 2)
        try Data(truncated).write(to: url)

        let store = FileMemoryStore(url: url)
        XCTAssertThrowsError(try store.items())
        XCTAssertThrowsError(try store.apply(.save(MemoryItem(text: "New", kind: .fact))))
        XCTAssertEqual(try Data(contentsOf: url), Data(truncated))

        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.items(), [])

        let replacement = MemoryItem(text: "Recovered", kind: .fact)
        _ = try store.apply(.save(replacement))
        XCTAssertEqual(try FileMemoryStore(url: url).items().map(\.id), [replacement.id])
    }

    func testZeroByteAndWrongShapeFilesAreTreatedAsUnreadableUntilDeleteAll() throws {
        for bytes in [Data(), Data("{}".utf8), Data("null".utf8), Data("[{\"id\":".utf8)] {
            let url = try scratchFile()
            try bytes.write(to: url)
            let store = FileMemoryStore(url: url)
            XCTAssertThrowsError(try store.items(), "bytes: \(String(decoding: bytes, as: UTF8.self))")
            XCTAssertEqual(try store.apply(.deleteAll), [])
            XCTAssertEqual(try store.items(), [])
        }
    }

    func testDeleteAllOnMissingFileSucceedsWithoutCreatingAFile() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        XCTAssertEqual(try store.apply(.deleteAll), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.items(), [])
    }

    // MARK: - Snapshot / ordering consistency after deletes

    func testDeletingUnknownIDLeavesSnapshotAndBytesUnchanged() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        _ = try store.apply(.save(MemoryItem(text: "Keep", kind: .fact)))
        let before = try Data(contentsOf: url)
        let snapshot = try store.items()

        XCTAssertEqual(try store.apply(.delete(UUID())), snapshot)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testDeletesKeepRemainingOrderExportAndRetrievalConsistent() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        let first = MemoryItem(text: "Alpha telescope fact", kind: .fact, createdAt: Date(timeIntervalSince1970: 10))
        let middle = MemoryItem(text: "Beta telescope fact", kind: .fact, createdAt: Date(timeIntervalSince1970: 20))
        let last = MemoryItem(text: "Gamma telescope fact", kind: .preference, createdAt: Date(timeIntervalSince1970: 30), pinned: true)
        for item in [first, middle, last] { _ = try store.apply(.save(item)) }

        let afterDelete = try store.apply(.delete(middle.id))
        XCTAssertEqual(afterDelete.map(\.id), [first.id, last.id])

        let reloaded = try FileMemoryStore(url: url).items()
        XCTAssertEqual(reloaded.map(\.id), [first.id, last.id])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder.decode([MemoryItem].self, from: store.export()).map(\.id),
                       [last.id, first.id])

        XCTAssertEqual(MemoryRetrieval.relevant(to: "telescope", in: afterDelete).map(\.id),
                       [last.id, first.id])
        let request = try MemoryAssistant.compose(message: "telescope", memory: afterDelete)
        XCTAssertFalse(request.memoryIDs.contains(middle.id))
        XCTAssertEqual(Set(request.memoryIDs), Set([first.id, last.id]))
    }

    // MARK: - Dedupe / persistence quirks (current behavior)

    func testSavingTheSameIDUpdatesInPlaceWithoutDuplicating() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        let item = MemoryItem(text: "Original", kind: .fact)
        _ = try store.apply(.save(item))
        var changed = item
        changed.text = "Updated"
        let snapshot = try store.apply(.save(changed))
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(try FileMemoryStore(url: url).items().map(\.text), ["Updated"])
    }

    /// Documents that MemoryCore has no near-duplicate fact dedupe today:
    /// only identical IDs upsert; distinct IDs with identical text both persist.
    func testDistinctIDsWithIdenticalTextAreStoredSeparately() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        let a = MemoryItem(text: "Home is Helsinki", kind: .fact)
        let b = MemoryItem(text: "Home is Helsinki", kind: .fact)
        _ = try store.apply(.save(a))
        _ = try store.apply(.save(b))
        XCTAssertEqual(try FileMemoryStore(url: url).items().map(\.id), [a.id, b.id])
    }

    // MARK: - Ordering and size caps

    func testComesFirstOrdersPinnedThenNewestThenID() {
        let tieA = MemoryItem(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
                              text: "a", kind: .note, createdAt: Date(timeIntervalSince1970: 100))
        let tieB = MemoryItem(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!,
                              text: "b", kind: .note, createdAt: Date(timeIntervalSince1970: 100))
        let newer = MemoryItem(text: "newer", kind: .note, createdAt: Date(timeIntervalSince1970: 200))
        let pinnedOld = MemoryItem(text: "pinned", kind: .note, createdAt: Date(timeIntervalSince1970: 1), pinned: true)

        let sorted = [tieB, tieA, newer, pinnedOld].sorted(by: MemoryItem.comesFirst)
        XCTAssertEqual(sorted.map(\.id), [pinnedOld.id, newer.id, tieA.id, tieB.id])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "x", in: [], limit: 0), [])
        XCTAssertEqual(MemoryRetrieval.relevant(to: "x", in: [newer], limit: -1), [])
    }

    func testMaximumTextLengthBoundaryIsEnforcedAndLeavesStoreIntact() throws {
        let url = try scratchFile()
        let store = FileMemoryStore(url: url)
        let original = MemoryItem(text: "Kept", kind: .fact)
        _ = try store.apply(.save(original))

        let atCap = MemoryItem(text: String(repeating: "a", count: MemoryItem.maximumTextLength), kind: .fact)
        XCTAssertTrue(atCap.canSave)
        _ = try store.apply(.save(atCap))

        let overCap = MemoryItem(text: String(repeating: "a", count: MemoryItem.maximumTextLength + 1), kind: .fact)
        XCTAssertFalse(overCap.canSave)
        XCTAssertThrowsError(try store.apply(.save(overCap))) { error in
            guard let storeError = error as? MemoryStoreError, case .invalidText = storeError else {
                return XCTFail("Expected MemoryStoreError.invalidText, got \(error)")
            }
        }
        XCTAssertTrue((try store.items()).contains { $0.id == atCap.id })
        XCTAssertEqual(try store.items().count, 2)
    }

    func testTextCapCountsCharactersNotBytes() {
        let emoji = String(repeating: "🍵", count: MemoryItem.maximumTextLength)
        XCTAssertTrue(MemoryItem(text: emoji, kind: .note).canSave)
        XCTAssertFalse(MemoryItem(text: emoji + "🍵", kind: .note).canSave)
        XCTAssertFalse(MemoryItem(text: " \n\t ", kind: .note).canSave)
    }
}
