import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Cancellation

/// True for task / URL-loading cancellations (including wrapped/underlying errors). Pull-to-refresh cancels its task
/// when the gesture ends early; that is not a failure and must never surface an error banner.
public func isCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let u = error as? URLError, u.code == .cancelled { return true }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
    if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error, (under as NSError) !== ns { return isCancellationError(under) }
    return false
}

// MARK: - Rich market indicators

public struct MACDIndicator: Codable, Sendable, Equatable {
    public var line: Double?
    public var signal: Double?
    public var histogram: Double?
    public init(line: Double? = nil, signal: Double? = nil, histogram: Double? = nil) {
        self.line = line; self.signal = signal; self.histogram = histogram
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        line = c.flexDouble("line", "macd")
        signal = c.flexDouble("signal")
        histogram = c.flexDouble("histogram", "hist")
    }
}

public struct KeyLevels: Codable, Sendable, Equatable {
    public var support: [Double]
    public var resistance: [Double]
    public init(support: [Double] = [], resistance: [Double] = []) { self.support = support; self.resistance = resistance }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        support = c.flexDoubles("support")
        resistance = c.flexDoubles("resistance")
    }
}

extension KeyedDecodingContainer where K == FlexKey {
    /// Array of numbers or numeric strings; non-numeric entries dropped.
    func flexDoubles(_ name: String) -> [Double] {
        guard var arr = try? nestedUnkeyedContainer(forKey: FlexKey(name)) else { return [] }
        var out: [Double] = []
        while !arr.isAtEnd {
            if let d = try? arr.decode(Double.self) { out.append(d) }
            else if let s = try? arr.decode(String.self), let d = Double(s) { out.append(d) }
            else { _ = try? arr.decode(FlexSkip.self) }
        }
        return out
    }

    func flexInt64(_ names: String...) -> Int64? {
        for n in names {
            let k = FlexKey(n)
            if let v = try? decode(Int64.self, forKey: k) { return v }
            if let d = try? decode(Double.self, forKey: k) { return Int64(exactly: d.rounded(.towardZero)) }
            if let s = try? decode(String.self, forKey: k), let d = Double(s) { return Int64(exactly: d.rounded(.towardZero)) }
        }
        return nil
    }
}

struct FlexSkip: Decodable { init(from decoder: Decoder) throws {} }

// MARK: - Options

public struct OptionLeg: Codable, Sendable, Equatable, Hashable {
    public var optionSymbol: String?
    public var strike: Double
    public var expiry: String
    public var optionType: String   // "call" | "put"
    public var side: String         // "buy" | "sell"
    public var qty: Double
    public var entryPrice: Double?
    public var markPrice: Double?
    /// Implied volatility as a decimal (0.20 = 20%). Optional: older servers omit it.
    public var iv: Double?

    public init(optionSymbol: String? = nil, strike: Double, expiry: String, optionType: String, side: String, qty: Double,
                entryPrice: Double? = nil, markPrice: Double? = nil, iv: Double? = nil) {
        self.iv = iv
        self.optionSymbol = optionSymbol; self.strike = strike; self.expiry = expiry; self.optionType = optionType
        self.side = side; self.qty = qty; self.entryPrice = entryPrice; self.markPrice = markPrice
    }

    enum CodingKeys: String, CodingKey {
        case optionSymbol = "option_symbol", strike, expiry, optionType = "option_type", side, qty
        case entryPrice = "entry_price", markPrice = "mark_price", iv
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        optionSymbol = c.flexString("option_symbol", "optionSymbol", "symbol")
        strike = c.flexDouble("strike") ?? 0
        expiry = c.flexString("expiry", "expiration", "exp", "expiration_date") ?? ""
        let t = (c.flexString("option_type", "optionType", "type", "right", "kind") ?? "").lowercased()
        optionType = (t == "put" || t == "p" || t == "puts") ? "put" : (["call", "c", "calls"].contains(t) ? "call" : "")
        let s = (c.flexString("side", "action") ?? "").lowercased()
        side = (s == "sell" || s == "short" || s == "sell_to_open") ? "sell" : (["buy", "long", "buy_to_open"].contains(s) ? "buy" : "")
        qty = c.flexDouble("qty", "quantity") ?? 0
        entryPrice = c.flexDouble("entry_price", "entryPrice", "entry", "avg_entry")
        markPrice = c.flexDouble("mark_price", "markPrice", "mark", "current_price", "last")
        iv = OptionIV.normalize(c.flexDouble("iv", "implied_volatility", "impliedVolatility"))
    }

