import Foundation

// MARK: - Fleet / failover

/// The three machines, in failover priority order: Studio #1 -> ROGSTER #2 -> PROLED #3.
public enum MachineID: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case studio, rogster, proled

    public var displayName: String {
        switch self {
        case .studio: return "Studio #1"
        case .rogster: return "ROGSTER #2"
        case .proled: return "PROLED #3"
        }
    }
    /// 0 is the most preferred leader.
    public var priority: Int {
        switch self {
        case .studio: return 0
        case .rogster: return 1
        case .proled: return 2
        }
    }
    public static func < (a: MachineID, b: MachineID) -> Bool { a.priority < b.priority }
}

public enum KeepaliveState: String, Codable, Sendable, Equatable {
    case active      // market hours, keepalive pinging
    case idle        // market hours, nothing to keep alive
    case offHours    // outside market hours, keepalive paused by design
    case failed      // market hours and keepalive is not answering
}

public struct MachineHeartbeat: Codable, Sendable, Identifiable, Equatable {
    public var id: MachineID
    public var lastBeat: Date
    public var cpuPercent: Double
    public var ramPercent: Double
    /// Nil when the machine does not report a sensor reading. Never shown as a fake 0°C.
    public var tempC: Double?
    /// "nominal" | "fair" | "serious" | "critical"; nil when unreported.
    public var thermalState: ThermalState?
    public var gpuPercent: Double?
    public var ramUsedGB: Double?
    public var ramTotalGB: Double?
    public var uptimeSeconds: Int?
    /// "ac" | "battery" (raw from the watcher, lowercased).
    public var powerState: String?
    public var batteryPercent: Double?
    /// True while `GAMING.flag` is present on the machine. Only ROGSTER sets it; a gaming machine never leads.
    public var gamingMode: Bool
    public var keepalive: KeepaliveState

    public init(id: MachineID, lastBeat: Date, cpuPercent: Double, ramPercent: Double, tempC: Double? = nil, thermalState: ThermalState? = nil,
                gpuPercent: Double? = nil, ramUsedGB: Double? = nil, ramTotalGB: Double? = nil, uptimeSeconds: Int? = nil,
                powerState: String? = nil, batteryPercent: Double? = nil,
                gamingMode: Bool = false, keepalive: KeepaliveState = .active) {
        self.id = id; self.lastBeat = lastBeat; self.cpuPercent = cpuPercent; self.ramPercent = ramPercent
        self.tempC = tempC; self.thermalState = thermalState; self.gpuPercent = gpuPercent; self.ramUsedGB = ramUsedGB; self.ramTotalGB = ramTotalGB
        self.uptimeSeconds = uptimeSeconds; self.powerState = powerState; self.batteryPercent = batteryPercent
        self.gamingMode = gamingMode; self.keepalive = keepalive
    }

    /// "48.6°C", or "—" when the sensor reports nothing. Never "0°C".
    public var tempText: String { TelemetryFormat.temperature(tempC) }

    /// "1d 21h", "3h 05m", "42m"; nil when unknown.
    public var uptimeText: String? {
        guard let s = uptimeSeconds, s >= 0 else { return nil }
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        return "\(m)m"
    }

    /// "AC" or "Battery 84%"; nil when the machine reports nothing.
    public var powerText: String? {
        let p = powerState?.lowercased()
        if p == nil && batteryPercent == nil { return nil }
        if p == "battery" || p == "discharging" || (p == nil && batteryPercent != nil) {
            return batteryPercent.map { "Battery \(Int($0.rounded()))%" } ?? "Battery"
        }
        return "AC"
    }
}

public enum ThermalState: String, Codable, Sendable, CaseIterable, Equatable {
    case nominal, fair, serious, critical
    public static func parse(_ raw: String?) -> ThermalState? {
        guard let r = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !r.isEmpty else { return nil }
        return ThermalState(rawValue: r)
    }
    /// Worth a pill in the UI (nominal stays quiet).
    public var isElevated: Bool { self != .nominal }
    public var label: String { rawValue.capitalized }
}

public enum TelemetryFormat {
    public static let missing = "—"
    /// `nil` -> "—"; otherwise one decimal, e.g. "48.6°C". A missing reading is never coerced to 0.
    public static func temperature(_ c: Double?) -> String {
        guard let c, c.isFinite else { return missing }
        return String(format: "%.1f°C", c)
    }
}

