import Foundation

/// How a character should look, kept the same in every picture of the chapter.
public struct CharacterNote: Codable, Equatable, Sendable {
    public var name: String
    public var look: String

    public init(name: String, look: String) {
        self.name = name
        self.look = look
    }

    /// "Mara: tall woman, red coat" per line. Lines without a colon or without a look are skipped.
    public static func parse(_ text: String) -> [CharacterNote] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let look = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !look.isEmpty else { return nil }
            return CharacterNote(name: name, look: look)
        }
    }
}

public struct ScenePrompt: Codable, Equatable, Sendable {
    public var positive: String
    public var negative: String
    public var seed: UInt32
}

/// Turns a beat into a short diffusion prompt: style, then what happens, then who is there.
///
/// This is a heuristic, not a language model: it picks the most picturable sentence of the beat. The text
/// encoder reads 77 tokens, so the prompt is held to about 55 words.
public enum ScenePromptBuilder {
    public static let negative = "text, words, letters, watermark, signature, frame, border, photograph, "
        + "photo, photorealistic, inset photo, "
        + "nsfw, nude, gore, deformed, extra fingers, extra limbs, blurry"

    static let sceneWords = 30
    static let lookWords = 10
    static let maxCharacters = 2

    private static let visual: Set<String> = [
        "sea", "ocean", "river", "lake", "shore", "beach", "harbor", "harbour", "boat", "ship", "forest", "wood",
        "woods", "tree", "trees", "garden", "meadow", "field", "hill", "mountain", "valley", "road", "path",
        "bridge", "street", "city", "town", "village", "house", "cottage", "castle", "tower", "church", "room",
        "kitchen", "library", "window", "door", "stairs", "table", "fire", "lamp", "candle", "lantern", "light",
        "shadow", "sun", "moon", "stars", "sky", "clouds", "rain", "snow", "storm", "fog", "mist", "wind",
        "night", "morning", "evening", "dawn", "dusk", "winter", "summer", "autumn", "spring", "horse", "dog",
        "cat", "bird", "crow", "wolf", "man", "woman", "boy", "girl", "child", "king", "queen", "soldier",
        "coat", "dress", "hat", "sword", "book", "letter", "map", "key", "red", "blue", "green", "golden",
        "white", "black", "grey", "gray", "silver", "stone", "wooden", "old", "tall", "small", "dark", "bright",
        "stood", "walked", "ran", "sat", "climbed", "looked", "opened", "rode", "sailed", "knelt",
    ]

    private static let notNames: Set<String> = [
        "A", "An", "And", "As", "At", "After", "Again", "All", "Also", "Before", "But", "By", "Chapter", "Come",
        "Did", "Do", "Even", "Every", "For", "From", "Go", "Had", "Has", "He", "Her", "Here", "His", "How", "I",
        "If", "In", "Is", "It", "Its", "Just", "Later", "Let", "Look", "Maybe", "Mr", "Mrs", "My", "No", "Not",
        "Nothing", "Now", "Of", "Oh", "On", "Once", "One", "Only", "Or", "Our", "Out", "She", "So", "Some",
        "Soon", "Still", "Suddenly", "That", "The", "Their", "Then", "There", "These", "They", "This", "Those",
        "Though", "To", "Too", "Two", "Up", "Was", "We", "Well", "Were", "What", "When", "Where", "While", "Who",
        "Why", "With", "Without", "Yes", "Yet", "You", "Your", "Monday", "Tuesday", "Wednesday", "Thursday",
        "Friday", "Saturday", "Sunday",
    ]

    private static func words(_ text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" || $0 == "-") }.map(String.init)
    }

    /// Capitalized words that keep coming back, most frequent first. Offered to the reader to describe.
    public static func recurringNames(in chapter: Chapter, limit: Int = 5) -> [String] {
        var counts: [String: Int] = [:]
        var lowercase: Set<String> = []
        for paragraph in chapter.paragraphs {
            for word in words(paragraph) {
                var name = word
                for suffix in ["'s", "’s"] where name.hasSuffix(suffix) { name.removeLast(2) }
                guard let initial = name.first else { continue }
                if initial.isLowercase {
                    lowercase.insert(name)
                } else if name.count > 1, name.dropFirst().contains(where: \.isLowercase), !notNames.contains(name) {
                    counts[name, default: 0] += 1
                }
            }
        }
        return counts.filter { $0.value >= 2 && !lowercase.contains($0.key.lowercased()) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// The sentence with the most picturable words for its length. Narration counts double over dialogue.
    static func keySentence(of text: String) -> String {
        var best = ""
        var bestScore = -1.0
        for sentence in SceneSegmenter.sentences(in: text) {
            let found = words(sentence)
            guard found.count >= 3 else { continue }
            var score = Double(found.filter { visual.contains($0.lowercased()) }.count)
            score /= Double(max(found.count, 12)).squareRoot()
            if let first = sentence.first, "\"“'‘".contains(first) { score /= 2 }
            if score > bestScore {
                bestScore = score
                best = sentence
            }
        }
        return best.isEmpty ? text : best
    }

    private static func clip(_ text: String, words limit: Int) -> String {
        let kept = text.split(whereSeparator: \.isWhitespace).prefix(limit).joined(separator: " ")
        return kept.filter { !"\"“”".contains($0) }.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?…"))
    }

    /// Between one redraw of a scene and the next. Odd, so no two redraw counts share a seed, and far larger
    /// than any chapter's scene count, so a redraw does not land on a neighbouring scene's seed.
    static let rerollStride: UInt32 = 0x9E37_79B1

    /// The chapter's seed plus the scene's number (counted from 1, as the reader shows it), so one unlucky noise
    /// pattern cannot spoil every scene. Additions wrap.
    static func seed(chapterSeed: UInt32, sceneIndex: Int, reroll: Int) -> UInt32 {
        chapterSeed &+ UInt32(truncatingIfNeeded: sceneIndex) &+ 1
            &+ UInt32(truncatingIfNeeded: max(0, reroll)) &* rerollStride
    }

    /// The same beat, chapter, style and redraw count give the same seed on every launch.
    public static func seed(for beat: SceneBeat, chapter: Chapter, style: SceneStyle, reroll: Int = 0) -> UInt32 {
        let chapterSeed = UInt32(truncatingIfNeeded: StableHash.fnv1a(chapter.id + "/" + style.rawValue))
        return seed(chapterSeed: chapterSeed, sceneIndex: beat.index, reroll: reroll)
    }

    public static func prompt(for beat: SceneBeat, chapter: Chapter, style: SceneStyle,
                              notes: [CharacterNote] = [], reroll: Int = 0) -> ScenePrompt {
        var parts = [style.promptPrefix, clip(keySentence(of: beat.text), words: sceneWords)]
        let present = Set(words(beat.text).map { $0.lowercased() })
        let cast = notes.filter { note in
            words(note.name).contains { present.contains($0.lowercased()) || present.contains($0.lowercased() + "'s")
                || present.contains($0.lowercased() + "’s") }
        }
        for note in cast.prefix(maxCharacters) {
            parts.append(note.name + " is " + clip(note.look, words: lookWords))
        }
        let seed = seed(for: beat, chapter: chapter, style: style, reroll: reroll)
        return ScenePrompt(positive: parts.joined(separator: ", "), negative: negative, seed: seed)
    }
}
