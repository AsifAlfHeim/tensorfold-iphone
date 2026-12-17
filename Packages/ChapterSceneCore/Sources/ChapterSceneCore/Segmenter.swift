import Foundation

/// A stretch of the chapter that gets one illustration.
public struct SceneBeat: Codable, Equatable, Sendable, Identifiable {
    /// "003-1a2b3c4d": position plus a hash of the words.
    public let id: String
    public let index: Int
    /// Paragraphs of the chapter covered by this beat. A very long paragraph is shared by several beats.
    public let paragraphs: ClosedRange<Int>
    public let text: String

    public init(index: Int, paragraphs: ClosedRange<Int>, text: String) {
        self.index = index
        self.paragraphs = paragraphs
        self.text = text
        let number = String(index)
        let padded = String(repeating: "0", count: max(0, 3 - number.count)) + number
        self.id = padded + "-" + String(StableHash.hex(StableHash.fnv1a(text)).suffix(8))
    }
}

/// Splits a chapter into ordered beats. Breaks at scene separators, otherwise after about `targetWords`.
public enum SceneSegmenter {
    public static func isSeparator(_ paragraph: String) -> Bool {
        let marks = paragraph.filter { !$0.isWhitespace }
        guard !marks.isEmpty, marks.count <= 12 else { return false }
        return marks.allSatisfy { "*#~-—–·•⁂§_=".contains($0) }
    }

    public static func segment(_ chapter: Chapter, targetWords: Int = 180, maxWords: Int = 320) -> [SceneBeat] {
        var beats: [SceneBeat] = []
        var texts: [String] = []
        var first = 0
        var last = 0
        var words = 0

        func flush() {
            guard !texts.isEmpty else { return }
            beats.append(SceneBeat(index: beats.count, paragraphs: first...last, text: texts.joined(separator: "\n\n")))
            texts = []
            words = 0
        }

        func add(_ text: String, paragraph: Int, count: Int) {
            if words > 0, words + count > maxWords { flush() }
            if texts.isEmpty { first = paragraph }
            last = paragraph
            texts.append(text)
            words += count
            if words >= targetWords { flush() }
        }

        for (number, paragraph) in chapter.paragraphs.enumerated() {
            if isSeparator(paragraph) {
                flush()
                continue
            }
            let count = paragraph.split(whereSeparator: \.isWhitespace).count
            if count <= maxWords {
                add(paragraph, paragraph: number, count: count)
            } else {
                flush()
                for piece in pieces(of: paragraph, target: targetWords, max: maxWords) {
                    add(piece, paragraph: number, count: piece.split(whereSeparator: \.isWhitespace).count)
                    flush()
                }
            }
        }
        flush()
        return beats
    }

    /// The beat that illustrates this paragraph: the first one covering it, else the next one after it.
    public static func beatIndex(forParagraph paragraph: Int, in beats: [SceneBeat]) -> Int {
        guard !beats.isEmpty else { return 0 }
        return beats.firstIndex { $0.paragraphs.upperBound >= paragraph } ?? beats.count - 1
    }

    public static func sentences(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var ended = false
        for character in text {
            if ended, character.isWhitespace {
                result.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
                ended = false
                continue
            }
            current.append(character)
            if ".!?…".contains(character) {
                ended = true
            } else if !"\"'”’)".contains(character) {
                ended = false
            }
        }
        result.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return result.filter { !$0.isEmpty }
    }

    /// Cuts an oversized paragraph at sentence ends, or between words when one sentence is itself too long.
    private static func pieces(of paragraph: String, target: Int, max: Int) -> [String] {
        var units: [[Substring]] = []
        for sentence in sentences(in: paragraph) {
            var words = sentence.split(whereSeparator: \.isWhitespace)[...]
            while !words.isEmpty {
                units.append(Array(words.prefix(max)))
                words = words.dropFirst(max)
            }
        }
        var out: [String] = []
        var current: [Substring] = []
        for unit in units {
            if !current.isEmpty, current.count + unit.count > max {
                out.append(current.joined(separator: " "))
                current = []
            }
            current += unit
            if current.count >= target {
                out.append(current.joined(separator: " "))
                current = []
            }
        }
        if !current.isEmpty { out.append(current.joined(separator: " ")) }
        return out
    }
}
