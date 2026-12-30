import Foundation

// MARK: - Round 5 contracts
// GET /api/analytics/breakdown, GET|POST /api/news/accuracy, GET|POST|PATCH /api/feedback,
// GET /api/options/chain?symbol=&expiry=. Decoders are lenient (snake_case + camelCase, missing → defaults).

// MARK: 5m trade replay markers

public enum TradeMarkerKind: String, Codable, Sendable, CaseIterable { case entry, trim, exit }

public struct TradeReplayMarker: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: TradeMarkerKind
    public var timestamp: Date
    public var price: Double
    public var pnl: Double?
    public var label: String
    public init(id: String? = nil, kind: TradeMarkerKind, timestamp: Date, price: Double, pnl: Double? = nil, label: String? = nil) {
        self.id = id ?? "\(kind.rawValue)-\(Int(timestamp.timeIntervalSince1970))-\(price)"
        self.kind = kind; self.timestamp = timestamp; self.price = price; self.pnl = pnl
        self.label = label ?? kind.rawValue.capitalized
    }

    /// Entry/exit markers for a closed or open trade; exit P&L uses the trade's realized P&L.
    public static func markers(entryAt: Date?, entryPrice: Double?, exitAt: Date?, exitPrice: Double?, pnl: Double?,
                               trims: [(Date, Double, Double?)] = []) -> [TradeReplayMarker] {
        var out: [TradeReplayMarker] = []
        if let t = entryAt, let p = entryPrice { out.append(.init(kind: .entry, timestamp: t, price: p, label: "Entry")) }
        for (i, tr) in trims.enumerated() { out.append(.init(kind: .trim, timestamp: tr.0, price: tr.1, pnl: tr.2, label: "Trim \(i + 1)")) }
        if let t = exitAt, let p = exitPrice { out.append(.init(kind: .exit, timestamp: t, price: p, pnl: pnl, label: "Exit")) }
        return out.sorted { $0.timestamp < $1.timestamp }
    }
}

// MARK: Setup confluence score

public enum ConfluenceStatus: String, Codable, Sendable { case bullish, bearish, neutral }
public enum ConfluenceGrade: String, Codable, Sendable, CaseIterable {
    case aPlus = "A+", a = "A", bPlus = "B+", b = "B", c = "C"
    public static func from(score: Int) -> ConfluenceGrade {
        score >= 90 ? .aPlus : score >= 80 ? .a : score >= 70 ? .bPlus : score >= 60 ? .b : .c
    }
}

public struct ConfluenceFactor: Codable, Sendable, Equatable, Identifiable {
    public var id: String, label: String
    public var points: Double, maxPoints: Double
    public var status: ConfluenceStatus
    public var detail: String
    public init(id: String, label: String, points: Double, maxPoints: Double, status: ConfluenceStatus, detail: String) {
        self.id = id; self.label = label; self.points = points; self.maxPoints = maxPoints; self.status = status; self.detail = detail
    }
}

public struct ConfluenceResult: Codable, Sendable, Equatable {
    public var score: Int
    public var grade: ConfluenceGrade
    public var bias: ConfluenceStatus
    public var summary: String
    public var factors: [ConfluenceFactor]
    public var pill: String { "\(grade.rawValue) \(score)" }
}

public struct ConfluenceInput: Sendable, Equatable {
    public var price, vwap, orbHigh, orbLow, ema9, ema20, rvol, vix, newsScore: Double?
    public init(price: Double? = nil, vwap: Double? = nil, orbHigh: Double? = nil, orbLow: Double? = nil, ema9: Double? = nil,
                ema20: Double? = nil, rvol: Double? = nil, vix: Double? = nil, newsScore: Double? = nil) {
        self.price = price; self.vwap = vwap; self.orbHigh = orbHigh; self.orbLow = orbLow; self.ema9 = ema9
        self.ema20 = ema20; self.rvol = rvol; self.vix = vix; self.newsScore = newsScore
    }
}

