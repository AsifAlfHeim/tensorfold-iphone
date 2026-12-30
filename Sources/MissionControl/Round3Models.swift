import Foundation

// MARK: - Round 3: rich ticker detail, daily briefs, daily control panel
// Contracts: GET /api/ticker/<SYMBOL>, GET /api/briefs?limit=, GET/POST /api/control.

/// Decodes each element independently so one malformed row never sinks the whole payload.
struct LossyElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension KeyedDecodingContainer where K == FlexKey {
    func lossyArray<T: Decodable>(_ type: T.Type, _ names: String...) -> [T] {
        for n in names {
            let k = FlexKey(n)
            guard contains(k), (try? decodeNil(forKey: k)) != true else { continue }
            if let a = try? decode([LossyElement<T>].self, forKey: k) { return a.compactMap(\.value) }
        }
        return []
    }
    func flexObject<T: Decodable>(_ type: T.Type, _ names: String...) -> T? {
        for n in names {
            let k = FlexKey(n)
            guard contains(k), (try? decodeNil(forKey: k)) != true else { continue }
            if let v = try? decode(T.self, forKey: k) { return v }
        }
        return nil
    }
}

// MARK: Flexible JSON value (brief metrics)

public enum FlexValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([FlexValue].self) { self = .string(a.map(\.display).joined(separator: ", ")) }
        else if let o = try? c.decode([String: FlexValue].self) {
            self = .string(o.keys.sorted().map { "\($0): \(o[$0]!.display)" }.joined(separator: ", "))
        } else { self = .null }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }
    public var doubleValue: Double? {
        switch self {
        case .number(let d): return d
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }
    public var display: String {
        switch self {
        case .string(let s): return s
        case .number(let d): return d == d.rounded() && abs(d) < 1e12 ? String(Int64(d)) : String(format: "%.2f", d)
        case .bool(let b): return b ? "Yes" : "No"
        case .null: return "—"
        }
    }
}

// MARK: Ticker detail

public struct TickerKeyLevel: Codable, Sendable, Equatable, Identifiable {
    public var label: String
    public var price: Double
    public var id: String { "\(label)-\(price)" }
    public init(label: String, price: Double) { self.label = label; self.price = price }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let p = c.flexDouble("price", "value", "level") else { throw c.missing("price", Double.self) }
        price = p; label = c.flexString("label", "name", "type") ?? "Level"
    }
}

public struct TickerSnapshot: Codable, Sendable, Equatable {
    public var symbol: String
    public var price: Double?
    public var open: Double?
    public var prevClose: Double?
    public var dayChange: Double?
    public var dayChangePct: Double?
    public var dayHigh: Double?
    public var dayLow: Double?
    public var volume: Double?
    public var rvol: Double?
    public var atr: Double?
    public var rsi14: Double?
    public var macd: Double?
    public var macdSignal: Double?
    public var macdHist: Double?
    public var trendStrength: Double?
    public var vwap: Double?
    public var ema9: Double?
    public var ema20: Double?
    public var orbHigh: Double?
    public var orbLow: Double?
    public var support: Double?
    public var resistance: Double?
    public var keyLevels: [TickerKeyLevel]
    public var updatedAt: Date?

