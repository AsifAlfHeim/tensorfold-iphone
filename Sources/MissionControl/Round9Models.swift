import Foundation

// MARK: - Round 9: cashflows, blotter, weekly scorecard + pure calculators (expected move, what-if, pre-flight,
// session phase, milestones, trade recap, split-view layout). Wire format is snake_case; decoders are tolerant and
// reuse the Round 8 `R8Key` helpers (numbers may arrive as strings).

// MARK: Cashflows (/api/portfolio/cashflows)

public enum CashflowType: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case deposit, withdrawal
    public var id: String { rawValue }
    public init(from decoder: Decoder) throws {
        let raw = ((try? decoder.singleValueContainer().decode(String.self)) ?? "").lowercased()
        self = raw.hasPrefix("with") ? .withdrawal : .deposit
    }
    public var label: String { self == .deposit ? "Deposit" : "Withdrawal" }
    /// +1 for deposits, -1 for withdrawals.
    public var sign: Double { self == .deposit ? 1 : -1 }
}

public struct PortfolioCashflow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var occurredAt: Date
    /// Always stored positive; direction is `flowType`.
    public var amount: Double
    public var flowType: CashflowType
    public var note: String
    public var createdAt: Date?

    public init(id: String, occurredAt: Date, amount: Double, flowType: CashflowType, note: String = "", createdAt: Date? = nil) {
        self.id = id; self.occurredAt = occurredAt; self.amount = abs(amount); self.flowType = flowType; self.note = note
        self.createdAt = createdAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = c.r8String("id") ?? UUID().uuidString
        occurredAt = c.r8(Date.self, "occurred_at", "timestamp") ?? Date(timeIntervalSince1970: 0)
        let raw = c.r8Double("amount", "cash_flow") ?? 0
        if let t = c.r8(CashflowType.self, "flow_type", "type") { flowType = t } else { flowType = raw < 0 ? .withdrawal : .deposit }
        amount = abs(raw); note = c.r8String("note") ?? ""; createdAt = c.r8(Date.self, "created_at")
    }
    private enum CK: String, CodingKey { case id, occurred_at, amount, flow_type, note, created_at }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(id, forKey: .id); try c.encode(occurredAt, forKey: .occurred_at); try c.encode(amount, forKey: .amount)
        try c.encode(flowType, forKey: .flow_type); try c.encode(note, forKey: .note); try c.encodeIfPresent(createdAt, forKey: .created_at)
    }
    /// Signed amount: deposits positive, withdrawals negative.
    public var signedAmount: Double { amount * flowType.sign }
}

public struct CashflowSummary: Codable, Sendable, Equatable {
    public var netCashflowUsd, totalDepositsUsd, totalWithdrawalsUsd: Double
    public var count: Int
    public init(netCashflowUsd: Double = 0, totalDepositsUsd: Double = 0, totalWithdrawalsUsd: Double = 0, count: Int = 0) {
        self.netCashflowUsd = netCashflowUsd; self.totalDepositsUsd = totalDepositsUsd
        self.totalWithdrawalsUsd = totalWithdrawalsUsd; self.count = count
    }
    public static func compute(_ flows: [PortfolioCashflow]) -> CashflowSummary {
        let d = flows.filter { $0.flowType == .deposit }.reduce(0) { $0 + $1.amount }
        let w = flows.filter { $0.flowType == .withdrawal }.reduce(0) { $0 + $1.amount }
        return CashflowSummary(netCashflowUsd: d - w, totalDepositsUsd: d, totalWithdrawalsUsd: w, count: flows.count)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        netCashflowUsd = c.r8Double("net_cashflow_usd") ?? 0; totalDepositsUsd = c.r8Double("total_deposits_usd") ?? 0
        totalWithdrawalsUsd = c.r8Double("total_withdrawals_usd") ?? 0; count = Int(c.r8Double("count") ?? 0)
    }
    private enum CK: String, CodingKey { case net_cashflow_usd, total_deposits_usd, total_withdrawals_usd, count }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(netCashflowUsd, forKey: .net_cashflow_usd); try c.encode(totalDepositsUsd, forKey: .total_deposits_usd)
        try c.encode(totalWithdrawalsUsd, forKey: .total_withdrawals_usd); try c.encode(count, forKey: .count)
    }
}

public struct CashflowsResponse: Decodable, Sendable, Equatable {
    public var cashflows: [PortfolioCashflow]
    public var summary: CashflowSummary
    public init(cashflows: [PortfolioCashflow], summary: CashflowSummary? = nil) {
        self.cashflows = cashflows.sorted { $0.occurredAt > $1.occurredAt }
        self.summary = summary ?? .compute(cashflows)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        guard let flows = c.r8([PortfolioCashflow].self, "cashflows", "items") else {
            throw MissionControlError.decoding("Missing or invalid cashflows")
        }
        self.init(cashflows: flows, summary: c.r8(CashflowSummary.self, "summary"))
    }
    public static let empty = CashflowsResponse(cashflows: [])
}

/// POST 201 `{ ok, cashflow, summary }` / DELETE 200 `{ ok, deleted_id, summary }`.
public struct CashflowMutationResult: Decodable, Sendable, Equatable {
    public var ok: Bool
    public var cashflow: PortfolioCashflow?
    public var deletedId: String?
    public var summary: CashflowSummary?
    public init(ok: Bool, cashflow: PortfolioCashflow? = nil, deletedId: String? = nil, summary: CashflowSummary? = nil) {
        self.ok = ok; self.cashflow = cashflow; self.deletedId = deletedId; self.summary = summary
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        ok = c.r8(Bool.self, "ok") ?? true; cashflow = c.r8(PortfolioCashflow.self, "cashflow")
        deletedId = c.r8String("deleted_id"); summary = c.r8(CashflowSummary.self, "summary")
    }
}

