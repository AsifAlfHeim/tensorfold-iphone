import Foundation

// MARK: - Preservation ladder (daily guardrails + equity milestones)

public struct LadderMilestone: Sendable, Equatable, Identifiable {
    public var label: String
    public var value: Double
    public var riskLabel: String
    public var reached: Bool
    public var isCurrent: Bool
    public var id: String { label }
}

public struct PreservationLadderState: Sendable, Equatable {
    /// Dec 28 standing rule: strict 25% daily equity loss cap (realized + unrealized vs day-start equity).
    public static let dailyLossCapPct = 25.0
    public static let defaultTradesLimit = 2

    public enum Tier: Int, Sendable, CaseIterable {
        case growth = 0, tenPercent = 1, preservation = 2
        public var name: String {
            switch self { case .growth: return "Growth"; case .tenPercent: return "$1K Milestone"; case .preservation: return "$5K Preservation Milestone" }
        }
        public var rule: String {
            switch self {
            case .growth: return "Under $1,000: growth phase."
            case .tenPercent: return "$1,000-$4,999.99: $1K milestone reached."
            case .preservation: return "$5,000+: preservation milestone."
            }
        }
    }

    public var equity: Double
    public var tier: Tier
    public var maxRiskPct: Double
    public var maxRiskUSD: Double
    public var dailyLossCapUSD: Double
    public var effectiveLimitPct: Double = Self.dailyLossCapPct
    public var dailyLossUsedUSD: Double
    /// 0...1
    public var dailyLossUsedFraction: Double
    public var dailyTradesCount: Int
    public var dailyTradesLimit: Int
    public var nextMilestone: Double?
    public var distanceToNext: Double?
    /// 0...1 toward the next milestone (1 once at $5K+)
    public var progressToNext: Double
    public var milestones: [LadderMilestone]

    /// Dec 28: no daily trade-count cap (limit raised to 20, or 0 = unlimited).
    public var noDailyTradeCap: Bool { dailyTradesLimit <= 0 || dailyTradesLimit >= 10 }
    public var tradesBadgeText: String {
        noDailyTradeCap ? "Trades today: \(dailyTradesCount)" : "\(dailyTradesCount)/\(dailyTradesLimit) trades"
    }
    public var lossCapBreached: Bool { dailyLossCapUSD > 0 && dailyLossUsedUSD >= dailyLossCapUSD }
    public var tradesRemaining: Int { max(0, dailyTradesLimit - dailyTradesCount) }
    public var tradesExhausted: Bool { !noDailyTradeCap && dailyTradesCount >= dailyTradesLimit }
    public var lossCapRemainingUSD: Double { max(0, dailyLossCapUSD - dailyLossUsedUSD) }
    public var rules: [String] { rules(cutoff: AlenaFormatting.closeoutTimeText) }

    public func rules(cutoff: String) -> [String] {
        ["Daily loss cap: \(String(format: "%.6g", effectiveLimitPct))% of day-start equity (realized + unrealized), then stop.",
         noDailyTradeCap ? "Trades today: \(dailyTradesCount) · no daily trade-count cap." : "Max \(dailyTradesLimit) trades per day.",
         "No per-trade cap: full buying power across multiple positions, hedging and cost-basis averaging allowed.",
         "0DTE flat by \(cutoff) (non-0DTE swings may hold past close).",
         tier.rule]
    }

    public static func tier(for equity: Double) -> Tier { equity >= 5000 ? .preservation : (equity >= 1000 ? .tenPercent : .growth) }

    /// 25% under $1K, 10% from $1K to $4,999.99, 5% at $5K tapering linearly to 2% at $20K+.
    public static func maxRiskPct(for equity: Double) -> Double {
        switch tier(for: equity) {
        case .growth: return 25
        case .tenPercent: return 10
        case .preservation:
            let t = min(1, max(0, (equity - 5000) / 15000))
            return ((5 - 3 * t) * 100).rounded() / 100
        }
    }

