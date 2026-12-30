import Foundation

// Round 10 (Perplexity Pro review, Dec 28): platform-neutral display helpers backing the 8 quick wins.
// Everything here is pure and unit-tested in Round10Tests; SwiftUI views only render these strings/values.

// MARK: - Portfolio sub-views

public enum PortfolioPane: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case live, analytics, journal
    public var id: String { rawValue }
    public var title: String {
        switch self { case .live: return "Live"; case .analytics: return "Analytics"; case .journal: return "Journal" }
    }
    /// UI-test identifier, e.g. `portfolio.subtab.live`.
    public var accessibilityID: String { "portfolio.subtab.\(rawValue)" }
}

// MARK: - Demo / Live identity (separate from freshness)

public enum DataIdentity: String, Sendable, Equatable {
    case demo, live
    public var label: String { self == .demo ? "DEMO" : "LIVE" }
}

public enum HeaderIdentity {
    /// Quotes older than this read `Stale` instead of `Updated`.
    public static let staleAfter: TimeInterval = 60

    public static func identity(isDemo: Bool) -> DataIdentity { isDemo ? .demo : .live }

    /// `Updated 8s ago`, `Stale 2m`, or `Awaiting data`.
    public static func freshness(lastUpdate: Date?, now: Date, staleAfter: TimeInterval = staleAfter) -> String {
        guard let lastUpdate, lastUpdate > .distantPast, lastUpdate <= now else { return "Awaiting data" }
        let age = max(0, now.timeIntervalSince(lastUpdate))
        if age > staleAfter { return "Stale \(QuoteFreshness.age(age).replacingOccurrences(of: " ago", with: ""))" }
        return "Updated \(QuoteFreshness.age(age))"
    }

    /// `DEMO · Updated 8s ago` / `LIVE · Stale 2m`. Demo mode can never produce `LIVE`.
    public static func label(isDemo: Bool, lastUpdate: Date?, now: Date) -> String {
        "\(identity(isDemo: isDemo).label) · \(freshness(lastUpdate: lastUpdate, now: now))"
    }

    public static func isStale(lastUpdate: Date?, now: Date, staleAfter: TimeInterval = staleAfter) -> Bool {
        guard let lastUpdate, lastUpdate > .distantPast, lastUpdate <= now else { return true }
        return now.timeIntervalSince(lastUpdate) > staleAfter
    }
}

// MARK: - Trade count copy (no daily cap)

public enum TradeCountCopy {
    /// Dec 28 rules: no daily trade-count cap, so never show a `/N` denominator.
    public static func text(count: Int) -> String { "Trades today: \(max(0, count))" }
}

// MARK: - Authoritative daily risk

public struct DailyRiskDisplay: Sendable, Equatable {
    public static let lossLimitPct: Double = 25

    public var dayStartEquity: Double
    public var dailyLossLimitUSD: Double
    /// 75% of day-start equity.
    public var hardFloorUSD: Double
    public var netPnLUSD: Double
    public var currentEquity: Double
    /// Current equity minus the hard floor (never negative).
    public var distanceToFloorUSD: Double
    /// 0...1 of the daily buffer consumed.
    public var usedFraction: Double
    public var breached: Bool
    /// Worst-case open-position scenario loss (positive number), kept separate from the realized daily loss.
    public var stressLossUSD: Double?