    public init(symbol: String, price: Double? = nil, open: Double? = nil, prevClose: Double? = nil, dayChange: Double? = nil,
                dayChangePct: Double? = nil, dayHigh: Double? = nil, dayLow: Double? = nil, volume: Double? = nil, rvol: Double? = nil,
                atr: Double? = nil, rsi14: Double? = nil, macd: Double? = nil, macdSignal: Double? = nil, macdHist: Double? = nil,
                trendStrength: Double? = nil, vwap: Double? = nil, ema9: Double? = nil, ema20: Double? = nil, orbHigh: Double? = nil,
                orbLow: Double? = nil, support: Double? = nil, resistance: Double? = nil, keyLevels: [TickerKeyLevel] = [], updatedAt: Date? = nil) {
        self.symbol = symbol; self.price = price; self.open = open; self.prevClose = prevClose; self.dayChange = dayChange
        self.dayChangePct = dayChangePct; self.dayHigh = dayHigh; self.dayLow = dayLow; self.volume = volume; self.rvol = rvol
        self.atr = atr; self.rsi14 = rsi14; self.macd = macd; self.macdSignal = macdSignal; self.macdHist = macdHist
        self.trendStrength = trendStrength; self.vwap = vwap; self.ema9 = ema9; self.ema20 = ema20; self.orbHigh = orbHigh
        self.orbLow = orbLow; self.support = support; self.resistance = resistance; self.keyLevels = keyLevels; self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        symbol = (c.flexString("symbol") ?? "").uppercased()
        price = c.flexDouble("price", "last"); open = c.flexDouble("open")
        prevClose = c.flexDouble("prev_close", "prevClose")
        dayChange = c.flexDouble("day_change", "dayChange"); dayChangePct = c.flexDouble("day_change_pct", "dayChangePct")
        dayHigh = c.flexDouble("day_high", "dayHigh"); dayLow = c.flexDouble("day_low", "dayLow")
        volume = c.flexDouble("volume"); rvol = c.flexDouble("rvol"); atr = c.flexDouble("atr")
        rsi14 = c.flexDouble("rsi_14", "rsi14", "rsi")
        macd = c.flexDouble("macd"); macdSignal = c.flexDouble("macd_signal", "macdSignal"); macdHist = c.flexDouble("macd_hist", "macdHist")
        trendStrength = c.flexDouble("trend_strength", "trendStrength")
        vwap = c.flexDouble("vwap"); ema9 = c.flexDouble("ema9", "ema_9"); ema20 = c.flexDouble("ema20", "ema_20")
        orbHigh = c.flexDouble("orb_high", "orbHigh"); orbLow = c.flexDouble("orb_low", "orbLow")
        let supArr = (try? c.decode([Double].self, forKey: FlexKey("support"))) ?? []
        let resArr = (try? c.decode([Double].self, forKey: FlexKey("resistance"))) ?? []
        support = c.flexDouble("support") ?? supArr.first
        resistance = c.flexDouble("resistance") ?? resArr.first
        let parsedLevels = c.lossyArray(TickerKeyLevel.self, "key_levels", "keyLevels")
        if !parsedLevels.isEmpty {
            keyLevels = parsedLevels
        } else if let obj = c.flexObject(KeyLevelsObject.self, "key_levels", "keyLevels") {
            keyLevels = obj.support.enumerated().map { TickerKeyLevel(label: "S\($0.offset + 1)", price: $0.element) }
                + obj.resistance.enumerated().map { TickerKeyLevel(label: "R\($0.offset + 1)", price: $0.element) }
        } else {
            keyLevels = supArr.enumerated().map { TickerKeyLevel(label: "S\($0.offset + 1)", price: $0.element) }
                + resArr.enumerated().map { TickerKeyLevel(label: "R\($0.offset + 1)", price: $0.element) }
        }
        updatedAt = c.contains(FlexKey("quote_as_of")) ? c.flexDate("quote_as_of") : c.flexDate("as_of", "updated_at", "updatedAt")
    }

    /// Change computed from prev close when the server omitted it.
    public var resolvedChange: Double? { dayChange ?? zip2(price, prevClose).map { $0 - $1 } }
    public var resolvedChangePct: Double? {
        dayChangePct ?? zip2(price, prevClose).flatMap { $1 != 0 ? ($0 - $1) / $1 * 100 : nil }
    }
    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? { if let a, let b { return (a, b) }; return nil }
}