    public var isValidContract: Bool {
        strike.isFinite && strike > 0 && qty.isFinite && qty >= 1 && qty.rounded() == qty &&
        ["call", "put"].contains(optionType) && ["buy", "sell"].contains(side)
    }
    public var isCall: Bool { optionType == "call" }
    public var isBuy: Bool { side == "buy" }
    /// "BUY 1 600C 2026-12-31"
    public var summary: String {
        guard isValidContract else { return "Incomplete contract" }
        let q = String(format: "%.0f", qty)
        let k = strike == strike.rounded() ? String(format: "%.0f", strike) : String(format: "%.2f", strike)
        return "\(isBuy ? "BUY" : "SELL") \(q) \(k)\(isCall ? "C" : "P") \(expiry)"
    }
}

/// Shared option/strategy fields carried by both PositionMonitor and PortfolioOpenPosition.
public struct OptionDetails: Codable, Sendable, Equatable {
    public var instrumentType: String?
    public var dataError: String?
    public var underlying: String?
    public var strategyName: String?
    public var legs: [OptionLeg] = []
    public var netDebitCredit: Double?
    public var netType: String?
    public var targetPrice: Double?
    public var stopLoss: Double?
    public var livePnL: Double?
    public var dte: Int?
    /// Position-level implied volatility (decimal). Falls back per leg in the payoff engine.
    public var iv: Double?
    /// Round 4 house-money scale-out flags (snake_case on the wire; absent on older servers).
    public var scaledOut: Bool?
    public var initialCostRecovered: Bool?
    public var contractsTrimmed: Int?
    /// Spot price of the underlying returned by /api/positions or /api/portfolio (fresh snapshot, live Yahoo, or last close).
    public var underlyingPrice: Double?

    public init(instrumentType: String? = nil, underlying: String? = nil, strategyName: String? = nil, legs: [OptionLeg] = [],
                netDebitCredit: Double? = nil, netType: String? = nil, targetPrice: Double? = nil, stopLoss: Double? = nil,
                livePnL: Double? = nil, dte: Int? = nil) {
        self.instrumentType = instrumentType; self.underlying = underlying; self.strategyName = strategyName; self.legs = legs
        self.netDebitCredit = netDebitCredit; self.netType = netType; self.targetPrice = targetPrice; self.stopLoss = stopLoss
        self.livePnL = livePnL; self.dte = dte
    }

    init(_ c: KeyedDecodingContainer<FlexKey>) {
        instrumentType = c.flexString("instrument_type", "instrumentType")?.lowercased()
        underlying = c.flexString("underlying", "underlying_symbol")
        strategyName = c.flexString("strategy_name", "strategyName")
        dataError = c.flexString("data_error", "dataError")
        legs = c.flexArray(OptionLeg.self, "legs") ?? []
        if legs.count == 1 {
            if legs[0].qty == 0, let qty = c.flexDouble("qty", "quantity") { legs[0].qty = abs(qty) }
            if legs[0].side.isEmpty, let side = c.flexString("side") {
                if side == "long" { legs[0].side = "buy" }
                if side == "short" { legs[0].side = "sell" }
            }
        }
        netDebitCredit = c.flexDouble("net_debit_credit", "netDebitCredit")
        netType = c.flexString("net_type", "netType")?.lowercased()
        targetPrice = c.flexDouble("target_price", "profit_target", "targetPrice")
        stopLoss = c.flexDouble("stop_price", "stop_loss", "stopLoss")
        livePnL = c.flexDouble("live_pnl", "unrealized_pnl", "livePnL")
        dte = c.flexInt("dte")
        iv = OptionIV.normalize(c.flexDouble("iv", "implied_volatility", "impliedVolatility"))
        scaledOut = c.flexBool("scaled_out", "scaledOut")
        initialCostRecovered = c.flexBool("initial_cost_recovered", "initialCostRecovered")
        contractsTrimmed = c.flexInt("contracts_trimmed", "contractsTrimmed")
        underlyingPrice = c.flexDouble("underlying_price", "underlyingPrice")
    }

