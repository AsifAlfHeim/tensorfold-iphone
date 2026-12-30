import Foundation

// MARK: - Black-Scholes

/// Pure-Swift Black-Scholes (European, no dividends). Time in years, vol and rate as decimals.
public enum BlackScholes {
    /// Standard normal CDF.
    public static func normCDF(_ x: Double) -> Double { 0.5 * erfc(-x / 2.0.squareRoot()) }
    public static func normPDF(_ x: Double) -> Double { exp(-0.5 * x * x) / (2 * Double.pi).squareRoot() }

    public static func intrinsic(spot: Double, strike: Double, isCall: Bool) -> Double {
        isCall ? max(0, spot - strike) : max(0, strike - spot)
    }

    public static func price(spot: Double, strike: Double, years t: Double, vol: Double, rate r: Double = 0.04, isCall: Bool) -> Double {
        guard spot > 0, strike > 0, t > 1e-9, vol > 1e-9, spot.isFinite, strike.isFinite, t.isFinite, vol.isFinite else { return intrinsic(spot: spot, strike: strike, isCall: isCall) }
        let sq = vol * t.squareRoot()
        let d1 = (log(spot / strike) + (r + 0.5 * vol * vol) * t) / sq
        let d2 = d1 - sq
        let disc = exp(-r * t)
        if isCall { return spot * normCDF(d1) - strike * disc * normCDF(d2) }
        return strike * disc * normCDF(-d2) - spot * normCDF(-d1)
    }

    public static func call(spot: Double, strike: Double, years: Double, vol: Double, rate: Double = 0.04) -> Double {
        price(spot: spot, strike: strike, years: years, vol: vol, rate: rate, isCall: true)
    }
    public static func put(spot: Double, strike: Double, years: Double, vol: Double, rate: Double = 0.04) -> Double {
        price(spot: spot, strike: strike, years: years, vol: vol, rate: rate, isCall: false)
    }
    /// Delta of one long option.
    public static func delta(spot: Double, strike: Double, years t: Double, vol: Double, rate r: Double = 0.04, isCall: Bool) -> Double {
        guard spot > 0, strike > 0, t > 1e-9, vol > 1e-9 else {
            return isCall ? (spot > strike ? 1 : 0) : (spot < strike ? -1 : 0)
        }
        let d1 = (log(spot / strike) + (r + 0.5 * vol * vol) * t) / (vol * t.squareRoot())
        return isCall ? normCDF(d1) : normCDF(d1) - 1
    }
}

// MARK: - Strategy

/// A multi-leg option position ready for payoff math. Premiums are per share; P&L is in dollars (x100 multiplier).
public struct OptionsStrategy: Sendable, Equatable {
    public var name: String
    public var underlying: String
    public var legs: [OptionLeg]
    public var spot: Double
    /// Calendar days to expiration (fractional allowed; 0 = expiring today).
    public var dte: Double
    /// Fallback IV when a leg carries none (already resolved from VIX/100 or 0.20).
    public var defaultIV: Double
    public var rate: Double
    /// Strategy multiplier applied on top of leg qty.
    public var contracts: Double
    /// Net premium per share for one unit (positive = debit paid, negative = credit received). nil = derive from legs.
    public var netPremiumOverride: Double?
    public static let multiplier = 100.0

    public init(name: String, underlying: String, legs: [OptionLeg], spot: Double, dte: Double, defaultIV: Double = 0.20,
                rate: Double = 0.04, contracts: Double = 1, netPremiumOverride: Double? = nil) {
        self.name = name; self.underlying = underlying; self.legs = legs
        self.spot = spot.isFinite ? max(0, spot) : 0; self.dte = dte.isFinite ? max(0, dte) : 0
        self.defaultIV = defaultIV.isFinite && defaultIV > 0 ? defaultIV : 0.20; self.rate = rate; self.contracts = contracts; self.netPremiumOverride = netPremiumOverride
    }