public struct TickerNewsItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var source: String?
    public var url: String?
    public var publishedAt: Date?
    public var sentiment: String?
    public var impactScore: Double?
    public var predictedImpact: String?
    public var symbols: [String]

    public init(id: String, title: String, source: String? = nil, url: String? = nil, publishedAt: Date? = nil, sentiment: String? = nil,
                impactScore: Double? = nil, predictedImpact: String? = nil, symbols: [String] = []) {
        self.id = id; self.title = title; self.source = source; self.url = url; self.publishedAt = publishedAt
        self.sentiment = sentiment; self.impactScore = impactScore; self.predictedImpact = predictedImpact; self.symbols = symbols
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let t = c.flexString("title", "headline") else { throw c.missing("title", String.self) }
        title = t
        id = c.flexString("id") ?? t
        source = c.flexString("source"); url = c.flexString("url", "link")
        publishedAt = c.flexDate("published_at", "publishedAt", "created_at")
        sentiment = c.flexString("sentiment")?.lowercased()
        impactScore = c.flexDouble("impact_score", "impactScore")
        if let s = c.flexString("predicted_impact", "predictedImpact") {
            predictedImpact = s
        } else if let obj = c.flexObject(PredictedImpactObject.self, "predicted_impact", "predictedImpact") {
            predictedImpact = obj.formatted
        } else {
            predictedImpact = nil
        }
        symbols = (c.flexStrings("symbols") ?? []).map { $0.uppercased() }
    }
}

public struct TickerShadowStrategy: Codable, Sendable, Equatable, Identifiable {
    public var strategy: String
    public var trades: Int
    public var wins: Int
    public var losses: Int
    /// 0...100
    public var winRatePct: Double?
    public var totalPnL: Double
    public var avgPnL: Double?
    public var profitFactor: Double?
    public var status: String?
    public var id: String { strategy }

    public init(strategy: String, trades: Int = 0, wins: Int = 0, losses: Int = 0, winRatePct: Double? = nil, totalPnL: Double = 0,
                avgPnL: Double? = nil, profitFactor: Double? = nil, status: String? = nil) {
        self.strategy = strategy; self.trades = trades; self.wins = wins; self.losses = losses; self.winRatePct = winRatePct
        self.totalPnL = totalPnL; self.avgPnL = avgPnL; self.profitFactor = profitFactor; self.status = status
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let s = c.flexString("strategy", "name", "strategy_name") else { throw c.missing("strategy", String.self) }
        strategy = s
        trades = c.flexInt("trades", "trade_count") ?? 0; wins = c.flexInt("wins") ?? 0; losses = c.flexInt("losses") ?? 0
        winRatePct = c.flexDouble("win_rate", "winRate").map { $0 <= 1 ? $0 * 100 : $0 }
        totalPnL = c.flexDouble("total_pnl", "totalPnL") ?? 0
        avgPnL = c.flexDouble("avg_pnl", "avgPnL"); profitFactor = c.flexDouble("profit_factor", "profitFactor")
        status = c.flexString("status")
    }
}

public struct TickerShadowSummary: Codable, Sendable, Equatable {
    public var symbol: String
    public var strategies: [TickerShadowStrategy]
    public var totalTrades: Int
    public var totalPnL: Double
    public var winRatePct: Double?
    public init(symbol: String, strategies: [TickerShadowStrategy] = [], totalTrades: Int = 0, totalPnL: Double = 0, winRatePct: Double? = nil) {
        self.symbol = symbol; self.strategies = strategies; self.totalTrades = totalTrades; self.totalPnL = totalPnL; self.winRatePct = winRatePct
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        symbol = (c.flexString("symbol") ?? "").uppercased()
        strategies = c.lossyArray(TickerShadowStrategy.self, "strategies")
        totalTrades = c.flexInt("total_trades", "totalTrades") ?? strategies.reduce(0) { $0 + $1.trades }
        totalPnL = c.flexDouble("total_pnl", "totalPnL") ?? strategies.reduce(0) { $0 + $1.totalPnL }
        winRatePct = c.flexDouble("win_rate", "winRate").map { $0 <= 1 ? $0 * 100 : $0 }
    }
    public var isEmpty: Bool { strategies.isEmpty && totalTrades == 0 }
}