public struct CashflowCreateRequest: Encodable, Sendable, Equatable {
    public var amount: Double
    public var flowType: CashflowType
    public var occurredAt: Date?
    public var note: String
    public init(amount: Double, flowType: CashflowType, occurredAt: Date? = nil, note: String = "") {
        self.amount = abs(amount); self.flowType = flowType; self.occurredAt = occurredAt; self.note = note
    }
    private enum CK: String, CodingKey { case amount, flow_type, occurred_at, note }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(amount, forKey: .amount); try c.encode(flowType, forKey: .flow_type)
        try c.encodeIfPresent(occurredAt, forKey: .occurred_at); try c.encode(note, forKey: .note)
    }
}

/// `cashflow_summary` from the enhanced /api/portfolio/history (or computed locally).
public struct CashflowAdjustedSummary: Codable, Sendable, Equatable {
    public var netCashflowUsd, totalDepositsUsd, totalWithdrawalsUsd: Double
    public var tradingPnlUsd, tradingReturnPct, rawChangeUsd, rawReturnPct: Double
    public var highWaterMarkUsd, drawdownFromHwmPct: Double
    public init(netCashflowUsd: Double = 0, totalDepositsUsd: Double = 0, totalWithdrawalsUsd: Double = 0, tradingPnlUsd: Double = 0,
                tradingReturnPct: Double = 0, rawChangeUsd: Double = 0, rawReturnPct: Double = 0, highWaterMarkUsd: Double = 0,
                drawdownFromHwmPct: Double = 0) {
        self.netCashflowUsd = netCashflowUsd; self.totalDepositsUsd = totalDepositsUsd; self.totalWithdrawalsUsd = totalWithdrawalsUsd
        self.tradingPnlUsd = tradingPnlUsd; self.tradingReturnPct = tradingReturnPct; self.rawChangeUsd = rawChangeUsd
        self.rawReturnPct = rawReturnPct; self.highWaterMarkUsd = highWaterMarkUsd; self.drawdownFromHwmPct = drawdownFromHwmPct
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        netCashflowUsd = c.r8Double("net_cashflow_usd") ?? 0; totalDepositsUsd = c.r8Double("total_deposits_usd") ?? 0
        totalWithdrawalsUsd = c.r8Double("total_withdrawals_usd") ?? 0; tradingPnlUsd = c.r8Double("trading_pnl_usd") ?? 0
        tradingReturnPct = c.r8Double("trading_return_pct") ?? 0; rawChangeUsd = c.r8Double("raw_change_usd") ?? 0
        rawReturnPct = c.r8Double("raw_return_pct") ?? 0; highWaterMarkUsd = c.r8Double("high_water_mark_usd") ?? 0
        drawdownFromHwmPct = c.r8Double("drawdown_from_hwm_pct") ?? 0
    }
    private enum CK: String, CodingKey {
        case net_cashflow_usd, total_deposits_usd, total_withdrawals_usd, trading_pnl_usd, trading_return_pct, raw_change_usd,
             raw_return_pct, high_water_mark_usd, drawdown_from_hwm_pct
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(netCashflowUsd, forKey: .net_cashflow_usd); try c.encode(totalDepositsUsd, forKey: .total_deposits_usd)
        try c.encode(totalWithdrawalsUsd, forKey: .total_withdrawals_usd); try c.encode(tradingPnlUsd, forKey: .trading_pnl_usd)
        try c.encode(tradingReturnPct, forKey: .trading_return_pct); try c.encode(rawChangeUsd, forKey: .raw_change_usd)
        try c.encode(rawReturnPct, forKey: .raw_return_pct); try c.encode(highWaterMarkUsd, forKey: .high_water_mark_usd)
        try c.encode(drawdownFromHwmPct, forKey: .drawdown_from_hwm_pct)
    }
}

/// The additive Round 9 fields of /api/portfolio/history, decoded from the same body without touching Round 1's model.
public struct PortfolioHistoryCashflowExtras: Decodable, Sendable, Equatable {
    public var cashflows: [PortfolioCashflow]
    public var cashflowSummary: CashflowAdjustedSummary?
    public init(cashflows: [PortfolioCashflow] = [], cashflowSummary: CashflowAdjustedSummary? = nil) {
        self.cashflows = cashflows; self.cashflowSummary = cashflowSummary
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        cashflows = c.r8([PortfolioCashflow].self, "cashflows") ?? []
        cashflowSummary = c.r8(CashflowAdjustedSummary.self, "cashflow_summary")
    }
}

public enum EquityDisplayMode: String, Sendable, CaseIterable, Identifiable {
    case rawEquity = "raw", tradingReturn = "trading"
    public var id: String { rawValue }
    public var label: String { self == .rawEquity ? "Raw Equity" : "Trading Return %" }
}

public struct TradingReturnPoint: Sendable, Equatable, Identifiable {
    public var id: Date { at }
    public var at: Date
    public var equity: Double
    public var cumulativeCashflow: Double
    /// Time-weighted trading return since the first point, percent.
    public var tradingReturnPct: Double
}

