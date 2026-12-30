import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AudioToolbox)
import AudioToolbox
#endif

// MARK: - Sparklines (/api/market/sparklines?symbols=...)

/// Close series for one symbol. Decodes `points` / `closes` / `values` as numbers or `{close|c|price}` objects.
public struct SparklinePointSet: Codable, Sendable, Equatable {
    public var symbol: String
    public var points: [Double]

    public init(symbol: String, points: [Double]) { self.symbol = symbol.uppercased(); self.points = points.filter { $0.isFinite } }

    /// Up when the last point is at or above the first. Flat (nil) with fewer than 2 points.
    public var isUp: Bool? {
        guard points.count >= 2, let f = points.first, let l = points.last else { return nil }
        return l >= f
    }
    public var changePct: Double? {
        guard points.count >= 2, let f = points.first, let l = points.last, f != 0 else { return nil }
        return (l - f) / f * 100
    }

    private enum K: String, CodingKey { case symbol, ticker, points, closes, values }
    private struct Obj: Decodable {
        var v: Double?
        private enum K: String, CodingKey { case close, c, price, value, v }
        init(from d: Decoder) throws {
            if let n = try? d.singleValueContainer().decode(Double.self) { v = n; return }
            let c = try d.container(keyedBy: K.self)
            v = (try? c.decode(Double.self, forKey: .close)) ?? (try? c.decode(Double.self, forKey: .c))
                ?? (try? c.decode(Double.self, forKey: .price)) ?? (try? c.decode(Double.self, forKey: .value))
                ?? (try? c.decode(Double.self, forKey: .v))
        }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let sym = (try? c.decode(String.self, forKey: .symbol)) ?? (try? c.decode(String.self, forKey: .ticker)) ?? ""
        let raw = (try? c.decode([Obj].self, forKey: .points)) ?? (try? c.decode([Obj].self, forKey: .closes))
            ?? (try? c.decode([Obj].self, forKey: .values)) ?? []
        self.init(symbol: sym, points: raw.compactMap(\.v))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(symbol, forKey: .symbol); try c.encode(points, forKey: .points)
    }
}

/// Accepts `{ "sparklines": [...] }`, `{ "items": [...] }`, a bare array, or a `{ "NVDA": [..], ... }` map.
public struct SparklinesResponse: Codable, Sendable, Equatable {
    public var sparklines: [String: SparklinePointSet]
    public init(_ sets: [SparklinePointSet]) {
        var m: [String: SparklinePointSet] = [:]
        for s in sets where !s.symbol.isEmpty { m[s.symbol] = s }
        sparklines = m
    }
    public static let empty = SparklinesResponse([])
    public var isEmpty: Bool { sparklines.isEmpty }
    public subscript(_ symbol: String) -> SparklinePointSet? { sparklines[symbol.uppercased()] }

    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    public init(from decoder: Decoder) throws {
        if let arr = try? decoder.singleValueContainer().decode([SparklinePointSet].self) { self.init(arr); return }
        let c = try decoder.container(keyedBy: AnyKey.self)
        for k in ["sparklines", "items", "data", "results"] {
            guard let key = AnyKey(stringValue: k) else { continue }
            if let arr = try? c.decode([SparklinePointSet].self, forKey: key) { self.init(arr); return }
            if let nested = try? c.decode(SparklinesResponse.self, forKey: key) { self = nested; return }
        }
        var sets: [SparklinePointSet] = []
        for key in c.allKeys {
            if let nums = try? c.decode([Double].self, forKey: key) { sets.append(SparklinePointSet(symbol: key.stringValue, points: nums)) }
            else if var s = try? c.decode(SparklinePointSet.self, forKey: key) {
                if s.symbol.isEmpty { s.symbol = key.stringValue.uppercased() }
                sets.append(s)
            }
        }
        self.init(sets)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(sparklines.values.sorted { $0.symbol < $1.symbol })
    }

    /// Unique, uppercased base symbols in first-seen order (option contracts collapse to their underlying).
    public static func batchSymbols(_ raw: [String]) -> [String] {
        var seen = Set<String>(); var out: [String] = []
        for r in raw {
            let base = SymbolSearchEngine.baseSymbol(r)
            guard !base.isEmpty, seen.insert(base).inserted else { continue }
            out.append(base)
        }
        return out
    }
}

// MARK: - Reference prices for arbitrary tickers (demo + offline fallbacks)