/// Deterministic 0–100 setup score. Directional factors (VWAP 20, ORB 20, EMA 20, News 15) score full points when they
/// agree with the majority bias, half when neutral/missing, zero when opposed. RVOL (15) and VIX (10) are regime factors.
public enum ConfluenceEngine {
    public static func compute(_ i: ConfluenceInput) -> ConfluenceResult {
        func f(_ x: Double) -> String { String(format: "%.2f", x) }
        var dir: [(String, String, Double, ConfluenceStatus, String)] = []
        // VWAP
        if let p = i.price, let v = i.vwap, v > 0 {
            let s: ConfluenceStatus = p > v * 1.0005 ? .bullish : (p < v * 0.9995 ? .bearish : .neutral)
            dir.append(("vwap", "VWAP", 20, s, "Price \(f(p)) vs VWAP \(f(v))"))
        } else { dir.append(("vwap", "VWAP", 20, .neutral, "VWAP unavailable")) }
        // ORB
        if let p = i.price, let h = i.orbHigh, let l = i.orbLow {
            let s: ConfluenceStatus = p > h ? .bullish : (p < l ? .bearish : .neutral)
            dir.append(("orb", "Opening Range", 20, s, s == .neutral ? "Inside ORB \(f(l))–\(f(h))" : (s == .bullish ? "Above ORB high \(f(h))" : "Below ORB low \(f(l))")))
        } else { dir.append(("orb", "Opening Range", 20, .neutral, "ORB not set")) }
        // EMA
        if let e9 = i.ema9, let e20 = i.ema20 {
            let p = i.price ?? e9
            let s: ConfluenceStatus = e9 > e20 && p >= e9 ? .bullish : (e9 < e20 && p <= e9 ? .bearish : .neutral)
            dir.append(("ema", "9/20 EMA", 20, s, "9 EMA \(f(e9)) vs 20 EMA \(f(e20))"))
        } else { dir.append(("ema", "9/20 EMA", 20, .neutral, "EMAs unavailable")) }
        // News
        if let n = i.newsScore {
            let s: ConfluenceStatus = n > 0.15 ? .bullish : (n < -0.15 ? .bearish : .neutral)
            dir.append(("news", "News", 15, s, "DeepSeek news score \(String(format: "%+.2f", n))"))
        } else { dir.append(("news", "News", 15, .neutral, "No scored catalyst")) }

        let bulls = dir.filter { $0.3 == .bullish }.count, bears = dir.filter { $0.3 == .bearish }.count
        let bias: ConfluenceStatus = bulls > bears ? .bullish : (bears > bulls ? .bearish : .neutral)
        var factors = dir.map { d -> ConfluenceFactor in
            let pts = bias == .neutral ? d.2 / 2 : (d.3 == bias ? d.2 : (d.3 == .neutral ? d.2 / 2 : 0))
            return ConfluenceFactor(id: d.0, label: d.1, points: pts, maxPoints: d.2, status: d.3, detail: d.4)
        }
        if let r = i.rvol {
            let pts = r >= 2 ? 15 : r >= 1.5 ? 11.25 : r >= 1 ? 7.5 : 0
            factors.append(.init(id: "rvol", label: "RVOL", points: pts, maxPoints: 15, status: r >= 1.5 ? bias : .neutral,
                                 detail: String(format: "Relative volume %.2fx", r)))
        } else { factors.append(.init(id: "rvol", label: "RVOL", points: 7.5, maxPoints: 15, status: .neutral, detail: "RVOL unavailable")) }
        if let v = i.vix {
            let pts = v < 16 ? 10 : v < 20 ? 7.5 : v < 25 ? 5 : v < 30 ? 2.5 : 0
            factors.append(.init(id: "vix", label: "VIX", points: pts, maxPoints: 10, status: v < 20 ? bias : .neutral,
                                 detail: String(format: "VIX %.2f", v)))
        } else { factors.append(.init(id: "vix", label: "VIX", points: 5, maxPoints: 10, status: .neutral, detail: "VIX unavailable")) }

        let score = Int(min(100, max(0, factors.reduce(0) { $0 + $1.points })).rounded())
        let grade = ConfluenceGrade.from(score: score)
        let aligned = factors.filter { $0.status == bias && bias != .neutral }.count
        let summary = bias == .neutral ? "Mixed signals — no clear edge (\(grade.rawValue))"
            : "\(bias.rawValue.capitalized) setup: \(aligned)/\(factors.count) factors aligned (\(grade.rawValue))"
        return ConfluenceResult(score: score, grade: grade, bias: bias, summary: summary, factors: factors)
    }