    public func iv(for leg: OptionLeg) -> Double { OptionIV.resolve(leg: leg.iv, vix: defaultIV * 100) }
    private func sign(_ l: OptionLeg) -> Double { l.isBuy ? 1 : -1 }

    /// Per-share premium for a leg: entry, else mark, else Black-Scholes at the current spot.
    public func premium(_ l: OptionLeg) -> Double {
        l.entryPrice ?? l.markPrice ?? BlackScholes.price(spot: spot, strike: l.strike, years: dte / 365, vol: iv(for: l), rate: rate, isCall: l.isCall)
    }

    /// Net premium per share for one unit (debit > 0, credit < 0).
    public var netPremium: Double { netPremiumOverride ?? legs.reduce(0) { $0 + sign($1) * $1.qty * premium($1) } }
    public var isCredit: Bool { netPremium < 0 }
    /// Dollars paid (debit) or received (credit) for the whole position.
    public var netPremiumUSD: Double { abs(netPremium) * Self.multiplier * contracts }

    /// Position value per share at `price` with `daysLeft` days to expiry.
    private func value(at price: Double, daysLeft: Double) -> Double {
        legs.reduce(0) { acc, l in
            let v = daysLeft <= 0 ? BlackScholes.intrinsic(spot: price, strike: l.strike, isCall: l.isCall)
                : BlackScholes.price(spot: price, strike: l.strike, years: daysLeft / 365, vol: iv(for: l), rate: rate, isCall: l.isCall)
            return acc + sign(l) * l.qty * v
        }
    }

    public func expirationPnL(at price: Double) -> Double { (value(at: price, daysLeft: 0) - netPremium) * Self.multiplier * contracts }
    public func pnl(at price: Double, daysLeft: Double) -> Double { (value(at: price, daysLeft: daysLeft) - netPremium) * Self.multiplier * contracts }
    /// T+0 (today) theoretical P&L.
    public func currentPnL(at price: Double) -> Double { pnl(at: price, daysLeft: dte) }

    /// True when the worst case is unlimited or larger than `limit` of account equity (also when equity is unknown).
    public func guardrailExceeded(equity: Double, limit: Double = 0.25) -> Bool {
        OptionsPayoffEngine.exceeds(maxLoss: OptionsPayoffEngine.extremes(self).maxLoss, equity: equity, limit: limit)
    }

    /// Capital at risk used for % P&L: max loss when bounded, else the premium paid/received.
    public var capitalBasis: Double {
        let m = OptionsPayoffEngine.extremes(self)
        if let l = m.maxLoss, abs(l) > 0.01 { return abs(l) }
        return max(netPremiumUSD, 1)
    }
}

// MARK: - Engine

public struct PayoffPoint: Sendable, Equatable, Identifiable {
    public var price, expirationPnl, currentPnl, expirationPct, currentPct: Double
    public var id: Double { price }
}

public struct HeatmapCell: Sendable, Equatable, Identifiable {
    public var price: Double
    public var column: Int
    public var label: String
    public var daysLeft: Double
    public var pnl: Double
    /// -1 (max loss in grid) ... 0 ... +1 (max profit in grid)
    public var heat: Double
    public var id: String { "\(column)|\(price)" }
}

public struct TimeDecayHeatmap: Sendable, Equatable {
    public var prices: [Double]          // descending, OptionStrat-style (high prices on top)
    public var columns: [(label: String, daysLeft: Double)]
    public var cells: [HeatmapCell]
    public static func == (a: TimeDecayHeatmap, b: TimeDecayHeatmap) -> Bool {
        a.prices == b.prices && a.cells == b.cells && a.columns.map(\.label) == b.columns.map(\.label)
    }
    public func cell(row: Int, column: Int) -> HeatmapCell? {
        guard row < prices.count else { return nil }
        return cells.first { $0.column == column && $0.price == prices[row] }
    }
}