public enum CashflowMath {
    /// Time-weighted return: each sub-period return is `(E_i - CF_i - E_{i-1}) / E_{i-1}` where `CF_i` is the net cash
    /// that arrived in (t_{i-1}, t_i]. Deposits never count as trading gains.
    public static func tradingSeries(points: [PortfolioHistoryPoint], cashflows: [PortfolioCashflow]) -> [TradingReturnPoint] {
        let pts = points.sorted { $0.recordedAt < $1.recordedAt }
        guard let first = pts.first else { return [] }
        var out = [TradingReturnPoint(at: first.recordedAt, equity: first.totalEquity, cumulativeCashflow: 0, tradingReturnPct: 0)]
        var growth = 1.0, cum = 0.0
        for i in 1..<max(pts.count, 1) where i < pts.count {
            let prev = pts[i - 1], cur = pts[i]
            let cf = cashflows.filter { $0.occurredAt > prev.recordedAt && $0.occurredAt <= cur.recordedAt }.reduce(0) { $0 + $1.signedAmount }
            cum += cf
            if prev.totalEquity > 0 { growth *= 1 + (cur.totalEquity - cf - prev.totalEquity) / prev.totalEquity }
            out.append(TradingReturnPoint(at: cur.recordedAt, equity: cur.totalEquity, cumulativeCashflow: cum, tradingReturnPct: (growth - 1) * 100))
        }
        return out
    }

    /// Cashflow-adjusted summary over the window of `points`. Only flows inside the window adjust P&L.
    public static func summary(points: [PortfolioHistoryPoint], cashflows: [PortfolioCashflow]) -> CashflowAdjustedSummary {
        let pts = points.sorted { $0.recordedAt < $1.recordedAt }
        guard let first = pts.first, let last = pts.last else { return CashflowAdjustedSummary() }
        let inWindow = cashflows.filter { $0.occurredAt > first.recordedAt && $0.occurredAt <= last.recordedAt }
        let s = CashflowSummary.compute(inWindow)
        let raw = last.totalEquity - first.totalEquity
        let series = tradingSeries(points: pts, cashflows: cashflows)
        let hwm = highWaterMark(series)
        return CashflowAdjustedSummary(netCashflowUsd: s.netCashflowUsd, totalDepositsUsd: s.totalDepositsUsd,
                                       totalWithdrawalsUsd: s.totalWithdrawalsUsd, tradingPnlUsd: raw - s.netCashflowUsd,
                                       tradingReturnPct: series.last?.tradingReturnPct ?? 0, rawChangeUsd: raw,
                                       rawReturnPct: first.totalEquity > 0 ? raw / first.totalEquity * 100 : 0,
                                       highWaterMarkUsd: hwm, drawdownFromHwmPct: drawdownPct(current: last.totalEquity, hwm: hwm))
    }

    /// HWM of equity net of later deposits: a deposit raises the HWM by its amount so it never fakes a new high or a drawdown.
    public static func highWaterMark(_ series: [TradingReturnPoint]) -> Double {
        guard let last = series.last else { return 0 }
        // Express every point in "current capital" terms by adding cash that arrived after it.
        return series.map { $0.equity + (last.cumulativeCashflow - $0.cumulativeCashflow) }.max() ?? last.equity
    }

    public static func drawdownPct(current: Double, hwm: Double) -> Double {
        guard hwm > 0, current < hwm else { return 0 }
        return (current - hwm) / hwm * 100
    }
}

// MARK: Blotter (/api/blotter)

public enum BlotterCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case all, trades, signals, alerts, system
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    public init(from decoder: Decoder) throws {
        let raw = ((try? decoder.singleValueContainer().decode(String.self)) ?? "").lowercased()
        switch raw {
        case "trade", "trades": self = .trades
        case "signal", "signals": self = .signals
        case "alert", "alerts": self = .alerts
        case "all": self = .all
        default: self = .system
        }
    }
}

public enum BlotterSeverity: String, Codable, Sendable, CaseIterable {
    case info, success, warn, critical
    public init(from decoder: Decoder) throws {
        let raw = ((try? decoder.singleValueContainer().decode(String.self)) ?? "").lowercased()
        switch raw { case "success", "ok": self = .success; case "warn", "warning": self = .warn
        case "critical", "error": self = .critical; default: self = .info }
    }
}

public struct BlotterEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var timestamp: Date
    public var category: BlotterCategory
    public var severity: BlotterSeverity
    public var symbol: String?
    public var title: String
    public var detail: String
    public var source: String
    public var pnlUsd: Double?
    public init(id: String, timestamp: Date, category: BlotterCategory, severity: BlotterSeverity = .info, symbol: String? = nil,
                title: String, detail: String = "", source: String = "", pnlUsd: Double? = nil) {
        self.id = id; self.timestamp = timestamp; self.category = category; self.severity = severity; self.symbol = symbol
        self.title = title; self.detail = detail; self.source = source; self.pnlUsd = pnlUsd
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = c.r8String("id") ?? UUID().uuidString
        timestamp = c.r8(Date.self, "timestamp", "ts", "created_at") ?? Date(timeIntervalSince1970: 0)
        category = c.r8(BlotterCategory.self, "category") ?? .system; severity = c.r8(BlotterSeverity.self, "severity") ?? .info
        symbol = c.r8String("symbol"); title = c.r8String("title") ?? ""; detail = c.r8String("detail") ?? ""
        source = c.r8String("source") ?? ""; pnlUsd = c.r8Double("pnl_usd")
    }
    private enum CK: String, CodingKey { case id, timestamp, category, severity, symbol, title, detail, source, pnl_usd }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(id, forKey: .id); try c.encode(timestamp, forKey: .timestamp); try c.encode(category, forKey: .category)
        try c.encode(severity, forKey: .severity); try c.encodeIfPresent(symbol, forKey: .symbol); try c.encode(title, forKey: .title)
        try c.encode(detail, forKey: .detail); try c.encode(source, forKey: .source); try c.encodeIfPresent(pnlUsd, forKey: .pnl_usd)
    }
}