    public static func compute(focus: FocusItem, bars: [MarketBar] = [], rvol: Double? = nil, vix: Double? = nil, newsScore: Double? = nil) -> ConfluenceResult {
        let last = bars.last
        let news = newsScore ?? focus.confidence.map { c in
            let conf = c > 1 ? c / 100 : c
            switch focus.predictedDirection { case .bullish: return conf; case .bearish: return -conf; default: return 0 }
        }
        return compute(ConfluenceInput(price: focus.price ?? last?.close, vwap: focus.levels.vwap ?? last?.vwap,
                                       orbHigh: focus.levels.orbHigh, orbLow: focus.levels.orbLow,
                                       ema9: last?.ema9, ema20: last?.ema20, rvol: rvol, vix: vix, newsScore: news))
    }
}

// MARK: Win/Loss analytics

public struct AnalyticsBucket: Codable, Sendable, Equatable, Identifiable {
    public var key: String, label: String
    public var tradeCount: Int, wins: Int, losses: Int
    public var winRate: Double?, netPnL: Double, avgPnL: Double?
    public var id: String { key }
    public init(key: String, label: String, tradeCount: Int = 0, wins: Int = 0, losses: Int = 0, winRate: Double? = nil,
                netPnL: Double = 0, avgPnL: Double? = nil) {
        self.key = key; self.label = label; self.tradeCount = tradeCount; self.wins = wins; self.losses = losses
        self.winRate = winRate; self.netPnL = netPnL; self.avgPnL = avgPnL
    }
    /// Win rate normalized to 0...1 (server may send 0–100).
    public var winFraction: Double? { winRate.map { $0 > 1 ? $0 / 100 : $0 } }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(key: c.flexString("key") ?? "other", label: c.flexString("label") ?? c.flexString("key") ?? "Other",
                  tradeCount: c.flexInt("trade_count", "tradeCount") ?? 0, wins: c.flexInt("wins") ?? 0, losses: c.flexInt("losses") ?? 0,
                  winRate: c.flexDouble("win_rate", "winRate"), netPnL: c.flexDouble("net_pnl", "netPnl", "netPnL") ?? 0,
                  avgPnL: c.flexDouble("avg_pnl", "avgPnl", "avgPnL"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(key, forKey: FlexKey("key")); try c.encode(label, forKey: FlexKey("label"))
        try c.encode(tradeCount, forKey: FlexKey("trade_count")); try c.encode(wins, forKey: FlexKey("wins"))
        try c.encode(losses, forKey: FlexKey("losses")); try c.encodeIfPresent(winRate, forKey: FlexKey("win_rate"))
        try c.encode(netPnL, forKey: FlexKey("net_pnl")); try c.encodeIfPresent(avgPnL, forKey: FlexKey("avg_pnl"))
    }
}

public struct AnalyticsBreakdownResponse: Codable, Sendable, Equatable {
    public var byTimeOfDay: [AnalyticsBucket], byDayType: [AnalyticsBucket], totalClosedTrades: Int
    public init(byTimeOfDay: [AnalyticsBucket] = [], byDayType: [AnalyticsBucket] = [], totalClosedTrades: Int = 0) {
        self.byTimeOfDay = byTimeOfDay; self.byDayType = byDayType; self.totalClosedTrades = totalClosedTrades
    }
    public static let empty = AnalyticsBreakdownResponse()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(byTimeOfDay: c.flexArray(AnalyticsBucket.self, "by_time_of_day", "byTimeOfDay") ?? [],
                  byDayType: c.flexArray(AnalyticsBucket.self, "by_day_type", "byDayType") ?? [],
                  totalClosedTrades: c.flexInt("total_closed_trades", "totalClosedTrades") ?? 0)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(byTimeOfDay, forKey: FlexKey("by_time_of_day")); try c.encode(byDayType, forKey: FlexKey("by_day_type"))
        try c.encode(totalClosedTrades, forKey: FlexKey("total_closed_trades"))
    }
}

// MARK: News prediction accuracy

public enum NewsOutcome: String, Codable, Sendable { case hit, miss, pending }