public struct PayoffAnalysis: Sendable, Equatable {
    public var points: [PayoffPoint]
    public var breakevens: [Double]
    /// nil = unlimited
    public var maxProfit: Double?
    /// Negative dollars; nil = unlimited
    public var maxLoss: Double?
    /// reward / risk; nil when either side is unlimited or risk is 0
    public var riskRewardRatio: Double?
    public var heatmap: TimeDecayHeatmap
    public func guardrailExceeded(equity: Double, limit: Double = 0.25) -> Bool {
        OptionsPayoffEngine.exceeds(maxLoss: maxLoss, equity: equity, limit: limit)
    }
}

public enum OptionsPayoffEngine {
    static func exceeds(maxLoss: Double?, equity: Double, limit: Double) -> Bool {
        guard let l = maxLoss, equity.isFinite, equity > 0 else { return true }
        return -l > equity * limit + 0.005
    }

    /// Breakpoints where expiration P&L is piecewise linear.
    static func kinks(_ s: OptionsStrategy) -> [Double] { Array(Set(s.legs.map(\.strike))).sorted() }

    /// Slope of expiration P&L ($ per $1) far above the highest strike.
    static func rightSlope(_ s: OptionsStrategy) -> Double {
        s.legs.reduce(0) { $0 + ($1.isCall ? ($1.isBuy ? 1 : -1) * $1.qty : 0) } * OptionsStrategy.multiplier * s.contracts
    }

    public static func extremes(_ s: OptionsStrategy) -> (maxProfit: Double?, maxLoss: Double?) {
        guard !s.legs.isEmpty else { return (0, 0) }
        let k = kinks(s)
        let samples = [0.0] + k + [(k.last ?? s.spot) * 1.5 + 1]
        let vals = samples.map { s.expirationPnL(at: $0) }
        let slope = rightSlope(s)
        let hi = vals.max() ?? 0, lo = vals.min() ?? 0
        let maxP: Double? = slope > 1e-9 ? nil : hi
        let maxL: Double? = slope < -1e-9 ? nil : lo
        return (maxP, maxL)
    }

    public static func breakevens(_ s: OptionsStrategy) -> [Double] {
        guard !s.legs.isEmpty else { return [] }
        let k = kinks(s)
        let xs = [0.0] + k + [(k.last ?? s.spot) * 3 + 1]
        var out: [Double] = []
        for i in 0..<(xs.count - 1) {
            let a = xs[i], b = xs[i + 1]
            let fa = s.expirationPnL(at: a), fb = s.expirationPnL(at: b)
            if abs(fa) < 1e-9, a > 0 { out.append(a); continue }
            if (fa < 0) != (fb < 0), abs(fb) > 1e-9 {
                out.append(a + (b - a) * (0 - fa) / (fb - fa))
            }
        }
        var dedup: [Double] = []
        for v in out.sorted() where dedup.last.map({ abs($0 - v) > 1e-6 }) ?? true { dedup.append((v * 100).rounded() / 100) }
        return dedup
    }

    /// Price window: covers spot ±rangePct and every strike/breakeven with margin.
    public static func priceRange(_ s: OptionsStrategy, rangePct: Double = 0.06) -> ClosedRange<Double> {
        let pts = [s.spot] + s.legs.map(\.strike) + breakevens(s)
        let lo = min(s.spot * (1 - rangePct), (pts.min() ?? s.spot) * 0.99)
        let hi = max(s.spot * (1 + rangePct), (pts.max() ?? s.spot) * 1.01)
        return max(0.01, lo)...max(lo + 1, hi)
    }

    public static func curve(_ s: OptionsStrategy, steps: Int = 120, range: ClosedRange<Double>? = nil) -> [PayoffPoint] {
        let r = range ?? priceRange(s)
        let n = max(2, steps)
        let basis = s.capitalBasis
        var xs = (0...n).map { r.lowerBound + (r.upperBound - r.lowerBound) * Double($0) / Double(n) }
        xs += s.legs.map(\.strike).filter { r.contains($0) }
        return Array(Set(xs)).sorted().map { p in
            let e = s.expirationPnL(at: p), c = s.currentPnL(at: p)
            return PayoffPoint(price: p, expirationPnl: e, currentPnl: c, expirationPct: e / basis * 100, currentPct: c / basis * 100)
        }
    }