    public init(dayStartEquity: Double, netPnLUSD: Double, stressLossUSD: Double? = nil, meters: PortfolioRiskMeters? = nil) {
        let start = max(0, dayStartEquity)
        self.dayStartEquity = Self.cents(start)
        dailyLossLimitUSD = Self.cents(start * Self.lossLimitPct / 100)
        if let meters { dailyLossLimitUSD = min(dailyLossLimitUSD, meters.dailyLossCapUSD) }
        hardFloorUSD = Self.cents(start - dailyLossLimitUSD)
        self.netPnLUSD = Self.cents(netPnLUSD)
        currentEquity = Self.cents(start + netPnLUSD)
        distanceToFloorUSD = max(0, Self.cents(currentEquity - hardFloorUSD))
        let loss = max(0, -self.netPnLUSD, meters?.dailyDrawdownUSD ?? 0)
        if loss > 0 { distanceToFloorUSD = max(0, Self.cents(dailyLossLimitUSD - loss)) }
        usedFraction = dailyLossLimitUSD > 0 ? min(1, loss / dailyLossLimitUSD) : 0
        breached = dailyLossLimitUSD > 0 && loss >= dailyLossLimitUSD
        self.stressLossUSD = stressLossUSD.map { Self.cents(abs($0)) }
    }

    /// Stress loss as a fraction of the remaining distance to the floor (nil when no stress figure).
    public var stressToBufferRatio: Double? {
        guard let s = stressLossUSD else { return nil }
        guard distanceToFloorUSD > 0 else { return s > 0 ? .infinity : 0 }
        return s / distanceToFloorUSD
    }

    /// `Open-position stress loss · $42.00 · 0.7× daily buffer`.
    public var stressLabel: String? {
        guard let s = stressLossUSD, let r = stressToBufferRatio else { return nil }
        let ratio = r.isFinite ? String(format: "%.1f×", r) : "∞×"
        return "Open-position stress loss · \(Self.usd(s)) · \(ratio) daily buffer"
    }

    /// One rounding source for every display: two decimals, half-up to the cent.
    public static func cents(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    public static func usd(_ v: Double) -> String { String(format: "$%.2f", v).replacingOccurrences(of: "$-", with: "-$") }

    public static let preferenceHelper = "Risk preference changes planning behavior. The 25% daily equity-loss limit remains fixed."
}

// MARK: - 0DTE-only closeout (one shared clock source)

public enum ZeroDTECloseout {
    public enum State: Equatable, Sendable {
        case due(remaining: TimeInterval, count: Int)
        case noneDue
        case pastDeadline(count: Int)
        case marketClosed
    }

    public static func state(at now: Date, zeroDTECount: Int) -> State {
        switch FlatCloseoutClock.status(at: now) {
        case .marketClosed: return .marketClosed
        case .flatWindow: return zeroDTECount > 0 ? .pastDeadline(count: zeroDTECount) : .noneDue
        case .countingDown(let r): return zeroDTECount > 0 ? .due(remaining: r, count: zeroDTECount) : .noneDue
        }
    }

    /// `2h 48m`, `14m`, `45s`.
    public static func compact(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s >= 3600 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        if s >= 60 { return "\(s / 60)m" }
        return "\(s)s"
    }

    public static func title(at now: Date, zeroDTECount: Int) -> String {
        switch state(at: now, zeroDTECount: zeroDTECount) {
        case .due(let r, _): return "0DTE Closeout · \(compact(r))"
        case .noneDue: return "0DTE Closeout · None due today"
        case .pastDeadline: return "0DTE Closeout · Past \(ExchangeSession(now).cutoff)"
        case .marketClosed: return "0DTE Closeout · Market closed"
        }
    }

    public static func detail(at now: Date, zeroDTECount: Int) -> String? {
        switch state(at: now, zeroDTECount: zeroDTECount) {
        case .due(_, let n): return "\(n) 0DTE due by \(ExchangeSession(now).cutoff)"
        case .pastDeadline(let n): return "\(n) 0DTE open past \(ExchangeSession(now).cutoff) · close now"
        case .noneDue, .marketClosed: return nil
        }
    }

