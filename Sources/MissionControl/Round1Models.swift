import Foundation

// MARK: - Market bars (/api/market/bars)

public enum ChartRange: String, Codable, Sendable, CaseIterable, Identifiable {
    case oneDay = "1d", fiveDay = "5d", oneMonth = "1m"
    public var id: String { rawValue }
    public var label: String { switch self { case .oneDay: return "1D"; case .fiveDay: return "5D"; case .oneMonth: return "1M" } }
    public var timeframe: String { switch self { case .oneDay: return "5m"; case .fiveDay: return "15m"; case .oneMonth: return "1d" } }
}

public struct MarketBar: Codable, Sendable, Equatable, Identifiable {
    public var ts: Date
    public var open, high, low, close: Double
    public var volume: Double
    public var vwap, ema9, ema20, rsi14: Double?
    /// Round 6: "pre" | "regular" | "post" | "overnight" (nil from older servers; derived from the ET clock).
    public var session: String?
    public var id: Date { ts }
    public init(ts: Date, open: Double, high: Double, low: Double, close: Double, volume: Double = 0,
                vwap: Double? = nil, ema9: Double? = nil, ema20: Double? = nil, rsi14: Double? = nil, session: String? = nil) {
        self.session = session
        self.ts = ts; self.open = open; self.high = high; self.low = low; self.close = close; self.volume = volume
        self.vwap = vwap; self.ema9 = ema9; self.ema20 = ema20; self.rsi14 = rsi14
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let t = c.flexDate("ts", "timestamp", "time") else { throw c.missing("ts", Date.self) }
        guard let cl = c.flexDouble("close", "c") else { throw c.missing("close", Double.self) }
        ts = t; close = cl
        open = c.flexDouble("open", "o") ?? cl; high = c.flexDouble("high", "h") ?? cl; low = c.flexDouble("low", "l") ?? cl
        volume = c.flexDouble("volume", "v") ?? 0
        vwap = c.flexDouble("vwap"); ema9 = c.flexDouble("ema9"); ema20 = c.flexDouble("ema20"); rsi14 = c.flexDouble("rsi14", "rsi")
        session = MarketSession.parse(c.flexString("session", "market_session", "marketSession"))?.rawValue
    }
    public var change: Double { close - open }
}

public struct MarketBarPositionOverlay: Codable, Sendable, Equatable {
    public var entry, target, stop: Double
    public var side: String?
    public var strategyName: String?
    public init(entry: Double, target: Double, stop: Double, side: String? = nil, strategyName: String? = nil) {
        self.entry = entry; self.target = target; self.stop = stop; self.side = side; self.strategyName = strategyName
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let e = c.flexDouble("entry") else { throw c.missing("entry", Double.self) }
        guard let t = c.flexDouble("target"), let s = c.flexDouble("stop") else {
            throw MissionControlError.decoding("Incomplete position overlay")
        }
        entry = e; target = t; stop = s
        side = c.flexString("side"); strategyName = c.flexString("strategy_name", "strategyName")
    }
}

public struct MarketBarOverlays: Codable, Sendable, Equatable {
    public var orbHigh, orbLow: Double?
    public var support: [Double]
    public var resistance: [Double]
    public var position: MarketBarPositionOverlay?
    public init(orbHigh: Double? = nil, orbLow: Double? = nil, support: [Double] = [], resistance: [Double] = [],
                position: MarketBarPositionOverlay? = nil) {
        self.orbHigh = orbHigh; self.orbLow = orbLow; self.support = support; self.resistance = resistance; self.position = position
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        orbHigh = c.flexDouble("orb_high", "orbHigh"); orbLow = c.flexDouble("orb_low", "orbLow")
        support = c.flexArray(Double.self, "support") ?? []; resistance = c.flexArray(Double.self, "resistance") ?? []
        position = c.flexArray(MarketBarPositionOverlay.self, "position")?.first
            ?? (try? c.decodeIfPresent(MarketBarPositionOverlay.self, forKey: FlexKey("position"))) ?? nil
    }
}

