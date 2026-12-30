import Observation
import SwiftUI
#if canImport(MissionControl)
import MissionControl  // Package tests only. The app compiles both folders as one module.
#endif

/// Color tokens for one Pro theme. OLED is the original true-black palette (pixels off wherever possible).
struct AlenaPalette: Equatable {
    var bg, card, cardRaised, hairline, text, textMuted, textDim, green, red, amber, cyan, violet: Color

    static func forTheme(_ t: AlenaProTheme) -> AlenaPalette {
        let green = Color(red: 0.188, green: 0.820, blue: 0.345), red = Color(red: 1.0, green: 0.271, blue: 0.227)
        let amber = Color(red: 1.0, green: 0.690, blue: 0.125), cyan = Color(red: 0.392, green: 0.824, blue: 1.0)
        let violet = Color(red: 0.749, green: 0.545, blue: 1.0)
        switch t {
        case .oled:
            return AlenaPalette(bg: .black, card: Color(red: 0.043, green: 0.047, blue: 0.055), cardRaised: Color(red: 0.086, green: 0.090, blue: 0.106),
                                hairline: Color.white.opacity(0.08), text: Color(white: 0.94), textMuted: Color(white: 0.72), textDim: Color(white: 0.58),
                                green: green, red: red, amber: amber, cyan: cyan, violet: violet)
        case .obsidian:
            return AlenaPalette(bg: Color(red: 0.035, green: 0.039, blue: 0.051), card: Color(red: 0.075, green: 0.082, blue: 0.102),
                                cardRaised: Color(red: 0.118, green: 0.125, blue: 0.153), hairline: Color.white.opacity(0.10),
                                text: Color(white: 0.95), textMuted: Color(white: 0.74), textDim: Color(white: 0.60),
                                green: Color(red: 0.25, green: 0.86, blue: 0.48), red: Color(red: 1.0, green: 0.36, blue: 0.36),
                                amber: amber, cyan: Color(red: 0.45, green: 0.70, blue: 1.0), violet: violet)
        case .emerald:
            return AlenaPalette(bg: Color(red: 0.008, green: 0.035, blue: 0.027), card: Color(red: 0.027, green: 0.075, blue: 0.059),
                                cardRaised: Color(red: 0.047, green: 0.114, blue: 0.090), hairline: Color(red: 0.4, green: 1, blue: 0.75).opacity(0.10),
                                text: Color(red: 0.92, green: 0.97, blue: 0.94), textMuted: Color(red: 0.68, green: 0.80, blue: 0.74),
                                textDim: Color(red: 0.55, green: 0.67, blue: 0.61), green: Color(red: 0.20, green: 0.90, blue: 0.55), red: red,
                                amber: amber, cyan: Color(red: 0.35, green: 0.92, blue: 0.80), violet: violet)
        case .amber:
            return AlenaPalette(bg: .black, card: Color(red: 0.055, green: 0.043, blue: 0.020), cardRaised: Color(red: 0.102, green: 0.078, blue: 0.035),
                                hairline: Color(red: 1, green: 0.66, blue: 0).opacity(0.14), text: Color(red: 1.0, green: 0.80, blue: 0.42),
                                textMuted: Color(red: 0.86, green: 0.68, blue: 0.38), textDim: Color(red: 0.70, green: 0.56, blue: 0.34),
                                green: Color(red: 0.30, green: 0.88, blue: 0.40), red: Color(red: 1.0, green: 0.30, blue: 0.22),
                                amber: Color(red: 1.0, green: 0.62, blue: 0.0), cyan: Color(red: 1.0, green: 0.70, blue: 0.20), violet: Color(red: 0.95, green: 0.60, blue: 0.85))
        case .slate:
            return AlenaPalette(bg: Color(red: 0.067, green: 0.082, blue: 0.106), card: Color(red: 0.110, green: 0.129, blue: 0.161),
                                cardRaised: Color(red: 0.153, green: 0.176, blue: 0.212), hairline: Color.white.opacity(0.12),
                                text: Color(white: 0.96), textMuted: Color(red: 0.75, green: 0.79, blue: 0.85), textDim: Color(red: 0.62, green: 0.66, blue: 0.72),
                                green: green, red: red, amber: amber, cyan: Color(red: 0.49, green: 0.78, blue: 1.0), violet: violet)
        }
    }
}

/// The palette every `Alena.*` token reads. Observation makes each view body that reads a token depend on it, so a
/// theme change redraws those views in place. Keep tokens out of stored properties that outlive a body, such as
/// `static let`: they would hold the old colour.
@Observable
private final class ActivePalette {
    var value = AlenaPalette.forTheme(AlenaProTheme.stored(UserDefaults.standard.string(forKey: AlenaProTheme.storageKey)))
}

/// Color tokens for the active theme (see `ThemeManager`).
enum Alena {
    nonisolated(unsafe) private static let active = ActivePalette()
    static var palette: AlenaPalette {
        get { active.value }
        set { active.value = newValue }
    }
    static var bg: Color { palette.bg }
    static var card: Color { palette.card }
    static var cardRaised: Color { palette.cardRaised }
    static var hairline: Color { palette.hairline }
    static var text: Color { palette.text }
    static var textMuted: Color { palette.textMuted }
    static var textDim: Color { palette.textDim }
    static var green: Color { palette.green }
    static var red: Color { palette.red }
    static var amber: Color { palette.amber }
    static var cyan: Color { palette.cyan }
    static var violet: Color { palette.violet }
    static let radius: CGFloat = 16
}

/// Stores the chosen theme and publishes its palette without replacing the navigation tree.
@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    private let defaults: UserDefaults
    @Published var theme: AlenaProTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: AlenaProTheme.storageKey)
            Alena.palette = AlenaPalette.forTheme(theme)
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AlenaProTheme.stored(defaults.string(forKey: AlenaProTheme.storageKey))
    }
}
