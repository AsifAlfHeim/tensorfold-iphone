import SwiftUI

/// True-black OLED palette: pixels stay off wherever possible; cards are barely lifted, with hairline borders.
enum Alena {
    static let bg = Color(red: 0, green: 0, blue: 0)                              // #000000
    static let card = Color(red: 0.043, green: 0.047, blue: 0.055)                // #0B0C0E
    static let cardRaised = Color(red: 0.086, green: 0.090, blue: 0.106)          // #16171B
    static let hairline = Color.white.opacity(0.08)
    static let text = Color(white: 0.94)
    static let textMuted = Color(white: 0.62)
    static let textDim = Color(white: 0.40)
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)               // #30D158
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)                   // #FF453A
    static let amber = Color(red: 1.0, green: 0.690, blue: 0.125)                 // #FFB020
    static let cyan = Color(red: 0.392, green: 0.824, blue: 1.0)                  // #64D2FF
    static let violet = Color(red: 0.749, green: 0.545, blue: 1.0)                // #BF8BFF
    static let radius: CGFloat = 16
}

struct CardModifier: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
            .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous)
                .strokeBorder((tint ?? Alena.hairline).opacity(tint == nil ? 1 : 0.55), lineWidth: 1))
    }
}

extension View {
    func alenaCard(tint: Color? = nil) -> some View { modifier(CardModifier(tint: tint)) }
}

struct Badge: View {
    let text: String
    var color: Color = Alena.cyan
    var filled = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(filled ? Color.black : color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(filled ? color : color.opacity(0.14)))
            .lineLimit(1)
    }
}

struct SectionTitle: View {
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(text).font(.system(size: 13, weight: .semibold)).textCase(.uppercase).tracking(1.1)
                .foregroundStyle(Alena.textMuted)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Alena.textDim) }
        }
        .padding(.top, 6)
    }
}

/// Horizontal meter with a fill from 0...1.
struct Meter: View {
    let value: Double
    var color: Color = Alena.cyan
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
    }
}

struct MetricRow: View {
    let label: String
    let value: String
    var color: Color = Alena.text
    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(Alena.textMuted)
            Spacer()
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(color)
        }
    }
}

func pnlColor(_ v: Double) -> Color { v > 0 ? Alena.green : (v < 0 ? Alena.red : Alena.textMuted) }

extension Date {
    var shortClock: String { formatted(date: .omitted, time: .standard) }
}

/// Grid whose column count follows the Duo posture.
struct AdaptiveGrid<Content: View>: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    var columns: Int? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        let n = max(1, columns ?? layout.posture.columns)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: n), spacing: 12, content: content)
    }
}

/// Scroll container whose position is stored in `LayoutCoordinator`, so folds and rotations keep the place.
struct TabScroll<Content: View>: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    let tab: MissionControlTab
    @ViewBuilder var content: () -> Content

    var body: some View {
        let anchor = Binding<String?>(
            get: { layout.scrollAnchor(for: tab) },
            set: { layout.setScrollAnchor($0, for: tab) })
        ScrollView {
            VStack(spacing: 14) {
                if let err = store.lastError { ErrorBanner(text: err).id("error") }
                content()
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .scrollPosition(id: anchor, anchor: .top)
        .refreshable { await store.refresh() }
        .scrollIndicators(.hidden)
        .background(Alena.bg)
    }
}

struct ErrorBanner: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Alena.amber)
            Text(text).font(.footnote).foregroundStyle(Alena.text)
            Spacer(minLength: 0)
        }
        .alenaCard(tint: Alena.amber)
    }
}