public enum FleetRole: String, Sendable, Equatable {
    case leader
    case standby
    case gaming   // alive, but GAMING.flag keeps it out of the failover chain
    case down     // no heartbeat, or a stale one
}

public struct FleetEntry: Sendable, Identifiable, Equatable {
    public var id: MachineID
    public var heartbeat: MachineHeartbeat?
    public var role: FleetRole
    public var age: TimeInterval?
}

public struct FleetStatus: Sendable, Equatable {
    public var leader: MachineID?
    public var entries: [FleetEntry]
    /// `Studio -> ROGSTER [GAMING.flag] -> PROLED`, with the leader marked.
    public var chainDescription: String
}

public enum FailoverResolver {
    /// A heartbeat older than this is treated as down.
    public static let defaultStaleAfter: TimeInterval = 45

    /// The leader is the first machine in priority order that is alive and not gaming.
    public static func resolve(_ heartbeats: [MachineHeartbeat], now: Date = Date(),
                               staleAfter: TimeInterval = defaultStaleAfter) -> FleetStatus {
        var latest: [MachineID: MachineHeartbeat] = [:]
        for hb in heartbeats where (latest[hb.id]?.lastBeat ?? .distantPast) <= hb.lastBeat { latest[hb.id] = hb }

        func isAlive(_ hb: MachineHeartbeat?) -> Bool {
            guard let hb else { return false }
            return now.timeIntervalSince(hb.lastBeat) <= staleAfter
        }
        let leader = MachineID.allCases.sorted().first { id in
            let hb = latest[id]
            return isAlive(hb) && !(hb?.gamingMode ?? false)
        }
        let entries = MachineID.allCases.sorted().map { id -> FleetEntry in
            let hb = latest[id]
            let role: FleetRole
            if !isAlive(hb) { role = .down }
            else if hb?.gamingMode == true { role = .gaming }
            else if id == leader { role = .leader }
            else { role = .standby }
            return FleetEntry(id: id, heartbeat: hb, role: role, age: hb.map { max(0, now.timeIntervalSince($0.lastBeat)) })
        }
        let chain = entries.map { e -> String in
            let short = e.id.displayName.components(separatedBy: " ").first ?? e.id.displayName
            var s = short
            if e.role == .gaming { s += " [GAMING.flag]" }
            if e.role == .down { s += OptionalStandbyMachine.isOptional(e.id) ? " (standby)" : " (down)" }
            if e.role == .leader { s += " *" }
            return s
        }.joined(separator: " -> ")
        return FleetStatus(leader: leader, entries: entries, chainDescription: chain)
    }
}

// MARK: - Market

public enum MarketRegime: String, Codable, Sendable, Equatable {
    case trendUp, trendDown, range, volatile

    public var label: String {
        switch self {
        case .trendUp: return "Trend up"
        case .trendDown: return "Trend down"
        case .range: return "Range"
        case .volatile: return "Volatile"
        }
    }
}

public enum OpeningRangeState: String, Sendable, Equatable { case aboveRange, insideRange, belowRange }

public struct MarketIndicators: Codable, Sendable, Identifiable, Equatable {
    public var symbol: String
    public var price: Double
    public var vwap: Double
    public var orbHigh: Double
    public var orbLow: Double
    public var ema9: Double
    public var ema20: Double
    public var rvol: Double
    public var atr: Double
    public var regime: MarketRegime
    public var asOf: Date
    // Richer, optional indicators from GET /api/market. nil means "not reported" (shown as —, never 0).
    public var dayChange: Double? = nil
    public var dayChangePct: Double? = nil
    public var dayHigh: Double? = nil
    public var dayLow: Double? = nil
    public var volume: Int64? = nil
    public var rsi14: Double? = nil
    public var macd: MACDIndicator? = nil
    public var trendStrength: Double? = nil
    public var keyLevels: KeyLevels? = nil
    /// Which of the core indicators the server actually sent; nil (built in code) means all of them.
    public var reportedFields: Set<String>? = nil
    private func reported(_ k: String, _ v: Double) -> Double? { reportedFields?.contains(k) == false ? nil : v }
    /// Use these for display: nil means "not reported" (show —, no signal label). The non-optional fields hold fallbacks.
    public var vwapValue: Double? { reported("vwap", vwap) }
    public var orbHighValue: Double? { reported("orbHigh", orbHigh) }
    public var orbLowValue: Double? { reported("orbLow", orbLow) }
    public var ema9Value: Double? { reported("ema9", ema9) }
    public var ema20Value: Double? { reported("ema20", ema20) }
    public var rvolValue: Double? { reported("rvol", rvol) }
    public var atrValue: Double? { reported("atr", atr) }
    public var id: String { symbol }