    public static func compute(equity rawEq: Double, dailyLossUSD: Double, tradesCount: Int, tradesLimit: Int = defaultTradesLimit,
                               lossCapUSD: Double? = nil) -> PreservationLadderState {
        let eq = max(0, rawEq)
        let tier = tier(for: eq)
        let pct = maxRiskPct(for: eq)
        let cap = lossCapUSD ?? eq * dailyLossCapPct / 100
        let used = max(0, dailyLossUSD)
        let next: Double? = tier == .growth ? 1000 : (tier == .tenPercent ? 5000 : nil)
        let prevBase: Double = tier == .growth ? 0 : 1000
        let prog = next.map { n in min(1, max(0, (eq - prevBase) / (n - prevBase))) } ?? 1
        let ms = [
            LadderMilestone(label: "$0", value: 0, riskLabel: "Start", reached: true, isCurrent: false),
            LadderMilestone(label: "Now", value: eq, riskLabel: tier.name, reached: true, isCurrent: true),
            LadderMilestone(label: "$1,000", value: 1000, riskLabel: "$1K milestone", reached: eq >= 1000, isCurrent: false),
            LadderMilestone(label: "$5,000", value: 5000, riskLabel: "$5K milestone", reached: eq >= 5000, isCurrent: false),
        ].sorted { $0.value < $1.value }
        return PreservationLadderState(equity: eq, tier: tier, maxRiskPct: pct, maxRiskUSD: eq * pct / 100, dailyLossCapUSD: cap,
                                       dailyLossUsedUSD: used, dailyLossUsedFraction: cap > 0 ? min(1, used / cap) : 0,
                                       dailyTradesCount: max(0, tradesCount), dailyTradesLimit: max(0, tradesLimit),
                                       nextMilestone: next, distanceToNext: next.map { max(0, $0 - eq) }, progressToNext: prog, milestones: ms)
    }

    /// From the live hub; nil when the MCP has not synced (never placeholder numbers).
    public static func from(hub: PortfolioHub) -> PreservationLadderState? {
        guard hub.isLive, let a = hub.account else { return nil }
        let loss = hub.risk?.dailyDrawdownUSD ?? max(0, -a.dayPnL)
        // Day-start equity = current equity with today's P&L backed out, so the cap does not shrink as losses grow.
        let dayPnL = a.dayPnL
        let dayStart = max(0, a.totalEquity - dayPnL)
        let serverCap = hub.risk?.dailyLossCapUSD
        var ladder = compute(equity: a.totalEquity, dailyLossUSD: loss,
                       tradesCount: hub.risk?.dailyTradesCount ?? a.dailyTradesCount,
                       tradesLimit: hub.risk?.dailyTradesLimit ?? a.dailyTradesLimit,
                       lossCapUSD: (serverCap ?? 0) > 0 ? serverCap : dayStart * Self.dailyLossCapPct / 100)
        ladder.effectiveLimitPct = hub.risk?.dailyLossCapPct ?? Self.dailyLossCapPct
        return ladder
    }
}

// MARK: - Strategy scorecard (/api/strategies/scorecard)

public enum ScorecardKind: String, Codable, Sendable { case live, shadow }

