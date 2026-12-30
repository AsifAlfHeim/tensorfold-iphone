import Foundation

// MARK: - Robinhood MCP portfolio & trade hub (GET /api/portfolio)
//
// Read-only. Unsynced means the MCP has not pushed an account snapshot yet: account and risk are nil and the UI shows
// an "awaiting sync" card. Nothing here is ever filled with placeholder numbers in live mode.

public struct PortfolioAccount: Codable, Sendable, Equatable {
    public var accountMask: String
    public var missingRiskFields: [String] = []
    public var totalEquity: Double
    public var cash: Double
    public var buyingPower: Double
    public var dayRealizedPnL: Double
    public var dayUnrealizedPnL: Double
    public var openPositionsCount: Int
    public var countReported = true
    public var dailyTradesCount: Int
    public var dailyTradesLimit: Int
    public var updatedAt: Date?

    public init(accountMask: String, totalEquity: Double, cash: Double, buyingPower: Double, dayRealizedPnL: Double = 0,
                dayUnrealizedPnL: Double = 0, openPositionsCount: Int = 0, dailyTradesCount: Int = 0,
                dailyTradesLimit: Int = 2, updatedAt: Date? = nil) {
        self.accountMask = accountMask; self.totalEquity = totalEquity; self.cash = cash; self.buyingPower = buyingPower
        self.dayRealizedPnL = dayRealizedPnL; self.dayUnrealizedPnL = dayUnrealizedPnL
        self.openPositionsCount = openPositionsCount; self.dailyTradesCount = dailyTradesCount
        self.dailyTradesLimit = dailyTradesLimit; self.updatedAt = updatedAt
    }

    /// "••••0642" whatever form the server sends ("0642", "****0642", "••••0642").
    public var maskedDisplay: String {
        guard !accountMask.isEmpty else { return "—" }
        let digits = accountMask.filter(\.isNumber)
        return "••••" + String(digits.suffix(4).isEmpty ? Substring(accountMask) : digits.suffix(4))
    }
    public var dayPnL: Double { dayRealizedPnL + dayUnrealizedPnL }
}

public struct PreservationLadder: Codable, Sendable, Equatable {
    public var currentEquity: Double
    /// 0 = growth (25% risk), 1 = $1,000 tier (10% risk), 2 = $5,000 tier (2-5% preservation).
    public var tier: Int
    public var nextMilestoneUSD: Double?
    public var progressTo1000Pct: Double
    public var progressTo5000Pct: Double

    public init(currentEquity: Double, tier: Int, nextMilestoneUSD: Double?, progressTo1000Pct: Double, progressTo5000Pct: Double) {
        self.currentEquity = currentEquity; self.tier = tier; self.nextMilestoneUSD = nextMilestoneUSD
        self.progressTo1000Pct = progressTo1000Pct; self.progressTo5000Pct = progressTo5000Pct
    }

    /// Mirrors mission-control/lib/portfolio.ts so a server that omits the ladder still gets a correct one.
    public static func from(equity eq: Double) -> PreservationLadder {
        let tier = eq >= 5000 ? 2 : (eq >= 1000 ? 1 : 0)
        let clamp: (Double) -> Double = { min(100, max(0, $0)) }
        return PreservationLadder(currentEquity: eq, tier: tier, nextMilestoneUSD: tier == 0 ? 1000 : (tier == 1 ? 5000 : nil),
                                  progressTo1000Pct: clamp(eq / 1000 * 100), progressTo5000Pct: clamp(eq / 5000 * 100))
    }

    public var tierName: String {
        switch tier {
        case 0: return "Growth"
        case 1: return "Tier 1: $1,000 milestone"
        default: return "Tier 2: $5,000 preservation milestone"
        }
    }
}

public struct PortfolioRiskMeters: Codable, Sendable, Equatable {
    public var available = true
    public var stale = false
    public var missingFields: [String] = []
    public var maxRiskPerTradePct: Double
    public var maxRiskPerTradeUSD: Double
    public var dailyLossCapPct: Double
    public var dailyLossCapUSD: Double
    public var dailyDrawdownUSD: Double
    /// 0...100
    public var dailyLossUsedPct: Double
    public var dailyTradesCount: Int
    public var dailyTradesLimit: Int
    public var preservationLadder: PreservationLadder