public struct BlotterResponse: Decodable, Sendable, Equatable {
    public var generatedAt: Date?
    public var category: BlotterCategory
    public var counts: [BlotterCategory: Int]
    /// Newest first.
    public var events: [BlotterEvent]
    public init(generatedAt: Date? = nil, category: BlotterCategory = .all, counts: [BlotterCategory: Int]? = nil, events: [BlotterEvent]) {
        self.generatedAt = generatedAt; self.category = category
        self.events = events.sorted { $0.timestamp > $1.timestamp }
        self.counts = counts ?? BlotterResponse.count(events)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        let ev = c.r8([BlotterEvent].self, "events", "items") ?? []
        var counts: [BlotterCategory: Int]?
        if let raw = c.r8([String: Int].self, "counts") {
            var m: [BlotterCategory: Int] = [:]
            for (k, v) in raw { if let cat = BlotterCategory(rawValue: k) { m[cat] = v } }
            counts = m
        }
        self.init(generatedAt: c.r8(Date.self, "generated_at"), category: c.r8(BlotterCategory.self, "category") ?? .all,
                  counts: counts, events: ev)
    }
    public static func count(_ events: [BlotterEvent]) -> [BlotterCategory: Int] {
        var m: [BlotterCategory: Int] = [.all: events.count, .trades: 0, .signals: 0, .alerts: 0, .system: 0]
        for e in events where e.category != .all { m[e.category, default: 0] += 1 }
        return m
    }
    public func filtered(_ cat: BlotterCategory) -> [BlotterEvent] { cat == .all ? events : events.filter { $0.category == cat } }
    public func count(for cat: BlotterCategory) -> Int { counts[cat] ?? filtered(cat).count }
    public static let empty = BlotterResponse(events: [])
}

// MARK: Weekly scorecard (/api/scorecard/weekly)

public struct WeeklyStrategyLine: Codable, Sendable, Equatable {
    public var name: String
    public var pnlUsd, winRatePct: Double
    public var trades: Int
    public init(name: String, pnlUsd: Double, winRatePct: Double, trades: Int) {
        self.name = name; self.pnlUsd = pnlUsd; self.winRatePct = winRatePct; self.trades = trades
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        name = c.r8String("name", "strategy") ?? "—"; pnlUsd = c.r8Double("pnl_usd") ?? 0
        winRatePct = c.r8Double("win_rate_pct") ?? 0; trades = Int(c.r8Double("trades") ?? 0)
    }
    private enum CK: String, CodingKey { case name, pnl_usd, win_rate_pct, trades }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(name, forKey: .name); try c.encode(pnlUsd, forKey: .pnl_usd)
        try c.encode(winRatePct, forKey: .win_rate_pct); try c.encode(trades, forKey: .trades)
    }
}

public struct WeeklyProviderSpend: Codable, Sendable, Equatable, Identifiable {
    public var provider: String
    public var spendUsd: Double
    public var id: String { provider }
    public init(provider: String, spendUsd: Double) { self.provider = provider; self.spendUsd = spendUsd }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        provider = c.r8String("provider") ?? "other"; spendUsd = c.r8Double("spend_usd") ?? 0
    }
    private enum CK: String, CodingKey { case provider, spend_usd }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(provider, forKey: .provider); try c.encode(spendUsd, forKey: .spend_usd)
    }
}

public struct WeeklyScorecard: Decodable, Sendable, Equatable {
    public var weekStart, weekEnd, label: String
    public var generatedAt: Date?
    public var availableWeeks: [String]
    public var tradingPnlUsd, tradingReturnPct, netCashflowUsd, startEquityUsd, endEquityUsd: Double
    public var tradeCount, winCount, lossCount: Int
    public var winRatePct: Double
    public var bestStrategy, worstStrategy: WeeklyStrategyLine?
    public var livePnlUsd, shadowPnlUsd, liveShadowDeltaUsd: Double
    public var aiSpendTotalUsd: Double
    public var aiSpendByProvider: [WeeklyProviderSpend]
    public var summaryNote: String