public struct MarketBarStats: Codable, Sendable, Equatable {
    public var price, dayChange, dayChangePct, dayHigh, dayLow, rvol, atr, vwap, ema9, ema20, rsi14: Double?
    public init(price: Double? = nil, dayChange: Double? = nil, dayChangePct: Double? = nil, dayHigh: Double? = nil,
                dayLow: Double? = nil, rvol: Double? = nil, atr: Double? = nil, vwap: Double? = nil, ema9: Double? = nil,
                ema20: Double? = nil, rsi14: Double? = nil) {
        self.price = price; self.dayChange = dayChange; self.dayChangePct = dayChangePct; self.dayHigh = dayHigh
        self.dayLow = dayLow; self.rvol = rvol; self.atr = atr; self.vwap = vwap; self.ema9 = ema9; self.ema20 = ema20; self.rsi14 = rsi14
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        price = c.flexDouble("price"); dayChange = c.flexDouble("day_change", "dayChange")
        dayChangePct = c.flexDouble("day_change_pct", "dayChangePct"); dayHigh = c.flexDouble("day_high", "dayHigh")
        dayLow = c.flexDouble("day_low", "dayLow"); rvol = c.flexDouble("rvol"); atr = c.flexDouble("atr")
        vwap = c.flexDouble("vwap"); ema9 = c.flexDouble("ema9"); ema20 = c.flexDouble("ema20"); rsi14 = c.flexDouble("rsi14")
    }
}

public struct MarketBarsResponse: Codable, Sendable, Equatable {
    public var symbol: String
    public var range: ChartRange
    public var timeframe: String
    public var source: String?
    public var overlays: MarketBarOverlays
    public var stats: MarketBarStats
    public var bars: [MarketBar]
    /// Round 6: session at response time and whether extended-hours bars are included.
    public var fallback: String?
    public var note: String?
    public var lastBarAt: Date?
    public var isStale: Bool?
    public var currentSession: String?
    public var extendedHours: Bool?
    public init(symbol: String, range: ChartRange, timeframe: String? = nil, source: String? = nil,
                overlays: MarketBarOverlays = MarketBarOverlays(), stats: MarketBarStats = MarketBarStats(), bars: [MarketBar]) {
        self.symbol = symbol; self.range = range; self.timeframe = timeframe ?? range.timeframe; self.source = source
        self.overlays = overlays; self.stats = stats; self.bars = bars.sorted { $0.ts < $1.ts }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        symbol = (c.flexString("symbol") ?? "SPY").uppercased()
        range = ChartRange(rawValue: (c.flexString("range") ?? "1d").lowercased()) ?? .oneDay
        fallback = c.flexString("fallback")
        note = c.flexString("note")
        lastBarAt = c.flexDate("last_bar_at", "lastBarAt")
        isStale = c.flexBool("is_stale", "isStale")
        timeframe = fallback == "1mo-daily" ? "1d" : (c.flexString("actual_timeframe", "timeframe") ?? range.timeframe)
        source = c.flexString("source")
        overlays = (try? c.decodeIfPresent(MarketBarOverlays.self, forKey: FlexKey("overlays"))).flatMap { $0 } ?? MarketBarOverlays()
        stats = (try? c.decodeIfPresent(MarketBarStats.self, forKey: FlexKey("stats"))).flatMap { $0 } ?? MarketBarStats()
        bars = (c.flexArray(MarketBar.self, "bars") ?? []).sorted { $0.ts < $1.ts }
        currentSession = MarketSession.parse(c.flexString("currentSession", "current_session", "session"))?.rawValue
        if let eh = c.flexNested("extendedHours", "extended_hours") {
            extendedHours = eh.flexBool("enabled", "included", "active") ?? true
            if currentSession == nil { currentSession = MarketSession.parse(eh.flexString("session", "currentSession", "current_session"))?.rawValue }
        } else {
            extendedHours = c.flexBool("extendedHours", "extended_hours", "includeExtended")
        }
    }
    public var loadIssue: String? {
        if timeframe != range.timeframe { return "Requested resolution unavailable (received \(timeframe))." }
        if let note, !note.isEmpty { return note }
        return nil
    }
    public var observedAt: Date? { bars.last?.ts ?? lastBarAt }
    public var rangeChange: Double { guard let f = bars.first, let l = bars.last else { return 0 }; return l.close - f.open }
    /// Bar nearest to a scrubbed date.
    public func bar(nearest date: Date) -> MarketBar? {
        bars.min { abs($0.ts.timeIntervalSince(date)) < abs($1.ts.timeIntervalSince(date)) }
    }
}