public struct NewsAccuracySummary: Codable, Sendable, Equatable {
    public var totalScored: Int, evaluated15m: Int, hits15m: Int, hitRate15m: Double?
    public var evaluated60m: Int, hits60m: Int, hitRate60m: Double?
    public init(totalScored: Int = 0, evaluated15m: Int = 0, hits15m: Int = 0, hitRate15m: Double? = nil,
                evaluated60m: Int = 0, hits60m: Int = 0, hitRate60m: Double? = nil) {
        self.totalScored = totalScored; self.evaluated15m = evaluated15m; self.hits15m = hits15m; self.hitRate15m = hitRate15m
        self.evaluated60m = evaluated60m; self.hits60m = hits60m; self.hitRate60m = hitRate60m
    }
    public static let empty = NewsAccuracySummary()
    static func pct(_ r: Double?) -> String { r.map { String(format: "%.0f%%", $0) } ?? "—" }
    public var label15m: String { Self.pct(hitRate15m) }
    public var label60m: String { Self.pct(hitRate60m) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(totalScored: c.flexInt("total_scored", "totalScored") ?? 0, evaluated15m: c.flexInt("evaluated_15m", "evaluated15m") ?? 0,
                  hits15m: c.flexInt("hits_15m", "hits15m") ?? 0, hitRate15m: c.flexDouble("hit_rate_15m", "hitRate15m"),
                  evaluated60m: c.flexInt("evaluated_60m", "evaluated60m") ?? 0, hits60m: c.flexInt("hits_60m", "hits60m") ?? 0,
                  hitRate60m: c.flexDouble("hit_rate_60m", "hitRate60m"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(totalScored, forKey: FlexKey("total_scored")); try c.encode(evaluated15m, forKey: FlexKey("evaluated_15m"))
        try c.encode(hits15m, forKey: FlexKey("hits_15m")); try c.encodeIfPresent(hitRate15m, forKey: FlexKey("hit_rate_15m"))
        try c.encode(evaluated60m, forKey: FlexKey("evaluated_60m")); try c.encode(hits60m, forKey: FlexKey("hits_60m"))
        try c.encodeIfPresent(hitRate60m, forKey: FlexKey("hit_rate_60m"))
    }
}

public struct NewsAccuracyRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String, symbol: String?, headline: String?, direction: String?
    public var priceAtAlert: Double?, price15m: Double?, price60m: Double?, move15mPct: Double?, move60mPct: Double?
    public var outcome15m: NewsOutcome?, outcome60m: NewsOutcome?
    public init(id: String, symbol: String? = nil, headline: String? = nil, direction: String? = nil, priceAtAlert: Double? = nil,
                price15m: Double? = nil, price60m: Double? = nil, move15mPct: Double? = nil, move60mPct: Double? = nil,
                outcome15m: NewsOutcome? = nil, outcome60m: NewsOutcome? = nil) {
        self.id = id; self.symbol = symbol; self.headline = headline; self.direction = direction; self.priceAtAlert = priceAtAlert
        self.price15m = price15m; self.price60m = price60m; self.move15mPct = move15mPct; self.move60mPct = move60mPct
        self.outcome15m = outcome15m; self.outcome60m = outcome60m
    }
    /// Best available outcome (60m wins over 15m) for badges.
    public var bestOutcome: NewsOutcome { outcome60m.flatMap { $0 == .pending ? nil : $0 } ?? outcome15m ?? .pending }
    public var bestMovePct: Double? { move60mPct ?? move15mPct }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func o(_ n: String...) -> NewsOutcome? { c.flexString(n[0], n[1]).flatMap { NewsOutcome(rawValue: $0.lowercased()) } }
        self.init(id: c.flexString("id", "catalyst_id") ?? UUID().uuidString, symbol: c.flexString("symbol"),
                  headline: c.flexString("headline", "title"), direction: c.flexString("direction", "predicted_direction"),
                  priceAtAlert: c.flexDouble("price_at_alert", "priceAtAlert"), price15m: c.flexDouble("price_15m", "price15m"),
                  price60m: c.flexDouble("price_60m", "price60m"), move15mPct: c.flexDouble("move_15m_pct", "move15mPct"),
                  move60mPct: c.flexDouble("move_60m_pct", "move60mPct"), outcome15m: o("outcome_15m", "outcome15m"),
                  outcome60m: o("outcome_60m", "outcome60m"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encodeIfPresent(symbol, forKey: FlexKey("symbol"))
        try c.encodeIfPresent(headline, forKey: FlexKey("headline")); try c.encodeIfPresent(direction, forKey: FlexKey("direction"))
        try c.encodeIfPresent(priceAtAlert, forKey: FlexKey("price_at_alert"))
        try c.encodeIfPresent(move15mPct, forKey: FlexKey("move_15m_pct")); try c.encodeIfPresent(move60mPct, forKey: FlexKey("move_60m_pct"))
        try c.encodeIfPresent(outcome15m, forKey: FlexKey("outcome_15m")); try c.encodeIfPresent(outcome60m, forKey: FlexKey("outcome_60m"))
    }
}

public struct NewsAccuracyResponse: Codable, Sendable, Equatable {
    public var summary: NewsAccuracySummary, pending: [NewsAccuracyRecord], recent: [NewsAccuracyRecord]
    public init(summary: NewsAccuracySummary = .empty, pending: [NewsAccuracyRecord] = [], recent: [NewsAccuracyRecord] = []) {
        self.summary = summary; self.pending = pending; self.recent = recent
    }
    public static let empty = NewsAccuracyResponse()
    public func record(for headlineID: String) -> NewsAccuracyRecord? { (recent + pending).first { $0.id == headlineID } }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(summary: c.flexObject(NewsAccuracySummary.self, "summary", "accuracy_summary") ?? .empty,
                  pending: c.flexArray(NewsAccuracyRecord.self, "pending") ?? [],
                  recent: c.flexArray(NewsAccuracyRecord.self, "recent") ?? [])
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(summary, forKey: FlexKey("summary")); try c.encode(pending, forKey: FlexKey("pending"))
        try c.encode(recent, forKey: FlexKey("recent"))
    }
}

// MARK: Quick feedback notes

public enum FeedbackTargetType: String, Codable, Sendable { case trade, decision, brief }

public enum FeedbackReaction: String, Codable, Sendable, CaseIterable {
    case good, bad, lucky, early, late, rule
    public var emojiFreeLabel: String {
        switch self { case .good: return "Good call"; case .bad: return "Bad call"; case .lucky: return "Lucky"
        case .early: return "Too early"; case .late: return "Too late"; case .rule: return "Rule break" }
    }
}

public struct TradeFeedbackItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String, targetType: FeedbackTargetType, targetID: String
    public var symbol: String?, reaction: String?, note: String
    public var unread: Bool, readAt: Date?, createdAt: Date?
    public init(id: String, targetType: FeedbackTargetType, targetID: String, symbol: String? = nil, reaction: String? = nil,
                note: String, unread: Bool = true, readAt: Date? = nil, createdAt: Date? = nil) {
        self.id = id; self.targetType = targetType; self.targetID = targetID; self.symbol = symbol; self.reaction = reaction
        self.note = note; self.unread = unread; self.readAt = readAt; self.createdAt = createdAt
    }
    public var reactionValue: FeedbackReaction? { reaction.flatMap(FeedbackReaction.init(rawValue:)) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(id: c.flexString("id") ?? UUID().uuidString,
                  targetType: c.flexString("target_type", "targetType").flatMap(FeedbackTargetType.init(rawValue:)) ?? .trade,
                  targetID: c.flexString("target_id", "targetId") ?? "", symbol: c.flexString("symbol"), reaction: c.flexString("reaction"),
                  note: c.flexString("note") ?? "", unread: c.flexBool("unread") ?? true, readAt: c.flexDate("read_at", "readAt"),
                  createdAt: c.flexDate("created_at", "createdAt"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(targetType, forKey: FlexKey("target_type"))
        try c.encode(targetID, forKey: FlexKey("target_id")); try c.encodeIfPresent(symbol, forKey: FlexKey("symbol"))
        try c.encodeIfPresent(reaction, forKey: FlexKey("reaction")); try c.encode(note, forKey: FlexKey("note"))
        try c.encode(unread, forKey: FlexKey("unread"))
    }
}

public struct FeedbackListResponse: Codable, Sendable, Equatable {
    public var feedback: [TradeFeedbackItem], unreadCount: Int
    public init(feedback: [TradeFeedbackItem] = [], unreadCount: Int = 0) { self.feedback = feedback; self.unreadCount = unreadCount }
    public static let empty = FeedbackListResponse()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let items = c.flexArray(TradeFeedbackItem.self, "feedback", "items") ?? []
        self.init(feedback: items, unreadCount: c.flexInt("unread_count", "unreadCount") ?? items.filter(\.unread).count)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(feedback, forKey: FlexKey("feedback")); try c.encode(unreadCount, forKey: FlexKey("unread_count"))
    }
}

public struct FeedbackSubmitRequest: Codable, Sendable, Equatable {
    public var targetType: FeedbackTargetType, targetID: String, symbol: String?, reaction: String?, note: String
    enum CodingKeys: String, CodingKey { case targetType = "target_type", targetID = "target_id", symbol, reaction, note }
}

struct FeedbackMutationResponse: Decodable {
    var ok: Bool, item: TradeFeedbackItem?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        ok = c.flexBool("ok") ?? false; item = c.flexObject(TradeFeedbackItem.self, "item", "feedback")
    }
}