public enum ReferenceQuotes {
    /// Plausible spot levels so demo charts, chains and sparklines for custom tickers never fall back to SPY's tape.
    public static let spot: [String: Double] = [
        "SPY": 612.40, "QQQ": 538.75, "VIX": 15.20, "IWM": 228.40, "NVDA": 187.20, "TSLA": 341.60, "AMD": 164.30,
        "PLTR": 118.90, "AAPL": 231.50, "MSFT": 448.20, "META": 702.10, "AMZN": 224.80, "GOOGL": 191.40, "NFLX": 1080.0,
        "COIN": 298.60, "BTC-USD": 97_450, "ETH-USD": 3_480, "BTC": 97_450, "ETH": 3_480, "TLT": 88.70, "GLD": 241.30,
        "XLF": 49.10, "SMH": 268.20,
    ]
    /// Known spot, else a stable pseudo-price derived from the symbol (always > 0).
    public static func price(_ symbol: String) -> Double {
        let s = symbol.uppercased()
        if let p = spot[s] { return p }
        let seed = s.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }
        return 20 + Double(abs(seed) % 2_800) / 10
    }
    public static func isCrypto(_ symbol: String) -> Bool {
        let s = symbol.uppercased()
        return s.hasSuffix("-USD") || ["BTC", "ETH", "SOL", "DOGE"].contains(s)
    }
}

// MARK: - 3:20 PM ET hard-close countdown

public struct HardCloseCountdown: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case counting, flatWindow, closed }
    public var phase: Phase
    /// Seconds until 3:20 PM ET (0 unless counting).
    public var remaining: TimeInterval

    private let cutoff: String

    public init(at now: Date) {
        cutoff = ExchangeSession(now).cutoff
        switch FlatCloseoutClock.status(at: now) {
        case .countingDown(let r): phase = .counting; remaining = max(0, r)
        case .flatWindow: phase = .flatWindow; remaining = 0
        case .marketClosed: phase = .closed; remaining = 0
        }
    }

    /// `H:MM:SS` (or `MM:SS` under an hour) while counting.
    public static func format(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public var label: String {
        switch phase {
        case .counting: return "Flat by \(cutoff) · \(Self.format(remaining))"
        case .flatWindow: return "\(cutoff) passed · be flat"
        case .closed: return "\(cutoff) hard close · market closed"
        }
    }
    /// Amber inside the final 15 minutes.
    public var isUrgent: Bool { phase == .flatWindow || (phase == .counting && remaining <= 900) }
}

// MARK: - OLED pixel shift

public enum PixelShift {
    public static let maxOffset: Double = 4
    /// Period (s) between drift steps.
    public static let interval: TimeInterval = 60

    /// Deterministic small offset for a step index, always within ±maxOffset on both axes.
    public static func offset(step: Int, maxOffset: Double = PixelShift.maxOffset) -> (x: Double, y: Double) {
        let path: [(Double, Double)] = [(0, 0), (1, 0.5), (0.5, 1), (-0.5, 1), (-1, 0.5), (-1, -0.5), (-0.5, -1), (0.5, -1), (1, -0.5)]
        let p = path[((step % path.count) + path.count) % path.count]
        return (clamp(p.0 * maxOffset, maxOffset), clamp(p.1 * maxOffset, maxOffset))
    }
    public static func offset(at date: Date, maxOffset: Double = PixelShift.maxOffset) -> (x: Double, y: Double) {
        offset(step: Int(date.timeIntervalSince1970 / interval), maxOffset: maxOffset)
    }
    public static func clamp(_ v: Double, _ bound: Double = PixelShift.maxOffset) -> Double { min(bound, max(-bound, v)) }
}

// MARK: - Quote freshness (session pulse)

public enum QuoteFreshness {
    /// `● LIVE · 4s ago`, `EXTENDED · 12s ago`, `OVERNIGHT · 1m ago`, `CLOSED`.
    public static func label(session: MarketSession, lastUpdate: Date?, now: Date) -> String {
        guard session.isTrading else { return "CLOSED" }
        let prefix = session == .regular ? "● LIVE" : session.pillLabel
        guard let lastUpdate, lastUpdate > .distantPast else { return prefix }
        return "\(prefix) · \(age(now.timeIntervalSince(lastUpdate)))"
    }
    public static func age(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }
}

// MARK: - Symbol search