    /// OptionStrat-style grid: rows = prices (high to low), columns = Now / Mid / Exp.
    public static func heatmap(_ s: OptionsStrategy, rows: Int = 9, range: ClosedRange<Double>? = nil) -> TimeDecayHeatmap {
        let r = range ?? priceRange(s, rangePct: 0.04)
        let n = max(2, rows)
        let prices = (0..<n).map { i -> Double in
            let p = r.upperBound - (r.upperBound - r.lowerBound) * Double(i) / Double(n - 1)
            return (p * 100).rounded() / 100
        }
        let cols: [(label: String, daysLeft: Double)] = [("Now", s.dte), ("Mid", s.dte / 2), (s.dte < 1 ? "Close" : "Exp", 0)]
        var raw: [(Double, Int, Double)] = []
        for (ci, c) in cols.enumerated() { for p in prices { raw.append((p, ci, s.pnl(at: p, daysLeft: c.daysLeft))) } }
        let scale = max(1e-9, raw.map { abs($0.2) }.max() ?? 1)
        let cells = raw.map { HeatmapCell(price: $0.0, column: $0.1, label: cols[$0.1].label, daysLeft: cols[$0.1].daysLeft,
                                          pnl: $0.2, heat: max(-1, min(1, $0.2 / scale))) }
        return TimeDecayHeatmap(prices: prices, columns: cols, cells: cells)
    }

    public static func analyze(_ s: OptionsStrategy, steps: Int = 120, heatRows: Int = 9) -> PayoffAnalysis {
        let m = extremes(s)
        var rr: Double? = nil
        if let p = m.maxProfit, let l = m.maxLoss, abs(l) > 1e-9 { rr = p / abs(l) }
        return PayoffAnalysis(points: curve(s, steps: steps), breakevens: breakevens(s), maxProfit: m.maxProfit,
                              maxLoss: m.maxLoss, riskRewardRatio: rr, heatmap: heatmap(s, rows: heatRows))
    }

    /// Calendar days from `now` to the expiry date's exchange close (0 when past). Accepts yyyy-MM-dd.
    public static func dte(expiry: String, now: Date = Date()) -> Double? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = FlatCloseoutClock.zone
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(expiry.prefix(10))) else { return nil }
        let close = ExchangeSession(d).close
        return max(0, close.timeIntervalSince(now) / 86_400)
    }
}

// MARK: - 3:20 PM ET flat closeout

public enum FlatCloseoutClock {
    public static let zone = TimeZone(identifier: "America/New_York")!
    public static let flatHour = 15, flatMinute = 20

    public enum Status: Equatable, Sendable {
        /// RTH, before 3:20 PM ET.
        case countingDown(remaining: TimeInterval)
        /// 3:20-4:00 PM ET: must already be flat.
        case flatWindow
        /// Outside RTH (pre-market, after hours, weekends).
        case marketClosed
    }

    private static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }

    public static func status(at now: Date) -> Status {
        let cal = calendar
        let day = cal.startOfDay(for: now)
        let open = cal.date(bySettingHour: 9, minute: 30, second: 0, of: day)!
        let session = ExchangeSession(now)
        guard session.isTradingDay, now >= open, now < session.close else { return .marketClosed }
        let flat = session.deadline
        return now < flat ? .countingDown(remaining: flat.timeIntervalSince(now)) : .flatWindow
    }

    public static func countdown(_ t: TimeInterval) -> String {
        let s = max(0, Int(t)); return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    public static func label(at now: Date) -> String {
        switch status(at: now) {
        case .countingDown(let r): return "Flat by \(ExchangeSession(now).cutoff) in \(countdown(r))"
        case .flatWindow: return "Flat now · past \(ExchangeSession(now).cutoff)"
        case .marketClosed: return "Market Closed · Next \(ExchangeSession(CloseoutClock.nextOpen(after: now)).cutoff) Flat"
        }
    }
}

// MARK: - What-If presets