// MARK: Live options chain

public struct OptionChainContract: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var contractSymbol: String, strike: Double, kind: String, expiry: String
    public var bid, ask, last, mid, spread, spreadPct, iv, delta, volume, openInterest: Double?
    public var inTheMoney: Bool
    public var id: String { contractSymbol }
    public var isCall: Bool { kind == "call" }
    public init(contractSymbol: String, strike: Double, kind: String, expiry: String, bid: Double? = nil, ask: Double? = nil,
                last: Double? = nil, mid: Double? = nil, spread: Double? = nil, spreadPct: Double? = nil, iv: Double? = nil,
                delta: Double? = nil, volume: Double? = nil, openInterest: Double? = nil, inTheMoney: Bool = false) {
        self.contractSymbol = contractSymbol; self.strike = strike; self.kind = kind; self.expiry = expiry; self.bid = bid
        self.ask = ask; self.last = last; self.mid = mid; self.spread = spread; self.spreadPct = spreadPct; self.iv = iv
        self.delta = delta; self.volume = volume; self.openInterest = openInterest; self.inTheMoney = inTheMoney
    }
    public var midOrDerived: Double? { mid ?? ((bid != nil && ask != nil) ? (bid! + ask!) / 2 : last) }
    /// A leg for the payoff visualizer at the mid price.
    public func leg(side: String, qty: Double = 1) -> OptionLeg {
        OptionLeg(optionSymbol: contractSymbol, strike: strike, expiry: expiry, optionType: kind, side: side, qty: qty,
                  entryPrice: midOrDerived, markPrice: midOrDerived, iv: iv)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let strike = c.flexDouble("strike") ?? 0
        let kind = (c.flexString("kind", "type", "option_type", "right") ?? "call").lowercased()
        let expiry = c.flexString("expiry", "expiration", "exp") ?? ""
        self.init(contractSymbol: c.flexString("contract_symbol", "contractSymbol", "symbol") ?? "\(expiry)-\(kind)-\(strike)",
                  strike: strike, kind: kind, expiry: expiry, bid: c.flexDouble("bid"), ask: c.flexDouble("ask"), last: c.flexDouble("last"),
                  mid: c.flexDouble("mid"), spread: c.flexDouble("spread"), spreadPct: c.flexDouble("spread_pct", "spreadPct"),
                  iv: OptionIV.normalize(c.flexDouble("iv", "implied_volatility")), delta: c.flexDouble("delta"),
                  volume: c.flexDouble("volume"), openInterest: c.flexDouble("open_interest", "openInterest"),
                  inTheMoney: c.flexBool("in_the_money", "inTheMoney") ?? false)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(contractSymbol, forKey: FlexKey("contract_symbol")); try c.encode(strike, forKey: FlexKey("strike"))
        try c.encode(kind, forKey: FlexKey("kind")); try c.encode(expiry, forKey: FlexKey("expiry"))
        try c.encodeIfPresent(bid, forKey: FlexKey("bid")); try c.encodeIfPresent(ask, forKey: FlexKey("ask"))
        try c.encodeIfPresent(mid, forKey: FlexKey("mid")); try c.encodeIfPresent(iv, forKey: FlexKey("iv"))
        try c.encodeIfPresent(delta, forKey: FlexKey("delta")); try c.encode(inTheMoney, forKey: FlexKey("in_the_money"))
    }
}