public struct SymbolSearchResult: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case watched, history, popular, typed, option }
    public var symbol: String
    /// Underlying for option contracts; equals `symbol` otherwise.
    public var base: String
    public var kind: Kind
    public var id: String { symbol }
}

public struct ParsedOptionContract: Equatable, Sendable {
    public var underlying: String
    public var expiry: String?   // yyyy-MM-dd
    public var right: String     // "C" | "P"
    public var strike: Double
}

public struct SymbolSearchEngine: Sendable {
    public static let popular = ["SPY", "QQQ", "VIX", "IWM", "NVDA", "TSLA", "AMD", "PLTR", "AAPL", "MSFT", "META", "AMZN",
                                 "GOOGL", "NFLX", "COIN", "BTC-USD", "ETH-USD", "TLT", "GLD", "XLF", "SMH"]
    public var watched: [String]
    public var history: [String]
    public init(watched: [String] = [], history: [String] = []) {
        self.watched = watched.map { $0.uppercased() }; self.history = history.map { $0.uppercased() }
    }

    /// Prefix matches first (watched > history > popular), then substring matches, then the typed ticker / contract.
    public func search(_ raw: String, limit: Int = 12) -> [SymbolSearchResult] {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var out: [SymbolSearchResult] = []; var seen = Set<String>()
        func add(_ s: String, _ k: SymbolSearchResult.Kind) {
            guard seen.insert(s).inserted else { return }
            out.append(SymbolSearchResult(symbol: s, base: Self.baseSymbol(s), kind: k))
        }
        let pools: [([String], SymbolSearchResult.Kind)] = [(watched, .watched), (history, .history), (Self.popular, .popular)]
        if q.isEmpty {
            for (p, k) in pools { p.forEach { add($0, k) } }
            return Array(out.prefix(limit))
        }
        if let c = Self.parseOption(q) { add(q.replacingOccurrences(of: " ", with: ""), .option); _ = c }
        for (p, k) in pools { p.filter { $0.hasPrefix(q) }.forEach { add($0, k) } }
        for (p, k) in pools { p.filter { $0.contains(q) }.forEach { add($0, k) } }
        if Self.parseOption(q) == nil, let typed = WatchlistSymbol.normalize(q) { add(typed, .typed) }
        return Array(out.prefix(limit))
    }

    /// OCC style `NVDA250117C00190000`, `NVDA 250117C190`, or `SPY C600` (no expiry).
    public static func parseOption(_ raw: String) -> ParsedOptionContract? {
        let s = raw.uppercased().replacingOccurrences(of: " ", with: "")
        let chars = Array(s)
        guard let rIdx = chars.lastIndex(where: { $0 == "C" || $0 == "P" }), rIdx > 0, rIdx < chars.count - 1 else { return nil }
        let strikeStr = String(chars[(rIdx + 1)...])
        guard strikeStr.allSatisfy({ $0.isNumber || $0 == "." }), var strike = Double(strikeStr), strike > 0 else { return nil }
        let head = String(chars[..<rIdx])
        let digits = head.reversed().prefix { $0.isNumber }
        var underlying = head; var expiry: String?
        if digits.count >= 6 {
            let d = String(String(digits.reversed()).suffix(6))
            underlying = String(head.dropLast(digits.count))
            let yy = d.prefix(2), mm = d.dropFirst(2).prefix(2), dd = d.suffix(2)
            guard let m = Int(mm), let day = Int(dd), (1...12).contains(m), (1...31).contains(day) else { return nil }
            expiry = "20\(yy)-\(mm)-\(dd)"
            if strikeStr.count == 8, !strikeStr.contains(".") { strike /= 1000 }
        } else if !digits.isEmpty { return nil }
        guard !underlying.isEmpty, underlying.allSatisfy({ $0.isLetter || $0 == "." }), underlying.count <= 6 else { return nil }
        return ParsedOptionContract(underlying: underlying, expiry: expiry, right: String(chars[rIdx]), strike: strike)
    }

    /// Underlying for an option contract, otherwise the normalized ticker ("" when invalid).
    public static func baseSymbol(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.contains(" "), let first = s.split(separator: " ").first, WatchlistSymbol.normalize(String(first)) != nil {
            return String(first)
        }
        if let c = parseOption(s), s.count > 8 { return c.underlying }
        return WatchlistSymbol.normalize(s) ?? ""
    }
}