    public init(maxRiskPerTradePct: Double, maxRiskPerTradeUSD: Double, dailyLossCapPct: Double, dailyLossCapUSD: Double,
                dailyDrawdownUSD: Double, dailyLossUsedPct: Double, dailyTradesCount: Int, dailyTradesLimit: Int,
                preservationLadder: PreservationLadder) {
        self.maxRiskPerTradePct = maxRiskPerTradePct; self.maxRiskPerTradeUSD = maxRiskPerTradeUSD
        self.dailyLossCapPct = dailyLossCapPct; self.dailyLossCapUSD = dailyLossCapUSD; self.dailyDrawdownUSD = dailyDrawdownUSD
        self.dailyLossUsedPct = dailyLossUsedPct; self.dailyTradesCount = dailyTradesCount; self.dailyTradesLimit = dailyTradesLimit
        self.preservationLadder = preservationLadder
    }

    public var lossCapBreached: Bool { dailyLossCapUSD > 0 && dailyDrawdownUSD >= dailyLossCapUSD }
    public var tradesExhausted: Bool { !(dailyTradesLimit <= 0 || dailyTradesLimit >= 10) && dailyTradesCount >= dailyTradesLimit }
    public var noDailyTradeCap: Bool { dailyTradesLimit <= 0 || dailyTradesLimit >= 10 }
    public var tradesBadgeText: String { noDailyTradeCap ? "Trades today: \(dailyTradesCount)" : "Trades \(dailyTradesCount)/\(dailyTradesLimit)" }
}

public struct PortfolioTrade: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var symbol: String
    public var strategy: String?
    public var dayType: String?
    public var side: String?
    public var qty: Double?
    public var entryPrice: Double?
    public var exitPrice: Double?
    public var pnl: Double?
    /// win | loss | breakeven | open
    public var outcome: String?
    public var notes: String?
    public var openedAt: Date?
    public var closedAt: Date?
    /// Why the trade was taken (`thought_process` or `reasoning`).
    public var thoughtProcess: TradeThoughtProcess?

    public init(id: String, symbol: String, strategy: String? = nil, dayType: String? = nil, side: String? = nil,
                qty: Double? = nil, entryPrice: Double? = nil, exitPrice: Double? = nil, pnl: Double? = nil,
                outcome: String? = nil, notes: String? = nil, openedAt: Date? = nil, closedAt: Date? = nil) {
        self.id = id; self.symbol = symbol; self.strategy = strategy; self.dayType = dayType; self.side = side
        self.qty = qty; self.entryPrice = entryPrice; self.exitPrice = exitPrice; self.pnl = pnl; self.outcome = outcome
        self.notes = notes; self.openedAt = openedAt; self.closedAt = closedAt
    }
}

public struct PortfolioStrategy: Codable, Sendable, Identifiable, Equatable {
    public var name: String
    /// 1...5 stars, nil when unrated.
    public var rating: Int?
    public var weightPct: Double?
    public var active: Bool
    public var notes: String?
    public var id: String { name }

    public init(name: String, rating: Int? = nil, weightPct: Double? = nil, active: Bool = true, notes: String? = nil) {
        self.name = name; self.rating = rating; self.weightPct = weightPct; self.active = active; self.notes = notes
    }
}

public struct RealPnLSide: Codable, Sendable, Equatable {
    public var closedTrades: Int
    public var closedPnL: Double
    public var winRatePct: Double?
    public var dayRealizedPnL: Double?
    public var dayUnrealizedPnL: Double?

    public init(closedTrades: Int, closedPnL: Double, winRatePct: Double? = nil, dayRealizedPnL: Double? = nil, dayUnrealizedPnL: Double? = nil) {
        self.closedTrades = closedTrades; self.closedPnL = closedPnL; self.winRatePct = winRatePct
        self.dayRealizedPnL = dayRealizedPnL; self.dayUnrealizedPnL = dayUnrealizedPnL
    }
}

public struct ShadowPnLSide: Codable, Sendable, Equatable {
    public var strategies: Int
    public var closedTrades: Int
    public var totalPnL: Double

    public init(strategies: Int, closedTrades: Int, totalPnL: Double) {
        self.strategies = strategies; self.closedTrades = closedTrades; self.totalPnL = totalPnL
    }
}