public struct StrategyScorecardRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var kind: ScorecardKind
    public var symbol: String?
    public var rating: Int?
    public var weightPct: Double?
    public var active: Bool
    public var tradeCount: Int
    public var wins: Int
    public var losses: Int
    public var totalPnL: Double
    public var winRatePct: Double?
    public var profitFactor: Double?
    public var avgWin: Double?
    public var avgLoss: Double?

    public init(id: String? = nil, name: String, kind: ScorecardKind, symbol: String? = nil, rating: Int? = nil, weightPct: Double? = nil,
                active: Bool = true, tradeCount: Int = 0, wins: Int = 0, losses: Int = 0, totalPnL: Double = 0, winRatePct: Double? = nil,
                profitFactor: Double? = nil, avgWin: Double? = nil, avgLoss: Double? = nil) {
        self.id = id ?? "\(kind.rawValue):\(name)"; self.name = name; self.kind = kind; self.symbol = symbol; self.rating = rating
        self.weightPct = weightPct; self.active = active; self.tradeCount = tradeCount; self.wins = wins; self.losses = losses
        self.totalPnL = totalPnL; self.winRatePct = winRatePct; self.profitFactor = profitFactor; self.avgWin = avgWin; self.avgLoss = avgLoss
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let n = c.flexString("name", "strategy", "strategy_name") else { throw c.missing("name", String.self) }
        name = n
        kind = ScorecardKind(rawValue: (c.flexString("kind", "source", "type") ?? "live").lowercased()) ?? .live
        id = c.flexString("id", "strategyId", "strategy_id") ?? "\(kind.rawValue):\(n)"
        symbol = c.flexString("symbol", "underlying")?.uppercased()
        rating = c.flexInt("rating", "stars").map { min(5, max(1, $0)) }
        weightPct = c.flexDouble("weight_pct", "weightPct", "weight")
        active = c.flexBool("active") ?? (c.flexString("status")?.lowercased() != "inactive")
        tradeCount = c.flexInt("trade_count", "tradeCount", "trades", "closed_trades") ?? 0
        wins = c.flexInt("wins") ?? 0; losses = c.flexInt("losses") ?? 0
        totalPnL = c.flexDouble("total_pnl", "totalPnL", "totalPnl", "pnl", "net_pnl") ?? 0
        if let w = c.flexDouble("win_rate_pct", "winRatePct") { winRatePct = w }
        else if let w = c.flexDouble("win_rate", "winRate") { winRatePct = w <= 1 ? w * 100 : w }
        else { winRatePct = nil }
        profitFactor = c.flexDouble("profit_factor", "profitFactor")
        avgWin = c.flexDouble("avg_win", "avgWin"); avgLoss = c.flexDouble("avg_loss", "avgLoss")
    }

    /// Stats from closed P&Ls; no trades -> 0 count / 0 P&L and nil (—) ratios.
    public static func stats(name: String, kind: ScorecardKind, symbol: String? = nil, rating: Int? = nil, weightPct: Double? = nil,
                             active: Bool = true, pnls: [Double]) -> StrategyScorecardRow {
        let w = pnls.filter { $0 > 0 }, l = pnls.filter { $0 < 0 }
        let gw = w.reduce(0, +), gl = abs(l.reduce(0, +))
        return StrategyScorecardRow(name: name, kind: kind, symbol: symbol, rating: rating, weightPct: weightPct, active: active,
                                    tradeCount: pnls.count, wins: w.count, losses: l.count, totalPnL: pnls.reduce(0, +),
                                    winRatePct: pnls.isEmpty ? nil : Double(w.count) / Double(pnls.count) * 100,
                                    profitFactor: gl > 0 ? gw / gl : nil,
                                    avgWin: w.isEmpty ? nil : gw / Double(w.count), avgLoss: l.isEmpty ? nil : -gl / Double(l.count))
    }
}

public struct LiveVsShadowPoint: Codable, Sendable, Equatable, Identifiable {
    public var ts: Date
    public var pnl: Double
    public var pct: Double
    public var id: Date { ts }
    public init(ts: Date, pnl: Double, pct: Double) { self.ts = ts; self.pnl = pnl; self.pct = pct }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let t = c.flexDate("ts", "t", "timestamp", "date", "recorded_at") else { throw c.missing("ts", Date.self) }
        ts = t; pnl = c.flexDouble("pnl", "cum_pnl", "equity", "value") ?? 0; pct = c.flexDouble("pct", "normalizedPct", "normalized_pct", "cum_pct", "return_pct") ?? 0
    }
}