    public init(weekStart: String, weekEnd: String, label: String, generatedAt: Date? = nil, availableWeeks: [String] = [],
                tradingPnlUsd: Double, tradingReturnPct: Double, netCashflowUsd: Double, startEquityUsd: Double, endEquityUsd: Double,
                tradeCount: Int, winCount: Int, lossCount: Int, winRatePct: Double? = nil, bestStrategy: WeeklyStrategyLine? = nil,
                worstStrategy: WeeklyStrategyLine? = nil, livePnlUsd: Double = 0, shadowPnlUsd: Double = 0,
                aiSpendByProvider: [WeeklyProviderSpend] = [], summaryNote: String = "") {
        self.weekStart = weekStart; self.weekEnd = weekEnd; self.label = label; self.generatedAt = generatedAt
        self.availableWeeks = availableWeeks; self.tradingPnlUsd = tradingPnlUsd; self.tradingReturnPct = tradingReturnPct
        self.netCashflowUsd = netCashflowUsd; self.startEquityUsd = startEquityUsd; self.endEquityUsd = endEquityUsd
        self.tradeCount = tradeCount; self.winCount = winCount; self.lossCount = lossCount
        self.winRatePct = winRatePct ?? (tradeCount > 0 ? Double(winCount) / Double(tradeCount) * 100 : 0)
        self.bestStrategy = bestStrategy; self.worstStrategy = worstStrategy
        self.livePnlUsd = livePnlUsd; self.shadowPnlUsd = shadowPnlUsd; self.liveShadowDeltaUsd = livePnlUsd - shadowPnlUsd
        self.aiSpendByProvider = aiSpendByProvider; self.aiSpendTotalUsd = aiSpendByProvider.reduce(0) { $0 + $1.spendUsd }
        self.summaryNote = summaryNote
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        weekStart = c.r8String("week_start") ?? ""; weekEnd = c.r8String("week_end") ?? ""
        label = c.r8String("label") ?? weekStart; generatedAt = c.r8(Date.self, "generated_at")
        availableWeeks = c.r8([String].self, "available_weeks") ?? []
        tradingPnlUsd = c.r8Double("trading_pnl_usd") ?? 0; tradingReturnPct = c.r8Double("trading_return_pct") ?? 0
        netCashflowUsd = c.r8Double("net_cashflow_usd") ?? 0; startEquityUsd = c.r8Double("start_equity_usd") ?? 0
        endEquityUsd = c.r8Double("end_equity_usd") ?? 0
        tradeCount = Int(c.r8Double("trade_count") ?? 0); winCount = Int(c.r8Double("win_count") ?? 0)
        lossCount = Int(c.r8Double("loss_count") ?? 0)
        winRatePct = c.r8Double("win_rate_pct") ?? (tradeCount > 0 ? Double(winCount) / Double(tradeCount) * 100 : 0)
        bestStrategy = c.r8(WeeklyStrategyLine.self, "best_strategy"); worstStrategy = c.r8(WeeklyStrategyLine.self, "worst_strategy")
        livePnlUsd = 0; shadowPnlUsd = 0; liveShadowDeltaUsd = 0
        if let lv = try? c.nestedContainer(keyedBy: R8Key.self, forKey: R8Key("live_vs_shadow")) {
            livePnlUsd = lv.r8Double("live_pnl_usd") ?? 0; shadowPnlUsd = lv.r8Double("shadow_pnl_usd") ?? 0
            liveShadowDeltaUsd = lv.r8Double("delta_usd") ?? (livePnlUsd - shadowPnlUsd)
        }
        aiSpendTotalUsd = 0; aiSpendByProvider = []
        if let ai = try? c.nestedContainer(keyedBy: R8Key.self, forKey: R8Key("ai_spend")) {
            aiSpendByProvider = ai.r8([WeeklyProviderSpend].self, "by_provider") ?? []
            aiSpendTotalUsd = ai.r8Double("total_usd") ?? aiSpendByProvider.reduce(0) { $0 + $1.spendUsd }
        }
        summaryNote = c.r8String("summary_note") ?? ""
    }
    public var isEmpty: Bool { weekStart.isEmpty }
    public static let empty = WeeklyScorecard(weekStart: "", weekEnd: "", label: "", tradingPnlUsd: 0, tradingReturnPct: 0,
                                              netCashflowUsd: 0, startEquityUsd: 0, endEquityUsd: 0, tradeCount: 0, winCount: 0, lossCount: 0)

    /// Monday (ET) of the week containing `date`, `yyyy-MM-dd`.
    public static func weekStart(for date: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return R9Format.day(start)
    }
}

enum R9Format {
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    static func parseDay(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)
    }
}

// MARK: Expected move cone (1σ)

public enum ExpectedMoveSource: String, Sendable, Equatable {
    case atmIV = "ATM IV", straddle = "ATM Straddle", vix = "VIX 1σ", historical = "Est. HV"
    public var tag: String { rawValue }
}

public struct ExpectedMove: Sendable, Equatable {
    public var symbol: String
    public var reference: Double
    public var moveUsd: Double
    public var source: ExpectedMoveSource
    public var upper: Double { reference + moveUsd }
    public var lower: Double { reference - moveUsd }
    public var movePct: Double { reference > 0 ? moveUsd / reference * 100 : 0 }
    /// `±$X.XX (±Y.YY%)`
    public var label: String { String(format: "±$%.2f (±%.2f%%)", moveUsd, movePct) }
}

public enum ExpectedMoveEngine {
    public static let tradingDays = 252.0
    public static let supported: Set<String> = ["SPY", "QQQ"]
    /// QQQ typically runs ~1.25x the S&P implied vol when only VIX is available.
    static func vixBeta(_ s: String) -> Double { s == "QQQ" ? 1.25 : 1.0 }

    /// Priority: ATM straddle (×0.85 ≈ 1σ) → ATM IV → VIX scaled → realized vol from closes. IV/VIX are annualized
    /// fractions or percents (values > 3 are treated as percents).
    public static func compute(symbol: String, reference: Double, atmIV: Double? = nil, straddle: Double? = nil, vix: Double? = nil,
                               closes: [Double] = []) -> ExpectedMove? {
        let sym = symbol.uppercased()
        guard reference > 0, reference.isFinite else { return nil }
        func frac(_ v: Double) -> Double { v > 3 ? v / 100 : v }
        let daily = 1 / tradingDays.squareRoot()
        if let s = straddle, s > 0 { return ExpectedMove(symbol: sym, reference: reference, moveUsd: s * 0.85, source: .straddle) }
        if let iv = atmIV, iv > 0 { return ExpectedMove(symbol: sym, reference: reference, moveUsd: reference * frac(iv) * daily, source: .atmIV) }
        if let v = vix, v > 0 {
            return ExpectedMove(symbol: sym, reference: reference, moveUsd: reference * frac(v) * vixBeta(sym) * daily, source: .vix)
        }
        if let hv = realizedDailyVol(closes), hv > 0 { return ExpectedMove(symbol: sym, reference: reference, moveUsd: reference * hv, source: .historical) }
        return nil
    }

    /// Sample stdev of log returns (needs ≥ 3 closes).
    public static func realizedDailyVol(_ closes: [Double]) -> Double? {
        let c = closes.filter { $0 > 0 }
        guard c.count >= 3 else { return nil }
        let r = zip(c.dropFirst(), c).map { log($0 / $1) }
        let mean = r.reduce(0, +) / Double(r.count)
        let v = r.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(r.count - 1)
        return v.squareRoot()
    }
}

// MARK: What-if move slider

public struct WhatIfResult: Sendable, Equatable {
    public var movePct: Double
    public var projectedPrice: Double
    public var pnlUsd: Double
    public var positionPct: Double
    public var accountPct: Double
}

public enum WhatIfEngine {
    public static let range: ClosedRange<Double> = -5...5
    public static let presets: [Double] = [-2, -1, -0.5, 0.5, 1, 2]

