import Foundation

public enum ChapterImportError: Error, Equatable, LocalizedError {
    case empty, unreadable, protected, tooLarge

    public var errorDescription: String? {
        switch self {
        case .empty: return "No readable text was found."
        case .unreadable: return "This file could not be read. Use a .txt or .epub file."
        case .protected: return "This book is copy protected, so its text cannot be read."
        case .tooLarge: return "This file is too large. Import one chapter or a smaller book."
        }
    }
}

/// Pasted text, `.txt` and `.epub` into chapters.
public enum ChapterImporter {
    public static let fileLimit = 64 * 1024 * 1024
    static let textLimit = 2 * 1024 * 1024
    /// A spine document with fewer words than this is a title page or similar, not a chapter.
    static let minimumChapterWords = 40

    public static func paragraphs(from text: String) -> [String] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // With blank lines in the text, lines between them are one hard-wrapped paragraph.
        // Without any, every line is its own paragraph.
        let trimmed = lines.drop { $0.isEmpty }.reversed().drop { $0.isEmpty }.reversed()
        let wrapped = trimmed.contains("")
        var result: [String] = []
        var current: [String] = []
        func flush() {
            if !current.isEmpty { result.append(current.joined(separator: " ")) }
            current = []
        }
        for line in trimmed {
            if line.isEmpty {
                flush()
            } else if SceneSegmenter.isSeparator(line) {
                flush()
                result.append(line)
            } else {
                current.append(line)
                if !wrapped { flush() }
            }
        }
        flush()
        return result
    }

    public static func fromText(_ text: String, title: String = "") throws -> Chapter {
        guard text.utf8.count <= textLimit else { throw ChapterImportError.tooLarge }
        let found = paragraphs(from: text)
        guard found.contains(where: { !SceneSegmenter.isSeparator($0) }) else { throw ChapterImportError.empty }
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            let first = found.first { !SceneSegmenter.isSeparator($0) } ?? ""
            name = first.split(separator: " ").prefix(6).joined(separator: " ")
        }
        return Chapter(title: name, paragraphs: found)
    }

    /// Every chapter in the file: one for text, one per substantial spine document for EPUB.
    public static func chapters(data: Data, filename: String) throws -> [Chapter] {
        guard data.count <= fileLimit else { throw ChapterImportError.tooLarge }
        let lower = filename.lowercased()
        let title = String(filename.split(separator: "/").last ?? "")
        if lower.hasSuffix(".epub") { return try epub(data) }
        let stem = title.lastIndex(of: ".").map { String(title[..<$0]) } ?? title
        return [try fromText(decodeText(data), title: stem)]
    }

    static func decodeText(_ data: Data) throws -> String {
        let bytes = [UInt8](data.prefix(2))
        if bytes == [0xFF, 0xFE] || bytes == [0xFE, 0xFF], let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) {
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        guard !data.contains(0), let text = String(data: data, encoding: .isoLatin1) else {
            throw ChapterImportError.unreadable
        }
        return text
    }

    // MARK: EPUB

    static func epub(_ data: Data) throws -> [Chapter] {
        guard let zip = ZipArchive(data) else { throw ChapterImportError.unreadable }
        guard let container = text(zip, "META-INF/container.xml"),
              let root = Markup.tags(named: "rootfile", in: container).first?["full-path"],
              let package = text(zip, root) else { throw ChapterImportError.unreadable }
        let folder = root.lastIndex(of: "/").map { String(root[...$0]) } ?? ""
        var hrefs: [String: String] = [:]
        for item in Markup.tags(named: "item", in: package) {
            guard let id = item["id"], let href = item["href"],
                  item["media-type"] == "application/xhtml+xml",
                  item["properties"]?.contains("nav") != true else { continue }
            hrefs[id] = href
        }
        // Font obfuscation also uses encryption.xml; only encrypted chapters make the book unreadable.
        let encrypted = text(zip, "META-INF/encryption.xml")
            .map { Markup.tags(named: "CipherReference", in: $0).compactMap { $0["URI"] } } ?? []
        var chapters: [Chapter] = []
        var total = 0
        for reference in Markup.tags(named: "itemref", in: package) {
            guard let href = reference["idref"].flatMap({ hrefs[$0] }) else { continue }
            let path = resolve(folder + (href.removingPercentEncoding ?? href))
            if encrypted.contains(where: { resolve($0.removingPercentEncoding ?? $0) == path }) {
                throw ChapterImportError.protected
            }
            guard let page = text(zip, path) else { continue }
            total += page.utf8.count
            guard total <= 4 * textLimit else { throw ChapterImportError.tooLarge }
            let content = Markup.plainText(page)
            let found = paragraphs(from: content.text)
            let chapter = Chapter(title: content.title ?? "Part \(chapters.count + 1)", paragraphs: found)
            if chapter.wordCount >= minimumChapterWords { chapters.append(chapter) }
        }
        guard !chapters.isEmpty else { throw ChapterImportError.empty }
        return chapters
    }

    private static func text(_ zip: ZipArchive, _ name: String) -> String? {
        zip.contents(name).flatMap { try? decodeText($0) }
    }

    static func resolve(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else if part != "." {
                parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }
}