    public static let overnightEligible = "Overnight eligible"
}

// MARK: - Lone-card full-width grid rows

public enum PairGridLayout {
    /// Chunks `count` items into rows of `columns`; a trailing short row is rendered full width by the caller.
    public static func rows(count: Int, columns: Int) -> [[Int]] {
        let n = max(1, columns)
        guard count > 0 else { return [] }
        return stride(from: 0, to: count, by: n).map { Array($0..<min(count, $0 + n)) }
    }
    /// True when the row should span the full width (single item in a multi-column grid).
    public static func spansFullWidth(row: [Int], columns: Int) -> Bool { columns > 1 && row.count == 1 }
}

// MARK: - Equity curve auto-scaling

public enum EquityAxis {
    /// Y domain around observed min/max with `padding` (fraction of the range) on each side. Milestones are
    /// deliberately NOT included so a distant $5,000 never flattens a $250 curve.
    public static func domain(values: [Double], padding: Double = 0.12) -> ClosedRange<Double> {
        let finite = values.filter(\.isFinite)
        guard let lo = finite.min(), let hi = finite.max() else { return 0...1 }
        let span = hi - lo
        let pad = span > 0 ? span * padding : max(1, abs(hi) * 0.02)
        return (lo - pad)...(hi + pad)
    }