// MARK: - Display preferences (density + dashboard sections + chimes)

public enum AlenaDensity: String, Codable, Sendable, CaseIterable, Identifiable {
    case compact, spacious
    public var id: String { rawValue }
    public var title: String { self == .compact ? "Compact" : "Spacious" }
    /// Vertical spacing between dashboard sections.
    public var sectionSpacing: Double { self == .compact ? 8 : 14 }
    /// Inner card padding.
    public var cardPadding: Double { self == .compact ? 10 : 14 }
    public var rowMinHeight: Double { self == .compact ? 44 : 56 }
}

public enum DashboardSectionID: String, Codable, Sendable, CaseIterable, Identifiable {
    case workGlance, liveRisk, options, houseMoney, account, payoff, calendar, dailyControl, briefs
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .workGlance: return "Work Glance"
        case .liveRisk: return "Live Risk"
        case .options: return "Options & Greeks"
        case .houseMoney: return "House Money"
        case .account: return "Account & Analytics"
        case .payoff: return "Payoff Lab"
        case .calendar: return "P&L Calendar"
        case .dailyControl: return "Daily Control"
        case .briefs: return "Daily Briefs"
        }
    }
}

public struct AlenaDisplayPreferences: Codable, Sendable, Equatable {
    public var density: AlenaDensity
    public var sectionOrder: [DashboardSectionID]
    public var hiddenSections: Set<DashboardSectionID>
    public var tradeChimesEnabled: Bool

    public static let storageKey = "alena.display.preferences"
    public static let `default` = AlenaDisplayPreferences(density: .spacious, sectionOrder: DashboardSectionID.allCases,
                                                          hiddenSections: [], tradeChimesEnabled: false)

    public init(density: AlenaDensity, sectionOrder: [DashboardSectionID], hiddenSections: Set<DashboardSectionID>, tradeChimesEnabled: Bool) {
        self.density = density; self.hiddenSections = hiddenSections; self.tradeChimesEnabled = tradeChimesEnabled
        self.sectionOrder = Self.sanitized(sectionOrder)
    }

    /// Drops duplicates and appends any section missing from a stored (older) order.
    static func sanitized(_ order: [DashboardSectionID]) -> [DashboardSectionID] {
        var seen = Set<DashboardSectionID>()
        var out = order.filter { seen.insert($0).inserted }
        out += DashboardSectionID.allCases.filter { !seen.contains($0) }
        return out
    }

    public var visibleSections: [DashboardSectionID] { sectionOrder.filter { !hiddenSections.contains($0) } }
    public func isVisible(_ s: DashboardSectionID) -> Bool { !hiddenSections.contains(s) }

    public mutating func move(_ s: DashboardSectionID, by delta: Int) {
        guard let i = sectionOrder.firstIndex(of: s) else { return }
        let j = min(max(0, i + delta), sectionOrder.count - 1)
        guard i != j else { return }
        sectionOrder.remove(at: i); sectionOrder.insert(s, at: j)
    }
    public mutating func setVisible(_ s: DashboardSectionID, _ visible: Bool) {
        if visible { hiddenSections.remove(s) } else { hiddenSections.insert(s) }
    }
    public mutating func resetLayout() { sectionOrder = DashboardSectionID.allCases; hiddenSections = [] }

    private enum K: String, CodingKey { case density, sectionOrder, hiddenSections, tradeChimesEnabled }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let d = Self.default
        self.init(density: (try? c.decode(AlenaDensity.self, forKey: .density)) ?? d.density,
                  sectionOrder: ((try? c.decode([String].self, forKey: .sectionOrder)) ?? []).compactMap(DashboardSectionID.init(rawValue:)),
                  hiddenSections: Set(((try? c.decode([String].self, forKey: .hiddenSections)) ?? []).compactMap(DashboardSectionID.init(rawValue:))),
                  tradeChimesEnabled: (try? c.decode(Bool.self, forKey: .tradeChimesEnabled)) ?? false)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(density, forKey: .density)
        try c.encode(sectionOrder.map(\.rawValue), forKey: .sectionOrder)
        try c.encode(hiddenSections.map(\.rawValue).sorted(), forKey: .hiddenSections)
        try c.encode(tradeChimesEnabled, forKey: .tradeChimesEnabled)
    }

    public static func load(_ defaults: UserDefaults) -> AlenaDisplayPreferences {
        guard let d = defaults.data(forKey: storageKey), let p = try? JSONDecoder().decode(Self.self, from: d) else { return .default }
        return p
    }
    public func save(_ defaults: UserDefaults) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.storageKey) }
    }
}