public struct TickerDetailResponse: Codable, Sendable, Equatable {
    public var symbol: String
    public var inWatchlist: Bool
    public var isCore: Bool
    public var snapshot: TickerSnapshot?
    public var news: [TickerNewsItem]
    public var shadow: TickerShadowSummary?
    public var positions: [PositionMonitor]

    public init(symbol: String, inWatchlist: Bool = false, isCore: Bool = false, snapshot: TickerSnapshot? = nil,
                news: [TickerNewsItem] = [], shadow: TickerShadowSummary? = nil, positions: [PositionMonitor] = []) {
        self.symbol = symbol.uppercased(); self.inWatchlist = inWatchlist; self.isCore = isCore; self.snapshot = snapshot
        self.news = news; self.shadow = shadow; self.positions = positions
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let snap = c.flexObject(TickerSnapshot.self, "snapshot")
        symbol = (c.flexString("symbol") ?? snap?.symbol ?? "").uppercased()
        inWatchlist = c.flexBool("in_watchlist", "inWatchlist") ?? false
        isCore = c.flexBool("is_core", "isCore") ?? WatchlistResponse.defaultCore.contains(symbol)
        snapshot = snap
        news = c.lossyArray(TickerNewsItem.self, "news")
        shadow = c.flexObject(TickerShadowSummary.self, "shadow")
        positions = c.lossyArray(PositionMonitor.self, "positions")
    }
    public static func empty(_ symbol: String) -> TickerDetailResponse {
        let s = symbol.uppercased()
        return TickerDetailResponse(symbol: s, isCore: WatchlistResponse.defaultCore.contains(s))
    }
}

// MARK: Daily briefs

public enum BriefType: String, Codable, Sendable, CaseIterable {
    case preMarket = "pre_market", postClose = "post_close"
    public var title: String { self == .preMarket ? "Pre-Market Game Plan" : "Post-Close Replay" }
    public var waitingText: String {
        self == .preMarket ? "Waiting for 9:00 AM ET Pre-Market Game Plan" : "Waiting for 3:25 PM ET Post-Close Replay"
    }
}

public struct DailyBrief: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var date: String
    public var type: BriefType
    public var title: String
    public var regime: String?
    public var summary: String
    public var bullets: [String]
    public var focusSymbols: [String]
    public var metrics: [String: FlexValue]
    public var lessons: [String]
    public var source: String?
    public var createdAt: Date?
    public var updatedAt: Date?

    public init(id: String, date: String, type: BriefType, title: String, regime: String? = nil, summary: String, bullets: [String] = [],
                focusSymbols: [String] = [], metrics: [String: FlexValue] = [:], lessons: [String] = [], source: String? = nil,
                createdAt: Date? = nil, updatedAt: Date? = nil) {
        self.id = id; self.date = date; self.type = type; self.title = title; self.regime = regime; self.summary = summary
        self.bullets = bullets; self.focusSymbols = focusSymbols; self.metrics = metrics; self.lessons = lessons; self.source = source
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let raw = (c.flexString("type", "kind") ?? "").lowercased().replacingOccurrences(of: "-", with: "_")
        guard let t = BriefType(rawValue: raw) else { throw c.missing("type", BriefType.self) }
        type = t
        date = c.flexString("date", "trading_date") ?? ""
        id = c.flexString("id") ?? "\(date)-\(raw)"
        title = c.flexString("title") ?? t.title
        regime = c.flexString("regime")
        summary = c.flexString("summary") ?? ""
        bullets = c.flexStrings("bullets") ?? []
        focusSymbols = (c.flexStrings("focus_symbols", "focusSymbols") ?? []).map { $0.uppercased() }
        metrics = c.flexObject([String: FlexValue].self, "metrics") ?? [:]
        lessons = c.flexStrings("lessons") ?? []
        source = c.flexString("source")
        createdAt = c.flexDate("created_at", "createdAt"); updatedAt = c.flexDate("updated_at", "updatedAt")
    }
    public func metric(_ keys: String...) -> FlexValue? {
        for k in keys { if let v = metrics[k], v != .null { return v } }
        return nil
    }
    /// Metrics in a stable order for the strip.
    public var sortedMetrics: [(key: String, value: FlexValue)] { metrics.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
}