public struct RealVsShadowComparison: Codable, Sendable, Equatable {
    public var real: RealPnLSide
    public var shadow: ShadowPnLSide
    public var deltaPnL: Double

    public init(real: RealPnLSide, shadow: ShadowPnLSide, deltaPnL: Double? = nil) {
        self.real = real; self.shadow = shadow; self.deltaPnL = deltaPnL ?? (real.closedPnL - shadow.totalPnL)
    }
}

public enum PredictionScoreStatus: String, Codable, Sendable, Equatable { case pending, graded }

public struct PredictionScoreItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var symbol: String?
    public var headline: String
    public var scoredBy: String?
    public var predictedMovePct: Double?
    /// "up" | "down" | nil
    public var direction: String?
    public var actualMovePct: Double?
    public var status: PredictionScoreStatus
    public var label: String
    public var directionHit: Bool?
    public var errorPct: Double?

    public init(id: String, symbol: String?, headline: String, scoredBy: String? = nil, predictedMovePct: Double?,
                direction: String?, actualMovePct: Double? = nil, status: PredictionScoreStatus = .pending,
                label: String? = nil, directionHit: Bool? = nil, errorPct: Double? = nil) {
        self.id = id; self.symbol = symbol; self.headline = headline; self.scoredBy = scoredBy
        self.predictedMovePct = predictedMovePct; self.direction = direction; self.actualMovePct = actualMovePct
        self.status = status; self.directionHit = directionHit; self.errorPct = errorPct
        self.label = label ?? (status == .pending ? "Pending market data" : (directionHit == true ? "Hit" : "Miss"))
    }

    public var isPending: Bool { status == .pending }
}

public struct PortfolioHub: Codable, Sendable, Equatable {
    public var synced: Bool
    public var account: PortfolioAccount?
    public var risk: PortfolioRiskMeters?
    public var trades: [PortfolioTrade]
    public var strategies: [PortfolioStrategy]
    public var realVsShadow: RealVsShadowComparison?
    public var predictionScorecard: [PredictionScoreItem]
    /// Open positions (equity, single-leg and multi-leg options). Empty for older servers.
    public var openPositions: [PortfolioOpenPosition] = []
    public var unreadablePositions = 0
    public var positionsReported = true
    /// Spot quotes for every open-position underlying (including tickers outside the watchlist, e.g. SOXL), keyed by uppercase symbol.
    public var underlyingQuoteDates: [String: Date] = [:]
    public var underlyingQuotes: [String: Double] = [:]
    /// Server-computed Grok bot trade P&L (`grok_bot_pnl`). nil for older servers; use `effectiveGrokBotPnL`.
    public var grokBotPnL: GrokBotPnL? = nil

    public init(synced: Bool, account: PortfolioAccount? = nil, risk: PortfolioRiskMeters? = nil, trades: [PortfolioTrade] = [],
                strategies: [PortfolioStrategy] = [], realVsShadow: RealVsShadowComparison? = nil,
                predictionScorecard: [PredictionScoreItem] = [], openPositions: [PortfolioOpenPosition] = [],
                grokBotPnL: GrokBotPnL? = nil) {
        self.openPositions = openPositions
        self.grokBotPnL = grokBotPnL
        self.synced = synced; self.account = account; self.risk = risk; self.trades = trades; self.strategies = strategies
        self.realVsShadow = realVsShadow; self.predictionScorecard = predictionScorecard
    }

    /// Older servers may omit availability. Never infer healthy risk from defaulted zeros.
    /// From the open until the first sync, today's P&L is unknown and holdings are unconfirmed, so risk stays unavailable.
    /// Web instead shows the reset, unused limit for the first 30 minutes (FIRST_SYNC_GRACE_MINUTES). The difference is
    /// deliberate: this value also feeds the pre-flight check, which would pass a position on a limit nobody has confirmed.
    public func currentRisk(at now: Date) -> PortfolioRiskMeters? {
        guard isLive, let account, var meters = risk, meters.available, !meters.stale,
              meters.missingFields.isEmpty, account.missingRiskFields.isEmpty,
              ExchangeSession.syncLevel(at: account.updatedAt, now: now, allowOpeningGrace: false) == .green,
              meters.dailyLossCapUSD > 0, meters.dailyLossCapPct > 0 else { return nil }
        let start = account.totalEquity - account.dayPnL
        guard start > 0 else { return nil }
        let percent = min(DailyRiskDisplay.lossLimitPct, meters.dailyLossCapPct)
        meters.dailyLossCapUSD = min(meters.dailyLossCapUSD, DailyRiskDisplay.cents(start * percent / 100))
        guard meters.dailyLossCapUSD > 0 else { return nil }
        meters.dailyLossCapPct = min(percent, meters.dailyLossCapUSD / start * 100)
        meters.dailyDrawdownUSD = max(meters.dailyDrawdownUSD, -account.dayPnL, 0)
        meters.dailyLossUsedPct = min(100, meters.dailyDrawdownUSD / meters.dailyLossCapUSD * 100)
        return meters
    }