// MARK: - Portfolio history (/api/portfolio/history)

public enum EquityRange: String, Codable, Sendable, CaseIterable, Identifiable {
    case oneDay = "1d", oneWeek = "1w", oneMonth = "1m", all = "all"
    public var id: String { rawValue }
    public var label: String { rawValue == "all" ? "ALL" : rawValue.uppercased() }
}

public struct PortfolioHistoryPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var recordedAt: Date
    public var totalEquity: Double
    public var cash, buyingPower, dayPnl, totalPnl: Double
    public init(id: String, recordedAt: Date, totalEquity: Double, cash: Double = 0, buyingPower: Double = 0,
                dayPnl: Double = 0, totalPnl: Double = 0) {
        self.id = id; self.recordedAt = recordedAt; self.totalEquity = totalEquity; self.cash = cash
        self.buyingPower = buyingPower; self.dayPnl = dayPnl; self.totalPnl = totalPnl
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let at = c.flexDate("recorded_at", "recordedAt") else { throw c.missing("recorded_at", Date.self) }
        guard let eq = c.flexDouble("total_equity", "totalEquity") else { throw c.missing("total_equity", Double.self) }
        recordedAt = at; totalEquity = eq
        id = c.flexString("id") ?? String(Int(at.timeIntervalSince1970))
        cash = c.flexDouble("cash") ?? 0; buyingPower = c.flexDouble("buying_power", "buyingPower") ?? 0
        dayPnl = c.flexDouble("day_pnl", "dayPnl") ?? 0; totalPnl = c.flexDouble("total_pnl", "totalPnl") ?? 0
    }
}

public struct PortfolioMilestone: Codable, Sendable, Equatable, Identifiable {
    public var label: String
    public var value: Double
    public var riskLabel: String?
    public var id: Double { value }
    public init(label: String, value: Double, riskLabel: String? = nil) { self.label = label; self.value = value; self.riskLabel = riskLabel }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let v = c.flexDouble("value") else { throw c.missing("value", Double.self) }
        value = v; label = c.flexString("label") ?? "$\(Int(v))"; riskLabel = c.flexString("risk_label", "riskLabel")
    }
    public static let defaults = [
        PortfolioMilestone(label: "$1,000 milestone", value: 1000, riskLabel: "$1K milestone"),
        PortfolioMilestone(label: "$5,000 (preservation tier)", value: 5000, riskLabel: "2-5% preservation"),
    ]
}

public struct PortfolioHistoryResponse: Codable, Sendable, Equatable {
    public var range: EquityRange
    public var accountMask: String?
    public var startEquity, endEquity, totalReturnUSD, totalReturnPct: Double
    public var milestones: [PortfolioMilestone]
    public var points: [PortfolioHistoryPoint]
    /// No samples in the selected window; the one point is the last recorded balance.
    public var staleFallback = false
    public init(range: EquityRange, accountMask: String?, milestones: [PortfolioMilestone] = PortfolioMilestone.defaults,
                points: [PortfolioHistoryPoint]) {
        self.range = range; self.accountMask = accountMask; self.milestones = milestones
        self.points = points.sorted { $0.recordedAt < $1.recordedAt }
        startEquity = self.points.first?.totalEquity ?? 0; endEquity = self.points.last?.totalEquity ?? 0
        totalReturnUSD = endEquity - startEquity; totalReturnPct = startEquity > 0 ? totalReturnUSD / startEquity * 100 : 0
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        range = EquityRange(rawValue: (c.flexString("range") ?? "all").lowercased()) ?? .all
        accountMask = c.flexString("account_mask", "accountMask")
        points = (c.flexArray(PortfolioHistoryPoint.self, "points") ?? []).sorted { $0.recordedAt < $1.recordedAt }
        milestones = c.flexArray(PortfolioMilestone.self, "milestones") ?? PortfolioMilestone.defaults
        staleFallback = c.flexBool("stale_fallback", "staleFallback") ?? false
        startEquity = c.flexDouble("start_equity", "startEquity") ?? points.first?.totalEquity ?? 0
        endEquity = c.flexDouble("end_equity", "endEquity") ?? points.last?.totalEquity ?? 0
        totalReturnUSD = c.flexDouble("total_return_usd", "totalReturnUSD") ?? (endEquity - startEquity)
        totalReturnPct = c.flexDouble("total_return_pct", "totalReturnPct") ?? (startEquity > 0 ? (endEquity - startEquity) / startEquity * 100 : 0)
    }
    public static let empty = PortfolioHistoryResponse(range: .all, accountMask: nil, points: [])
}