public struct LiveVsShadowCurve: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var kind: ScorecardKind
    public var symbol: String?
    public var points: [LiveVsShadowPoint]
    public init(id: String, label: String, kind: ScorecardKind, symbol: String? = nil, points: [LiveVsShadowPoint]) {
        self.id = id; self.label = label; self.kind = kind; self.symbol = symbol; self.points = points.sorted { $0.ts < $1.ts }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let k = ScorecardKind(rawValue: (c.flexString("kind", "source") ?? "shadow").lowercased()) ?? .shadow
        let sym = c.flexString("symbol")?.uppercased()
        let lbl = c.flexString("label", "name") ?? (k == .live ? "Live Playbook" : "Shadow \(sym ?? "")")
        self.init(id: c.flexString("id") ?? "\(k.rawValue)-\(sym ?? lbl)", label: lbl, kind: k, symbol: sym,
                  points: c.flexArray(LiveVsShadowPoint.self, "points") ?? [])
    }
    public var last: LiveVsShadowPoint? { points.last }
    public func point(nearest d: Date) -> LiveVsShadowPoint? { points.min { abs($0.ts.timeIntervalSince(d)) < abs($1.ts.timeIntervalSince(d)) } }
}

public struct StrategyScorecardResponse: Codable, Sendable, Equatable {
    public var rows: [StrategyScorecardRow]
    public var curves: [LiveVsShadowCurve]
    public var baseEquity: Double?
    public var source: String
    public init(rows: [StrategyScorecardRow], curves: [LiveVsShadowCurve] = [], baseEquity: Double? = nil, source: String = "server") {
        self.rows = rows; self.curves = curves; self.baseEquity = baseEquity; self.source = source
    }
    private struct ServerComparison: Codable {
        struct Series: Codable {
            var live: [LiveVsShadowPoint]?
            var shadowSpy: [LiveVsShadowPoint]?
            var shadowQqq: [LiveVsShadowPoint]?
        }
        var baseEquity: Double?
        var series: Series?
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        rows = c.flexArray(StrategyScorecardRow.self, "rows", "strategies", "scorecard") ?? []
        var decodedCurves = c.flexArray(LiveVsShadowCurve.self, "curves", "live_vs_shadow", "equity_curves") ?? []
        var decodedBase = c.flexDouble("base_equity", "baseEquity")
        if let comp = try? c.decodeIfPresent(ServerComparison.self, forKey: FlexKey("comparison")) {
            if decodedBase == nil { decodedBase = comp.baseEquity }
            if decodedCurves.isEmpty, let s = comp.series {
                let b = decodedBase ?? 0
                let rel: ([LiveVsShadowPoint]) -> [LiveVsShadowPoint] = { pts in
                    b > 0 ? pts.map { LiveVsShadowPoint(ts: $0.ts, pnl: $0.pnl - b, pct: $0.pct) } : pts
                }
                if let live = s.live { decodedCurves.append(LiveVsShadowCurve(id: "live", label: "Live Playbook", kind: .live, symbol: nil, points: rel(live))) }
                if let spy = s.shadowSpy { decodedCurves.append(LiveVsShadowCurve(id: "shadow-SPY", label: "Shadow SPY", kind: .shadow, symbol: "SPY", points: rel(spy))) }
                if let qqq = s.shadowQqq { decodedCurves.append(LiveVsShadowCurve(id: "shadow-QQQ", label: "Shadow QQQ", kind: .shadow, symbol: "QQQ", points: rel(qqq))) }
            }
        }
        curves = decodedCurves
        baseEquity = decodedBase
        source = c.flexString("source") ?? "server"
    }
    public static let empty = StrategyScorecardResponse(rows: [], source: "empty")
    public var liveRows: [StrategyScorecardRow] { rows.filter { $0.kind == .live } }
    public var shadowRows: [StrategyScorecardRow] { rows.filter { $0.kind == .shadow } }
    public var isEmpty: Bool { rows.isEmpty && curves.isEmpty }
}

