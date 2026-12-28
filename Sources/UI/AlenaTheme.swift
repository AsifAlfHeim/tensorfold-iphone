import SwiftUI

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

/// Owns the active Pro theme (persisted under `alena.theme`). RootView observes it and re-keys the tree on change, so
/// every view that reads the static `Alena.*` tokens re-renders immediately.
@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    @Published var theme: AlenaProTheme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: AlenaProTheme.storageKey)
            Alena.palette = AlenaPalette.forTheme(theme)
        }
    }
    private init() {
        let t = AlenaProTheme.stored(UserDefaults.standard.string(forKey: AlenaProTheme.storageKey))
        theme = t
        Alena.palette = AlenaPalette.forTheme(t)
    }
}

/// Color tokens. Dynamic: they read the active theme's palette (see `ThemeManager`).
enum Alena {
    nonisolated(unsafe) static var palette = AlenaPalette.forTheme(
        AlenaProTheme.stored(UserDefaults.standard.string(forKey: AlenaProTheme.storageKey)))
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

struct CardModifier: ViewModifier {
    var tint: Color? = nil
    @Environment(\.alenaDensity) private var density
    func body(content: Content) -> some View {
        content
            .padding(CGFloat(density.cardPadding))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
            .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous)
                .strokeBorder((tint ?? Alena.hairline).opacity(tint == nil ? 1 : 0.55), lineWidth: 1))
    }
}

extension View {
    func alenaCard(tint: Color? = nil) -> some View { modifier(CardModifier(tint: tint)) }
    func alenaField() -> some View { modifier(AlenaTextFieldModifier()) }
}

/// Shared dark raised text-field chrome for MarketView, SettingsView, DailyControlPanelView, and FeedbackInlineView.
struct AlenaTextFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(minHeight: 44)
            .foregroundStyle(Alena.text)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Alena.cardRaised)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            )
    }
}

