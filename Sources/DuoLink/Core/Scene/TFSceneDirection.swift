import Foundation

/// A bounded description from either the lexicon or the iPad model. Nil fields leave the setting alone.
struct TFSceneCues: Equatable, Sendable {
    var environment: TFSceneSpec.Environment?
    var timeOfDay: TFSceneSpec.TimeOfDay?
    var weather: TFSceneSpec.Weather?
    var mood: TFSceneSpec.MoodPalette?
    var energy: Double?
    var focalElement: TFSceneSpec.FocalElement?

    func applying(to previous: TFSceneSpec) -> TFSceneSpec {
        let settingChanged = environment.map { $0 != previous.environment } ?? false
        let setting = environment ?? previous.environment
        let pace = energy ?? (settingChanged ? 0.32 : previous.energy)
        return TFSceneSpec(
            environment: setting,
            timeOfDay: timeOfDay ?? previous.timeOfDay,
            weather: weather ?? (settingChanged ? .clear : previous.weather),
            moodPalette: mood ?? (settingChanged ? Self.palette(for: setting) : previous.moodPalette),
            energy: pace,
            cameraDrift: energy != nil || settingChanged ? 0.14 + 0.48 * pace : previous.cameraDrift,
            focalElement: focalElement ?? (settingChanged ? nil : previous.focalElement)
        )
    }

    private static func palette(for environment: TFSceneSpec.Environment) -> TFSceneSpec.MoodPalette {
        switch environment {
        case .forest, .meadow: return .jade
        case .ocean: return .tidal
        case .cityNight, .cosmos: return .cobalt
        case .hearth, .workshop: return .ember
        case .snowPeak: return .frost
        case .desert: return .ochre
        case .sanctuary: return .rose
        case .neutral: return .violet
        }
    }
}

enum TFSceneLexicon {
    private static let environments: [(TFSceneSpec.Environment, Set<String>)] = [
        (.snowPeak, ["peak", "peaks", "alpine", "glacier", "mountain", "mountains", "snowcap"]),
        (.cityNight, ["city", "skyline", "skyscraper", "skyscrapers", "metropolis", "neon"]),
        (.workshop, ["workshop", "workbench", "forge", "tools", "anvil"]),
        (.sanctuary, ["sanctuary", "temple", "shrine", "cloister", "chapel"]),
        (.meadow, ["meadow", "wildflowers", "pasture", "grassland"]),
        (.desert, ["desert", "dune", "dunes", "oasis", "sandstorm", "cactus"]),
        (.forest, ["forest", "trees", "pine", "pines", "woodland", "grove"]),
        (.ocean, ["ocean", "sea", "waves", "shore", "coast", "lighthouse"]),
        (.cosmos, ["cosmos", "galaxy", "nebula", "constellation", "stars", "starfield"]),
        (.hearth, ["hearth", "fire", "fireplace", "campfire", "cabin"])
    ]
    private static let times: [(TFSceneSpec.TimeOfDay, Set<String>)] = [
        (.dawn, ["dawn", "sunrise", "morning", "daybreak"]),
        (.dusk, ["dusk", "sunset", "evening", "twilight"]),
        (.night, ["night", "midnight", "moon", "moonlit", "starlit"]),
        (.day, ["day", "midday", "noon", "daylight"])
    ]
    private static let weather: [(TFSceneSpec.Weather, Set<String>)] = [
        (.aurora, ["aurora"]),
        (.rain, ["rain", "rainy", "downpour", "drizzle", "storm", "thunderstorm"]),
        (.snow, ["snow", "snowy", "snowfall", "blizzard", "snowflakes"]),
        (.fog, ["fog", "foggy", "mist", "misty", "haze"]),
        (.embers, ["embers", "sparks", "campfire", "fireplace", "hearth"]),
        (.petals, ["petals", "blossoms"]),
        (.clear, ["clear", "cloudless"])
    ]
    private static let moods: [(TFSceneSpec.MoodPalette, Set<String>)] = [
        (.ember, ["warm", "cozy", "cosy"]),
        (.cobalt, ["eerie", "ominous"]),
        (.rose, ["tender", "dreamy"])
    ]
    private static let snowy: Set<String> = ["snow", "snowy", "snowfall", "blizzard", "snowflakes"]
    private static let fast: Set<String> = ["storm", "chase", "run", "running", "raging", "blizzard", "roaring"]
    private static let quiet: Set<String> = ["calm", "quiet", "peaceful", "still", "gentle", "serene"]