public struct OptionsChainResponse: Codable, Sendable, Equatable {
    public var symbol: String, underlyingPrice: Double?, expiry: String?, expirations: [String]
    public var calls: [OptionChainContract], puts: [OptionChainContract], source: String, updatedAt: Date?
    public init(symbol: String, underlyingPrice: Double? = nil, expiry: String? = nil, expirations: [String] = [],
                calls: [OptionChainContract] = [], puts: [OptionChainContract] = [], source: String = "", updatedAt: Date? = nil) {
        self.symbol = symbol; self.underlyingPrice = underlyingPrice; self.expiry = expiry; self.expirations = expirations
        self.calls = calls; self.puts = puts; self.source = source; self.updatedAt = updatedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(symbol: c.flexString("symbol") ?? "", underlyingPrice: c.flexDouble("underlying_price", "underlyingPrice"),
                  expiry: c.flexString("expiry"), expirations: c.flexStrings("expirations") ?? [],
                  calls: c.flexArray(OptionChainContract.self, "calls") ?? [], puts: c.flexArray(OptionChainContract.self, "puts") ?? [],
                  source: c.flexString("source") ?? "", updatedAt: c.flexDate("updated_at", "updatedAt"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(symbol, forKey: FlexKey("symbol")); try c.encodeIfPresent(underlyingPrice, forKey: FlexKey("underlying_price"))
        try c.encodeIfPresent(expiry, forKey: FlexKey("expiry")); try c.encode(expirations, forKey: FlexKey("expirations"))
        try c.encode(calls, forKey: FlexKey("calls")); try c.encode(puts, forKey: FlexKey("puts")); try c.encode(source, forKey: FlexKey("source"))
    }
}

// MARK: Live Activity preference + 3:20 PM ET closeout

public enum LiveActivityPreference {
    public static let key = "alena.liveActivityEnabled"
    /// Strictly OFF unless the user turned it on.
    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: key) as? Bool ?? false }