    public init(symbol: String, price: Double, vwap: Double, orbHigh: Double, orbLow: Double, ema9: Double,
                ema20: Double, rvol: Double, atr: Double, regime: MarketRegime, asOf: Date) {
        self.symbol = symbol; self.price = price; self.vwap = vwap; self.orbHigh = orbHigh; self.orbLow = orbLow
        self.ema9 = ema9; self.ema20 = ema20; self.rvol = rvol; self.atr = atr; self.regime = regime; self.asOf = asOf
    }

    public var aboveVWAP: Bool { price >= vwap }
    public var emaBullish: Bool { ema9 >= ema20 }
    public var openingRange: OpeningRangeState {
        price > orbHigh ? .aboveRange : (price < orbLow ? .belowRange : .insideRange)
    }
    /// RVOL at or above 1.5 counts as elevated participation.
    public var rvolElevated: Bool { rvol >= 1.5 }
}

public enum MarketSymbols {
    /// SPY then QQQ, always first; everything else keeps its server order.
    public static let core = ["SPY", "QQQ"]
    public static let defaultSymbol = "SPY"
    /// Symbols the shadow runner never trades.
    public static let shadowExcluded: Set<String> = ["VIX", "^VIX", "$VIX", "VIXY", "UVXY"]

    public static func ordered(_ list: [MarketIndicators]) -> [MarketIndicators] {
        let rank: (String) -> Int = { core.firstIndex(of: $0.uppercased()) ?? core.count }
        return list.enumerated().sorted { a, b in
            let ra = rank(a.element.symbol), rb = rank(b.element.symbol)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// The Market view's selection: the persisted symbol if it still exists, else SPY, else QQQ, else the first.
    public static func selected(_ list: [MarketIndicators], persisted: String?) -> MarketIndicators? {
        let ordered = ordered(list)
        if let p = persisted?.uppercased(), let hit = ordered.first(where: { $0.symbol.uppercased() == p }) { return hit }
        return ordered.first { $0.symbol.uppercased() == defaultSymbol } ?? ordered.first
    }

    public static func isShadowExcluded(_ symbol: String) -> Bool {
        shadowExcluded.contains(symbol.trimmingCharacters(in: .whitespaces).uppercased())
    }
}

// MARK: - Positions (read-only monitors)

public enum PositionSide: String, Codable, Sendable, Equatable { case long, short }

/// A live position watched for its target and stop. Read-only: nothing in the app can change or close it.
public struct PositionMonitor: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var symbol: String
    public var side: PositionSide
    public var quantity: Double
    public var entry: Double
    public var last: Double
    public var target: Double?
    public var stop: Double?
    public var updatedAt: Date?
    public var markAt: Date?
    /// False when the server row had no last price (live position_monitors has none); filled from the market snapshot.
    public var lastIsLive: Bool = true
    /// Option / multi-leg strategy fields; all default to empty for legacy equity rows.
    public var options: OptionDetails = OptionDetails()
    public var thoughtProcess: TradeThoughtProcess?
    public var instrumentType: String? { get { options.instrumentType } set { options.instrumentType = newValue } }
    public var underlying: String? { get { options.underlying } set { options.underlying = newValue } }
    public var strategyName: String? { get { options.strategyName } set { options.strategyName = newValue } }
    public var legs: [OptionLeg] { get { options.legs } set { options.legs = newValue } }
    public var netDebitCredit: Double? { get { options.netDebitCredit } set { options.netDebitCredit = newValue } }
    public var netType: String? { get { options.netType } set { options.netType = newValue } }
    public var targetPrice: Double? { get { options.targetPrice } set { options.targetPrice = newValue } }
    public var stopLoss: Double? { get { options.stopLoss } set { options.stopLoss = newValue } }
    public var livePnL: Double? { get { options.livePnL } set { options.livePnL = newValue } }
    public var dte: Int? { get { options.dte } set { options.dte = newValue } }
    public var isOption: Bool { options.isOption }
    public var scaledOut: Bool? { get { options.scaledOut } set { options.scaledOut = newValue } }
    public var initialCostRecovered: Bool? { get { options.initialCostRecovered } set { options.initialCostRecovered = newValue } }
    public var contractsTrimmed: Int? { get { options.contractsTrimmed } set { options.contractsTrimmed = newValue } }

    public init(id: String, symbol: String, side: PositionSide, quantity: Double, entry: Double, last: Double,
                target: Double?, stop: Double?) {
        self.id = id; self.symbol = symbol; self.side = side; self.quantity = quantity; self.entry = entry
        self.last = last; self.target = target; self.stop = stop
    }

    private var sign: Double { side == .long ? 1 : -1 }
    public var unrealizedPnL: Double {
        if isOption { return livePnL ?? (lastIsLive ? (last - entry) * quantity * sign * 100 : 0) }
        return (last - entry) * quantity * sign
    }
    /// Points still to travel before the target is hit (0 once reached).
    public var distanceToTarget: Double? { target.map { max(0, ($0 - last) * sign) } }
    /// Points of room before the stop is hit (0 once breached).
    public var distanceToStop: Double? { stop.map { max(0, (last - $0) * sign) } }
    /// Where `last` sits between the stop (0) and the target (1).
    public var progress: Double {
        guard let target, let stop else { return 0 }
        let span = (target - stop) * sign
        guard span > 0 else { return 0 }
        return min(1, max(0, ((last - stop) * sign) / span))
    }
    /// Open profit in multiples of the initial risk.
    public var rMultiple: Double {
        guard let stop else { return 0 }
        let risk = (entry - stop) * sign
        return risk > 0 ? ((last - entry) * sign) / risk : 0
    }
    public var targetHit: Bool { lastIsLive && target.map { (last - $0) * sign >= 0 } == true }
    public var stopHit: Bool { lastIsLive && stop.map { (last - $0) * sign <= 0 } == true }

    public var reportedPnL: Double? {
        if let livePnL { return livePnL }
        guard lastIsLive, entry > 0, quantity > 0 else { return nil }
        return unrealizedPnL
    }
}

// MARK: - Shadow / What-If

public struct ShadowTrade: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var symbol: String
    public var side: PositionSide
    public var entry: Double
    public var exit: Double
    public var pnl: Double
    public var closedAt: Date

