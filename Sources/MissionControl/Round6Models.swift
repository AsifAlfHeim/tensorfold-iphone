import Foundation

// MARK: - Market session (pre / regular / post / overnight)

/// US equity session in America/New_York. Drives chart shading, the header Session Pill and live-tick behaviour.
public enum MarketSession: String, Codable, Sendable, CaseIterable, Equatable {
    case pre, regular, post, overnight, closed

    /// Lenient parse of server strings ("premarket", "after_hours", "RTH", "ovn"...).
    public static func parse(_ raw: String?) -> MarketSession? {
        guard let r = raw?.lowercased().replacingOccurrences(of: "-", with: "_") else { return nil }
        switch r {
        case "pre", "premarket", "pre_market", "pm": return .pre
        case "regular", "rth", "open", "regular_hours", "market": return .regular
        case "post", "postmarket", "post_market", "after_hours", "afterhours", "ah": return .post
        case "overnight", "ovn", "night": return .overnight
        case "closed", "weekend", "holiday": return .closed
        default: return nil
        }
    }

    private static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = FlatCloseoutClock.zone; return c }

    /// Session for a timestamp: pre 4:00-9:30, regular 9:30-16:00, post 16:00-20:00, overnight 20:00-4:00 ET (Sun-Fri
    /// nights). Saturday and Sunday daytime are closed.
    public static func at(_ date: Date) -> MarketSession {
        let cal = calendar
        let wd = cal.component(.weekday, from: date)   // 1 = Sun ... 7 = Sat
        let mins = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        let weekday = wd >= 2 && wd <= 6
        if weekday {
            if mins >= 240 && mins < 570 { return .pre }
            if mins >= 570 && mins < 960 { return .regular }
            if mins >= 960 && mins < 1200 { return .post }
            if mins >= 1200 { return wd == 6 ? .closed : .overnight }   // Friday night -> weekend
            return .overnight   // Mon-Fri 0:00-4:00 continues the prior night's session
        }
        if wd == 1 && mins >= 1200 { return .overnight }   // Sunday 8 PM opens the overnight session
        return .closed
    }

    /// Header pill text.
    public var pillLabel: String {
        switch self {
        case .regular: return "LIVE"
        case .pre, .post: return "EXTENDED"
        case .overnight: return "OVERNIGHT"
        case .closed: return "CLOSED"
        }
    }
    /// Short chart annotation for extended bands; nil for regular / closed.
    public var chartTag: String? {
        switch self { case .pre: return "PRE"; case .post: return "AH"; case .overnight: return "OVN"; default: return nil }
    }
    public var isExtended: Bool { self == .pre || self == .post || self == .overnight }
    /// Prices tick live only while some session trades.
    public var isTrading: Bool { self != .closed }
}

/// A contiguous run of bars in the same extended session, for RectangleMark shading.
public struct SessionBand: Equatable, Sendable, Identifiable {
    public var session: MarketSession
    public var start: Date
    public var end: Date
    public var id: String { "\(session.rawValue)-\(start.timeIntervalSince1970)" }
}

public extension MarketBar {
    /// Server-provided tag, else derived from the ET clock.
    var resolvedSession: MarketSession { MarketSession.parse(session) ?? MarketSession.at(ts) }
}

public extension MarketBarsResponse {
    /// Extended-hours bands (pre / post / overnight) merged across consecutive bars. Each band ends at the next bar.
    var sessionBands: [SessionBand] {
        var out: [SessionBand] = []
        let step: TimeInterval = bars.count > 1 ? bars[1].ts.timeIntervalSince(bars[0].ts) : 300
        for (i, b) in bars.enumerated() {
            let s = b.resolvedSession
            guard s.isExtended else { continue }
            let end = i + 1 < bars.count ? bars[i + 1].ts : b.ts.addingTimeInterval(step)
            if var last = out.last, last.session == s, abs(last.end.timeIntervalSince(b.ts)) < step * 1.5 {
                last.end = end; out[out.count - 1] = last
            } else {
                out.append(SessionBand(session: s, start: b.ts, end: end))
            }
        }
        return out
    }

