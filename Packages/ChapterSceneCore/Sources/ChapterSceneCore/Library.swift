import Foundation

/// What the reader chose for a chapter, and where they are in it.
public struct ChapterSettings: Codable, Equatable, Sendable {
    public var style: SceneStyle = .watercolor
    public var castNotes = ""
    /// Index of the paragraph at the top of the reader.
    public var paragraph = 0
    /// How many times each scene has been redrawn, by beat id. Optional so that settings saved without it
    /// still decode.
    public var rerolls: [String: Int]?

    public init(style: SceneStyle = .watercolor, castNotes: String = "", paragraph: Int = 0) {
        self.style = style
        self.castNotes = castNotes
        self.paragraph = paragraph
    }

    public var notes: [CharacterNote] { CharacterNote.parse(castNotes) }
}

/// The imported chapters and the place in each, saved so a background task or a relaunch can carry on.
public struct ChapterLibrary: Sendable {
    public struct Index: Codable, Equatable, Sendable {
        public var current: String?
        /// Most recently imported first.
        public var chapterIDs: [String] = []
        public var titles: [String: String] = [:]
        public var settings: [String: ChapterSettings] = [:]

        public init() {}
    }

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }

    private func chapterURL(_ id: String) -> URL {
        root.appendingPathComponent(String(id.filter(\.isHexDigit)) + ".json")
    }

    public func index() -> Index {
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return Index() }
        return index
    }

    public func save(_ index: Index) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(index).write(to: indexURL, options: .atomic)
    }

    /// Records the next seed's redraw count before the reader starts drawing with it.
    public func recordRedraw(of beatID: String, in chapterID: String, updating index: inout Index) throws -> Int {
        guard index.chapterIDs.contains(chapterID) else { throw CocoaError(.fileNoSuchFile) }
        var settings = index.settings[chapterID] ?? ChapterSettings()
        var rerolls = settings.rerolls ?? [:]
        let count = (rerolls[beatID] ?? 0) + 1
        rerolls[beatID] = count
        settings.rerolls = rerolls

        var updated = index
        updated.settings[chapterID] = settings
        try save(updated)
        index = updated
        return count
    }

    /// Stores the chapter and opens it. Importing the same text again keeps its place and settings.
    public func add(_ chapter: Chapter) throws {
        var index = index()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(chapter).write(to: chapterURL(chapter.id), options: .atomic)
        index.chapterIDs.removeAll { $0 == chapter.id }
        index.chapterIDs.insert(chapter.id, at: 0)
        index.titles[chapter.id] = chapter.title
        if index.settings[chapter.id] == nil { index.settings[chapter.id] = ChapterSettings() }
        index.current = chapter.id
        try save(index)
    }

    public func chapter(_ id: String) -> Chapter? {
        (try? Data(contentsOf: chapterURL(id))).flatMap { try? JSONDecoder().decode(Chapter.self, from: $0) }
    }
}