public struct BriefsResponse: Codable, Sendable, Equatable {
    public var latestPreMarket: DailyBrief?
    public var latestPostClose: DailyBrief?
    public var briefs: [DailyBrief]
    public init(latestPreMarket: DailyBrief? = nil, latestPostClose: DailyBrief? = nil, briefs: [DailyBrief] = []) {
        self.latestPreMarket = latestPreMarket; self.latestPostClose = latestPostClose; self.briefs = briefs
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        briefs = c.lossyArray(DailyBrief.self, "briefs")
        latestPreMarket = c.flexObject(DailyBrief.self, "latest_pre_market", "latestPreMarket")
            ?? briefs.filter { $0.type == .preMarket }.max { $0.date < $1.date }
        latestPostClose = c.flexObject(DailyBrief.self, "latest_post_close", "latestPostClose")
            ?? briefs.filter { $0.type == .postClose }.max { $0.date < $1.date }
    }
    public static let empty = BriefsResponse()
    public var isEmpty: Bool { latestPreMarket == nil && latestPostClose == nil && briefs.isEmpty }
    /// Distinct dates, newest first.
    public var dates: [String] {
        var all = briefs.map(\.date) + [latestPreMarket?.date, latestPostClose?.date].compactMap { $0 }
        all = Array(Set(all.filter { !$0.isEmpty }))
        return all.sorted(by: >)
    }
    public func brief(_ type: BriefType, on date: String?) -> DailyBrief? {
        let latest = type == .preMarket ? latestPreMarket : latestPostClose
        guard let date else { return latest }
        if latest?.date == date { return latest }
        return briefs.first { $0.type == type && $0.date == date }
    }
}

// MARK: Daily control

public enum RiskPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case conservative, standard, aggressive
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct DailyControlState: Codable, Sendable, Equatable {
    public var tradingDate: String
    public var pausedNewEntries: Bool
    public var riskPreference: RiskPreference
    public var note: String?
    public var rerollRequestedAt: String?
    public var rerollAcknowledgedAt: String?
    public var rerollPending: Bool
    public var updatedBy: String?
    public var updatedAt: String?

    public init(tradingDate: String, pausedNewEntries: Bool = false, riskPreference: RiskPreference = .standard, note: String? = nil,
                rerollRequestedAt: String? = nil, rerollAcknowledgedAt: String? = nil, rerollPending: Bool = false,
                updatedBy: String? = nil, updatedAt: String? = nil) {
        self.tradingDate = tradingDate; self.pausedNewEntries = pausedNewEntries; self.riskPreference = riskPreference; self.note = note
        self.rerollRequestedAt = rerollRequestedAt; self.rerollAcknowledgedAt = rerollAcknowledgedAt; self.rerollPending = rerollPending
        self.updatedBy = updatedBy; self.updatedAt = updatedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        tradingDate = c.flexString("trading_date", "tradingDate", "date") ?? Self.etDateString(Date())
        pausedNewEntries = c.flexBool("paused_new_entries", "pausedNewEntries") ?? false
        riskPreference = RiskPreference(rawValue: (c.flexString("risk_preference", "riskPreference") ?? "").lowercased()) ?? .standard
        note = c.flexString("note")
        rerollRequestedAt = c.flexString("reroll_requested_at", "rerollRequestedAt")
        rerollAcknowledgedAt = c.flexString("reroll_acknowledged_at", "rerollAcknowledgedAt")
        rerollPending = c.flexBool("reroll_pending", "rerollPending") ?? false
        updatedBy = c.flexString("updated_by", "updatedBy"); updatedAt = c.flexString("updated_at", "updatedAt")
    }
    private enum K: String, CodingKey {
        case trading_date, paused_new_entries, risk_preference, note, reroll_requested_at, reroll_acknowledged_at, reroll_pending, updated_by, updated_at
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(tradingDate, forKey: .trading_date); try c.encode(pausedNewEntries, forKey: .paused_new_entries)
        try c.encode(riskPreference, forKey: .risk_preference); try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(rerollRequestedAt, forKey: .reroll_requested_at)
        try c.encodeIfPresent(rerollAcknowledgedAt, forKey: .reroll_acknowledged_at)
        try c.encode(rerollPending, forKey: .reroll_pending)
        try c.encodeIfPresent(updatedBy, forKey: .updated_by); try c.encodeIfPresent(updatedAt, forKey: .updated_at)
    }

    public static func etDateString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "America/New_York"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    /// Neutral defaults for today (ET) until /api/control answers: not paused, standard risk, nothing pending.
    public static var defaultToday: DailyControlState { DailyControlState(tradingDate: etDateString(Date())) }

    public var rerollRequestedDate: Date? { rerollRequestedAt.flatMap(FlexDate.parsePostgres) }
    public var rerollAcknowledgedDate: Date? { rerollAcknowledgedAt.flatMap(FlexDate.parsePostgres) }
}