// MARK: - Haptic scrubbing

/// Rate-limited selection ticks: at most one per `minInterval` (45ms) and only when the scrubbed value changes.
public final class HapticScrubController: @unchecked Sendable {
    public static let minInterval: TimeInterval = 0.045
    public let minInterval: TimeInterval
    private let clock: () -> Date
    private var lastFire: Date?
    private var lastKey: String?
    public private(set) var fireCount = 0
    #if canImport(UIKit) && os(iOS)
    private lazy var generator = UISelectionFeedbackGenerator()
    #endif

    public init(minInterval: TimeInterval = HapticScrubController.minInterval, clock: @escaping () -> Date = { Date() }) {
        self.minInterval = minInterval; self.clock = clock
    }

    /// Returns true when a tick fired.
    @discardableResult
    public func tick<K: Hashable>(_ key: K) -> Bool {
        let k = String(describing: key)
        guard k != lastKey else { return false }
        let now = clock()
        if let l = lastFire, now.timeIntervalSince(l) < minInterval { return false }
        lastKey = k; lastFire = now; fireCount += 1
        #if canImport(UIKit) && os(iOS)
        DispatchQueue.main.async { [self] in generator.selectionChanged(); generator.prepare() }
        #endif
        return true
    }
    public func end() { lastKey = nil }
}

// MARK: - Trade chimes

public enum TradeTransition: String, Equatable, Sendable { case open, trim, close }

public struct TradeChimeEngine: Sendable {
    /// Position id -> absolute quantity from the previous snapshot; nil before the first observation.
    private var previous: [String: Double]?
    public init() {}

    /// Compares quantities with the previous snapshot. The very first observation never chimes.
    public mutating func observe(_ quantities: [String: Double]) -> [TradeTransition] {
        let cur = quantities.mapValues { abs($0) }.filter { $0.value > 0 }
        defer { previous = cur }
        guard let prev = previous else { return [] }
        var out: [TradeTransition] = []
        for (id, q) in cur.sorted(by: { $0.key < $1.key }) {
            if let p = prev[id] { if q < p - 1e-9 { out.append(.trim) } } else { out.append(.open) }
        }
        for id in prev.keys.sorted() where cur[id] == nil { out.append(.close) }
        return out
    }

    public static func systemSoundID(_ t: TradeTransition) -> UInt32 {
        switch t { case .open: return 1057; case .trim: return 1104; case .close: return 1075 }
    }
    public static func play(_ t: TradeTransition) {
        #if canImport(AudioToolbox) && os(iOS)
        AudioServicesPlaySystemSound(SystemSoundID(systemSoundID(t)))
        #endif
    }
}

// MARK: - Demo: arbitrary tickers + sparklines

public extension DemoMissionControlService {
    /// Indicator stub for a ticker the demo feed doesn't publish (AMD, PLTR, IWM, BTC-USD...): its own reference
    /// price and a ~1.6% ATR, so charts never borrow another symbol's tape.
    static func referenceIndicator(_ symbol: String, asOf now: Date) -> MarketIndicators {
        let sym = symbol.uppercased()
        let p = ReferenceQuotes.price(sym), atr = p * 0.016
        return MarketIndicators(symbol: sym, price: p, vwap: p - atr * 0.1, orbHigh: p + atr * 0.25, orbLow: p - atr * 0.45,
                                ema9: p - atr * 0.06, ema20: p - atr * 0.12, rvol: 1.1, atr: atr, regime: .range, asOf: now)
    }

    func fetchSparklines(symbols: [String]) async throws -> SparklinesResponse {
        let syms = SparklinesResponse.batchSymbols(symbols)
        var sets: [SparklinePointSet] = []
        for s in syms {
            guard let bars = try? await marketBars(symbol: s, range: .oneDay) else { continue }
            let closes = bars.bars.map(\.close)
            let stride = max(1, closes.count / 40)
            var pts = Swift.stride(from: 0, to: closes.count, by: stride).map { closes[$0] }
            if let last = closes.last, pts.last != last { pts.append(last) }
            sets.append(SparklinePointSet(symbol: s, points: pts))
        }
        return SparklinesResponse(sets)
    }
}
