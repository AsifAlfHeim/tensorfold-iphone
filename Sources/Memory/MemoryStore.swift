import Foundation

public struct MemoryItem: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case fact, preference, result, note
        public var id: String { rawValue }
    }

    public static let maximumTextLength = 8_000

    public let id: UUID
    public var text: String
    public var kind: Kind
    public let createdAt: Date
    public var pinned: Bool

    public init(id: UUID = UUID(), text: String, kind: Kind, createdAt: Date = Date(), pinned: Bool = false) {
        self.id = id
        self.text = text
        self.kind = kind
        self.createdAt = createdAt
        self.pinned = pinned
    }

    public var canSave: Bool {
        text.count <= Self.maximumTextLength && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func comesFirst(_ lhs: MemoryItem, _ rhs: MemoryItem) -> Bool {
        if lhs.pinned != rhs.pinned { return lhs.pinned }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

public enum MemoryChange: Sendable {
    case save(MemoryItem)
    case delete(UUID)
    case deleteAll
}

public enum MemoryStoreError: LocalizedError {
    case invalidText

    public var errorDescription: String? {
        "Enter memory text between 1 and \(MemoryItem.maximumTextLength) characters."
    }
}

public protocol MemoryStore: Sendable {
    func items() throws -> [MemoryItem]
    /// Commits one change and returns the new snapshot.
    func apply(_ change: MemoryChange) throws -> [MemoryItem]
}

extension MemoryStore {
    public func export() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(items().sorted(by: MemoryItem.comesFirst))
    }
}

private extension MemoryChange {
    func applying(to previous: [MemoryItem]) throws -> [MemoryItem] {
        switch self {
        case .save(var item):
            guard item.canSave else { throw MemoryStoreError.invalidText }
            item.text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            var items = previous
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                let old = items[index]
                items[index] = MemoryItem(id: old.id, text: item.text, kind: item.kind,
                                          createdAt: old.createdAt, pinned: item.pinned)
            } else {
                items.append(item)
            }
            return items
        case .delete(let id): return previous.filter { $0.id != id }
        case .deleteAll: return []
        }
    }
}

/// Use one instance per file. Reads and atomic changes through that instance are serialized.
public final class FileMemoryStore: MemoryStore, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    public func items() throws -> [MemoryItem] {
        try lock.withLock { try read() }
    }

    public func apply(_ change: MemoryChange) throws -> [MemoryItem] {
        try lock.withLock {
            // Delete All can recover a library whose contents can no longer be decoded.
            if case .deleteAll = change {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch let error as CocoaError where Self.isMissing(error) {}
                return []
            }

            let previous = try read()
            let items = try change.applying(to: previous)
            guard items != previous else { return previous }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let data = try encoder.encode(items)
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            var protectedDirectory = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try protectedDirectory.setResourceValues(values)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
            return items
        }
    }

    private func read() throws -> [MemoryItem] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where Self.isMissing(error) {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode([MemoryItem].self, from: data)
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
    }
}

public final class InMemoryStore: MemoryStore, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: [MemoryItem]

    public init(items: [MemoryItem] = []) {
        snapshot = items
    }

    public func items() throws -> [MemoryItem] {
        lock.withLock { snapshot }
    }

    public func apply(_ change: MemoryChange) throws -> [MemoryItem] {
        try lock.withLock {
            snapshot = try change.applying(to: snapshot)
            return snapshot
        }
    }
}