    public init(id: String, symbol: String, side: PositionSide, entry: Double, exit: Double, pnl: Double, closedAt: Date) {
        self.id = id; self.symbol = symbol; self.side = side; self.entry = entry; self.exit = exit
        self.pnl = pnl; self.closedAt = closedAt
    }
}

public struct ShadowStrategy: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var summary: String
    public var virtualPnL: Double
    /// 0...1
    public var winRate: Double
    /// Peak-to-trough in dollars, reported as a positive number.
    public var maxDrawdown: Double
    public var trades: [ShadowTrade]
    /// Live leaderboard reports only a closed-trade count (no trade list).
    public var reportedTradeCount: Int? = nil
    public var tradeCount: Int { reportedTradeCount ?? trades.count }

    public init(id: String, name: String, summary: String, virtualPnL: Double, winRate: Double, maxDrawdown: Double,
                trades: [ShadowTrade]) {
        self.id = id; self.name = name; self.summary = summary; self.virtualPnL = virtualPnL
        self.winRate = winRate; self.maxDrawdown = maxDrawdown; self.trades = trades
    }
}

public enum ShadowLeaderboard {
    /// Shadow strategies run only on SPY and QQQ. Drops `orb:vix`-style ids, VIX-named strategies and VIX trades.
    public static func spyQqqOnly(_ strategies: [ShadowStrategy]) -> [ShadowStrategy] {
        strategies.compactMap { s in
            let tokens = (s.id + " " + s.name).uppercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "^" && $0 != "$" }).map(String.init)
            if tokens.contains(where: MarketSymbols.isShadowExcluded) { return nil }
            var out = s
            out.trades = s.trades.filter { !MarketSymbols.isShadowExcluded($0.symbol) }
            if !s.trades.isEmpty && out.trades.isEmpty { return nil }
            return out
        }
    }

    /// Best virtual P&L first; ties go to the higher win rate, then the smaller drawdown.
    public static func ranked(_ strategies: [ShadowStrategy]) -> [ShadowStrategy] {
        strategies.sorted {
            if $0.virtualPnL != $1.virtualPnL { return $0.virtualPnL > $1.virtualPnL }
            if $0.winRate != $1.winRate { return $0.winRate > $1.winRate }
            return $0.maxDrawdown < $1.maxDrawdown
        }
    }
}