/// Partial POST /api/control body; nil fields are omitted.
public struct DailyControlUpdate: Codable, Sendable, Equatable {
    public var pausedNewEntries: Bool?
    public var riskPreference: RiskPreference?
    public var note: String?
    public var rerollPlan: Bool?
    public init(pausedNewEntries: Bool? = nil, riskPreference: RiskPreference? = nil, note: String? = nil, rerollPlan: Bool? = nil) {
        self.pausedNewEntries = pausedNewEntries; self.riskPreference = riskPreference; self.note = note; self.rerollPlan = rerollPlan
    }
    enum CodingKeys: String, CodingKey {
        case pausedNewEntries = "paused_new_entries", riskPreference = "risk_preference", note, rerollPlan = "reroll_plan"
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(pausedNewEntries, forKey: .pausedNewEntries)
        try c.encodeIfPresent(riskPreference, forKey: .riskPreference)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(rerollPlan, forKey: .rerollPlan)
    }
    /// Applies the update locally (demo service / optimistic UI).
    public func applied(to s: DailyControlState, now: Date = Date()) -> DailyControlState {
        var o = s
        if let p = pausedNewEntries { o.pausedNewEntries = p }
        if let r = riskPreference { o.riskPreference = r }
        if let n = note { o.note = n.isEmpty ? nil : n }
        if rerollPlan == true { o.rerollRequestedAt = MissionControlCoding.iso(now); o.rerollPending = true }
        o.updatedBy = "alena-ios"; o.updatedAt = MissionControlCoding.iso(now)
        return o
    }
}

public struct DailyControlPostResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var control: DailyControlState
    public init(ok: Bool, control: DailyControlState) { self.ok = ok; self.control = control }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        ok = c.flexBool("ok", "success") ?? true
        if let s = c.flexObject(DailyControlState.self, "control", "state") { control = s }
        else { control = try DailyControlState(from: decoder) }
    }
}

private struct KeyLevelsObject: Decodable {
    let support: [Double]
    let resistance: [Double]
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        support = (try? c.decode([Double].self, forKey: FlexKey("support"))) ?? []
        resistance = (try? c.decode([Double].self, forKey: FlexKey("resistance"))) ?? []
    }
}

private struct PredictedImpactObject: Decodable {
    let movePct: Double?
    let confidence: Double?
    let rationale: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        movePct = c.flexDouble("move_pct", "movePct")
        confidence = c.flexDouble("confidence")
        rationale = c.flexString("rationale")
    }
    var formatted: String? {
        var parts: [String] = []
        if let m = movePct { parts.append(String(format: "%+.2f%%", m)) }
        if let conf = confidence {
            let pct = conf <= 1 ? conf * 100 : conf
            parts.append(String(format: "%.0f%% conf", pct))
        }
        if let r = rationale, !r.isEmpty { parts.append(r) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