// MARK: - Thought process / decisions (/api/decisions)

public struct TradeRiskMath: Codable, Sendable, Equatable {
    public var accountEquity, riskPct, riskUSD, entry, stop, target, rewardRisk, positionSize: Double?
    public init(accountEquity: Double? = nil, riskPct: Double? = nil, riskUSD: Double? = nil, entry: Double? = nil,
                stop: Double? = nil, target: Double? = nil, rewardRisk: Double? = nil, positionSize: Double? = nil) {
        self.accountEquity = accountEquity; self.riskPct = riskPct; self.riskUSD = riskUSD; self.entry = entry
        self.stop = stop; self.target = target; self.rewardRisk = rewardRisk; self.positionSize = positionSize
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        accountEquity = c.flexDouble("account_equity", "accountEquity", "equity")
        riskPct = c.flexDouble("risk_pct", "riskPct"); riskUSD = c.flexDouble("risk_usd", "riskUSD", "max_loss", "risk")
        entry = c.flexDouble("entry"); stop = c.flexDouble("stop"); target = c.flexDouble("target")
        rewardRisk = c.flexDouble("reward_risk", "rewardRisk", "r_multiple", "rr")
        positionSize = c.flexDouble("position_size", "positionSize", "qty", "size")
    }
    public var isEmpty: Bool { [accountEquity, riskPct, riskUSD, entry, stop, target, rewardRisk, positionSize].allSatisfy { $0 == nil } }
}

public struct TradeThoughtProcess: Codable, Sendable, Equatable {
    public var dayType, strategy, catalystSummary: String?
    public var technicalTriggers: [String]
    public var riskMath: TradeRiskMath
    public var rationale: String?
    public var postTradeLesson: String?
    public init(dayType: String? = nil, strategy: String? = nil, catalystSummary: String? = nil, technicalTriggers: [String] = [],
                riskMath: TradeRiskMath = TradeRiskMath(), rationale: String? = nil, postTradeLesson: String? = nil) {
        self.dayType = dayType; self.strategy = strategy; self.catalystSummary = catalystSummary
        self.technicalTriggers = technicalTriggers; self.riskMath = riskMath; self.rationale = rationale; self.postTradeLesson = postTradeLesson
    }
    public init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) { self.init(rationale: s); return }
        let c = try decoder.container(keyedBy: FlexKey.self)
        self.init(c)
    }
    init(_ c: KeyedDecodingContainer<FlexKey>) {
        dayType = c.flexString("day_type", "dayType"); strategy = c.flexString("strategy")
        catalystSummary = c.flexString("catalyst_summary", "catalystSummary", "catalyst")
        technicalTriggers = c.flexStrings("technical_triggers", "technicalTriggers", "triggers") ?? []
        riskMath = (try? c.decodeIfPresent(TradeRiskMath.self, forKey: FlexKey("risk_math"))).flatMap { $0 }
            ?? (try? c.decodeIfPresent(TradeRiskMath.self, forKey: FlexKey("riskMath"))).flatMap { $0 } ?? TradeRiskMath()
        rationale = c.flexString("rationale", "summary", "reason")
        postTradeLesson = c.flexString("post_trade_lesson", "postTradeLesson", "lesson")
    }
    /// Reads `thought_process` or `reasoning` from a parent container.
    static func from(_ c: KeyedDecodingContainer<FlexKey>) -> TradeThoughtProcess? {
        for k in ["thought_process", "thoughtProcess", "reasoning"] {
            if let v = try? c.decodeIfPresent(TradeThoughtProcess.self, forKey: FlexKey(k)) { return v }
        }
        return nil
    }
}