    /// 3:20 PM ET flat-deadline instants that fall inside the loaded bar range.
    var flatDeadlines: [Date] {
        guard let first = bars.first?.ts, let last = bars.last?.ts else { return [] }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = FlatCloseoutClock.zone
        var out: [Date] = []
        var day = cal.startOfDay(for: first)
        while day <= last {
            let wd = cal.component(.weekday, from: day)
            if wd >= 2 && wd <= 6,
               let d = cal.date(bySettingHour: FlatCloseoutClock.flatHour, minute: FlatCloseoutClock.flatMinute, second: 0, of: day),
               d >= first && d <= last { out.append(d) }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }
}

// MARK: - Ticker history (GET/POST /api/history)

public struct OptionLegSummary: Codable, Sendable, Equatable, Hashable {
    public var side: String       // buy | sell
    public var right: String      // call | put
    public var strike: Double
    public var expiry: String?
    public var qty: Int
    public init(side: String, right: String, strike: Double, expiry: String? = nil, qty: Int = 1) {
        self.side = side; self.right = right; self.strike = strike; self.expiry = expiry; self.qty = qty
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        side = (c.flexString("side", "action") ?? "buy").lowercased()
        right = (c.flexString("right", "type", "option_type", "optionType", "put_call") ?? "call").lowercased()
        strike = c.flexDouble("strike") ?? 0
        expiry = c.flexString("expiry", "expiration", "exp")
        qty = c.flexInt("qty", "quantity") ?? 1
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(side, forKey: FlexKey("side")); try c.encode(right, forKey: FlexKey("right"))
        try c.encode(strike, forKey: FlexKey("strike")); try c.encodeIfPresent(expiry, forKey: FlexKey("expiry"))
        try c.encode(qty, forKey: FlexKey("qty"))
    }
    /// "+1 600C" / "-1 595P".
    public var summary: String {
        let sign = side.hasPrefix("s") ? "-" : "+"
        let k = strike.rounded() == strike ? String(format: "%.0f", strike) : String(format: "%.1f", strike)
        return "\(sign)\(abs(qty)) \(k)\(right.hasPrefix("p") ? "P" : "C")"
    }
}

public enum HistoryAssetClass: String, Codable, Sendable, CaseIterable {
    case stock, etf, option, crypto
    public static func parse(_ raw: String?) -> HistoryAssetClass {
        switch raw?.lowercased() {
        case "etf"?: return .etf
        case "option"?, "options"?, "multi_leg"?, "multileg"?: return .option
        case "crypto"?, "cryptocurrency"?: return .crypto
        default: return .stock
        }
    }
    public var label: String {
        switch self { case .stock: return "Stock"; case .etf: return "ETF"; case .option: return "Option"; case .crypto: return "Crypto" }
    }
}

public struct TickerHistoryEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var symbol: String
    public var eventType: String        // viewed | traded | alert ...
    public var assetClass: HistoryAssetClass
    public var source: String?
    public var price: Double?
    public var strategy: String?
    public var legs: [OptionLegSummary]
    public var ts: Date

    public init(id: String, symbol: String, eventType: String, assetClass: HistoryAssetClass, source: String? = nil,
                price: Double? = nil, strategy: String? = nil, legs: [OptionLegSummary] = [], ts: Date) {
        self.id = id; self.symbol = symbol.uppercased(); self.eventType = eventType.lowercased(); self.assetClass = assetClass
        self.source = source; self.price = price; self.strategy = strategy; self.legs = legs; self.ts = ts
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol", "ticker") else { throw c.missing("symbol", String.self) }
        symbol = sym.uppercased()
        eventType = (c.flexString("event_type", "eventType", "type") ?? "viewed").lowercased()
        legs = c.flexArray(OptionLegSummary.self, "legs") ?? []
        let ac = c.flexString("asset_class", "assetClass")
        assetClass = ac == nil && !legs.isEmpty ? .option : HistoryAssetClass.parse(ac)
        source = c.flexString("source")
        price = c.flexDouble("price", "last", "fill_price")
        strategy = c.flexString("strategy", "strategy_name", "strategyName")
        ts = c.flexDate("ts", "created_at", "createdAt", "timestamp") ?? Date(timeIntervalSince1970: 0)
        id = c.flexString("id") ?? "\(symbol)-\(eventType)-\(Int(ts.timeIntervalSince1970))"
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encode(eventType, forKey: FlexKey("event_type")); try c.encode(assetClass.rawValue, forKey: FlexKey("asset_class"))
        try c.encodeIfPresent(source, forKey: FlexKey("source")); try c.encodeIfPresent(price, forKey: FlexKey("price"))
        try c.encodeIfPresent(strategy, forKey: FlexKey("strategy")); try c.encode(legs, forKey: FlexKey("legs"))
        try c.encode(MissionControlCoding.iso(ts), forKey: FlexKey("ts"))
    }
    public var isMultiLeg: Bool { legs.count >= 2 }
    public var legSummary: String { legs.map(\.summary).joined(separator: " / ") }
}