    static func cues(in text: String) -> TFSceneCues {
        let ordered = text.lowercased().split { !$0.isLetter }.map(String.init)
        let words = Set(ordered)
        let setting = match(environments, words: words) ?? (words.isDisjoint(with: snowy) ? nil : .snowPeak)
        let time = match(times, words: words) ?? (setting == .cityNight || setting == .cosmos ? .night : nil)
        let focal = ordered.reversed().lazy.compactMap(TFSceneSpec.FocalElement.init(rawValue:)).first
        let energy: Double? = !fast.isDisjoint(with: words) ? 0.86 : !quiet.isDisjoint(with: words) ? 0.15 : nil
        return TFSceneCues(environment: setting, timeOfDay: time, weather: match(weather, words: words),
                           mood: match(moods, words: words), energy: energy, focalElement: focal)
    }

    private static func match<Value>(_ options: [(Value, Set<String>)], words: Set<String>) -> Value? {
        options.first { !words.isDisjoint(with: $0.1) }?.0
    }
}

/// Split on prose boundaries, waiting for whitespace after a period so decimals and version numbers stay together.
struct TFSceneClauses {
    private var buffer = ""
    private static let clauseLength = 60
    private static let maxClauseLength = 240
    private static let abbreviations: Set<String> = ["mr.", "mrs.", "ms.", "dr.", "e.g.", "i.e.", "vs."]

    mutating func push(_ piece: String) -> [String] {
        var clauses: [String] = []
        for character in piece {
            if character.isWhitespace,
               let last = buffer.last,
               (character.isNewline || shouldCut(after: last)),
               let clause = flush() {
                clauses.append(clause)
            }
            if !buffer.isEmpty || !character.isWhitespace { buffer.append(character) }
            if buffer.count >= Self.maxClauseLength, let clause = flush() { clauses.append(clause) }
        }
        return clauses
    }

    private func shouldCut(after last: Character) -> Bool {
        if last == "?" || last == "!" { return true }
        if last == "." {
            let suffix = buffer.split(whereSeparator: \.isWhitespace).last?.lowercased() ?? ""
            return suffix.contains(where: \.isLetter) && !Self.abbreviations.contains(suffix)
        }
        if buffer.count >= Self.clauseLength { return ",;:—".contains(last) }
        return false
    }

    mutating func flush() -> String? {
        let clause = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return clause.isEmpty ? nil : clause
    }
}

/// Only the latest candidate survives a burst. The caller provides monotonic time and schedules the next check.
struct TFSceneCoalescer {
    let interval: Double
    private(set) var current: TFSceneSpec
    private var pending: TFSceneSpec?
    private var lastCommit = -Double.infinity

    init(current: TFSceneSpec = .neutral, interval: Double = 1.2) {
        self.current = current
        self.interval = interval
    }

    mutating func reset(to visibleScene: TFSceneSpec) {
        current = visibleScene
        pending = nil
    }

    mutating func offer(_ candidate: TFSceneSpec?) {
        pending = candidate.flatMap { $0.differsVisibly(from: current) ? $0 : nil }
    }

    func delay(at now: Double) -> Double? {
        pending.map { _ in max(0, lastCommit + interval - now) }
    }

    mutating func take(at now: Double) -> TFSceneSpec? {
        guard let pending, delay(at: now) == 0 else { return nil }
        self.pending = nil
        current = pending
        lastCommit = now
        return pending
    }
}