    /// `$253 of $1,000 · 25%` progress strip under the chart.
    public static func milestoneProgress(current: Double, milestone: Double) -> (fraction: Double, label: String) {
        guard milestone > 0 else { return (0, "—") }
        let f = min(1, max(0, current / milestone))
        return (f, String(format: "$%.0f of $%.0f · %d%%", current, milestone, Int((f * 100).rounded())))
    }
}

// MARK: - Health severity by operational impact

public enum HealthImpact {
    /// Pillars whose failure blocks trading. Anything else (AI accounts, redundancy) caps at amber.
    public static let tradingCritical: Set<String> = ["robinhood", "watchers"]
    public static func cappedLevel(pillarID: String, level: HealthLevel) -> HealthLevel {
        if level == .red && !tradingCritical.contains(pillarID) { return .amber }
        return level
    }
}

// MARK: - Human failover copy

public extension FleetStatus {
    /// `Active: Studio · Backup: PROLED · ROGSTER paused (gaming)`. `chainDescription` is unchanged for tests.
    var chainSummary: String {
        func short(_ id: MachineID) -> String { id.displayName.components(separatedBy: " ").first ?? id.displayName }
        var parts: [String] = []
        parts.append("Active: \(leader.map(short) ?? "None")")
        let backups = entries.filter { $0.role == .standby }.map { short($0.id) }
        if !backups.isEmpty { parts.append("Backup: \(backups.joined(separator: ", "))") }
        for e in entries where e.role == .gaming { parts.append("\(short(e.id)) paused (gaming)") }
        for e in entries where e.role == .down {
            parts.append(OptionalStandbyMachine.isOptional(e.id) ? "\(short(e.id)) optional standby" : "\(short(e.id)) offline")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Market copy

public enum MarketCopy {
    /// Replaces the cryptic `C58`.
    public static func confidence(_ score: Int) -> String { "Confidence \(max(0, min(100, score)))" }

    /// `Expected move · To close · HV estimate · ±$4.20 (0.69%) · 1σ`.
    public static func expectedMove(horizon: String, source: String, amount: Double, price: Double) -> String {
        let pct = price > 0 ? amount / price * 100 : 0
        return String(format: "Expected move · %@ · %@ · ±$%.2f (%.2f%%) · 1σ", horizon, source, abs(amount), abs(pct))
    }

    /// Both prices are labeled only when they disagree by at least a cent.
    public static func needsDualPriceLabels(quote: Double?, lastClose: Double?) -> Bool {
        guard let q = quote, let c = lastClose else { return false }
        return abs(q - c) >= 0.005
    }

    public static func optionsHeading(symbol: String) -> String { "\(symbol) Options" }
    public static let allPositionsHeading = "All Open Positions"

    /// `+0.42%` session change for split charts.
    public static func sessionPct(open: Double?, last: Double?) -> String? {
        guard let o = open, let l = last, o > 0 else { return nil }
        return String(format: "%+.2f%%", (l - o) / o * 100)
    }
}

public enum ChartLayer: String, CaseIterable, Sendable, Identifiable, Hashable {
    case vwap, position, nearestLevel, orb, supportResistance, alerts, expectedMove
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .vwap: return "VWAP"; case .position: return "Entry / Stop / Target"; case .nearestLevel: return "Nearest key level"
        case .orb: return "Opening range"; case .supportResistance: return "Support / Resistance"
        case .alerts: return "Price alerts"; case .expectedMove: return "Expected move"
        }
    }
    /// Uncluttered default: Price + VWAP + active position levels + nearest key level.
    public static let defaults: Set<ChartLayer> = [.vwap, .position, .nearestLevel]
}

public enum ChartSplitMode: Int, CaseIterable, Sendable, Identifiable {
    case one = 1, two = 2, four = 4
    public var id: Int { rawValue }
    public var title: String { "\(rawValue)-up" }
}

// MARK: - Journal / scorecard / news copy

public enum StrategySampleCopy {
    /// Lead with sample size: `1 closed · 100% win (small sample)`.
    public static func text(closed: Int, winRatePct: Double?) -> String {
        let win = winRatePct.map { "\(Int($0.rounded()))% win" } ?? "win rate —"
        return "\(closed) closed · \(win)\(closed < 5 && closed > 0 ? " (small sample)" : "")"
    }
}

public enum NewsHitCopy {
    /// `15m · Underlying -0.64% · n=12`.
    public static func text(windowMinutes: Int, movePct: Double?, samples: Int?) -> String {
        var s = "\(windowMinutes)m · Underlying " + (movePct.map { String(format: "%+.2f%%", $0) } ?? "—")
        if let n = samples { s += " · n=\(n)" }
        return s
    }
}

public enum RecentPriceCopy {
    /// Equities: `Last`; option strategies: `Credit` / `Debit` by sign of the net price.
    public static func label(isOptionStrategy: Bool, netPrice: Double?) -> String {
        guard isOptionStrategy else { return "Last" }
        guard let p = netPrice else { return "Mark" }
        return p < 0 ? "Credit" : "Debit"
    }
}

/// Trade lifecycle grouping: one row per trade id; decisions/notes nest beneath it instead of repeating.
public struct TradeLifecycleGroup: Sendable, Identifiable, Equatable {
    public var id: String
    public var symbol: String
    public var trade: PortfolioTrade?
    public var notes: [String]
}

public enum TradeLifecycle {
    public static func group(trades: [PortfolioTrade], extraNotes: [(tradeID: String, note: String)] = []) -> [TradeLifecycleGroup] {
        var order: [String] = []
        var map: [String: TradeLifecycleGroup] = [:]
        for t in trades {
            if map[t.id] == nil {
                order.append(t.id)
                map[t.id] = TradeLifecycleGroup(id: t.id, symbol: t.symbol, trade: t, notes: [])
            }
            if let n = t.notes, !n.isEmpty, !(map[t.id]?.notes.contains(n) ?? false) { map[t.id]?.notes.append(n) }
        }
        for (id, n) in extraNotes where map[id] != nil && !(map[id]?.notes.contains(n) ?? false) { map[id]?.notes.append(n) }
        return order.compactMap { map[$0] }
    }
}

// MARK: - Layout

public enum Round10Layout {
    /// Floating tab bar clearance for every tab scroll view.
    public static let bottomScrollClearance: Double = 96
}

public extension DashboardSectionID {
    /// Which Portfolio sub-views render this section. `account` contributes to both Analytics and Journal.
    var portfolioPanes: Set<PortfolioPane> {
        switch self {
        case .workGlance, .liveRisk, .options, .houseMoney, .payoff, .dailyControl: return [.live]
        case .account: return [.analytics, .journal]
        case .calendar: return [.analytics]
        case .briefs: return [.journal]
        }
    }
}
