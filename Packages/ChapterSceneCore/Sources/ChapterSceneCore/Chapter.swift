import Foundation

/// FNV-1a. Stable across launches and machines, unlike `Hasher`, so it can name cache folders.
public enum StableHash {
    public static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    public static func hex(_ value: UInt64) -> String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: max(0, 16 - digits.count)) + digits
    }
}

/// The illustration style, locked for a whole chapter.
public enum SceneStyle: String, CaseIterable, Codable, Sendable {
    case watercolor, ink, painterly

    public var displayName: String {
        switch self {
        case .watercolor: return "Watercolor"
        case .ink: return "Ink"
        case .painterly: return "Painterly"
        }
    }

    /// Goes first in every prompt, so CLIP's 77-token limit can never cut the style off.
    public var promptPrefix: String {
        switch self {
        case .watercolor: return "watercolor storybook illustration, soft washes, paper texture"
        case .ink: return "black ink book illustration, fine pen linework, cross hatching"
        case .painterly: return "painterly oil illustration, visible brushstrokes, warm light"
        }
    }
}

/// One chapter as ordered paragraphs.
public struct Chapter: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    public var paragraphs: [String]
    /// Hash of the text. Changing the text changes the id, so old pictures are never shown for new words.
    public let id: String

    public init(title: String, paragraphs: [String]) {
        self.title = title
        self.paragraphs = paragraphs
        self.id = StableHash.hex(StableHash.fnv1a(paragraphs.joined(separator: "\n\n")))
    }

    public var wordCount: Int {
        paragraphs.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
    }
}
