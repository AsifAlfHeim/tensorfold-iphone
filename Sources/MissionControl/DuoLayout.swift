import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(Combine)
import Combine
#endif

/// How the window is shaped on iPhone Duo (`iPhone19,4`). Derived from the live window size, never from the model name,
/// so it also behaves on split view, Stage-style windows and the Simulator.
public enum DuoPosture: String, Sendable, CaseIterable, Equatable {
    case compact     // folded: one narrow screen
    case portrait    // unfolded, tall
    case landscape   // unfolded, wide
    case tabletop    // half-folded: a wide, short window above the hinge

    public static let compactMaxWidth: CGFloat = 500
    public static let tabletopMaxHeight: CGFloat = 440

    /// - Parameter halfFolded: an explicit posture hint when the platform provides one; it wins over the size heuristic.
    public static func resolve(size: CGSize, halfFolded: Bool = false) -> DuoPosture {
        if size.width < compactMaxWidth { return .compact }
        if halfFolded || size.height <= tabletopMaxHeight { return .tabletop }
        return size.width > size.height ? .landscape : .portrait
    }

    /// Card columns the content area uses.
    public var columns: Int {
        switch self {
        case .compact: return 1
        case .portrait, .tabletop: return 2
        case .landscape: return 3
        }
    }
    /// Landscape swaps the tab bar for a side rail.
    public var usesSideRail: Bool { self == .landscape }
    /// Tabletop puts the tab controls in the lower half, under the hinge.
    public var controlsInLowerHalf: Bool { self == .tabletop }
}

public enum MissionControlTab: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    /// The five tab-bar tabs come first, in bar order. `news` lives inside Focus (segmented control) and `settings`
    /// behind the header gear, so the TabView never grows past five items and iOS never shows "More".
    /// Round 6: Watchlist is a top-level tab; Shadow folds into Focus (segment) like News.
    case portfolio, watchlist, market, focus, fleet, shadow, news, settings
    public var id: String { rawValue }

    /// Exactly what the TabView / rail / tabletop dock render. Never more than 5 (iOS overflows into "More" at 6).
    public static let primary: [MissionControlTab] = [.portfolio, .watchlist, .market, .focus, .fleet]
    public static let maxTabBarItems = 5
    public var isPrimary: Bool { Self.primary.contains(self) }
    /// The bar tab that hosts this destination (News -> Focus, Settings -> stays on the current tab via a sheet).
    public var hostTab: MissionControlTab {
        switch self { case .news, .shadow: return .focus; case .settings: return .portfolio; default: return self }
    }
    /// Focus segment a folded destination opens (Shadow -> Shadow, News -> News).
    public var focusPane: FocusPane? {
        switch self { case .news: return .news; case .shadow: return .shadow; case .focus: return .focus; default: return nil }
    }

    public var title: String {
        switch self {
        case .fleet: return "Fleet"
        case .market: return "Market"
        case .portfolio: return "Portfolio"
        case .watchlist: return "Watchlist"
        case .focus: return "Focus"
        case .shadow: return "Shadow"
        case .news: return "News"
        case .settings: return "Settings"
        }
    }
    public var systemImage: String {
        switch self {
        case .fleet: return "desktopcomputer"
        case .market: return "chart.xyaxis.line"
        case .portfolio: return "briefcase.fill"
        case .watchlist: return "list.star"
        case .focus: return "scope"
        case .shadow: return "waveform.path.ecg"
        case .news: return "newspaper"
        case .settings: return "gearshape"
        }
    }
}

/// The segmented control at the top of the Focus tab.
public enum FocusPane: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case focus, news, shadow
    public var id: String { rawValue }
    public var title: String {
        switch self { case .focus: return "Plan"; case .news: return "News"; case .shadow: return "Shadow" }
    }
}

/// Everything the user would be annoyed to lose on a fold, unfold or rotation. It lives above the layout switch,
/// so a posture change swaps the container but never touches this.
public struct NavigationState: Codable, Sendable, Equatable {
    public var tab: MissionControlTab = .portfolio
    public var symbol: String?
    /// Focus | News segment inside the Focus tab; survives fold/unfold/rotate with everything else here.
    public var focusPane: FocusPane = .focus
    /// Round 10: Portfolio Live | Analytics | Journal sub-tab; persisted here so fold/unfold/rotate never resets it.
    public var portfolioPane: PortfolioPane = .live
    /// Last visible section id per tab.
    public var scrollAnchors: [MissionControlTab: String] = [:]

    public init(tab: MissionControlTab = .portfolio, symbol: String? = nil, focusPane: FocusPane = .focus,
                scrollAnchors: [MissionControlTab: String] = [:]) {
        // A non-bar destination maps onto the bar tab that hosts it, so the selection is always one of the 5 tabs.
        self.tab = tab.isPrimary ? tab : tab.hostTab
        self.focusPane = (tab == .news || tab == .shadow) ? (tab.focusPane ?? focusPane) : focusPane
        self.symbol = symbol; self.scrollAnchors = scrollAnchors
    }