    public static func clamp(_ pct: Double) -> Double { min(max(pct, range.lowerBound), range.upperBound) }

    /// Linear (delta-1) projection. `multiplier` = 100 for option contracts with `delta` per share; equities use 1/1.
    public static func project(movePct: Double, underlying: Double, quantity: Double, isLong: Bool = true, positionValue: Double? = nil,
                               delta: Double = 1, multiplier: Double = 1, accountEquity: Double) -> WhatIfResult {
        let m = clamp(movePct)
        let dPrice = underlying * m / 100
        let pnl = dPrice * delta * quantity * multiplier * (isLong ? 1 : -1)
        let basis = positionValue ?? abs(underlying * quantity * multiplier)
        return WhatIfResult(movePct: m, projectedPrice: underlying + dPrice, pnlUsd: pnl,
                            positionPct: basis > 0 ? pnl / basis * 100 : 0,
                            accountPct: accountEquity > 0 ? pnl / accountEquity * 100 : 0)
    }

    /// Exact repricing (e.g. Black-Scholes payoff): P&L change between the current and projected underlying.
    public static func project(movePct: Double, underlying: Double, basis: Double, accountEquity: Double,
                               pnlAt: (Double) -> Double) -> WhatIfResult {
        let m = clamp(movePct)
        let projected = underlying * (1 + m / 100)
        let pnl = pnlAt(projected) - pnlAt(underlying)
        return WhatIfResult(movePct: m, projectedPrice: projected, pnlUsd: pnl, positionPct: basis > 0 ? pnl / basis * 100 : 0,
                            accountPct: accountEquity > 0 ? pnl / accountEquity * 100 : 0)
    }

    public static func project(_ p: PositionMonitor, movePct: Double, accountEquity: Double) -> WhatIfResult {
        project(movePct: movePct, underlying: p.last, quantity: p.quantity, isLong: p.side == .long, accountEquity: accountEquity)
    }
}

// MARK: Pre-flight (5-point guardrail)

public enum PreFlightStatus: String, Sendable, Equatable, Comparable {
    case pass, warn, fail
    var rank: Int { self == .pass ? 0 : self == .warn ? 1 : 2 }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

public enum PreFlightCheckKind: String, Sendable, CaseIterable, Identifiable {
    case riskSizing, dailyLoss, sessionWindow, spreadLiquidity, pdtBuyingPower
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .riskSizing: return "Sizing / Buying Power"
        case .dailyLoss: return "Daily Loss Limit"
        case .sessionWindow: return "Session Window / 3:20 PM Closeout"
        case .spreadLiquidity: return "Spread / Liquidity"
        case .pdtBuyingPower: return "Buying Power"
        }
    }
}

public struct PreFlightCheck: Sendable, Equatable, Identifiable {
    public var kind: PreFlightCheckKind
    public var status: PreFlightStatus
    public var detail: String
    public var id: String { kind.id }
}

public struct PreFlightInput: Sendable, Equatable {
    public var riskUsd: Double
    public var accountEquity: Double
    public var maxRiskPct: Double
    public var dayPnlUsd: Double
    public var dailyLossLimitPct: Double
    public var now: Date
    public var spreadPct: Double?
    public var dayTradesUsed: Int
    public var buyingPower: Double
    public var costUsd: Double
    /// Days to expiry of the checked contract; nil = unknown. Dec 28: only 0DTE must be flat by 3:20 PM ET.
    public var dteDays: Double? = nil
    public init(riskUsd: Double, accountEquity: Double, maxRiskPct: Double = 2, dayPnlUsd: Double = 0, dailyLossLimitPct: Double = 25,
                now: Date, spreadPct: Double? = nil, dayTradesUsed: Int = 0, buyingPower: Double, costUsd: Double, dteDays: Double? = nil) {
        self.riskUsd = riskUsd; self.accountEquity = accountEquity; self.maxRiskPct = maxRiskPct; self.dayPnlUsd = dayPnlUsd
        self.dailyLossLimitPct = dailyLossLimitPct; self.now = now; self.spreadPct = spreadPct; self.dayTradesUsed = dayTradesUsed
        self.buyingPower = buyingPower; self.costUsd = costUsd; self.dteDays = dteDays
    }
}

public struct PreFlightReport: Sendable, Equatable {
    public var checks: [PreFlightCheck]
    public var overall: PreFlightStatus { checks.map(\.status).max() ?? .pass }
    public var passCount: Int { checks.filter { $0.status == .pass }.count }
    public var summary: String { "\(passCount)/\(checks.count)" }
}

