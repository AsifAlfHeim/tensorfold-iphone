import Foundation

// MARK: - Round 4 contracts
// GET /api/portfolio/calendar?month=, GET /api/calendar?days=&type=, GET|POST /api/market/internals,
// GET|POST|PATCH|DELETE /api/price-alerts. All decoders are lenient (snake_case + camelCase, missing → defaults).

// MARK: Portfolio P&L calendar

public struct PortfolioCalendarSummary: Codable, Sendable, Equatable {
    public var netPnL: Double, netPnLPct: Double
    public var tradingDays: Int, greenDays: Int, redDays: Int, flatDays: Int
    public var totalTrades: Int, wins: Int, losses: Int, winRate: Double

    public init(netPnL: Double = 0, netPnLPct: Double = 0, tradingDays: Int = 0, greenDays: Int = 0, redDays: Int = 0,
                flatDays: Int = 0, totalTrades: Int = 0, wins: Int = 0, losses: Int = 0, winRate: Double = 0) {
        self.netPnL = netPnL; self.netPnLPct = netPnLPct; self.tradingDays = tradingDays; self.greenDays = greenDays
        self.redDays = redDays; self.flatDays = flatDays; self.totalTrades = totalTrades; self.wins = wins
        self.losses = losses; self.winRate = winRate
    }
    public static let empty = PortfolioCalendarSummary()

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(netPnL: c.flexDouble("net_pnl", "netPnl", "netPnL") ?? 0, netPnLPct: c.flexDouble("net_pnl_pct", "netPnlPct") ?? 0,
                  tradingDays: c.flexInt("trading_days", "tradingDays") ?? 0, greenDays: c.flexInt("green_days", "greenDays") ?? 0,
                  redDays: c.flexInt("red_days", "redDays") ?? 0, flatDays: c.flexInt("flat_days", "flatDays") ?? 0,
                  totalTrades: c.flexInt("total_trades", "totalTrades") ?? 0, wins: c.flexInt("wins") ?? 0,
                  losses: c.flexInt("losses") ?? 0, winRate: c.flexDouble("win_rate", "winRate") ?? 0)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(netPnL, forKey: FlexKey("net_pnl")); try c.encode(netPnLPct, forKey: FlexKey("net_pnl_pct"))
        try c.encode(tradingDays, forKey: FlexKey("trading_days")); try c.encode(greenDays, forKey: FlexKey("green_days"))
        try c.encode(redDays, forKey: FlexKey("red_days")); try c.encode(flatDays, forKey: FlexKey("flat_days"))
        try c.encode(totalTrades, forKey: FlexKey("total_trades")); try c.encode(wins, forKey: FlexKey("wins"))
        try c.encode(losses, forKey: FlexKey("losses")); try c.encode(winRate, forKey: FlexKey("win_rate"))
    }
}

/// A trade row inside a calendar day (server sends `any`; we keep the common fields).
public struct CalendarTrade: Codable, Sendable, Equatable, Identifiable {
    public var id: String, symbol: String, side: String?, quantity: Double?, entry: Double?, exit: Double?, pnl: Double?
    public var strategy: String?, closedAt: Date?
    public var openedAt: Date? = nil
    public init(id: String, symbol: String, side: String? = nil, quantity: Double? = nil, entry: Double? = nil, exit: Double? = nil,
                pnl: Double? = nil, strategy: String? = nil, closedAt: Date? = nil) {
        self.id = id; self.symbol = symbol; self.side = side; self.quantity = quantity; self.entry = entry; self.exit = exit
        self.pnl = pnl; self.strategy = strategy; self.closedAt = closedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let sym = c.flexString("symbol", "underlying") ?? "—"
        self.init(id: c.flexString("id", "trade_id") ?? "\(sym)-\(c.flexString("closed_at", "exit_time") ?? UUID().uuidString)",
                  symbol: sym, side: c.flexString("side")?.lowercased(), quantity: c.flexDouble("quantity", "qty"),
                  entry: c.flexDouble("entry", "entry_price", "avg_entry"), exit: c.flexDouble("exit", "exit_price"),
                  pnl: c.flexDouble("pnl", "realized_pnl"), strategy: c.flexString("strategy", "strategy_name"),
                  closedAt: c.flexDate("closed_at", "closedAt", "exit_time"))
        openedAt = c.flexDate("opened_at", "openedAt", "entry_time")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encodeIfPresent(side, forKey: FlexKey("side")); try c.encodeIfPresent(quantity, forKey: FlexKey("quantity"))
        try c.encodeIfPresent(entry, forKey: FlexKey("entry")); try c.encodeIfPresent(exit, forKey: FlexKey("exit"))
        try c.encodeIfPresent(pnl, forKey: FlexKey("pnl")); try c.encodeIfPresent(strategy, forKey: FlexKey("strategy"))
        try c.encodeIfPresent(openedAt, forKey: FlexKey("opened_at")); try c.encodeIfPresent(closedAt, forKey: FlexKey("closed_at"))
    }
}