public enum WhatIfPreset: String, CaseIterable, Identifiable, Sendable {
    case spyBullPut = "SPY Bull Put Credit Spread"
    case spyCallDebit = "SPY Call Debit Spread"
    case qqq0DTECall = "QQQ 0DTE Long Call"
    case spyIronCondor = "SPY Iron Condor"
    public var id: String { rawValue }
    public var underlying: String { self == .qqq0DTECall ? "QQQ" : "SPY" }
    public var shortLabel: String {
        switch self { case .spyBullPut: return "Bull Put"; case .spyCallDebit: return "Call Debit"; case .qqq0DTECall: return "0DTE Call"; case .spyIronCondor: return "Iron Condor" }
    }
    public var defaultDTE: Double { switch self { case .qqq0DTECall: return 0.25; case .spyIronCondor: return 7; default: return 5 } }
    public var defaultWidth: Double { self == .qqq0DTECall ? 0 : 1 }
    /// Account equity the What-If defaults are sized against when the hub has not synced.
    public static let defaultEquity = 254.0

    /// Builds the preset anchored to the live price. `offset` moves the short strike away from spot; `width` is spread width.
    public func strategy(spot: Double, iv: Double = 0.20, dte: Double? = nil, offset: Double? = nil, width: Double? = nil,
                         contracts: Double = 1, netPremium: Double? = nil, equity: Double = WhatIfPreset.defaultEquity) -> OptionsStrategy {
        let atm = spot.rounded()
        let w = max(1, width ?? defaultWidth)
        let d = dte ?? defaultDTE
        func leg(_ k: Double, _ t: String, _ side: String) -> OptionLeg {
            OptionLeg(strike: k, expiry: "", optionType: t, side: side, qty: 1, iv: iv)
        }
        var legs: [OptionLeg]
        switch self {
        case .spyBullPut:
            // With no explicit strike, start $5 OTM and step toward the money until max loss fits 25% of equity.
            var o = offset ?? 5
            if offset == nil {
                while o > 0, OptionsStrategy(name: rawValue, underlying: underlying, legs: [leg(atm - o, "put", "sell"), leg(atm - o - w, "put", "buy")],
                                             spot: spot, dte: d, defaultIV: iv, contracts: contracts).guardrailExceeded(equity: equity) { o -= 1 }
            }
            let short = atm - o
            legs = [leg(short, "put", "sell"), leg(short - w, "put", "buy")]
        case .spyCallDebit:
            let long = atm + (offset ?? 0)
            legs = [leg(long, "call", "buy"), leg(long + w, "call", "sell")]
        case .qqq0DTECall:
            legs = [leg(atm + (offset ?? 1), "call", "buy")]
        case .spyIronCondor:
            let o = offset ?? 8
            legs = [leg(atm - o - w, "put", "buy"), leg(atm - o, "put", "sell"), leg(atm + o, "call", "sell"), leg(atm + o + w, "call", "buy")]
        }
        return OptionsStrategy(name: rawValue, underlying: underlying, legs: legs, spot: spot, dte: d, defaultIV: iv,
                               contracts: contracts, netPremiumOverride: netPremium)
    }

    /// Spread builders for arbitrary strikes.
    public static func bullPutCredit(spot: Double, short: Double, long: Double, dte: Double, iv: Double = 0.2) -> OptionsStrategy {
        OptionsStrategy(name: "Bull Put Credit Spread", underlying: "SPY", legs: [
            OptionLeg(strike: short, expiry: "", optionType: "put", side: "sell", qty: 1, iv: iv),
            OptionLeg(strike: long, expiry: "", optionType: "put", side: "buy", qty: 1, iv: iv)], spot: spot, dte: dte, defaultIV: iv)
    }
    public static func bearCallCredit(spot: Double, short: Double, long: Double, dte: Double, iv: Double = 0.2) -> OptionsStrategy {
        OptionsStrategy(name: "Bear Call Credit Spread", underlying: "SPY", legs: [
            OptionLeg(strike: short, expiry: "", optionType: "call", side: "sell", qty: 1, iv: iv),
            OptionLeg(strike: long, expiry: "", optionType: "call", side: "buy", qty: 1, iv: iv)], spot: spot, dte: dte, defaultIV: iv)
    }
}