    func encode(into c: inout KeyedEncodingContainer<FlexKey>) throws {
        try c.encodeIfPresent(dataError, forKey: FlexKey("data_error"))
        try c.encodeIfPresent(instrumentType, forKey: FlexKey("instrument_type"))
        try c.encodeIfPresent(underlying, forKey: FlexKey("underlying"))
        try c.encodeIfPresent(strategyName, forKey: FlexKey("strategy_name"))
        if !legs.isEmpty { try c.encode(legs, forKey: FlexKey("legs")) }
        try c.encodeIfPresent(netDebitCredit, forKey: FlexKey("net_debit_credit"))
        try c.encodeIfPresent(netType, forKey: FlexKey("net_type"))
        try c.encodeIfPresent(livePnL, forKey: FlexKey("live_pnl"))
        try c.encodeIfPresent(dte, forKey: FlexKey("dte"))
        try c.encodeIfPresent(iv, forKey: FlexKey("iv"))
        try c.encodeIfPresent(scaledOut, forKey: FlexKey("scaled_out"))
        try c.encodeIfPresent(initialCostRecovered, forKey: FlexKey("initial_cost_recovered"))
        try c.encodeIfPresent(contractsTrimmed, forKey: FlexKey("contracts_trimmed"))
        try c.encodeIfPresent(underlyingPrice, forKey: FlexKey("underlying_price"))
    }

    /// Option when flagged so, or whenever legs are present.
    public var isOption: Bool {
        !legs.isEmpty || instrumentType == "option" || instrumentType == "multi_leg_option"
    }
    public var isMultiLeg: Bool { instrumentType == "multi_leg_option" || legs.count > 1 }
}

/// Open position row from /api/portfolio (`open_positions`). Equity rows decode unchanged.
public struct PortfolioOpenPosition: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var symbol: String
    public var side: String?
    public var quantity: Double?
    public var avgEntry: Double?
    public var markPrice: Double?
    public var instrumentType: String? { get { details.instrumentType } set { details.instrumentType = newValue } }
    public var underlying: String? { get { details.underlying } set { details.underlying = newValue } }
    public var strategyName: String? { get { details.strategyName } set { details.strategyName = newValue } }
    public var legs: [OptionLeg] { get { details.legs } set { details.legs = newValue } }
    public var netDebitCredit: Double? { get { details.netDebitCredit } set { details.netDebitCredit = newValue } }
    public var netType: String? { get { details.netType } set { details.netType = newValue } }
    public var targetPrice: Double? { get { details.targetPrice } set { details.targetPrice = newValue } }
    public var stopLoss: Double? { get { details.stopLoss } set { details.stopLoss = newValue } }
    public var livePnL: Double? { get { details.livePnL } set { details.livePnL = newValue } }
    public var dte: Int? { get { details.dte } set { details.dte = newValue } }
    public var details: OptionDetails
    public var scaledOut: Bool? { get { details.scaledOut } set { details.scaledOut = newValue } }
    public var initialCostRecovered: Bool? { get { details.initialCostRecovered } set { details.initialCostRecovered = newValue } }
    public var contractsTrimmed: Int? { get { details.contractsTrimmed } set { details.contractsTrimmed = newValue } }

    public init(id: String, symbol: String, side: String? = nil, quantity: Double? = nil, avgEntry: Double? = nil,
                markPrice: Double? = nil, details: OptionDetails = OptionDetails()) {
        self.id = id; self.symbol = symbol; self.side = side; self.quantity = quantity; self.avgEntry = avgEntry
        self.markPrice = markPrice; self.details = details
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let d = OptionDetails(c)
        guard let sym = c.flexString("symbol") ?? d.underlying else { throw c.missing("symbol", String.self) }
        symbol = sym
        side = c.flexString("side")?.lowercased()
        id = c.flexString("id", "position_id") ?? "\(sym)-\(d.strategyName ?? side ?? "")"
        quantity = c.flexDouble("quantity", "qty")
        avgEntry = c.flexDouble("avg_entry", "avgEntry", "entry", "entry_price")
        markPrice = c.flexDouble("mark_price", "markPrice", "last", "current_price")
        details = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encodeIfPresent(side, forKey: FlexKey("side")); try c.encodeIfPresent(quantity, forKey: FlexKey("quantity"))
        try c.encodeIfPresent(avgEntry, forKey: FlexKey("avg_entry")); try c.encodeIfPresent(markPrice, forKey: FlexKey("mark_price"))
        try c.encodeIfPresent(targetPrice, forKey: FlexKey("target_price")); try c.encodeIfPresent(stopLoss, forKey: FlexKey("stop_loss"))
        try details.encode(into: &c)
    }
}