/// Wrapping horizontal layout for multi-badge rows so compact 375pt and multi-column cards never clip.
struct AlenaFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, usedW: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            usedW = max(usedW, x + s.width)
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: min(maxW, usedW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// UI-layer formatting and terminology helpers (namespaced to stay compatible with MissionControl core).
enum AlenaUIFormat {
    private static let dictionary: [String: String] = [
        "calm_range": "Calm/Range",
        "trend_catalyst": "Trend/Catalyst",
        "brokerage_manager": "Brokerage Manager",
        "above_orb": "Above ORB",
        "below_orb": "Below ORB",
        "inside_orb": "Inside ORB",
        "open_drive": "Opening Drive",
        "off_hours": "Off-Hours",
        "vwap_reclaim": "VWAP Reclaim",
        "vwap_reject": "VWAP Reject",
        "orb_breakout": "ORB Breakout",
        "ema_cross": "EMA Cross",
        "ema_trend": "EMA 9/20 Trend",
        "high_rvol": "High RVOL",
        "news_catalyst": "News Catalyst",
        "iron_condor": "Iron Condor",
        "credit_spread": "Credit Spread",
        "debit_spread": "Debit Spread",
        "bull_put": "Bull Put",
        "bear_call": "Bear Call",
        "call_debit": "Call Debit",
        "risk_on": "Risk-On",
        "risk_off": "Risk-Off",
        "mean_reversion": "Mean Reversion",
        "post_close": "Post-Close",
        "pre_market": "Pre-Market",
    ]

    private static let acronyms: Set<String> = [
        "ORB", "VWAP", "EMA", "RSI", "MACD", "RVOL", "ATR", "VIX", "SPY", "QQQ", "DTE", "ET", "IV", "PNL", "EOD", "RTH", "MCP", "USD", "PCR"
    ]

    static func humanize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let key = trimmed.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        if let hit = dictionary[key] { return hit }
        if !trimmed.contains("_") { return trimmed }
        return trimmed.split(separator: "_").map { part -> String in
            let upper = part.uppercased()
            if acronyms.contains(upper) { return upper }
            return part.prefix(1).uppercased() + part.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    /// Formats RVOL cleanly; treats missing or off-hours 0.00x as "—".
    static func rvol(_ value: Double?) -> String {
        guard let v = value, v.isFinite, v > 0 else { return "—" }
        return String(format: "%.2fx", v)
    }

    /// Formats volume cleanly; treats missing or off-hours 0 as "—".
    static func volume(_ value: Int64?) -> String {
        guard let v = value, v > 0 else { return "—" }
        return Fmt.volume(v)
    }

    static func volume(_ value: Double?) -> String {
        guard let v = value, v.isFinite, v > 0 else { return "—" }
        switch v {
        case 1e9...: return String(format: "%.2fB", v / 1e9)
        case 1e6...: return String(format: "%.1fM", v / 1e6)
        case 1e3...: return String(format: "%.0fK", v / 1e3)
        default: return String(format: "%.0f", v)
        }
    }

    /// Explicit America/New_York time formatter so ET labels are accurate in every device timezone.
    static func etTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = FlatCloseoutClock.zone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f.string(from: date) + " ET"
    }

    /// Estimates max dollar risk for an active option strategy (credit spread width - credit, or debit paid).
    static func optionMaxRisk(_ strategy: OptionStrategyView) -> Double {
        let qty = max(1, abs(strategy.quantity ?? strategy.legs.map(\.qty).min() ?? 1))
        let isCredit = (strategy.netType ?? "").lowercased().contains("credit") || (strategy.netDebitCredit ?? 0) < 0
        let net = abs(strategy.netDebitCredit ?? 0)
        if strategy.legs.count >= 2 {
            let calls = strategy.legs.filter(\.isCall)
            let puts = strategy.legs.filter { !$0.isCall }
            let callWidth = calls.count >= 2 ? abs((calls.map(\.strike).max() ?? 0) - (calls.map(\.strike).min() ?? 0)) : 0
            let putWidth = puts.count >= 2 ? abs((puts.map(\.strike).max() ?? 0) - (puts.map(\.strike).min() ?? 0)) : 0
            let width = max(callWidth, putWidth)
            if isCredit && width > 0 {
                return max(0, width - net) * qty * 100
            }
        }
        if net > 0 {
            return net * qty * 100
        }
        if let stop = strategy.stopLoss, let entry = strategy.netDebitCredit {
            return abs(entry - stop) * qty * 100
        }
        return 0
    }
}

struct Badge: View {
    let text: String
    var color: Color = Alena.cyan
    var filled = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(filled ? Color.black : color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(filled ? color : color.opacity(0.18)))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct SectionTitle: View {
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(text).font(.system(size: 13, weight: .semibold)).textCase(.uppercase).tracking(1.1)
                .foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1) }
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
            Text(label).font(.subheadline).foregroundStyle(Alena.textMuted).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// Grouped currency, e.g. "+$1,842.50"; values >= $1,000 drop cents on glance tiles when `glance` is set.
func alenaMoney(_ v: Double?, glance: Bool = false) -> String {
    guard let v, v.isFinite else { return "—" }
    return Fmt.currency(v, signed: true, cents: !(glance && abs(v) >= 1000))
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

/// Live viewport width of the enclosing TabScroll, so nested rows can size to it instead of expanding the stack.
private struct ViewportWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct DensityKey: EnvironmentKey { static let defaultValue: AlenaDensity = .spacious }
extension EnvironmentValues {
    /// Round 7: Compact vs. Spacious density, injected by RootView from `store.displayPreferences`.
    var alenaDensity: AlenaDensity {
        get { self[DensityKey.self] }
        set { self[DensityKey.self] = newValue }
    }
    var alenaViewportWidth: CGFloat {
        get { self[ViewportWidthKey.self] }
        set { self[ViewportWidthKey.self] = newValue }
    }
}

/// Scroll container whose position is stored in `LayoutCoordinator`, so folds and rotations keep the place.
/// Round 6: the content column is pinned to the live viewport width (GeometryReader), so no child horizontal
/// ScrollView, badge row or chart can widen the VStack and push cards past the left/right screen edges.
struct TabScroll<Content: View>: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    let tab: MissionControlTab
    @ViewBuilder var content: () -> Content

    var body: some View {
        let anchor = Binding<String?>(
            get: { layout.scrollAnchor(for: tab) },
            set: { layout.setScrollAnchor($0, for: tab) })
        GeometryReader { geo in
            let viewport = max(0, geo.size.width)
            let inset = LayoutMetrics.horizontalInset(width: viewport)
            let maxColumn: CGFloat = layout.posture == .portrait ? 900 : .infinity
            let column = max(0, min(viewport, maxColumn) - inset * 2)
            ScrollView(.vertical) {
                VStack(spacing: CGFloat(store.displayPreferences.density.sectionSpacing)) {
                    StatusBanner().id("status")
                    content()
                }
                .scrollTargetLayout()
                .frame(width: column, alignment: .top)       // hard clamp: children can never exceed the viewport
                .clipped()
                .padding(.vertical, 12)
                .frame(width: viewport)                      // centred column, equal insets on both edges
                .environment(\.alenaViewportWidth, column)
            }
            .scrollPosition(id: anchor, anchor: .top)
            .refreshable { await store.refresh() }
            .scrollIndicators(.hidden)
            // Bottom clearance so the last card never hides behind the tab bar / dock.
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: LayoutMetrics.bottomClearance) }
        }
        .background(Alena.bg)
        .accessibilityIdentifier("alena.scroll.\(tab.rawValue)")
    }
}