public struct TickerHistoryResponse: Codable, Sendable, Equatable {
    public var items: [TickerHistoryEntry]
    public static let limit = 100
    public static let empty = TickerHistoryResponse(items: [])
    public init(items: [TickerHistoryEntry]) { self.items = Array(items.sorted { $0.ts > $1.ts }.prefix(Self.limit)) }
    public init(from decoder: Decoder) throws {
        if let arr = try? decoder.singleValueContainer().decode([TickerHistoryEntry].self) { self.init(items: arr); return }
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(items: c.flexArray(TickerHistoryEntry.self, "items", "history", "events", "data") ?? [])
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self); try c.encode(items, forKey: FlexKey("items"))
    }
}

/// Filter pills on Watchlist > Recent History.
public enum HistoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all, viewed, traded, options, stocks, crypto
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "All"; case .viewed: return "Viewed"; case .traded: return "Traded"
        case .options: return "Options"; case .stocks: return "Stocks & ETFs"; case .crypto: return "Crypto"
        }
    }
    public func matches(_ e: TickerHistoryEntry) -> Bool {
        switch self {
        case .all: return true
        case .viewed: return e.eventType == "viewed"
        case .traded: return e.eventType == "traded"
        case .options: return e.assetClass == .option
        case .stocks: return e.assetClass == .stock || e.assetClass == .etf
        case .crypto: return e.assetClass == .crypto
        }
    }
    public func apply(_ items: [TickerHistoryEntry]) -> [TickerHistoryEntry] { items.filter(matches) }
}

// MARK: - Pro themes (platform-neutral identity; colors live in the UI layer)

public enum AlenaProTheme: String, CaseIterable, Identifiable, Sendable, Codable {
    case oled, obsidian, emerald, amber, slate
    public static let storageKey = "alena.theme"
    public static let `default`: AlenaProTheme = .oled
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .oled: return "OLED Pure Black"
        case .obsidian: return "Obsidian Terminal"
        case .emerald: return "Midnight Emerald"
        case .amber: return "Bloomberg Amber"
        case .slate: return "Slate Glass"
        }
    }
    /// Unknown / missing stored value falls back to OLED.
    public static func stored(_ raw: String?) -> AlenaProTheme { raw.flatMap(AlenaProTheme.init(rawValue:)) ?? .default }
}

// MARK: - Layout metrics shared by every tab

public enum LayoutMetrics {
    /// Horizontal content inset: 12pt on Duo closed (< 400), 16pt on phones, 22pt on unfolded / wide windows.
    public static func horizontalInset(width: CGFloat) -> CGFloat {
        if width < 400 { return 12 }
        if width < 700 { return 16 }
        return 22
    }
    /// Header switches to its compact form under this width (Duo closed).
    public static let compactHeaderMaxWidth: CGFloat = 420
    public static func isCompactHeader(width: CGFloat) -> Bool { width < compactHeaderMaxWidth }
    /// Space reserved under scroll content so nothing hides behind the tab bar.
    public static let bottomClearance: CGFloat = 96   // Round 10: clears the floating tab bar
}

public extension Fmt {
    /// "$1,842.50" with grouping; signed variant "+$1,842.50" / "-$12.00".
    static func currency(_ v: Double, signed: Bool = true, cents: Bool = true) -> String {
        // Locale-independent and identical on Linux/iOS: round, then group the integer part by thousands.
        let raw = String(format: cents ? "%.2f" : "%.0f", abs(v))
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        var intPart = String(parts[0]); var grouped = ""
        while intPart.count > 3 { grouped = "," + intPart.suffix(3) + grouped; intPart = String(intPart.dropLast(3)) }
        grouped = intPart + grouped
        let body = "$" + grouped + (parts.count > 1 ? "." + parts[1] : "")
        let isZero = (Double(raw) ?? 0) == 0
        if v < 0 && !isZero { return "-" + body }
        return signed ? "+" + body : body
    }
}