/// One option position/strategy for display, merged from /api/positions and /api/portfolio open positions.
public struct OptionStrategyView: Sendable, Equatable, Identifiable {
    public var id: String
    public var underlying: String
    public var strategyName: String
    public var legs: [OptionLeg]
    public var quantity: Double?
    public var netDebitCredit: Double?
    public var netType: String?
    public var dte: Int?
    public var targetPrice: Double?
    public var stopLoss: Double?
    public var livePnL: Double?
    public var isMultiLeg: Bool
    /// Position-level IV (decimal) when the server sends one.
    public var iv: Double? = nil
    public var dataError: String? = nil

    public var markAt: Date? = nil

    /// Dedupe key: underlying + strategy + sorted leg summaries.
    var dedupeKey: String {
        ([underlying.uppercased(), strategyName.lowercased()] + legs.map(\.summary).sorted()).joined(separator: "|")
    }

    public static func merge(positions: [PositionMonitor], open: [PortfolioOpenPosition], underlying: String? = nil) -> [OptionStrategyView] {
        var out: [OptionStrategyView] = []
        var seen: [String: Int] = [:]
        func add(_ v: OptionStrategyView) {
            if let u = underlying, v.underlying.uppercased() != u.uppercased() { return }
            if let i = seen[v.dedupeKey] {
                // Fill gaps from the second source without duplicating the row.
                var e = out[i]
                e.livePnL = e.livePnL ?? v.livePnL; e.dte = e.dte ?? v.dte; e.netDebitCredit = e.netDebitCredit ?? v.netDebitCredit
                e.netType = e.netType ?? v.netType; e.targetPrice = e.targetPrice ?? v.targetPrice; e.stopLoss = e.stopLoss ?? v.stopLoss
                e.quantity = e.quantity ?? v.quantity; e.iv = e.iv ?? v.iv
                out[i] = e
                return
            }
            seen[v.dedupeKey] = out.count; out.append(v)
        }
        for p in positions where p.options.isOption {
            let d = p.options
            add(OptionStrategyView(id: "pos-\(p.id)", underlying: d.underlying ?? p.symbol, strategyName: d.strategyName ?? defaultName(d),
                                   legs: d.legs, quantity: p.quantity, netDebitCredit: d.netDebitCredit, netType: d.netType, dte: d.dte,
                                   targetPrice: d.targetPrice, stopLoss: d.stopLoss, livePnL: p.reportedPnL, isMultiLeg: d.isMultiLeg,
                                   iv: d.iv, dataError: d.dataError, markAt: p.markAt))
        }
        for p in open where p.details.isOption {
            let d = p.details
            add(OptionStrategyView(id: "pf-\(p.id)", underlying: d.underlying ?? p.symbol, strategyName: d.strategyName ?? defaultName(d),
                                   legs: d.legs, quantity: p.quantity, netDebitCredit: d.netDebitCredit, netType: d.netType, dte: d.dte,
                                   targetPrice: d.targetPrice, stopLoss: d.stopLoss, livePnL: d.livePnL, isMultiLeg: d.isMultiLeg, iv: d.iv, dataError: d.dataError))
        }
        return out
    }

    static func defaultName(_ d: OptionDetails) -> String {
        if d.legs.count == 1, let l = d.legs.first { return "\(l.isBuy ? "Long" : "Short") \(l.isCall ? "Call" : "Put")" }
        return d.legs.count > 1 ? "\(d.legs.count)-leg strategy" : "Option"
    }
}

// MARK: - Watchlist

public struct WatchlistItem: Codable, Sendable, Equatable, Identifiable {
    public var symbol: String
    public var core: Bool
    public var addedBy: String?
    public var notes: String?
    public var addedAt: String?
    public var id: String { symbol }

    public init(symbol: String, core: Bool = false, addedBy: String? = nil, notes: String? = nil, addedAt: String? = nil) {
        self.symbol = symbol; self.core = core; self.addedBy = addedBy; self.notes = notes; self.addedAt = addedAt
    }
    enum CodingKeys: String, CodingKey { case symbol, core, addedBy = "added_by", notes, addedAt = "added_at" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let s = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        symbol = s.uppercased()
        core = c.flexBool("core") ?? false
        addedBy = c.flexString("added_by", "addedBy")
        notes = c.flexString("notes")
        addedAt = c.flexString("added_at", "addedAt")
    }
}