public enum PreFlightEngine {
    public static let pdtEquityThreshold = 25_000.0
    public static func evaluate(_ i: PreFlightInput) -> PreFlightReport {
        var out: [PreFlightCheck] = []
        // Dec 28: no per-trade cap. Sizing is checked against available buying power only.
        let exposure = max(i.riskUsd, i.costUsd)
        out.append(PreFlightCheck(kind: .riskSizing, status: exposure <= i.buyingPower ? .pass : .fail,
                                  detail: String(format: "$%.0f risk · $%.0f buying power · no per-trade cap", exposure, i.buyingPower)))
        // Strict 25% daily equity loss cap: realized + unrealized drawdown vs day-start equity.
        let drawdown = max(0, -i.dayPnlUsd)
        let dayStart = i.accountEquity + drawdown
        let lossPct = dayStart > 0 ? drawdown / dayStart * 100 : 0
        out.append(PreFlightCheck(kind: .dailyLoss, status: lossPct >= i.dailyLossLimitPct ? .fail : lossPct >= i.dailyLossLimitPct * 0.7 ? .warn : .pass,
                                  detail: String(format: "Down %.2f%% of day-start equity (limit %.0f%%)", lossPct, i.dailyLossLimitPct)))
        let phase = SessionPhaseEngine.phase(at: i.now)
        let zeroDte = (i.dteDays ?? 0) <= 0
        let sess: PreFlightStatus
        var sessDetail = "\(phase.label(at: i.now)) phase"
        switch phase {
        case .openDrive, .prime: sess = .pass
        case .midday: sess = .warn
        case .closeout, .afterHours:
            if zeroDte { sess = .fail; sessDetail = "\(phase.label(at: i.now)) · 0DTE must be flat by \(ExchangeSession(i.now).cutoff)" }
            else { sess = .pass; sessDetail = "\(phase.label(at: i.now)) · non-0DTE swing may hold past close" }
        default: sess = .fail
        }
        out.append(PreFlightCheck(kind: .sessionWindow, status: sess, detail: sessDetail))
        let sp: PreFlightStatus; let spDetail: String
        if let sp0 = i.spreadPct { sp = sp0 <= 3 ? .pass : sp0 <= 8 ? .warn : .fail; spDetail = String(format: "Spread %.1f%% of mid", sp0) }
        else { sp = .warn; spDetail = "No quote spread available" }
        out.append(PreFlightCheck(kind: .spreadLiquidity, status: sp, detail: spDetail))
        // No daily trade-count cap: only buying power matters.
        let bp: PreFlightStatus = i.costUsd <= i.buyingPower ? .pass : .fail
        out.append(PreFlightCheck(kind: .pdtBuyingPower, status: bp,
                                  detail: String(format: "BP $%.0f · %d trade%@ today · no daily cap", i.buyingPower, i.dayTradesUsed, i.dayTradesUsed == 1 ? "" : "s")))
        return PreFlightReport(checks: out)
    }
}

// MARK: Session phase (ET)

public enum SessionPhase: String, Sendable, CaseIterable, Identifiable {
    case closed, preMarket, openDrive, prime, midday, closeout, afterHours
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .closed: return "Closed"; case .preMarket: return "Pre-Market"; case .openDrive: return "Open Drive"
        case .prime: return "Prime"; case .midday: return "Midday"; case .closeout: return "3:20 PM Closeout"
        case .afterHours: return "After-Hours"
        }
    }
    /// The six timeline segments (closed overnight is not drawn).
    public static let timeline: [SessionPhase] = [.preMarket, .openDrive, .prime, .midday, .closeout, .afterHours]
    /// Minutes after ET midnight: [start, end).
    public var window: (Int, Int)? {
        switch self {
        case .preMarket: return (4 * 60, 9 * 60 + 30)
        case .openDrive: return (9 * 60 + 30, 10 * 60)
        case .prime: return (10 * 60, 11 * 60 + 30)
        case .midday: return (11 * 60 + 30, 15 * 60 + 20)
        case .closeout: return (15 * 60 + 20, 16 * 60)
        case .afterHours: return (16 * 60, 20 * 60)
        case .closed: return nil
        }
    }
}

extension SessionPhase {
    public func label(at date: Date) -> String {
        self == .closeout && ExchangeSession(date).isEarlyClose ? "12:20 PM Closeout" : label
    }

    fileprivate func window(at date: Date) -> (Int, Int)? {
        guard ExchangeSession(date).isEarlyClose else { return window }
        switch self {
        case .midday: return (11 * 60 + 30, 12 * 60 + 20)
        case .closeout: return (12 * 60 + 20, 13 * 60)
        case .afterHours: return (13 * 60, 20 * 60)
        default: return window
        }
    }
}

public struct SessionPhaseState: Sendable, Equatable {
    public var phase: SessionPhase
    public var progress: Double
    public var next: SessionPhase
    public var secondsToNext: Int
    public var isWeekend: Bool
    public var countdownLabel: String {
        let h = secondsToNext / 3600, m = (secondsToNext % 3600) / 60, s = secondsToNext % 60
        return h > 0 ? String(format: "%dh %02dm", h, m) : String(format: "%02d:%02d", m, s)
    }
}

public enum SessionPhaseEngine {
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    static func minutes(_ d: Date) -> Double {
        let c = cal.dateComponents([.hour, .minute, .second], from: d)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }
    static func isWeekend(_ d: Date) -> Bool { let w = cal.component(.weekday, from: d); return w == 1 || w == 7 }

    public static func phase(at d: Date) -> SessionPhase {
        if !ExchangeSession(d).isTradingDay { return .closed }
        let m = minutes(d)
        return SessionPhase.timeline.first { p in p.window(at: d).map { m >= Double($0.0) && m < Double($0.1) } ?? false } ?? .closed
    }

    public static func state(at d: Date) -> SessionPhaseState {
        let p = phase(at: d), m = minutes(d), weekend = isWeekend(d)
        if let w = p.window(at: d) {
            let idx = SessionPhase.timeline.firstIndex(of: p)!
            let next = idx + 1 < SessionPhase.timeline.count ? SessionPhase.timeline[idx + 1] : .closed
            return SessionPhaseState(phase: p, progress: (m - Double(w.0)) / Double(w.1 - w.0), next: next,
                                     secondsToNext: max(0, Int(((Double(w.1) - m) * 60).rounded())), isWeekend: false)
        }
        // Closed: count to next trading day 4:00 AM ET.
        var day = cal.startOfDay(for: d)
        if m >= 4 * 60 || weekend { day = cal.date(byAdding: .day, value: 1, to: day)! }
        while !ExchangeSession(day).isTradingDay { day = cal.date(byAdding: .day, value: 1, to: day)! }
        let open = cal.date(byAdding: .minute, value: 4 * 60, to: day)!
        return SessionPhaseState(phase: .closed, progress: 0, next: .preMarket, secondsToNext: max(0, Int(open.timeIntervalSince(d))), isWeekend: weekend)
    }
}