/// Horizontal chip/badge scroller that stays inside the TabScroll column: content margins inset the first item, the
/// frame is bounded to the available width, and it can never report a wider ideal size to its parent.
struct InsetHScroll<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) { content() }.padding(.horizontal, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Error / offline / loading banner shown at the top of every tab. Never leaves a blank screen.
struct StatusBanner: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        if let err = store.lastError {
            ErrorBanner(text: err)
        } else if store.snapshot.fetchedAt == MissionControlSnapshot.empty.fetchedAt && store.isRefreshing {
            HStack(spacing: 10) {
                ProgressView().tint(Alena.cyan)
                Text(store.isDemo ? "Loading demo data…" : "Connecting over public HTTPS…")
                    .font(.footnote).foregroundStyle(Alena.text)
                Spacer(minLength: 0)
            }
            .alenaCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("alena.status.banner")
        }
    }
}

struct ErrorBanner: View {
    @EnvironmentObject private var store: MissionControlStore
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(Alena.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.isDemo ? "Data unavailable" : "Can't reach Mission Control (public HTTPS)")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Alena.text)
                    Text(text).font(.footnote).foregroundStyle(Alena.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Showing the last good data. No VPN needed.").font(.caption).foregroundStyle(Alena.textDim)
                }
                Spacer(minLength: 0)
            }
            Button { Task { await store.refresh() } } label: {
                HStack(spacing: 6) {
                    if store.isRefreshing { ProgressView().tint(.black) } else { Image(systemName: "arrow.clockwise") }
                    Text(store.isRefreshing ? "Retrying…" : "Retry").fontWeight(.semibold)
                }
                .font(.footnote).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.amber))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(store.isRefreshing)
            .accessibilityIdentifier("alena.action.retry")
        }
        .alenaCard(tint: Alena.amber)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.status.banner")
    }
}

/// Friendly placeholder for lists with no rows.
struct EmptyState: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).foregroundStyle(Alena.textMuted)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
            if let detail { Text(detail).font(.caption).foregroundStyle(Alena.textDim).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .alenaCard()
    }
}