public struct WatchlistResponse: Codable, Sendable, Equatable {
    public static let defaultCore = ["SPY", "QQQ", "VIX"]
    public var symbols: [String]
    public var coreSymbols: [String]
    public var items: [WatchlistItem]

    public init(symbols: [String], coreSymbols: [String] = WatchlistResponse.defaultCore, items: [WatchlistItem] = []) {
        self.symbols = symbols; self.coreSymbols = coreSymbols; self.items = items
    }
    enum CodingKeys: String, CodingKey { case symbols, coreSymbols = "core_symbols", items }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        items = c.flexArray(WatchlistItem.self, "items") ?? []
        symbols = (c.flexStrings("symbols") ?? items.map(\.symbol)).map { $0.uppercased() }
        let core = c.flexStrings("core_symbols", "coreSymbols") ?? items.filter(\.core).map(\.symbol)
        coreSymbols = core.isEmpty ? Self.defaultCore : core.map { $0.uppercased() }
    }
}

public enum WatchlistSymbol {
    /// Uppercased, trimmed, 1-10 chars of A-Z 0-9 . - ^ $ ; nil when invalid.
    public static func normalize(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (1...10).contains(s.count) else { return nil }
        let ok = s.unicodeScalars.allSatisfy { CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) || ".-^$".unicodeScalars.contains($0) }
        return ok ? s : nil
    }
}

// MARK: - Optional formatting (— for missing values; never a fake 0)

public extension Fmt {
    static let missing = "—"
    static func price(_ v: Double?) -> String { v.map { price($0) } ?? missing }
    static func money(_ v: Double?) -> String { v.map { money($0) } ?? missing }
    static func signedPrice(_ v: Double?) -> String { v.map { String(format: "%+.2f", $0) } ?? missing }
    static func signedPct(_ v: Double?) -> String { v.map { String(format: "%+.2f%%", $0) } ?? missing }
    static func number(_ v: Double?, digits: Int = 1) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? missing }
    static func volume(_ v: Int64?) -> String {
        guard let v else { return missing }
        let d = Double(v)
        if d >= 1e9 { return String(format: "%.2fB", d / 1e9) }
        if d >= 1e6 { return String(format: "%.2fM", d / 1e6) }
        if d >= 1e3 { return String(format: "%.1fK", d / 1e3) }
        return String(v)
    }
    static func levels(_ v: [Double]?) -> String {
        guard let v, !v.isEmpty else { return missing }
        return v.prefix(3).map { price($0) }.joined(separator: " · ")
    }
    static func netDebitCredit(_ v: Double?, type: String?) -> String {
        guard let v else { return missing }
        let t = type ?? (v < 0 ? "credit" : "debit")
        return "\(price(abs(v))) \(t)"
    }
}

public enum MarketWatchlist {
    /// Chip order: core symbols, then watchlist customs, then any other symbol the market feed returned.
    public static func chips(watchlist: [String], core: Set<String>, marketSymbols: [String]) -> [String] {
        var seen = Set<String>(); var out: [String] = []
        let coreOrdered = WatchlistResponse.defaultCore.filter { core.contains($0) } + core.sorted().filter { !WatchlistResponse.defaultCore.contains($0) }
        for s in coreOrdered + watchlist + marketSymbols {
            let u = s.uppercased(); if seen.insert(u).inserted { out.append(u) }
        }
        return out
    }
}

public enum OptionIV {
    /// Accepts decimal (0.18) or percent (18) IV; nil / non-positive stays nil.
    public static func normalize(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v > 0 else { return nil }
        let decimal = v > 3 ? v / 100 : v
        return decimal > 0.01 ? decimal : nil
    }
    /// Leg IV, else position IV, else live VIX/100, else 0.20.
    public static func resolve(leg: Double? = nil, position: Double? = nil, vix: Double? = nil) -> Double {
        if let l = normalize(leg) { return l }
        if let p = normalize(position) { return p }
        if let v = vix, v.isFinite, v > 0 { return v / 100 }
        return 0.20
    }
}