public enum StrategyScorecard {
    /// Cumulative P&L curve from (date, pnl) events; pct relative to `base`.
    public static func curve(id: String, label: String, kind: ScorecardKind, symbol: String?, events: [(Date, Double)], base: Double) -> LiveVsShadowCurve {
        var cum = 0.0
        let pts = events.sorted { $0.0 < $1.0 }.map { e -> LiveVsShadowPoint in
            cum += e.1; return LiveVsShadowPoint(ts: e.0, pnl: cum, pct: base > 0 ? cum / base * 100 : 0)
        }
        return LiveVsShadowCurve(id: id, label: label, kind: kind, symbol: symbol, points: pts)
    }

    /// Local fallback: live strategies (ratings/weights) + real closed trades, and SPY/QQQ shadow strategies.
    public static func local(hub: PortfolioHub, shadow: [ShadowStrategy]) -> StrategyScorecardResponse {
        let closed = hub.trades.filter { !$0.isOpen && $0.pnl != nil }
        var rows: [StrategyScorecardRow] = hub.strategies.map { s in
            let p = closed.filter { $0.strategy == s.name }.compactMap(\.pnl)
            return .stats(name: s.name, kind: .live, rating: s.rating, weightPct: s.weightPct, active: s.active, pnls: p)
        }
        let named = Set(hub.strategies.map(\.name))
        let orphan = closed.filter { !named.contains($0.strategy ?? "") }.compactMap(\.pnl)
        if !orphan.isEmpty { rows.append(.stats(name: "Unlabeled", kind: .live, pnls: orphan)) }
        let sh = ShadowLeaderboard.spyQqqOnly(shadow)
        for s in sh {
            let syms = Set(s.trades.map { $0.symbol.uppercased() })
            if s.trades.isEmpty {
                rows.append(StrategyScorecardRow(id: "shadow:\(s.id)", name: s.name, kind: .shadow, tradeCount: s.tradeCount,
                                                 totalPnL: s.virtualPnL, winRatePct: s.tradeCount > 0 ? s.winRate * 100 : nil))
            } else {
                var r = StrategyScorecardRow.stats(name: s.name, kind: .shadow, symbol: syms.count == 1 ? syms.first : nil, pnls: s.trades.map(\.pnl))
                r.id = "shadow:\(s.id)"; rows.append(r)
            }
        }
        let base = max(1, (hub.account?.totalEquity ?? 0) - closed.compactMap(\.pnl).reduce(0, +))
        let baseOrNil: Double? = hub.account == nil ? nil : base
        let b = baseOrNil ?? 1000
        var curves: [LiveVsShadowCurve] = []
        let liveEvents = closed.compactMap { t in t.pnl.map { (t.closedAt ?? t.openedAt ?? Date.distantPast, $0) } }
        curves.append(curve(id: "live", label: "Live Playbook", kind: .live, symbol: nil, events: liveEvents, base: b))
        for sym in ["SPY", "QQQ"] {
            let ev = sh.flatMap { $0.trades }.filter { $0.symbol.uppercased() == sym }.map { ($0.closedAt, $0.pnl) }
            curves.append(curve(id: "shadow-\(sym)", label: "Shadow \(sym)", kind: .shadow, symbol: sym, events: ev, base: b))
        }
        return StrategyScorecardResponse(rows: rows, curves: curves, baseEquity: baseOrNil, source: "local")
    }

    /// Server answer when it has rows; otherwise (or on failure) the local computation.
    public static func resolve(server: StrategyScorecardResponse?, hub: PortfolioHub, shadow: [ShadowStrategy]) -> StrategyScorecardResponse {
        let local = local(hub: hub, shadow: shadow)
        guard var s = server, !s.rows.isEmpty else { return local }
        if s.curves.isEmpty { s.curves = local.curves }
        return s
    }
}