public enum DecisionAction: String, Codable, Sendable, CaseIterable, Identifiable {
    case enter, trim, exit, skip
    public var id: String { rawValue }
    public var label: String { switch self { case .enter: return "Entered"; case .trim: return "Trimmed"; case .exit: return "Exited"; case .skip: return "Skipped" } }
}

public struct TradeDecision: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var timestamp: Date
    public var symbol: String
    public var action: DecisionAction
    public var thought: TradeThoughtProcess
    public var positionId, tradeId: String?
    public var rationale: String { thought.rationale ?? "" }
    public init(id: String, timestamp: Date, symbol: String, action: DecisionAction, thought: TradeThoughtProcess,
                positionId: String? = nil, tradeId: String? = nil) {
        self.id = id; self.timestamp = timestamp; self.symbol = symbol; self.action = action; self.thought = thought
        self.positionId = positionId; self.tradeId = tradeId
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        guard let a = DecisionAction(rawValue: (c.flexString("action") ?? "").lowercased()) else { throw c.missing("action", DecisionAction.self) }
        symbol = sym.uppercased(); action = a
        timestamp = c.flexDate("timestamp", "created_at") ?? Date()
        id = c.flexString("id") ?? "\(symbol)-\(a.rawValue)-\(Int(timestamp.timeIntervalSince1970))"
        thought = TradeThoughtProcess(c)
        positionId = c.flexString("position_id"); tradeId = c.flexString("trade_id")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encode(action, forKey: FlexKey("action")); try c.encode(timestamp, forKey: FlexKey("timestamp"))
        try c.encodeIfPresent(thought.rationale, forKey: FlexKey("rationale"))
    }
}

public struct DecisionCounts: Codable, Sendable, Equatable {
    public var all, enter, trim, exit, skip: Int
    public init(all: Int = 0, enter: Int = 0, trim: Int = 0, exit: Int = 0, skip: Int = 0) {
        self.all = all; self.enter = enter; self.trim = trim; self.exit = exit; self.skip = skip
    }
    public init(decisions: [TradeDecision]) {
        func n(_ a: DecisionAction) -> Int { decisions.filter { $0.action == a }.count }
        self.init(all: decisions.count, enter: n(.enter), trim: n(.trim), exit: n(.exit), skip: n(.skip))
    }
    public func count(_ a: DecisionAction?) -> Int {
        switch a { case nil: return all; case .enter?: return enter; case .trim?: return trim; case .exit?: return exit; case .skip?: return skip }
    }
}

public struct DecisionsResponse: Codable, Sendable, Equatable {
    public var decisions: [TradeDecision]
    public var counts: DecisionCounts
    public init(decisions: [TradeDecision], counts: DecisionCounts? = nil) {
        self.decisions = decisions; self.counts = counts ?? DecisionCounts(decisions: decisions)
    }
    public init(from decoder: Decoder) throws {
        if let arr = try? decoder.singleValueContainer().decode([TradeDecision].self) { self.init(decisions: arr); return }
        let c = try decoder.container(keyedBy: FlexKey.self)
        let d = c.flexArray(TradeDecision.self, "decisions") ?? []
        self.init(decisions: d, counts: (try? c.decodeIfPresent(DecisionCounts.self, forKey: FlexKey("counts"))).flatMap { $0 })
    }
    public func filtered(_ a: DecisionAction?) -> [TradeDecision] { a.map { x in decisions.filter { $0.action == x } } ?? decisions }
    public static let empty = DecisionsResponse(decisions: [])
}