// MARK: - News, predictions, event packets

public enum PredictedDirection: String, Codable, Sendable, CaseIterable, Equatable {
    case bullish, bearish, neutral
}

public enum PredictedImpact: String, Codable, Sendable, CaseIterable, Equatable, Comparable {
    case low, medium, high
    var rank: Int { self == .low ? 0 : (self == .medium ? 1 : 2) }
    public static func < (a: PredictedImpact, b: PredictedImpact) -> Bool { a.rank < b.rank }
}

public struct MovePrediction: Codable, Sendable, Equatable {
    public var direction: PredictedDirection
    public var impact: PredictedImpact
    /// 0...1
    public var confidence: Double
    public var rationale: String
    public var model: String

    public init(direction: PredictedDirection, impact: PredictedImpact, confidence: Double, rationale: String,
                model: String = "deepseek") {
        self.direction = direction; self.impact = impact; self.confidence = confidence
        self.rationale = rationale; self.model = model
    }
}

public struct NewsHeadline: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var source: String
    public var publishedAt: Date
    public var symbols: [String]
    public var prediction: MovePrediction?

    public init(id: String, title: String, source: String, publishedAt: Date, symbols: [String],
                prediction: MovePrediction? = nil) {
        self.id = id; self.title = title; self.source = source; self.publishedAt = publishedAt
        self.symbols = symbols; self.prediction = prediction
    }
}

/// A self-contained brief about one catalyst, meant to be pasted into any cloud agent.
public struct EventPacket: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var createdAt: Date
    public var symbol: String
    public var headline: String
    public var source: String
    public var prediction: MovePrediction
    public var indicators: MarketIndicators?
    public var notes: [String]

    public init(id: String, createdAt: Date, symbol: String, headline: String, source: String,
                prediction: MovePrediction, indicators: MarketIndicators? = nil, notes: [String] = []) {
        self.id = id; self.createdAt = createdAt; self.symbol = symbol; self.headline = headline
        self.source = source; self.prediction = prediction; self.indicators = indicators; self.notes = notes
    }
}

public struct AlertTestResult: Codable, Sendable, Equatable {
    public var delivered: Bool
    public var message: String
    public var sentAt: Date?

    public init(delivered: Bool, message: String, sentAt: Date? = nil) {
        self.delivered = delivered; self.message = message; self.sentAt = sentAt
    }
}

// MARK: - Snapshot

public struct MissionControlSnapshot: Sendable, Equatable {
    public var heartbeats: [MachineHeartbeat]
    public var indicators: [MarketIndicators]
    public var positions: [PositionMonitor]
    public var shadow: [ShadowStrategy]
    public var headlines: [NewsHeadline]
    public var packets: [EventPacket]
    /// GET /api/focus. Empty until the watcher or Brokerage Manager posts.
    public var focus: FocusFeed = .empty
    public var fetchedAt: Date

    public init(heartbeats: [MachineHeartbeat] = [], indicators: [MarketIndicators] = [], positions: [PositionMonitor] = [],
                shadow: [ShadowStrategy] = [], headlines: [NewsHeadline] = [], packets: [EventPacket] = [],
                fetchedAt: Date = Date()) {
        self.heartbeats = heartbeats; self.indicators = indicators; self.positions = positions
        self.shadow = shadow; self.headlines = headlines; self.packets = packets; self.fetchedAt = fetchedAt
    }

    public static let empty = MissionControlSnapshot(fetchedAt: .distantPast)
}
