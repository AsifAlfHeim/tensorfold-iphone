import SwiftUI

// The app's spacing, type and state language in one place. Every state card (first run, download, loading, failure,
// memory, heat) is built from these, so they read as one family in all four layouts.

/// Spacing on a 4-point grid. Use these and not literals, so that a padding of 14 cannot creep back in.
enum TFSpace {
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    static let x5: CGFloat = 20
    static let x6: CGFloat = 24
    static let x8: CGFloat = 32
    /// The smallest comfortable touch target (Human Interface Guidelines).
    static let touch: CGFloat = 44
}

enum TFRadius {
    static let card: CGFloat = 16
    static let control: CGFloat = 12
}

/// The type scale. All of it follows Dynamic Type; nothing here has a fixed point size.
enum TFType {
    /// Empty-state headline: the model's name over an empty conversation.
    static let display = Font.title2.weight(.bold)
    /// A card's title.
    static let title = Font.headline
    static let message = Font.body
    /// Running text in cards.
    static let body = Font.subheadline
    /// Secondary lines: advice, explanations.
    static let note = Font.footnote
    /// Small print and section labels.
    static let caption = Font.caption
    static let label = Font.caption.weight(.semibold)
    /// Figures that change while you watch (percent, bytes, seconds): fixed-width digits, so they do not jitter.
    static let figure = Font.title3.weight(.semibold).monospacedDigit()
    static let meta = Font.footnote.monospacedDigit()
    /// Engine telemetry.
    static let mono = Font.system(.caption2, design: .monospaced)
}

/// What a state means, shown the same way everywhere: a color and a symbol.
enum TFTone: Equatable {
    case neutral, progress, success, warning, critical

    var color: Color {
        switch self {
        case .neutral: return TFTheme.lavender
        case .progress: return TFTheme.hotpink
        case .success: return Color(red: 0.30, green: 0.85, blue: 0.52)
        case .warning: return Color(red: 1.0, green: 0.76, blue: 0.30)
        case .critical: return Color(red: 1.0, green: 0.38, blue: 0.42)
        }
    }

    var symbol: String {
        switch self {
        case .neutral: return "info.circle"
        case .progress: return "arrow.down.circle"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .critical: return "xmark.octagon"
        }
    }
}

// MARK: - Cards

extension View {
    /// The surface of every state card.
    func tfCard(_ tone: TFTone = .neutral, padding: CGFloat = TFSpace.x4, fillsHeight: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous)
        return self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(TFTheme.surface, in: shape)
            .overlay(shape.stroke(tone == .neutral ? TFTheme.border : tone.color.opacity(0.35), lineWidth: 1))
    }
}

/// One state, one card: symbol and title, what it means, optional detail, then what you can do about it.
struct TFStateCard<Detail: View, Actions: View>: View {
    var tone: TFTone
    var symbol: String?
    var title: String
    var message: String?
    @ViewBuilder var detail: Detail
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x3) {
            HStack(alignment: .firstTextBaseline, spacing: TFSpace.x3) {
                Image(systemName: symbol ?? tone.symbol)
                    .font(TFType.title)
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    Text(title)
                        .font(TFType.title)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    if let message {
                        Text(message)
                            .font(TFType.body)
                            .foregroundStyle(TFTheme.textSoft)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            detail
            actions
        }
        .tfCard(tone)
        .accessibilityElement(children: .contain)
    }
}

extension TFStateCard where Detail == EmptyView {
    init(tone: TFTone, symbol: String? = nil, title: String, message: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.init(tone: tone, symbol: symbol, title: title, message: message, detail: { EmptyView() }, actions: actions)
    }
}

extension TFStateCard where Detail == EmptyView, Actions == EmptyView {
    init(tone: TFTone, symbol: String? = nil, title: String, message: String? = nil) {
        self.init(tone: tone, symbol: symbol, title: title, message: message, actions: { EmptyView() })
    }
}