    /// No data, no numbers. Used before the first sync and whenever /api/portfolio fails.
    public static let unsynced = PortfolioHub(synced: false)

    /// The hub only shows numbers when the server says synced AND an account snapshot exists.
    public var isLive: Bool { synced && account != nil }
}

/// The response type of GET /api/portfolio.
public typealias PortfolioResponse = PortfolioHub

// MARK: - Grok Bot Trade P&L (trades only, excludes deposits)

public struct GrokBotPnL: Codable, Sendable, Equatable {
    public var totalPnL: Double
    public var realizedPnL: Double
    public var unrealizedPnL: Double
    public var closedTradesCount: Int
    public var openPositionsCount: Int
    public var wins: Int
    public var losses: Int
    public var winRatePct: Double?
    public var excludesDeposits: Bool

    enum CodingKeys: String, CodingKey {
        case totalPnL = "total_pnl", realizedPnL = "realized_pnl", unrealizedPnL = "unrealized_pnl"
        case closedTradesCount = "closed_trades_count", openPositionsCount = "open_positions_count"
        case wins, losses, winRatePct = "win_rate_pct", excludesDeposits = "excludes_deposits"
    }

    public init(totalPnL: Double, realizedPnL: Double, unrealizedPnL: Double, closedTradesCount: Int, openPositionsCount: Int,
                wins: Int, losses: Int, winRatePct: Double? = nil, excludesDeposits: Bool = true) {
        self.totalPnL = totalPnL; self.realizedPnL = realizedPnL; self.unrealizedPnL = unrealizedPnL
        self.closedTradesCount = closedTradesCount; self.openPositionsCount = openPositionsCount
        self.wins = wins; self.losses = losses; self.winRatePct = winRatePct; self.excludesDeposits = excludesDeposits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalPnL = try c.decodeIfPresent(Double.self, forKey: .totalPnL) ?? 0
        realizedPnL = try c.decodeIfPresent(Double.self, forKey: .realizedPnL) ?? 0
        unrealizedPnL = try c.decodeIfPresent(Double.self, forKey: .unrealizedPnL) ?? 0
        closedTradesCount = try c.decodeIfPresent(Int.self, forKey: .closedTradesCount) ?? 0
        openPositionsCount = try c.decodeIfPresent(Int.self, forKey: .openPositionsCount) ?? 0
        wins = try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0
        losses = try c.decodeIfPresent(Int.self, forKey: .losses) ?? 0
        winRatePct = try c.decodeIfPresent(Double.self, forKey: .winRatePct)
        excludesDeposits = try c.decodeIfPresent(Bool.self, forKey: .excludesDeposits) ?? true
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

public extension PortfolioTrade {
    /// Closed with a realized P&L. Never counts `outcome == "open"`.
    var isClosedRealized: Bool {
        guard pnl != nil else { return false }
        let o = normalizedOutcome
        guard o != "open" else { return false }
        return closedAt != nil || ["win", "loss", "breakeven"].contains(o) || exitPrice != nil
    }
}

public extension PortfolioHub {
    /// Server value when present, otherwise computed from trades + open positions + account (never deposits).
    var effectiveGrokBotPnL: GrokBotPnL {
        if let g = grokBotPnL { return g }
        let closed = trades.filter(\.isClosedRealized)
        let pnls = closed.compactMap(\.pnl)
        let realized = GrokBotPnL.round2(pnls.reduce(0, +))
        let wins = pnls.filter { $0 > 0 }.count
        let losses = pnls.filter { $0 < 0 }.count
        let live = openPositions.compactMap(\.livePnL)
        let unrealized: Double
        if !live.isEmpty { unrealized = GrokBotPnL.round2(live.reduce(0, +)) }
        else if openPositions.isEmpty, (account?.openPositionsCount ?? 0) > 0 { unrealized = account?.dayUnrealizedPnL ?? 0 }
        else { unrealized = 0 }
        let openCount = openPositions.isEmpty ? max(0, account?.openPositionsCount ?? 0) : openPositions.count
        let n = closed.count
        return GrokBotPnL(totalPnL: GrokBotPnL.round2(realized + unrealized), realizedPnL: realized, unrealizedPnL: unrealized,
                          closedTradesCount: n, openPositionsCount: openCount, wins: wins, losses: losses,
                          winRatePct: n > 0 ? GrokBotPnL.round2(Double(wins) / Double(n) * 100) : nil, excludesDeposits: true)
    }
}

// MARK: - Trade-following helpers (pure; used by PortfolioView and tests)

public extension PortfolioTrade {
    var normalizedOutcome: String {
        if let o = outcome?.lowercased(), !o.isEmpty { return o }
        if closedAt == nil && exitPrice == nil { return "open" }
        guard let p = pnl else { return "unknown" }
        return p > 0 ? "win" : (p < 0 ? "loss" : "breakeven")
    }
    var isOpen: Bool { normalizedOutcome == "open" }
    var isWin: Bool { normalizedOutcome == "win" }
    var isLoss: Bool { normalizedOutcome == "loss" }
    /// Newest event first.
    var sortDate: Date { closedAt ?? openedAt ?? .distantPast }
}

public struct StrategyStats: Sendable, Equatable, Identifiable {
    public var strategy: String
    public var closed: Int
    public var wins: Int
    public var netPnL: Double
    public var id: String { strategy }
    /// nil until at least one closed trade: never a fake 0%.
    public var winRatePct: Double? { closed > 0 ? Double(wins) / Double(closed) * 100 : nil }
}

public enum TradeFeed {
    public enum Filter: String, Sendable, CaseIterable { case all, wins, losses, open }

    public static func filtered(_ trades: [PortfolioTrade], _ f: Filter, strategy: String? = nil) -> [PortfolioTrade] {
        trades.filter { t in
            let okF: Bool
            switch f { case .all: okF = true; case .wins: okF = t.isWin; case .losses: okF = t.isLoss; case .open: okF = t.isOpen }
            return okF && (strategy == nil || t.strategy == strategy)
        }
        .sorted { $0.sortDate > $1.sortDate }
    }

    public static func strategies(_ trades: [PortfolioTrade]) -> [String] {
        Array(Set(trades.compactMap { $0.strategy?.isEmpty == false ? $0.strategy : nil })).sorted()
    }

    /// Per-strategy closed-trade stats, only from trades with a real P&L.
    public static func stats(_ trades: [PortfolioTrade]) -> [StrategyStats] {
        var out: [String: StrategyStats] = [:]
        for t in trades where !t.isOpen {
            guard let p = t.pnl else { continue }
            let k = t.strategy ?? "Unlabeled"
            var s = out[k] ?? StrategyStats(strategy: k, closed: 0, wins: 0, netPnL: 0)
            s.closed += 1; s.netPnL += p; if p > 0 { s.wins += 1 }
            out[k] = s
        }
        return out.values.sorted { $0.netPnL > $1.netPnL }
    }
}

public extension PositionMonitor {
    /// Unrealized % vs entry; nil while the last price is not live (never a fake 0%).
    var unrealizedPct: Double? {
        guard lastIsLive, entry > 0 else { return nil }
        return (last - entry) / entry * 100 * (side == .long ? 1 : -1)
    }
    /// Dollars at risk if the stop is hit from entry.
    var initialRiskUSD: Double? {
        guard !isOption, let stop, stop > 0, entry > 0, quantity > 0 else { return nil }
        return max(0, (entry - stop) * (side == .long ? 1 : -1)) * quantity
    }
    /// At or beyond +1R: the scale-out ("house money") trigger.
    var isHouseMoney: Bool { lastIsLive && rMultiple >= 1 }
}