    /// Keep today's deadline even when overdue. On a holiday show the next session.
    public static func closeoutTarget(after now: Date = Date()) -> Date {
        let session = ExchangeSession(now)
        return session.isTradingDay ? session.deadline : ExchangeSession(CloseoutClock.nextOpen(after: now)).deadline
    }
}

extension OptionStrategyView {
    /// Chain-sandbox legs packaged for `OptionsPayoffView` (net premium from leg mids; debit > 0, credit < 0).
    public static func sandbox(underlying: String, legs: [OptionLeg]) -> OptionStrategyView {
        let net = legs.reduce(0.0) { $0 + ($1.isBuy ? 1 : -1) * $1.qty * ($1.entryPrice ?? 0) }
        let name: String = legs.count == 1 ? OptionStrategyView.defaultName(OptionDetails(legs: legs))
            : (legs.count == 2 && legs[0].optionType == legs[1].optionType ? "\(legs[0].isCall ? "Call" : "Put") vertical" : "\(legs.count)-leg sandbox")
        return OptionStrategyView(id: "sandbox-\(underlying)-\(legs.map(\.summary).joined(separator: "|"))", underlying: underlying.uppercased(),
                                  strategyName: name, legs: legs, quantity: 1, netDebitCredit: abs(net), netType: net < 0 ? "credit" : "debit",
                                  dte: nil, targetPrice: nil, stopLoss: nil, livePnL: nil, isMultiLeg: legs.count > 1, iv: nil)
    }
}

extension TradeReplayMarker {
    /// Replay markers for every trade on `symbol` (entry + exit; open trades only show entry).
    public static func markers(for trades: [PortfolioTrade], symbol: String) -> [TradeReplayMarker] {
        trades.filter { $0.symbol.uppercased() == symbol.uppercased() }.flatMap { t in
            markers(entryAt: t.openedAt, entryPrice: t.entryPrice, exitAt: t.closedAt, exitPrice: t.exitPrice, pnl: t.pnl)
                .map { m in var m = m; m.id = "\(t.id)-\(m.id)"; return m }
        }.sorted { $0.timestamp < $1.timestamp }
    }
}

