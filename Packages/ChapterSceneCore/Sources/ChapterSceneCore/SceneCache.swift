import Foundation

/// Finished pictures on disk, at `root/<chapter hash>/<variant>/<beat id>-<seed>.img`.
public struct SceneCache: Sendable {
    public struct Key: Hashable, Sendable {
        public var chapterID: String
        /// Model, style and character notes: whatever changes the pictures without changing the words.
        public var variant: String
        public var beatID: String
        /// The noise the picture was drawn from. A picture from another seed is another picture.
        public var seed: UInt32

        public init(chapterID: String, variant: String, beatID: String, seed: UInt32) {
            self.chapterID = chapterID
            self.variant = variant
            self.beatID = beatID
            self.seed = seed
        }
    }

    public static func variant(model: String, style: SceneStyle, notes: [CharacterNote]) -> String {
        let cast = notes.map { $0.name + ":" + $0.look }.joined(separator: "\n")
        return model + "-" + style.rawValue + "-" + String(StableHash.hex(StableHash.fnv1a(cast)).suffix(8))
    }

    public let root: URL
    public let byteLimit: Int

    public init(root: URL, byteLimit: Int = 500 * 1024 * 1024) {
        self.root = root
        self.byteLimit = byteLimit
    }

    private static func safe(_ component: String) -> String {
        let cleaned = String(component.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
        return cleaned.isEmpty ? "_" : cleaned
    }

    public func url(for key: Key) -> URL {
        root.appendingPathComponent(Self.safe(key.chapterID), isDirectory: true)
            .appendingPathComponent(Self.safe(key.variant), isDirectory: true)
            .appendingPathComponent(Self.safe(key.beatID) + "-" + String(key.seed) + ".img")
    }

    public func contains(_ key: Key) -> Bool {
        FileManager.default.fileExists(atPath: url(for: key).path)
    }

    public func data(for key: Key) -> Data? {
        try? Data(contentsOf: url(for: key))
    }

    public func store(_ image: SceneImage, for key: Key) throws {
        let file = url(for: key)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try image.data.write(to: file, options: .atomic)
        trim(keeping: key.chapterID)
    }

    public func remove(chapterID: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(Self.safe(chapterID), isDirectory: true))
    }

    public var totalBytes: Int { files().reduce(0) { $0 + $1.size } }

    private func files() -> [(url: URL, size: Int, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else {
            return []
        }
        return walker.compactMap { item in
            guard let url = item as? URL, let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }

    /// Drops the oldest pictures of other chapters until the cache fits. The open chapter is never trimmed.
    public func trim(keeping chapterID: String) {
        var all = files()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > byteLimit else { return }
        let kept = "/" + Self.safe(chapterID) + "/"
        all.sort { $0.date < $1.date }
        for file in all where total > byteLimit && !file.url.path.contains(kept) {
            if (try? FileManager.default.removeItem(at: file.url)) != nil { total -= file.size }
        }
    }
}