extension OptionLeg {
    var expiration: Date? {
        let parts = expiry.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        let calendar = SessionPhaseEngine.cal
        let components = DateComponents(year: y, month: m, day: d)
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components else { return nil }
        return ExchangeSession(date).close
    }
}

public extension OptionStrategyView {
    /// Real positions must have known contracts and cost. Model premiums are for the sandbox only.
    var valuationError: String? {
        if let dataError { return dataError }
        guard !legs.isEmpty else { return "No contract legs" }
        for (i, leg) in legs.enumerated() where !leg.isValidContract || leg.expiration == nil {
            return "Leg \(i + 1) has incomplete contract details"
        }
        guard Set(legs.map { $0.expiry.prefix(10) }).count == 1 else { return "Different expirations are unsupported" }
        guard netDebitCredit?.isFinite == true || legs.allSatisfy({ ($0.entryPrice ?? -1) >= 0 }) else { return "Entry price missing" }
        return nil
    }

    var maximumRisk: Double? {
        guard valuationError == nil, let strike = legs.first?.strike else { return nil }
        // Expiration extremes depend on strikes and premium, independently of today's spot.
        let strategy = payoffStrategy(spot: strike, vix: nil)
        return OptionsPayoffEngine.extremes(strategy).maxLoss.map { max(0, -$0) }
    }

    /// Payoff-ready strategy from a live position. `spot` = live underlying, `vix` = live VIX level.
    func payoffStrategy(spot: Double, vix: Double?, now: Date = Date()) -> OptionsStrategy {
        let d = legs.compactMap { OptionsPayoffEngine.dte(expiry: $0.expiry, now: now) }.min() ?? dte.map(Double.init) ?? 0
        // netDebitCredit is per spread: reduce legs to one unit so premium and payoff scale together.
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let whole = legs.allSatisfy { $0.qty.isFinite && $0.qty >= 1 && $0.qty < 1_000_000 && $0.qty == $0.qty.rounded() }
        let unit = whole ? max(1, legs.reduce(0) { gcd($0, Int($1.qty)) }) : 1
        let unitLegs = legs.map { l -> OptionLeg in var l = l; l.qty /= Double(unit); return l }
        let net = netDebitCredit.map { v -> Double in
            let credit = netType.map { $0.contains("credit") } ?? (legs.count == 1 ? !legs[0].isBuy : v < 0)
            return credit ? -abs(v) : abs(v)
        }
        return OptionsStrategy(name: strategyName, underlying: underlying, legs: unitLegs, spot: spot, dte: d,
                               defaultIV: OptionIV.resolve(position: iv, vix: vix), contracts: Double(unit), netPremiumOverride: net)
    }
}

// MARK: - Round 5: live position Greeks + hourly theta

public enum ThetaDirection: String, Codable, Sendable, Equatable { case `for`, against, neutral }

/// Position-level Greeks in dollars (x100 multiplier, leg sign x qty). Mirrors `GreeksSnapshot` in optionsPayoff.ts.
public struct LiveGreeksSnapshot: Codable, Sendable, Equatable {
    public var delta: Double, gamma: Double, vega: Double
    public var thetaPerDay: Double, thetaPerHour: Double
    public var thetaDirection: ThetaDirection
    public var ivUsed: Double, dteDays: Double
    public init(delta: Double, gamma: Double, vega: Double, thetaPerDay: Double, thetaPerHour: Double,
                thetaDirection: ThetaDirection, ivUsed: Double, dteDays: Double) {
        self.delta = delta; self.gamma = gamma; self.vega = vega; self.thetaPerDay = thetaPerDay
        self.thetaPerHour = thetaPerHour; self.thetaDirection = thetaDirection; self.ivUsed = ivUsed; self.dteDays = dteDays
    }
    public static let zero = LiveGreeksSnapshot(delta: 0, gamma: 0, vega: 0, thetaPerDay: 0, thetaPerHour: 0,
                                                thetaDirection: .neutral, ivUsed: 0.2, dteDays: 0)
}