/// A compact banner that floats over the conversation (heat, memory, voice). Same tones as the cards.
/// It is only ever shown in an overlay, so it takes no room from the transcript.
struct TFNotice: View {
    var tone: TFTone
    var symbol: String?
    var title: String
    var message: String
    var onDismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous)
        HStack(spacing: TFSpace.x2) {
            HStack(spacing: TFSpace.x3) {
                Image(systemName: symbol ?? tone.symbol)
                    .font(TFType.body.weight(.semibold))
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(TFType.note.weight(.semibold)).foregroundStyle(.white)
                    Text(message).font(TFType.caption).foregroundStyle(TFTheme.textSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, TFSpace.x2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title). \(message)")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(TFType.label)
                    .foregroundStyle(TFTheme.textMuted)
                    .frame(width: TFSpace.touch, height: TFSpace.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .accessibilityHint(title)
        }
        .padding(.leading, TFSpace.x4)
        .background(TFTheme.surfaceRaised.opacity(0.72), in: shape)
        .background(.ultraThinMaterial, in: shape)
        .overlay(shape.stroke(tone.color.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
    }
}

/// A label and a value that stack when the text would crowd a narrow card.
struct TFFact: View {
    let label: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
                name.fixedSize()
                Spacer(minLength: TFSpace.x2)
                figure.fixedSize()
            }
            VStack(alignment: .leading, spacing: TFSpace.x1) {
                name
                figure
            }
        }
        .font(TFType.note)
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(label).foregroundStyle(TFTheme.textMuted) }
    private var figure: some View { Text(value).foregroundStyle(.white).monospacedDigit() }
}

// MARK: - Buttons

/// Filled for the one thing to do next, tinted for the others. Always at least 44 points tall.
struct TFButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .primary
    /// Off for buttons that sit side by side with their natural width.
    var fills = true

    func makeBody(configuration: Configuration) -> some View {
        TFButtonBody(configuration: configuration, kind: kind, fills: fills)
    }
}

private struct TFButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: TFButtonStyle.Kind
    let fills: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TFRadius.control, style: .continuous)
        configuration.label
            .font(TFType.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(kind == .primary ? Color.white : TFTheme.lavender)
            .padding(.horizontal, TFSpace.x4)
            .padding(.vertical, TFSpace.x2)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: TFSpace.touch)
            .background {
                if kind == .primary {
                    shape.fill(TFTheme.userBubbleGradient)
                } else {
                    shape.fill(TFTheme.surfaceRaised)
                }
            }
            .overlay(shape.stroke(kind == .primary ? Color.white.opacity(0.18) : TFTheme.border, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

// MARK: - Words for numbers

enum TFFormat {
    /// What is missing, never rounded down: freeing the amount shown is always enough.
    static func shortfall(_ bytes: Int64) -> String {
        let n = Double(max(0, bytes))
        if n >= 999_500_000 { return String(format: "%.1f GB", (n / 1e8).rounded(.up) / 10) }
        return String(format: "%.0f MB", max(1, (n / 1e6).rounded(.up)))
    }

    static func speed(_ bytesPerSecond: Double?) -> String? {
        guard let b = bytesPerSecond, b.isFinite, b > 0 else { return nil }
        return b >= 1e6 ? String(format: "%.1f MB/s", b / 1e6) : String(format: "%.0f KB/s", b / 1e3)
    }

    static func elapsed(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s) s" : String(format: "%d min %02d s", s / 60, s % 60)
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, min(1, fraction)) * 100).rounded(.down))) %"
    }
}

extension View {
    /// Hides the view from accessibility while `hidden` is true and says nothing otherwise. On iOS 27.3 an explicit
    /// `accessibilityHidden(false)` on a container gives the controls inside it a {-1, -1} hit point.
    /// One modifier in both states, so the view keeps its identity (scroll position, focus) when `hidden` changes.
    @ViewBuilder
    func tfAccessibilityHidden(when hidden: Bool) -> some View {
        if #available(iOS 18.0, *) {
            accessibilityHidden(true, isEnabled: hidden)
        } else {
            accessibilityHidden(hidden)
        }
    }
}