/// A Thought-Process decision row inside a calendar day.
public struct CalendarDecision: Codable, Sendable, Equatable, Identifiable {
    public var id: String, symbol: String?, action: String?, reasoning: String?, confidence: Double?, createdAt: Date?
    public init(id: String, symbol: String? = nil, action: String? = nil, reasoning: String? = nil, confidence: Double? = nil, createdAt: Date? = nil) {
        self.id = id; self.symbol = symbol; self.action = action; self.reasoning = reasoning; self.confidence = confidence; self.createdAt = createdAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(id: c.flexString("id") ?? UUID().uuidString, symbol: c.flexString("symbol"), action: c.flexString("action", "decision"),
                  reasoning: c.flexString("reasoning", "thought_process", "rationale", "summary"),
                  confidence: c.flexDouble("confidence"), createdAt: c.flexDate("created_at", "createdAt", "timestamp"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encodeIfPresent(symbol, forKey: FlexKey("symbol"))
        try c.encodeIfPresent(action, forKey: FlexKey("action")); try c.encodeIfPresent(reasoning, forKey: FlexKey("reasoning"))
        try c.encodeIfPresent(confidence, forKey: FlexKey("confidence"))
    }
}

public struct PortfolioCalendarDay: Codable, Sendable, Equatable, Identifiable {
    public var date: String
    public var realizedPnL: Double, realizedPnLPct: Double
    public var tradeCount: Int, wins: Int, losses: Int, decisionsCount: Int
    public var hasPostCloseBrief: Bool
    public var trades: [CalendarTrade], decisions: [CalendarDecision]
    public var postCloseBrief: DailyBrief?
    public var id: String { date }
    /// Day of month parsed from YYYY-MM-DD.
    public var dayOfMonth: Int? { date.split(separator: "-").last.flatMap { Int($0) } }
    public var isGreen: Bool { realizedPnL > 0.004 }
    public var isRed: Bool { realizedPnL < -0.004 }

    public init(date: String, realizedPnL: Double = 0, realizedPnLPct: Double = 0, tradeCount: Int = 0, wins: Int = 0, losses: Int = 0,
                decisionsCount: Int = 0, hasPostCloseBrief: Bool = false, trades: [CalendarTrade] = [], decisions: [CalendarDecision] = [],
                postCloseBrief: DailyBrief? = nil) {
        self.date = date; self.realizedPnL = realizedPnL; self.realizedPnLPct = realizedPnLPct; self.tradeCount = tradeCount
        self.wins = wins; self.losses = losses; self.decisionsCount = decisionsCount; self.hasPostCloseBrief = hasPostCloseBrief
        self.trades = trades; self.decisions = decisions; self.postCloseBrief = postCloseBrief
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let d = c.flexString("date") else { throw c.missing("date", String.self) }
        let trades = c.lossyArray(CalendarTrade.self, "trades"), decisions = c.lossyArray(CalendarDecision.self, "decisions")
        let brief = c.flexObject(DailyBrief.self, "post_close_brief", "postCloseBrief")
        self.init(date: d, realizedPnL: c.flexDouble("realized_pnl", "realizedPnl", "pnl") ?? 0,
                  realizedPnLPct: c.flexDouble("realized_pnl_pct", "realizedPnlPct") ?? 0,
                  tradeCount: c.flexInt("trade_count", "tradeCount") ?? trades.count, wins: c.flexInt("wins") ?? 0,
                  losses: c.flexInt("losses") ?? 0, decisionsCount: c.flexInt("decisions_count", "decisionsCount") ?? decisions.count,
                  hasPostCloseBrief: c.flexBool("has_post_close_brief", "hasPostCloseBrief") ?? (brief != nil),
                  trades: trades, decisions: decisions, postCloseBrief: brief)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(date, forKey: FlexKey("date")); try c.encode(realizedPnL, forKey: FlexKey("realized_pnl"))
        try c.encode(realizedPnLPct, forKey: FlexKey("realized_pnl_pct")); try c.encode(tradeCount, forKey: FlexKey("trade_count"))
        try c.encode(wins, forKey: FlexKey("wins")); try c.encode(losses, forKey: FlexKey("losses"))
        try c.encode(decisionsCount, forKey: FlexKey("decisions_count")); try c.encode(hasPostCloseBrief, forKey: FlexKey("has_post_close_brief"))
        try c.encode(trades, forKey: FlexKey("trades")); try c.encode(decisions, forKey: FlexKey("decisions"))
    }
}

public struct PortfolioCalendarResponse: Codable, Sendable, Equatable {
    public var month: String
    public var summary: PortfolioCalendarSummary
    public var days: [PortfolioCalendarDay]
    public init(month: String, summary: PortfolioCalendarSummary = .empty, days: [PortfolioCalendarDay] = []) {
        self.month = month; self.summary = summary; self.days = days
    }
    public static let empty = PortfolioCalendarResponse(month: "")
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(month: c.flexString("month") ?? "", summary: c.flexObject(PortfolioCalendarSummary.self, "summary") ?? .empty,
                  days: c.lossyArray(PortfolioCalendarDay.self, "days"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(month, forKey: FlexKey("month")); try c.encode(summary, forKey: FlexKey("summary")); try c.encode(days, forKey: FlexKey("days"))
    }
    public func day(_ date: String) -> PortfolioCalendarDay? { days.first { $0.date == date } }
}

/// Month math for the heatmap grid (ET, Sunday-first).
public enum CalendarMonth {
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    public static func string(_ date: Date) -> String {
        let d = cal.dateComponents([.year, .month], from: date); return String(format: "%04d-%02d", d.year ?? 2000, d.month ?? 1)
    }
    static func parse(_ m: String) -> (Int, Int)? {
        let p = m.split(separator: "-").compactMap { Int($0) }
        guard p.count >= 2, (1...12).contains(p[1]) else { return nil }
        return (p[0], p[1])
    }
    public static func shift(_ m: String, by n: Int) -> String {
        guard let (y, mo) = parse(m) else { return m }
        let t = y * 12 + (mo - 1) + n
        return String(format: "%04d-%02d", t / 12, t % 12 + 1)
    }
    public static func daysIn(_ m: String) -> Int {
        guard let (y, mo) = parse(m), let d = cal.date(from: DateComponents(year: y, month: mo, day: 1)),
              let r = cal.range(of: .day, in: .month, for: d) else { return 30 }
        return r.count
    }
    /// 0 = Sunday.
    public static func firstWeekday(_ m: String) -> Int {
        guard let (y, mo) = parse(m), let d = cal.date(from: DateComponents(year: y, month: mo, day: 1)) else { return 0 }
        return cal.component(.weekday, from: d) - 1
    }
    /// Leading nils pad to the first weekday; trailing nils complete the last week.
    public static func grid(_ m: String) -> [String?] {
        var out: [String?] = Array(repeating: nil, count: firstWeekday(m))
        for d in 1...daysIn(m) { out.append(String(format: "%@-%02d", m, d)) }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }
    public static func title(_ m: String) -> String {
        guard let (y, mo) = parse(m) else { return m }
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return "\(names[mo - 1]) \(y)"
    }
}

// MARK: Catalyst calendar

public enum CatalystCategory: String, Codable, Sendable, CaseIterable { case macro, earnings }
public enum CatalystFilter: String, Sendable, CaseIterable, Identifiable {
    case all, macro, earnings
    public var id: String { rawValue }
    public var label: String { self == .all ? "All" : (self == .macro ? "Macro" : "Earnings") }
}

public struct CatalystEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: String, date: String, timeET: String?, title: String
    public var category: CatalystCategory
    public var impact: String
    public var symbol: String?
    public var daysUntil: Int
    public var highVolatilityExpected: Bool
    public var description: String?
    public var isHighImpact: Bool { impact == "high" }
    public var countdownLabel: String { daysUntil <= 0 ? "Today" : (daysUntil == 1 ? "Tomorrow" : "in \(daysUntil)d") }

    public init(id: String, date: String, timeET: String? = nil, title: String, category: CatalystCategory, impact: String = "medium",
                symbol: String? = nil, daysUntil: Int, highVolatilityExpected: Bool = false, description: String? = nil) {
        self.id = id; self.date = date; self.timeET = timeET; self.title = title; self.category = category; self.impact = impact
        self.symbol = symbol; self.daysUntil = daysUntil; self.highVolatilityExpected = highVolatilityExpected; self.description = description
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let t = c.flexString("title") else { throw c.missing("title", String.self) }
        let d = c.flexString("date") ?? ""
        self.init(id: c.flexString("id") ?? "\(d)-\(t)", date: d, timeET: c.flexString("time_et", "timeEt"), title: t,
                  category: CatalystCategory(rawValue: (c.flexString("category") ?? "macro").lowercased()) ?? .macro,
                  impact: (c.flexString("impact") ?? "medium").lowercased(), symbol: c.flexString("symbol"),
                  daysUntil: c.flexInt("days_until", "daysUntil") ?? 0,
                  highVolatilityExpected: c.flexBool("high_volatility_expected", "highVolatilityExpected") ?? false,
                  description: c.flexString("description"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(date, forKey: FlexKey("date"))
        try c.encodeIfPresent(timeET, forKey: FlexKey("time_et")); try c.encode(title, forKey: FlexKey("title"))
        try c.encode(category.rawValue, forKey: FlexKey("category")); try c.encode(impact, forKey: FlexKey("impact"))
        try c.encodeIfPresent(symbol, forKey: FlexKey("symbol")); try c.encode(daysUntil, forKey: FlexKey("days_until"))
        try c.encode(highVolatilityExpected, forKey: FlexKey("high_volatility_expected"))
        try c.encodeIfPresent(description, forKey: FlexKey("description"))
    }
}

public struct CatalystCalendarResponse: Codable, Sendable, Equatable {
    public var generatedAt: String?, daysAhead: Int, events: [CatalystEvent]
    public init(generatedAt: String? = nil, daysAhead: Int = 30, events: [CatalystEvent] = []) {
        self.generatedAt = generatedAt; self.daysAhead = daysAhead; self.events = events
    }
    public static let empty = CatalystCalendarResponse()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(generatedAt: c.flexString("generated_at", "generatedAt"), daysAhead: c.flexInt("days_ahead", "daysAhead") ?? 30,
                  events: c.lossyArray(CatalystEvent.self, "events"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encodeIfPresent(generatedAt, forKey: FlexKey("generated_at")); try c.encode(daysAhead, forKey: FlexKey("days_ahead"))
        try c.encode(events, forKey: FlexKey("events"))
    }
    public func filtered(_ f: CatalystFilter) -> [CatalystEvent] {
        let e = events.sorted { ($0.daysUntil, $0.date, $0.timeET ?? "") < ($1.daysUntil, $1.date, $1.timeET ?? "") }
        switch f { case .all: return e; case .macro: return e.filter { $0.category == .macro }; case .earnings: return e.filter { $0.category == .earnings } }
    }
}

// MARK: Market internals

public enum InternalsRegime: String, Codable, Sendable, CaseIterable {
    case riskOn = "Risk-On", mixed = "Mixed", riskOff = "Risk-Off"
}

public struct MarketInternalItem: Codable, Sendable, Equatable, Identifiable {
    public var symbol: String, label: String, group: String
    public var price: Double?, change: Double?, changePct: Double?, updatedAt: String?
    public var id: String { symbol }
    public init(symbol: String, label: String, group: String, price: Double? = nil, change: Double? = nil, changePct: Double? = nil, updatedAt: String? = nil) {
        self.symbol = symbol; self.label = label; self.group = group; self.price = price; self.change = change
        self.changePct = changePct; self.updatedAt = updatedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let s = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        self.init(symbol: s, label: c.flexString("label") ?? s, group: (c.flexString("group") ?? "macro").lowercased(),
                  price: c.flexDouble("price"), change: c.flexDouble("change"), changePct: c.flexDouble("change_pct", "changePct"),
                  updatedAt: c.flexString("updated_at", "updatedAt"))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(symbol, forKey: FlexKey("symbol")); try c.encode(label, forKey: FlexKey("label")); try c.encode(group, forKey: FlexKey("group"))
        try c.encodeIfPresent(price, forKey: FlexKey("price")); try c.encodeIfPresent(change, forKey: FlexKey("change"))
        try c.encodeIfPresent(changePct, forKey: FlexKey("change_pct")); try c.encodeIfPresent(updatedAt, forKey: FlexKey("updated_at"))
    }
    /// For VIX, 10Y and DXY a rise is risk-off (bearish tint); sectors are bullish when up.
    public var isInverse: Bool { group == "macro" }
    public var isFavorable: Bool? {
        guard let p = changePct, abs(p) > 0.0001 else { return nil }
        return isInverse ? p < 0 : p > 0
    }
}

public struct MarketInternalsResponse: Codable, Sendable, Equatable {
    public static let symbolOrder = ["^VIX", "^TNX", "DX-Y.NYB", "XLK", "SMH", "XLF", "XLE"]
    public var updatedAt: String?, regime: InternalsRegime, source: String, items: [MarketInternalItem]
    public init(updatedAt: String? = nil, regime: InternalsRegime = .mixed, source: String = "cache", items: [MarketInternalItem] = []) {
        self.updatedAt = updatedAt; self.regime = regime; self.source = source; self.items = items
    }
    public static let empty = MarketInternalsResponse()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let items = c.lossyArray(MarketInternalItem.self, "items")
        self.init(updatedAt: c.flexString("updated_at", "updatedAt"),
                  regime: c.flexString("regime").flatMap(InternalsRegime.init(rawValue:)) ?? .mixed,
                  source: c.flexString("source") ?? "cache", items: Self.ordered(items))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encodeIfPresent(updatedAt, forKey: FlexKey("updated_at")); try c.encode(regime.rawValue, forKey: FlexKey("regime"))
        try c.encode(source, forKey: FlexKey("source")); try c.encode(items, forKey: FlexKey("items"))
    }
    /// Contract order first, unknown symbols after.
    public static func ordered(_ items: [MarketInternalItem]) -> [MarketInternalItem] {
        items.sorted { (symbolOrder.firstIndex(of: $0.symbol) ?? 99) < (symbolOrder.firstIndex(of: $1.symbol) ?? 99) }
    }
}

// MARK: Price alerts

public enum PriceAlertDirection: String, Codable, Sendable, CaseIterable { case above, below }

public struct PriceAlert: Codable, Sendable, Equatable, Identifiable {
    public var id: String, symbol: String, targetPrice: Double, direction: PriceAlertDirection
    public var label: String?, note: String?, active: Bool, triggeredAt: String?, triggeredPrice: Double?, createdAt: String
    public var isTriggered: Bool { triggeredAt != nil }
    public init(id: String, symbol: String, targetPrice: Double, direction: PriceAlertDirection, label: String? = nil, note: String? = nil,
                active: Bool = true, triggeredAt: String? = nil, triggeredPrice: Double? = nil, createdAt: String = "") {
        self.id = id; self.symbol = symbol; self.targetPrice = targetPrice; self.direction = direction; self.label = label; self.note = note
        self.active = active; self.triggeredAt = triggeredAt; self.triggeredPrice = triggeredPrice; self.createdAt = createdAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let id = c.flexString("id") else { throw c.missing("id", String.self) }
        guard let tp = c.flexDouble("target_price", "targetPrice") else { throw c.missing("target_price", Double.self) }
        self.init(id: id, symbol: (c.flexString("symbol") ?? "").uppercased(), targetPrice: tp,
                  direction: PriceAlertDirection(rawValue: (c.flexString("direction") ?? "above").lowercased()) ?? .above,
                  label: c.flexString("label"), note: c.flexString("note"), active: c.flexBool("active") ?? true,
                  triggeredAt: c.flexString("triggered_at", "triggeredAt"), triggeredPrice: c.flexDouble("triggered_price", "triggeredPrice"),
                  createdAt: c.flexString("created_at", "createdAt") ?? "")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encode(targetPrice, forKey: FlexKey("target_price")); try c.encode(direction.rawValue, forKey: FlexKey("direction"))
        try c.encodeIfPresent(label, forKey: FlexKey("label")); try c.encodeIfPresent(note, forKey: FlexKey("note"))
        try c.encode(active, forKey: FlexKey("active")); try c.encodeIfPresent(triggeredAt, forKey: FlexKey("triggered_at"))
        try c.encodeIfPresent(triggeredPrice, forKey: FlexKey("triggered_price")); try c.encode(createdAt, forKey: FlexKey("created_at"))
    }
    /// Direction implied by where the level sits relative to the current price.
    public static func direction(target: Double, current: Double?) -> PriceAlertDirection {
        guard let current else { return .above }
        return target >= current ? .above : .below
    }
}

public struct PriceAlertsResponse: Codable, Sendable, Equatable {
    public var alerts: [PriceAlert]
    public init(alerts: [PriceAlert] = []) { self.alerts = alerts }
    public static let empty = PriceAlertsResponse()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        alerts = c.lossyArray(PriceAlert.self, "alerts")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self); try c.encode(alerts, forKey: FlexKey("alerts"))
    }
}

public struct CreatePriceAlertRequest: Codable, Sendable, Equatable {
    public var symbol: String, targetPrice: Double, direction: String, label: String?, note: String?
    public init(symbol: String, targetPrice: Double, direction: String, label: String? = nil, note: String? = nil) {
        self.symbol = symbol.uppercased(); self.targetPrice = targetPrice; self.direction = direction; self.label = label; self.note = note
    }
    enum CodingKeys: String, CodingKey { case symbol, targetPrice = "target_price", direction, label, note }
}

/// `{ ok, alert, apns_sent? }` from POST/PATCH.
public struct PriceAlertMutationResponse: Decodable, Sendable, Equatable {
    public var ok: Bool, alert: PriceAlert?, apnsSent: Bool?
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        ok = c.flexBool("ok") ?? true; alert = c.flexObject(PriceAlert.self, "alert"); apnsSent = c.flexBool("apns_sent", "apnsSent")
    }
}

public struct PriceAlertDeleteResponse: Decodable, Sendable, Equatable {
    public var ok: Bool, deleted: String?
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        ok = c.flexBool("ok") ?? true; deleted = c.flexString("deleted")
    }
}