extension TradeReplayMarker {
    /// Replay markers for a calendar day, from real fill timestamps only. A missing time is anchored at the 4:00 PM ET
    /// close of that day and labelled "(time unavailable)" so it is never mistaken for a fill time.
    public static func markers(for day: PortfolioCalendarDay) -> [TradeReplayMarker] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let parts = day.date.split(separator: "-").compactMap { Int($0) }
        let close = parts.count == 3 ? cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 16)) : nil
        return day.trades.flatMap { t -> [TradeReplayMarker] in
            markers(entryAt: t.openedAt ?? close, entryPrice: t.entry, exitAt: t.closedAt ?? close, exitPrice: t.exit, pnl: t.pnl)
                .map { m in
                    var m = m
                    let estimated = (m.kind == .entry ? t.openedAt : t.closedAt) == nil
                    m.id = "\(t.id)-\(m.kind.rawValue)"
                    m.label = "\(t.symbol) \(m.label)" + (estimated ? " (time unavailable)" : "")
                    return m
                }
        }.sorted { $0.timestamp < $1.timestamp }
    }
}

extension MissionControlStore {
    /// Confluence for a symbol from Focus levels, 1D bars, market RVOL and VIX.
    public func confluence(for symbol: String, focus: FocusItem? = nil) -> ConfluenceResult {
        let sym = symbol.uppercased()
        let m = snapshot.indicators.first { $0.symbol == sym }
        let bars = bars(for: sym, range: .oneDay)?.bars ?? []
        let vix = livePrice("VIX")
        if let focus { return ConfluenceEngine.compute(focus: focus, bars: bars, rvol: m?.rvolValue ?? self.bars(for: sym, range: .oneDay)?.stats.rvol, vix: vix) }
        let last = bars.last
        return ConfluenceEngine.compute(ConfluenceInput(price: m?.price ?? last?.close, vwap: m?.vwapValue ?? last?.vwap, orbHigh: m?.orbHighValue,
                                                        orbLow: m?.orbLowValue, ema9: m?.ema9Value ?? last?.ema9, ema20: m?.ema20Value ?? last?.ema20,
                                                        rvol: m?.rvolValue ?? self.bars(for: sym, range: .oneDay)?.stats.rvol, vix: vix))
    }
}

// MARK: Live Activity plan (platform-neutral)

/// Platform-neutral decision logic for the optional Live Activity, testable on Linux.
public enum LiveActivityPlan: Equatable, Sendable {
    case endAll
    case startOrUpdate(symbol: String, unrealizedPnL: Double, pnlPct: Double)
    case none

    /// OFF ⇒ always end everything. ON with an open position ⇒ start/update. ON with nothing open ⇒ end.
    public static func decide(enabled: Bool, position: PositionMonitor?) -> LiveActivityPlan {
        guard enabled else { return .endAll }
        guard let p = position, let pnl = p.reportedPnL, pnl.isFinite else { return .endAll }
        let mult = p.isOption ? 100.0 : 1.0
        let basis = abs((p.netDebitCredit ?? p.entry) * p.quantity * mult)
        guard basis > 0, basis.isFinite else { return .endAll }
        return .startOrUpdate(symbol: p.symbol, unrealizedPnL: pnl, pnlPct: pnl / basis * 100)
    }
}


/// Also serves as the SwiftUI task identity. Another position's offsetting P&L
/// cannot hide a change to the one displayed on the Lock Screen.
public struct LiveActivityUpdate: Equatable, Sendable {
    public let id: String
    public let plan: LiveActivityPlan
    public let observedAt: Date
    public let deadline: Date?
    public let staleAt: Date

    public init?(enabled: Bool, position: PositionMonitor?, now: Date) {
        guard enabled, let position, let stamp = position.markAt, stamp <= now,
              now.timeIntervalSince(stamp) < 900 else { return nil }
        let plan = LiveActivityPlan.decide(enabled: true, position: position)
        guard case .startOrUpdate = plan else { return nil }
        self.plan = plan
        id = position.id
        observedAt = stamp
        let session = ExchangeSession(now)
        let today = position.strategy(at: now)?.dte == 0
        deadline = today && session.isTradingDay && now >= session.open && now < session.close ? session.deadline : nil
        let expiry = stamp.addingTimeInterval(900)
        staleAt = deadline == nil ? expiry : min(expiry, session.close)
    }
}