    // Codable can't key a dictionary by an enum as a JSON object, so persist it with raw-string keys.
    private enum CodingKeys: String, CodingKey { case tab, symbol, focusPane, portfolioPane, scrollAnchors }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Older builds persisted `news`/`settings` (or an unknown raw value) as the tab; map them onto the 5-tab bar.
        let raw0 = (try? c.decodeIfPresent(String.self, forKey: .tab)) ?? nil
        let decoded = raw0.flatMap(MissionControlTab.init(rawValue:)) ?? .portfolio
        tab = decoded.isPrimary ? decoded : decoded.hostTab
        let storedPane = (try? c.decodeIfPresent(FocusPane.self, forKey: .focusPane)) ?? nil
        // A legacy top-level Shadow/News tab opens its Focus segment; otherwise keep the stored segment.
        focusPane = decoded.isPrimary ? (storedPane ?? .focus) : (decoded.focusPane ?? storedPane ?? .focus)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        portfolioPane = ((try? c.decodeIfPresent(PortfolioPane.self, forKey: .portfolioPane)) ?? nil) ?? .live
        let raw = try c.decodeIfPresent([String: String].self, forKey: .scrollAnchors) ?? [:]
        scrollAnchors = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in MissionControlTab(rawValue: k).map { ($0, v) } })
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tab, forKey: .tab)
        try c.encodeIfPresent(symbol, forKey: .symbol)
        try c.encode(focusPane, forKey: .focusPane)
        try c.encode(portfolioPane, forKey: .portfolioPane)
        try c.encode(Dictionary(uniqueKeysWithValues: scrollAnchors.map { ($0.key.rawValue, $0.value) }), forKey: .scrollAnchors)
    }
}

@MainActor
public final class LayoutCoordinator: ObservableObject {
    @Published public var nav: NavigationState { didSet { persist() } }
    @Published public private(set) var posture: DuoPosture = .portrait
    public private(set) var postureChanges = 0
    /// Live window width (keyboard-independent) for inset / compact-header decisions.
    @Published public private(set) var windowWidth: CGFloat = 380
    public var horizontalInset: CGFloat { LayoutMetrics.horizontalInset(width: windowWidth) }
    public var isCompactHeader: Bool { LayoutMetrics.isCompactHeader(width: windowWidth) }

    private let defaults: UserDefaults?
    private static let key = "alena.navigation.state"

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let d = defaults?.data(forKey: Self.key), let s = try? JSONDecoder().decode(NavigationState.self, from: d) { nav = s }
        else { nav = NavigationState() }
    }

    /// Call from the window-size reader. Only the posture changes; `nav` is deliberately left alone.
    public func update(size: CGSize, halfFolded: Bool = false) {
        if size.width > 0, abs(size.width - windowWidth) >= 0.5 { windowWidth = size.width }
        let p = DuoPosture.resolve(size: size, halfFolded: halfFolded)
        guard p != posture else { return }
        posture = p; postureChanges += 1
    }

    /// Selects a destination. `news` opens the Focus tab on its News segment; `settings` is a sheet, not a tab.
    public func select(_ tab: MissionControlTab) {
        if tab == .news || tab == .shadow { nav.focusPane = tab.focusPane ?? .focus; nav.tab = .focus; return }
        guard tab.isPrimary else { return }
        nav.tab = tab
    }

    public func scrollAnchor(for tab: MissionControlTab) -> String? { nav.scrollAnchors[tab] }
    public func setScrollAnchor(_ id: String?, for tab: MissionControlTab) {
        guard nav.scrollAnchors[tab] != id else { return }
        nav.scrollAnchors[tab] = id
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(nav) { defaults?.set(d, forKey: Self.key) }
    }
}

/// Position of a visible row relative to the top of its scroll viewport. Prefer the
/// innermost row over its enclosing section when both cross the top edge.
public struct ScrollBookmark: Equatable {
    public let id: String
    public let top: CGFloat

    public init?(frames: [String: CGRect], height: CGFloat) {
        let visible = frames.filter { $0.value.maxY > 0 && $0.value.minY < height && $0.value.height > 0 }
        let crossing = visible.filter { $0.value.minY <= 0 }
        let candidates = crossing.isEmpty ? visible : crossing
        guard let row = candidates.min(by: { a, b in
            let x = a.value, y = b.value
            if x.minY != y.minY { return abs(x.minY) < abs(y.minY) }
            if x.height != y.height { return x.height < y.height }
            if x.minX != y.minX { return x.minX < y.minX }
            return a.key < b.key
        }) else { return nil }
        id = row.key
        top = row.value.minY
    }

    public func correction(in frames: [String: CGRect]) -> CGFloat? {
        guard let frame = frames[id] else { return nil }
        return frame.minY - max(top, 1 - frame.height)
    }
}
