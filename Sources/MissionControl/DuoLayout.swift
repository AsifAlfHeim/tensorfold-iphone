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
    case fleet, market, portfolio, shadow, news, settings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .fleet: return "Fleet"
        case .market: return "Market"
        case .portfolio: return "Portfolio"
        case .shadow: return "Shadow"
        case .news: return "News"
        case .settings: return "Settings"
        }
    }
    public var systemImage: String {
        switch self {
        case .fleet: return "server.rack"
        case .market: return "chart.xyaxis.line"
        case .portfolio: return "briefcase"
        case .shadow: return "square.stack.3d.up"
        case .news: return "newspaper"
        case .settings: return "gearshape"
        }
    }
}

/// Everything the user would be annoyed to lose on a fold, unfold or rotation. It lives above the layout switch,
/// so a posture change swaps the container but never touches this.
public struct NavigationState: Codable, Sendable, Equatable {
    public var tab: MissionControlTab = .fleet
    public var symbol: String?
    /// Last visible section id per tab.
    public var scrollAnchors: [MissionControlTab: String] = [:]

    public init(tab: MissionControlTab = .fleet, symbol: String? = nil, scrollAnchors: [MissionControlTab: String] = [:]) {
        self.tab = tab; self.symbol = symbol; self.scrollAnchors = scrollAnchors
    }

    // Codable can't key a dictionary by an enum as a JSON object, so persist it with raw-string keys.
    private enum CodingKeys: String, CodingKey { case tab, symbol, scrollAnchors }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tab = try c.decodeIfPresent(MissionControlTab.self, forKey: .tab) ?? .fleet
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        let raw = try c.decodeIfPresent([String: String].self, forKey: .scrollAnchors) ?? [:]
        scrollAnchors = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in MissionControlTab(rawValue: k).map { ($0, v) } })
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tab, forKey: .tab)
        try c.encodeIfPresent(symbol, forKey: .symbol)
        try c.encode(Dictionary(uniqueKeysWithValues: scrollAnchors.map { ($0.key.rawValue, $0.value) }), forKey: .scrollAnchors)
    }
}

@MainActor
public final class LayoutCoordinator: ObservableObject {
    @Published public var nav: NavigationState { didSet { persist() } }
    @Published public private(set) var posture: DuoPosture = .portrait
    public private(set) var postureChanges = 0

    private let defaults: UserDefaults?
    private static let key = "alena.navigation.state"

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let d = defaults?.data(forKey: Self.key), let s = try? JSONDecoder().decode(NavigationState.self, from: d) { nav = s }
        else { nav = NavigationState() }
    }

    /// Call from the window-size reader. Only the posture changes; `nav` is deliberately left alone.
    public func update(size: CGSize, halfFolded: Bool = false) {
        let p = DuoPosture.resolve(size: size, halfFolded: halfFolded)
        guard p != posture else { return }
        posture = p; postureChanges += 1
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