/// Global refresh control with spinner + "Updated" confirmation. Always >= 44x44pt.
struct RefreshButton: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    var showsLabel = false
    var height: CGFloat = 44
    var body: some View {
        Button {
            Task {
                await store.refresh()
                ui.toast(store.lastError == nil ? "Updated \(Date().shortClock)" : "Refresh failed", ok: store.lastError == nil)
            }
        } label: {
            HStack(spacing: 6) {
                if store.isRefreshing { ProgressView().tint(Alena.cyan) } else { Image(systemName: "arrow.clockwise") }
                if showsLabel { Text("Refresh").font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(Alena.cyan)
            .frame(minWidth: min(44, height), minHeight: height)
            .padding(.horizontal, showsLabel ? 10 : 0)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cyan.opacity(0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isRefreshing)
        .accessibilityLabel("Refresh")
        .accessibilityIdentifier("alena.action.refresh")
    }
}

/// UI-only state that must survive posture swaps. Owned by RootView (above the layout switch).
@MainActor
final class UIState: ObservableObject {
    @Published var newsDirection: PredictedDirection?
    @Published var expandedStrategies: Set<String> = []
    /// Settings is a sheet behind the header gear (not a tab), so it never pushes the bar into "More".
    @Published var showSettings = false
    /// Built-in Playbook & Indicator Guide sheet, 1 tap away from any posture.
    @Published var showPlaybookGuide = false
    @Published var guideInitialTopicID: String? = nil
    /// Focus | News segment mirror; the source of truth is `LayoutCoordinator.nav.focusPane` (persisted).
    @Published var focusExpanded: Set<String> = []
    /// Portfolio trade-feed filters.
    @Published var tradeFilter: TradeFeedFilter = .all
    @Published var tradeStrategy: String?
    /// Round 6: Add Ticker drafts live here (above the posture switch) so 3s polling refreshes, keyboard-driven size
    /// changes and fold/unfold never collapse the search box mid-typing.
    @Published var addingTicker = false
    @Published var newTicker = ""
    @Published var watchlistAdding = false
    @Published var watchlistNewTicker = ""
    /// Round 10: Watchlist Edit mode (remove buttons hidden otherwise so pills align).
    @Published var watchlistEditing = false
    @Published var historyFilter: HistoryFilter = .all
    /// Round 7: Ambient desk + Quick Search + Payoff Lab preview.
    @Published var showAmbient = false
    @Published var showQuickSearch = false
    @Published var quickSearchText = ""
    @Published var payoffPreviewSymbol: String?
    @Published var endpointDraft: String?
    @Published var apiKeyDraft: String?
    @Published private(set) var toastText: String?
    @Published private(set) var toastOK = true
    private var toastTask: Task<Void, Never>?

    func openGuide(topicID: String? = nil) {
        guideInitialTopicID = topicID
        showPlaybookGuide = true
    }

    func toast(_ text: String, ok: Bool = true) {
        toastText = text; toastOK = ok
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.toastText = nil
        }
    }
}

enum TradeFeedFilter: String, CaseIterable, Identifiable {
    case all, wins, losses, open
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Compact "?" button that opens the Playbook & Indicator Guide sheet from HeaderBar, railShell, or tabletopShell.
struct GuideHeaderButton: View {
    @EnvironmentObject private var ui: UIState
    var showsLabel = false
    var height: CGFloat = 44
    var body: some View {
        Button { ui.openGuide() } label: {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle.fill")
                if showsLabel { Text("Guide").font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(Alena.violet)
            .frame(minWidth: min(44, height), minHeight: height)
            .padding(.horizontal, showsLabel ? 10 : 0)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.violet.opacity(0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playbook & Indicator Guide")
        .accessibilityIdentifier("alena.button.guide")
    }
}

/// Top-right gear that opens Settings as a sheet. Present in the header bar, landscape rail and tabletop dock.
struct SettingsGearButton: View {
    @EnvironmentObject private var ui: UIState
    var height: CGFloat = 44
    var body: some View {
        Button { ui.showSettings = true } label: {
            Image(systemName: "gearshape.fill")
                .foregroundStyle(Alena.text)
                .frame(minWidth: min(44, height), minHeight: height)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("alena.button.settings")
    }
}

/// Bottom toast overlay driven by `UIState`, offset above the tab bar or tabletop dock.
struct ToastOverlay: View {
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var layout: LayoutCoordinator
    private var bottomPadding: CGFloat {
        switch layout.posture {
        case .compact, .portrait: return 68
        case .tabletop: return 84
        case .landscape: return 16
        }
    }
    var body: some View {
        VStack {
            Spacer()
            if let t = ui.toastText {
                Label(t, systemImage: ui.toastOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(ui.toastOK ? Alena.green : Alena.amber))
                    .padding(.bottom, bottomPadding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("alena.toast")
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: ui.toastText)
    }
}


// MARK: - Round 6 "feels live" polish

/// Round 7: crisp 300ms green/red flash when a live price ticks up/down (Portfolio, Watchlist, Market, Ambient).
struct PriceTickFlash: ViewModifier {
    static let duration: Double = 0.30
    let value: Double?
    var enabled = true
    @State private var flash: Color = .clear
    @State private var token = 0
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(flash).padding(-3))
            .onChange(of: value) { old, new in
                guard enabled, let o = old, let n = new, o != n else { return }
                token &+= 1
                let mine = token
                // Snap on (no fade-in), then a single 300ms ease-out back to clear; a newer tick supersedes.
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { flash = (n > o ? Alena.green : Alena.red).opacity(0.32) }
                DispatchQueue.main.async {
                    guard mine == token else { return }
                    withAnimation(.easeOut(duration: Self.duration)) { flash = .clear }
                }
            }
    }
}

extension View {
    func priceTickFlash(_ value: Double?, enabled: Bool = true) -> some View { modifier(PriceTickFlash(value: value, enabled: enabled)) }
}

/// Round 7 session pulse: `● LIVE · Xs ago` / `EXTENDED · Xs ago` / `OVERNIGHT · Xs ago` / `CLOSED`, ticking every
/// second from the store's newest quote timestamp. `compact` (Duo closed) drops the "ago" suffix so it never clips.
struct SessionPill: View {
    var isDemo = false
    var lastUpdate: Date? = nil
    var compact = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = MarketSession.at(ctx.date)
            let c: Color = s == .regular ? Alena.green : (s == .closed ? Alena.textDim : (s == .overnight ? Alena.violet : Alena.amber))
            // Round 10: this pill is the MARKET SESSION only; Demo/Live identity lives in DataIdentityPill, so the
            // session never reads green "LIVE" while Demo data is showing.
            let full = QuoteFreshness.label(session: s, lastUpdate: isDemo ? nil : lastUpdate, now: ctx.date)
                .replacingOccurrences(of: "LIVE", with: "MARKET OPEN")
            let text = compact ? full.replacingOccurrences(of: " ago", with: "").replacingOccurrences(of: "● ", with: "") : full.replacingOccurrences(of: "● ", with: "")
            let pulse = s.isTrading && Int(ctx.date.timeIntervalSince1970) % 2 == 0
            HStack(spacing: 5) {
                Circle().fill(c).frame(width: 6, height: 6)
                    .opacity(pulse ? 1 : 0.35).animation(.easeInOut(duration: 0.5), value: pulse)
                Text(text).font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit()).tracking(0.4).foregroundStyle(c)
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(c.opacity(0.16)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Session \(full)\(isDemo ? ", demo data" : "")")
            .accessibilityIdentifier("alena.header.session")
        }
    }
}

/// 8pt fleet health dot: green all heartbeats < 30s, amber degraded/gaming, red leader > 60s or missing. Tap opens Fleet.
struct FleetHealthDot: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    var body: some View {
        let fleet = store.fleet
        let now = Date()
        let leaderAge = fleet.leader.flatMap { l in store.snapshot.heartbeats.first { $0.id == l }.map { now.timeIntervalSince($0.lastBeat) } }
        let ages = store.snapshot.heartbeats.map { now.timeIntervalSince($0.lastBeat) }
        let color: Color = {
            if fleet.leader == nil || (leaderAge ?? 0) > 60 { return Alena.red }
            if ages.contains(where: { $0 >= 30 }) || store.snapshot.heartbeats.contains(where: { $0.gamingMode }) { return Alena.amber }
            return Alena.green
        }()
        Button { layout.select(.fleet) } label: {
            Circle().fill(color).frame(width: 8, height: 8).frame(width: 28, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fleet health")
        .accessibilityIdentifier("alena.header.fleetHealth")
    }
}