extension BlackScholes {
    /// Per-share Greeks for one long option: (gamma, vega per 1 vol point, theta per calendar day).
    public static func greeks(spot: Double, strike: Double, years t: Double, vol: Double, rate r: Double = 0.04,
                              isCall: Bool) -> (delta: Double, gamma: Double, vega: Double, thetaPerDay: Double) {
        let d = delta(spot: spot, strike: strike, years: t, vol: vol, rate: r, isCall: isCall)
        guard spot > 0, strike > 0, t > 1e-9, vol > 1e-9 else { return (d, 0, 0, 0) }
        let sq = vol * t.squareRoot()
        let d1 = (log(spot / strike) + (r + 0.5 * vol * vol) * t) / sq
        let d2 = d1 - sq
        let pdf = normPDF(d1), disc = exp(-r * t)
        let gamma = pdf / (spot * sq)
        let vega = spot * pdf * t.squareRoot() / 100
        let decay = -spot * pdf * vol / (2 * t.squareRoot())
        let theta = isCall ? decay - r * strike * disc * normCDF(d2) : decay + r * strike * disc * normCDF(-d2)
        return (d, gamma, vega, theta / 365)
    }
}

extension OptionsPayoffEngine {
    static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    /// Live dates use the exchange close. Explicit time overrides are for hypothetical contracts.
    public static func computePositionGreeks(legs: [OptionLeg], underlying: Double, ivFallback: Double? = nil,
                                             dteDays: Double? = nil, rate: Double = 0.04, now: Date = Date(), vix: Double? = nil) -> LiveGreeksSnapshot {
        guard underlying.isFinite, underlying > 0, !legs.isEmpty, legs.allSatisfy(\.isValidContract) else { return .zero }
        let fallback = OptionIV.resolve(position: ivFallback, vix: vix)
        var dl = 0.0, g = 0.0, v = 0.0, th = 0.0, ivSum = 0.0
        var hourly = 0.0, dte = Double.infinity
        var active = 0
        for l in legs {
            let days = dteDays ?? daysUntil(l.expiry, now: now) ?? 0
            guard days > 0 else { continue }
            active += 1
            dte = min(dte, days)
            let iv = OptionIV.normalize(l.iv) ?? fallback
            ivSum += iv
            let k = BlackScholes.greeks(spot: underlying, strike: l.strike, years: days / 365, vol: iv, rate: rate, isCall: l.isCall)
            let m = (l.isBuy ? 1.0 : -1.0) * l.qty * OptionsStrategy.multiplier
            dl += k.delta * m; g += k.gamma * m; v += k.vega * m
            func price(_ d: Double) -> Double {
                BlackScholes.price(spot: underlying, strike: l.strike, years: max(0, d) / 365, vol: iv, rate: rate, isCall: l.isCall)
            }
            let current = price(days)
            th += (days <= 1 ? price(0) - current : k.thetaPerDay) * m
            hourly += (price(days - 1.0 / 24) - current) * m
        }
        guard active > 0 else { return .zero }
        let perHour = round2(hourly)
        let dir: ThetaDirection = perHour > 0.01 ? .for : (perHour < -0.01 ? .against : .neutral)
        return LiveGreeksSnapshot(delta: round2(dl), gamma: (g * 10000).rounded() / 10000, vega: round2(v),
                                  thetaPerDay: round2(th), thetaPerHour: perHour, thetaDirection: dir,
                                  ivUsed: ivSum / Double(active), dteDays: round2(dte))
    }

    static func daysUntil(_ expiry: String, now: Date) -> Double? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "America/New_York")
        guard let d = f.date(from: String(expiry.prefix(10))) else { return nil }
        return max(0, ExchangeSession(d).close.timeIntervalSince(now) / 86400)
    }
}