// MARK: Growth milestones + HWM

public struct MilestoneLadder: Sendable, Equatable {
    public static let defaultRungs: [Double] = [254, 500, 1_000, 2_500, 5_000]
    public var rungs: [Double]
    public var equity: Double
    public var highWaterMark: Double
    public init(equity: Double, highWaterMark: Double, rungs: [Double] = MilestoneLadder.defaultRungs) {
        self.rungs = rungs.sorted(); self.equity = equity; self.highWaterMark = max(highWaterMark, equity)
    }
    public var reached: [Double] { rungs.filter { equity >= $0 } }
    public var next: Double? { rungs.first { $0 > equity } }
    public var distanceToNext: Double? { next.map { $0 - equity } }
    public var drawdownFromHwmPct: Double { CashflowMath.drawdownPct(current: equity, hwm: highWaterMark) }
    public var isAtHighWaterMark: Bool { equity >= highWaterMark }
    /// 0...1 position of equity along the ladder (first rung = 0, last = 1).
    public var ladderProgress: Double {
        guard let lo = rungs.first, let hi = rungs.last, hi > lo else { return 0 }
        // Piecewise so each rung is evenly spaced visually.
        if equity <= lo { return 0 }
        if equity >= hi { return 1 }
        let i = rungs.lastIndex { $0 <= equity } ?? 0
        let seg = (equity - rungs[i]) / (rungs[i + 1] - rungs[i])
        return (Double(i) + seg) / Double(rungs.count - 1)
    }
}

// MARK: Trade recap

public struct TradeRecap: Sendable, Equatable {
    public var symbol: String
    public var strategy: String
    public var date: Date
    public var pnlUsd: Double
    public var returnPct: Double
    public var rMultiple: Double?
    public var isWin: Bool { pnlUsd > 0 }
    public init(symbol: String, strategy: String, date: Date, pnlUsd: Double, returnPct: Double, rMultiple: Double?) {
        self.symbol = symbol; self.strategy = strategy; self.date = date; self.pnlUsd = pnlUsd; self.returnPct = returnPct
        self.rMultiple = rMultiple
    }
    public static func from(_ t: ShadowTrade, strategy: String, riskUsd: Double? = nil) -> TradeRecap {
        let pnl = t.pnl
        let move = t.entry > 0 ? (t.exit - t.entry) / t.entry * 100 : 0
        let r = riskUsd.flatMap { $0 > 0 ? pnl / $0 : nil }
        return TradeRecap(symbol: t.symbol, strategy: strategy, date: t.closedAt, pnlUsd: pnl,
                          returnPct: t.side == .long ? move : -move, rMultiple: r)
    }
    /// Headline amount: raw dollars, or bullets when masked (never leaks balances).
    public func amountLabel(masked: Bool) -> String {
        masked ? "$•••" : String(format: "%@$%.2f", pnlUsd >= 0 ? "+" : "-", abs(pnlUsd))
    }
    public var returnLabel: String { String(format: "%+.2f%%", returnPct) }
    public var rLabel: String { rMultiple.map { String(format: "%+.2fR", $0) } ?? "—" }
    public var outcomeLabel: String { isWin ? "WIN" : pnlUsd < 0 ? "LOSS" : "SCRATCH" }
}

// MARK: Multi-chart split layout

public enum SplitChartCount: Int, Sendable, CaseIterable, Identifiable {
    case one = 1, two = 2, four = 4
    public var id: Int { rawValue }
    public var label: String { "\(rawValue)-up" }
}

public enum SplitChartLayout {
    public static let defaultSymbols = ["SPY", "QQQ", "IWM", "NVDA"]
    /// Grid (columns, rows) for a requested count on a posture. Compact (closed Duo) never exceeds 2 stacked panes.
    public static func grid(requested: SplitChartCount, posture: DuoPosture) -> (columns: Int, rows: Int) {
        switch (posture, requested) {
        case (_, .one): return (1, 1)
        case (.compact, _): return (1, 2)
        case (.portrait, .two): return (1, 2)
        case (_, .two): return (2, 1)
        case (_, .four): return (2, 2)
        }
    }
    public static func effectiveCount(requested: SplitChartCount, posture: DuoPosture) -> Int {
        let g = grid(requested: requested, posture: posture); return g.columns * g.rows
    }
    /// Bar nearest to a crosshair timestamp (for synced readouts across panes).
    public static func nearest(_ bars: [MarketBar], to ts: Date) -> MarketBar? {
        bars.min { abs($0.ts.timeIntervalSince(ts)) < abs($1.ts.timeIntervalSince(ts)) }
    }
}

/// POST /api/scorecard/weekly may answer `{ ok, scorecard: {...} }` or the bare scorecard.
struct WeeklyScorecardEnvelope: Decodable {
    var scorecard: WeeklyScorecard?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        scorecard = c.r8(WeeklyScorecard.self, "scorecard")
    }
}

extension TradeRecap {
    /// Closed portfolio trade → recap. R-multiple uses the trade's planned risk (thought process risk math) when present.
    public static func from(_ t: PortfolioTrade) -> TradeRecap? {
        guard let pnl = t.pnl else { return nil }
        let entry = t.entryPrice ?? 0, exit = t.exitPrice ?? entry
        let short = (t.side ?? "").lowercased().hasPrefix("s")
        let move = entry > 0 ? (exit - entry) / entry * 100 : 0
        let risk = t.thoughtProcess?.riskMath.riskUSD
        return TradeRecap(symbol: t.symbol, strategy: t.strategy ?? "Discretionary", date: t.closedAt ?? t.openedAt ?? Date(),
                          pnlUsd: pnl, returnPct: short ? -move : move, rMultiple: risk.flatMap { $0 > 0 ? pnl / $0 : nil })
    }
}
