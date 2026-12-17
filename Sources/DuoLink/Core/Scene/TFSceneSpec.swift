import Foundation

struct TFSceneSpec: Codable, Equatable, Sendable {
    enum Environment: String, Codable, CaseIterable, Sendable {
        case neutral, forest, ocean, cityNight, cosmos, hearth, snowPeak, desert, workshop, meadow, sanctuary

        var title: String {
            switch self {
            case .neutral: return "Horizon"
            case .cityNight: return "City"
            case .snowPeak: return "Peaks"
            default: return rawValue.capitalized
            }
        }
    }

    enum TimeOfDay: String, Codable, CaseIterable, Sendable { case dawn, day, dusk, night }
    enum Weather: String, Codable, CaseIterable, Sendable { case clear, rain, snow, fog, aurora, embers, petals }
    enum FocalElement: String, Codable, CaseIterable, Sendable { case lighthouse, campfire, moon, ship, lantern }

    struct RGB: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double

        init(_ hex: UInt32) {
            self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                      blue: Double(hex & 255) / 255)
        }

        private init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        func blended(to other: Self, fraction: Double) -> Self {
            let t = TFSceneSpec.unit(fraction, default: 0)
            if t == 0 { return self }
        if t == 1 { return other }
        return Self(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                        blue: blue + (other.blue - blue) * t)
        }
    }

    enum MoodPalette: String, Codable, CaseIterable, Sendable {
        case violet, jade, tidal, cobalt, ember, frost, ochre, rose

        var colors: Colors {
            let hex: (UInt32, UInt32, UInt32)
            switch self {
            case .violet: hex = (0x211846, 0xA883BD, 0xF6CDFA)
            case .jade: hex = (0x123937, 0x88AC84, 0xC5ECB2)
            case .tidal: hex = (0x153662, 0x73C9C7, 0xD1FFF1)
            case .cobalt: hex = (0x141A4A, 0x6D77C1, 0xB9B9FF)
            case .ember: hex = (0x39182D, 0xBA5F49, 0xFFD68D)
            case .frost: hex = (0x21315F, 0x94BBD3, 0xD9FAFF)
            case .ochre: hex = (0x60314C, 0xE8A66C, 0xFFE3A4)
            case .rose: hex = (0x4B2357, 0xDB8DA8, 0xFFD4D9)
            }
            return Colors(skyTop: RGB(hex.0), skyHorizon: RGB(hex.1), accent: RGB(hex.2))
        }
    }

    struct Colors: Equatable, Sendable {
        var skyTop: RGB
        var skyHorizon: RGB
        var accent: RGB

        func blended(to other: Self, fraction: Double) -> Self {
            Self(skyTop: skyTop.blended(to: other.skyTop, fraction: fraction),
                 skyHorizon: skyHorizon.blended(to: other.skyHorizon, fraction: fraction),
                 accent: accent.blended(to: other.accent, fraction: fraction))
        }
    }

    let environment: Environment
    let timeOfDay: TimeOfDay
    let weather: Weather
    let moodPalette: MoodPalette
    let energy: Double
    let cameraDrift: Double
    let focalElement: FocalElement?

    static let neutral = Self()

    init(environment: Environment = .neutral, timeOfDay: TimeOfDay = .dusk, weather: Weather = .clear,
         moodPalette: MoodPalette = .violet, energy: Double = 0.32, cameraDrift: Double = 0.28,
         focalElement: FocalElement? = nil) {
        self.environment = environment
        self.timeOfDay = timeOfDay
        self.weather = weather
        self.moodPalette = moodPalette
        self.energy = Self.unit(energy, default: 0.32)
        self.cameraDrift = Self.unit(cameraDrift, default: 0.28)
        self.focalElement = focalElement
    }

    var label: String {
        var words = [timeOfDay.rawValue.capitalized]
        if weather != .clear { words.append(weather.rawValue.capitalized) }
        words.append(environment.title)
        return words.joined(separator: " · ")
    }

    var colors: Colors {
        var colors = moodPalette.colors
        switch timeOfDay {
        case .dawn:
            colors.skyHorizon = colors.skyHorizon.blended(to: RGB(0xFFB68F), fraction: 0.49)
        case .day:
            colors.skyTop = colors.skyTop.blended(to: RGB(0x538BC5), fraction: 0.56)
            colors.skyHorizon = colors.skyHorizon.blended(to: RGB(0xC1ECF3), fraction: 0.5)
        case .dusk:
            colors.skyHorizon = colors.skyHorizon.blended(to: RGB(0xD9849C), fraction: 0.36)
        case .night:
            colors.skyTop = colors.skyTop.blended(to: RGB(0x070D24), fraction: 0.74)
            colors.skyHorizon = colors.skyHorizon.blended(to: RGB(0x202746), fraction: 0.7)
        }
        if weather == .rain || weather == .fog {
            colors.skyTop = colors.skyTop.blended(to: RGB(0x25334B), fraction: 0.34)
            colors.skyHorizon = colors.skyHorizon.blended(to: RGB(0x8D9AAC), fraction: 0.32)
        }
        return colors
    }

    func differsVisibly(from other: Self) -> Bool {
        environment != other.environment || timeOfDay != other.timeOfDay || weather != other.weather
            || moodPalette != other.moodPalette || focalElement != other.focalElement
            || abs(energy - other.energy) >= 0.15 || abs(cameraDrift - other.cameraDrift) >= 0.15
    }

    static func unit(_ value: Double, default fallback: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : fallback
    }

    private enum CodingKeys: String, CodingKey {
        case environment, timeOfDay, weather, moodPalette, energy, cameraDrift, focalElement
    }

    init(from decoder: Decoder) throws {
        guard let fields = try? decoder.container(keyedBy: CodingKeys.self) else {
            self = .neutral
            return
        }
        self.init(
            environment: (try? fields.decode(Environment.self, forKey: .environment)) ?? .neutral,
            timeOfDay: (try? fields.decode(TimeOfDay.self, forKey: .timeOfDay)) ?? .dusk,
            weather: (try? fields.decode(Weather.self, forKey: .weather)) ?? .clear,
            moodPalette: (try? fields.decode(MoodPalette.self, forKey: .moodPalette)) ?? .violet,
            energy: (try? fields.decode(Double.self, forKey: .energy)) ?? 0.32,
            cameraDrift: (try? fields.decode(Double.self, forKey: .cameraDrift)) ?? 0.28,
            focalElement: try? fields.decode(FocalElement.self, forKey: .focalElement)
        )
    }
}

/// Mixes the resolved sky and motion values; the renderer fades the discrete terrain and weather separately.
struct TFSceneBlend: Equatable, Sendable {
    let fraction: Double
    let colors: TFSceneSpec.Colors
    let energy: Double
    let cameraDrift: Double

    init(from: TFSceneSpec, to: TFSceneSpec, progress: Double) {
        let t = TFSceneSpec.unit(progress, default: 1)
        fraction = t * t * (3 - 2 * t)
        colors = from.colors.blended(to: to.colors, fraction: fraction)
        energy = t == 1 ? to.energy : from.energy + (to.energy - from.energy) * fraction
        cameraDrift = t == 1 ? to.cameraDrift : from.cameraDrift + (to.cameraDrift - from.cameraDrift) * fraction
    }
}
