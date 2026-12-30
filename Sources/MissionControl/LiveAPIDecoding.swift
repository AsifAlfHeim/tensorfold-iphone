import Foundation

// MARK: - Tolerant decoding for the live Mission Control API (Next.js + Neon Postgres)
//
// The live API returns raw Postgres rows: snake_case columns (`machine_id`, `last_seen`, `avg_entry`),
// BIGSERIAL ids as numbers or strings, NUMERIC columns as JSON strings ("612.4000"), REAL columns as numbers,
// and nullable columns. Demo data and older payloads use the camelCase Swift names. These helpers accept both.

struct FlexKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ s: String) { self.stringValue = s }
}

extension KeyedDecodingContainer where K == FlexKey {
    private func flexKeys(_ names: [String]) -> [FlexKey] { names.map { FlexKey($0) } }

    /// First present, non-null string; numbers are stringified (BIGSERIAL ids).
    func flexString(_ names: String...) -> String? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let s = try? decode(String.self, forKey: k) { return s }
            if let i = try? decode(Int64.self, forKey: k) { return String(i) }
            if let d = try? decode(Double.self, forKey: k) { return String(d) }
        }
        return nil
    }

    /// Number or numeric string ("612.4000"); nil when missing, null or unparsable.
    func flexDouble(_ names: String...) -> Double? { flexDouble(names) }

    func flexDouble(_ names: [String]) -> Double? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let d = try? decode(Double.self, forKey: k), d.isFinite { return d }
            if let s = try? decode(String.self, forKey: k) {
                let t = s.trimmingCharacters(in: .whitespaces)
                if let d = Double(t), d.isFinite { return d }
            }
        }
        return nil
    }

    func flexInt(_ names: String...) -> Int? { flexDouble(Array(names)).flatMap { Int(exactly: $0.rounded(.towardZero)) } }

    func flexBool(_ names: String...) -> Bool? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let b = try? decode(Bool.self, forKey: k) { return b }
            if let s = try? decode(String.self, forKey: k) {
                switch s.lowercased() { case "true", "t", "1", "yes": return true; case "false", "f", "0", "no": return false; default: break }
            }
            if let d = try? decode(Double.self, forKey: k) { return d != 0 }
        }
        return nil
    }

    /// ISO-8601 (with/without fractional seconds), Postgres text timestamps ("2026-12-25 23:56:49.9+00"), epoch.
    func flexDate(_ names: String...) -> Date? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let d = try? decode(Date.self, forKey: k) { return d }
            if let s = try? decode(String.self, forKey: k), let d = FlexDate.parsePostgres(s) { return d }
        }
        return nil
    }

    func flexStrings(_ names: String...) -> [String]? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let a = try? decode([String].self, forKey: k) { return a }
            if let s = try? decode(String.self, forKey: k) { return [s] }
        }
        return nil
    }

    func hasArray(_ names: String...) -> Bool {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if (try? nestedUnkeyedContainer(forKey: k)) != nil { return true }
        }
        return false
    }

    func flexArray<T: Decodable>(_ type: T.Type, _ names: String...) -> [T]? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let a = try? decode([T].self, forKey: k) { return a }
        }
        return nil
    }

    func flexNested(_ names: String...) -> KeyedDecodingContainer<FlexKey>? {
        for k in flexKeys(names) where contains(k) {
            if (try? decodeNil(forKey: k)) == true { continue }
            if let n = try? nestedContainer(keyedBy: FlexKey.self, forKey: k) { return n }
        }
        return nil
    }

    func missing(_ name: String, _ type: Any.Type) -> DecodingError {
        .keyNotFound(FlexKey(name), .init(codingPath: codingPath, debugDescription: "Missing \(name)"))
    }
}

enum FlexDate {
    static func parsePostgres(_ s: String) -> Date? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        // "+00" -> "+00:00"
        if let r = t.range(of: "[+-]\\d{2}$", options: .regularExpression) { t.replaceSubrange(r, with: t[r] + ":00") }
        if !t.hasSuffix("Z") && t.range(of: "[+-]\\d{2}:\\d{2}$", options: .regularExpression) == nil { t += "Z" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }

    /// ET regular session including exchange holidays and early closes.
    static func isRegularSession(_ date: Date) -> Bool {
        MarketSession.at(date) == .regular
    }
}

// MARK: - Heartbeats

extension MachineHeartbeat {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let raw = c.flexString("id", "machine_id", "machineId", "machine"), let mid = MachineID(rawValue: raw.lowercased()) else {
            throw c.missing("machine_id", MachineID.self)
        }
        guard let beat = c.flexDate("lastBeat", "last_seen", "lastSeen", "updated_at") else {
            throw c.missing("last_seen", Date.self)
        }
        id = mid
        lastBeat = beat
        // Telemetry may arrive top-level or inside the `meta` JSON object; top-level wins.
        let meta = c.flexNested("meta")
        func num(_ names: String...) -> Double? { c.flexDouble(names) ?? meta?.flexDouble(names) }
        cpuPercent = num("cpuPercent", "cpu_pct", "cpu") ?? 0
        ramPercent = num("ramPercent", "ram_pct", "ram") ?? 0
        tempC = num("tempC", "temp_c", "temp")
        thermalState = ThermalState.parse(c.flexString("thermalState", "thermal_state") ?? meta?.flexString("thermalState", "thermal_state"))
        gpuPercent = num("gpuPercent", "gpu_pct", "gpu")
        ramUsedGB = num("ramUsedGB", "ram_used_gb")
        ramTotalGB = num("ramTotalGB", "ram_total_gb")
        uptimeSeconds = num("uptimeSeconds", "uptime_seconds", "uptime_s").map { Int($0) }
        powerState = (c.flexString("powerState", "power_state") ?? meta?.flexString("powerState", "power_state"))?.lowercased()
        batteryPercent = num("batteryPercent", "battery_pct", "battery")
        if ramPercent == 0, let u = ramUsedGB, let t = ramTotalGB, t > 0 { ramPercent = u / t * 100 }
        gamingMode = c.flexBool("gamingMode", "gaming_mode", "paused") ?? false
        if let k = c.flexString("keepalive"), let state = KeepaliveState(rawValue: k) {
            keepalive = state
        } else if let meta, let k = meta.flexString("keepalive"), let state = KeepaliveState(rawValue: k) {
            keepalive = state
        } else {
            // The live API does not report keepalive: outside the regular session it is paused by design.
            keepalive = FlexDate.isRegularSession(beat) ? .active : .offHours
        }
    }
}

// MARK: - Market

extension MarketRegime {
    /// Live watcher regimes: warming | low | normal | high (volatility), plus trend_up | trend_down | chop.
    static func parse(_ raw: String?) -> MarketRegime {
        guard let r = raw?.lowercased().replacingOccurrences(of: "-", with: "_") else { return .range }
        switch r {
        case "trendup", "trend_up", "up", "bull", "bullish": return .trendUp
        case "trenddown", "trend_down", "down", "bear", "bearish": return .trendDown
        case "volatile", "high", "high_volatility", "catalyst_vol": return .volatile
        default: return .range   // range, chop, normal, low, warming
        }
    }
}

extension MarketIndicators {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        guard let p = c.flexDouble("price", "last") else { throw c.missing("price", Double.self) }
        symbol = sym
        price = p
        vwap = c.flexDouble("vwap") ?? p
        orbHigh = c.flexDouble("orbHigh", "orb_high") ?? p
        orbLow = c.flexDouble("orbLow", "orb_low") ?? p
        ema9 = c.flexDouble("ema9") ?? p
        ema20 = c.flexDouble("ema20") ?? p
        rvol = c.flexDouble("rvol") ?? 0
        atr = c.flexDouble("atr") ?? 0
        regime = MarketRegime.parse(c.flexString("regime", "volatility_regime"))
        let names: [(String, [String])] = [("vwap", ["vwap"]), ("orbHigh", ["orbHigh", "orb_high"]), ("orbLow", ["orbLow", "orb_low"]),
                                           ("ema9", ["ema9"]), ("ema20", ["ema20"]), ("rvol", ["rvol"]), ("atr", ["atr"])]
        let sent = Set(names.filter { c.flexDouble($0.1) != nil }.map(\.0))
        reportedFields = sent.count == names.count ? nil : sent
        asOf = (c.contains(FlexKey("quote_as_of")) ? c.flexDate("quote_as_of")
            : c.flexDate("asOf", "as_of", "updated_at", "updatedAt")) ?? .distantPast
        dayChange = c.flexDouble("day_change", "dayChange")
        dayChangePct = c.flexDouble("day_change_pct", "dayChangePct")
        dayHigh = c.flexDouble("day_high", "dayHigh")
        dayLow = c.flexDouble("day_low", "dayLow")
        volume = c.flexInt64("volume")
        rsi14 = c.flexDouble("rsi_14", "rsi14")
        trendStrength = c.flexDouble("trend_strength", "trendStrength")
        macd = c.flexNested("macd").flatMap { _ in try? c.decode(MACDIndicator.self, forKey: FlexKey("macd")) }
        keyLevels = (try? c.decode(KeyLevels.self, forKey: FlexKey("key_levels"))) ?? (try? c.decode(KeyLevels.self, forKey: FlexKey("keyLevels")))
    }
}

// MARK: - Positions

extension PositionMonitor {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol", "underlying") else { throw c.missing("symbol", String.self) }
        let sideRaw = (c.flexString("side") ?? "long").lowercased()
        symbol = sym
        side = sideRaw == "short" ? .short : .long
        id = c.flexString("id", "position_id") ?? "\(sym)-\(side.rawValue)"
        quantity = c.flexDouble("quantity", "qty") ?? 0
        entry = c.flexDouble("entry", "avg_entry", "avgEntry", "entry_price") ?? 0
        // The live table stores no last price; fall back to entry until the market snapshot fills it in.
        if let l = c.flexDouble("last", "last_price", "current_price", "price", "mark_price", "mark") { last = l; lastIsLive = true }
        else { last = entry; lastIsLive = false }
        target = c.flexDouble("target", "target_price", "targetPrice", "profit_target")
        stop = c.flexDouble("stop", "stop_price", "stopPrice", "trailing_stop", "stop_loss")
        updatedAt = c.flexDate("updated_at", "updatedAt")
        options = OptionDetails(c)
        if c.contains(FlexKey("quote_as_of")) {
            markAt = c.flexDate("quote_as_of")
        } else {
            markAt = c.flexDate("mark_at", "markAt") ?? (lastIsLive || options.livePnL != nil ? updatedAt : nil)
        }
        if let u = options.underlying, c.flexString("symbol") == nil { symbol = u }
        thoughtProcess = TradeThoughtProcess.from(c)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encode(side, forKey: FlexKey("side")); try c.encode(quantity, forKey: FlexKey("quantity"))
        try c.encode(entry, forKey: FlexKey("entry")); if lastIsLive { try c.encode(last, forKey: FlexKey("last")) }
        try c.encodeIfPresent(updatedAt, forKey: FlexKey("updated_at"))
        try c.encodeIfPresent(markAt, forKey: FlexKey("mark_at"))
        try c.encode(target, forKey: FlexKey("target")); try c.encode(stop, forKey: FlexKey("stop"))
        try options.encode(into: &c)
    }
}

// MARK: - Shadow

extension ShadowTrade {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        symbol = c.flexString("symbol") ?? ""
        side = (c.flexString("side") ?? "long").lowercased() == "short" ? .short : .long
        id = c.flexString("id") ?? "\(symbol)-\(c.flexString("opened_at") ?? "")"
        entry = c.flexDouble("entry", "entry_price") ?? 0
        exit = c.flexDouble("exit", "exit_price") ?? entry
        let qty = c.flexDouble("qty", "quantity") ?? 1
        pnl = c.flexDouble("pnl") ?? ((side == .long ? exit - entry : entry - exit) * qty)
        closedAt = c.flexDate("closedAt", "closed_at", "opened_at") ?? Date()
    }
}

extension ShadowStrategy {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sid = c.flexString("id", "strategy_id", "strategy") else { throw c.missing("id", String.self) }
        id = sid
        name = c.flexString("name") ?? sid
        let parked = c.flexBool("parked")
        summary = c.flexString("summary", "description") ?? (parked == true ? "Parked paper strategy." : "Paper strategy.")
        virtualPnL = c.flexDouble("virtualPnL", "pnl", "virtual_pnl") ?? 0
        winRate = c.flexDouble("winRate", "win_rate") ?? 0
        maxDrawdown = abs(c.flexDouble("maxDrawdown", "max_drawdown") ?? 0)
        if c.hasArray("trades", "trade_list") {
            trades = c.flexArray(ShadowTrade.self, "trades", "trade_list") ?? []
            reportedTradeCount = nil
        } else {
            trades = []
            // Live leaderboard: `trades` is the closed-trade COUNT, not a list.
            reportedTradeCount = c.flexInt("trades", "trade_count", "trades_count")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(name, forKey: FlexKey("name"))
        try c.encode(summary, forKey: FlexKey("summary")); try c.encode(virtualPnL, forKey: FlexKey("virtualPnL"))
        try c.encode(winRate, forKey: FlexKey("winRate")); try c.encode(maxDrawdown, forKey: FlexKey("maxDrawdown"))
        try c.encode(trades, forKey: FlexKey("trades"))
    }
}

// MARK: - News + predictions

extension PredictedDirection {
    static func parse(_ raw: String?) -> PredictedDirection? {
        switch raw?.lowercased() {
        case "bullish", "up", "long", "positive": return .bullish
        case "bearish", "down", "short", "negative": return .bearish
        case "neutral", "flat", "none": return .neutral
        default: return nil
        }
    }
}

extension PredictedImpact {
    static func parse(_ raw: String?) -> PredictedImpact? {
        switch raw?.lowercased() {
        case "low": return .low
        case "medium", "med", "moderate": return .medium
        case "high": return .high
        default: return nil
        }
    }

    /// No impact column live: derive from |sentiment score| (alerts fire at |score| >= 0.7).
    static func derive(score: Double?, movePct: Double?) -> PredictedImpact {
        if let s = score { let a = abs(s); return a >= 0.7 ? .high : (a >= 0.4 ? .medium : .low) }
        if let m = movePct { let a = abs(m); return a >= 2 ? .high : (a >= 0.75 ? .medium : .low) }
        return .low
    }
}

extension MovePrediction {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let move = c.flexDouble("predicted_move_pct", "predictedMovePct")
        let score = c.flexDouble("score")
        if let d = PredictedDirection.parse(c.flexString("direction")) { direction = d }
        else if let m = move, m != 0 { direction = m > 0 ? .bullish : .bearish }
        else if let s = score, s != 0 { direction = s > 0 ? .bullish : .bearish }
        else { direction = .neutral }
        impact = PredictedImpact.parse(c.flexString("impact")) ?? PredictedImpact.derive(score: score, movePct: move)
        confidence = c.flexDouble("confidence") ?? 0
        if let r = c.flexString("rationale") { rationale = r }
        else if let m = move { rationale = String(format: "Predicted move %+.2f%%.", m) }
        else { rationale = "" }
        model = c.flexString("model", "scored_by") ?? "deepseek"
    }
}

extension NewsHeadline {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let t = c.flexString("title", "headline") else { throw c.missing("headline", String.self) }
        title = t
        id = c.flexString("id") ?? t
        source = c.flexString("source") ?? "Unknown"
        publishedAt = c.flexDate("publishedAt", "published_at", "created_at") ?? Date()
        symbols = c.flexStrings("symbols") ?? c.flexString("symbol").map { [$0] } ?? []
        if let nested = c.flexNested("prediction") {
            _ = nested
            prediction = try? c.decode(MovePrediction.self, forKey: FlexKey("prediction"))
        } else if c.flexDouble("score", "predicted_move_pct", "confidence") != nil || c.flexString("rationale", "scored_by") != nil {
            prediction = try? MovePrediction(from: decoder)
        } else {
            prediction = nil
        }
    }
}

// MARK: - Event packets

extension EventPacket {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let body = c.flexNested("packet_json", "packet")
        id = c.flexString("id") ?? body?.flexString("id") ?? UUID().uuidString
        createdAt = c.flexDate("createdAt", "created_at") ?? body?.flexDate("published_at", "createdAt") ?? Date()
        symbol = c.flexString("symbol") ?? body?.flexString("symbol") ?? "MARKET"
        headline = c.flexString("headline", "title") ?? body?.flexString("headline") ?? ""
        source = c.flexString("source") ?? body?.flexString("source") ?? "Unknown"

        if c.flexNested("prediction") != nil, let p = try? c.decode(MovePrediction.self, forKey: FlexKey("prediction")) {
            prediction = p
        } else if let a = body?.flexNested("assessment", "prediction") {
            _ = a
            let key = body?.flexNested("assessment") != nil ? "assessment" : "prediction"
            prediction = (try? body?.decode(MovePrediction.self, forKey: FlexKey(key))) ?? MovePrediction(
                direction: .neutral, impact: .low, confidence: 0, rationale: "", model: "unknown")
        } else if let b = body, b.flexString("direction") != nil {
            // Watcher packet shape: { direction: up|down|neutral, confidence, impact, model }
            let dir = PredictedDirection.parse(b.flexString("direction")) ?? .neutral
            prediction = MovePrediction(direction: dir, impact: PredictedImpact.parse(b.flexString("impact")) ?? .low,
                                        confidence: b.flexDouble("confidence") ?? 0, rationale: b.flexString("rationale") ?? "",
                                        model: b.flexString("model") ?? "deepseek")
        } else {
            prediction = MovePrediction(direction: .neutral, impact: .low, confidence: 0, rationale: "", model: "unknown")
        }

        if c.flexNested("indicators") != nil {
            indicators = try? c.decode(MarketIndicators.self, forKey: FlexKey("indicators"))
        } else if let m = body?.flexNested("market"), m.flexString("symbol") != nil, m.flexDouble("price") != nil {
            let key = "market"
            indicators = try? body?.decode(MarketIndicators.self, forKey: FlexKey(key))
        } else {
            indicators = nil
        }
        notes = c.flexStrings("notes") ?? []
    }
}

// MARK: - Portfolio (GET /api/portfolio, mission-control/app/api/portfolio/route.ts)

extension PortfolioAccount {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        let mask = c.flexString("accountMask", "account_mask") ?? ""
        guard let eq = c.flexDouble("totalEquity", "total_equity") else { throw c.missing("total_equity", Double.self) }
        accountMask = mask
        totalEquity = eq
        cash = c.flexDouble("cash") ?? 0
        buyingPower = c.flexDouble("buyingPower", "buying_power") ?? 0
        missingRiskFields = c.flexArray(String.self, "missing_risk_fields", "missingRiskFields") ?? []
        let realized = c.flexDouble("dayRealizedPnL", "day_realized_pnl")
        let unrealized = c.flexDouble("dayUnrealizedPnL", "day_unrealized_pnl")
        if realized == nil { missingRiskFields.append("day_realized_pnl") }
        if unrealized == nil { missingRiskFields.append("day_unrealized_pnl") }
        dayRealizedPnL = realized ?? 0
        dayUnrealizedPnL = unrealized ?? 0
        let count = c.flexInt("openPositionsCount", "open_positions_count")
        countReported = c.flexBool("countReported") ?? (count != nil)
        openPositionsCount = count ?? 0
        dailyTradesCount = c.flexInt("dailyTradesCount", "daily_trades_count") ?? 0
        dailyTradesLimit = c.flexInt("dailyTradesLimit", "daily_trades_limit") ?? 2
        updatedAt = c.flexDate("updatedAt", "updated_at")
    }
}

extension PreservationLadder {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let eq = c.flexDouble("currentEquity", "equity", "current_equity") else { throw c.missing("equity", Double.self) }
        let fallback = PreservationLadder.from(equity: eq)
        currentEquity = eq
        tier = c.flexInt("tier", "current_tier") ?? fallback.tier
        nextMilestoneUSD = c.flexDouble("nextMilestoneUSD", "next_milestone", "next_milestone_usd")
        // Live shape: steps: [{target: 1000, progress_pct}, {target: 5000, progress_pct}].
        var p1k = c.flexDouble("progressTo1000Pct", "progress_to_1000_pct")
        var p5k = c.flexDouble("progressTo5000Pct", "progress_to_5000_pct")
        if let steps = c.flexArray(LadderStep.self, "steps") {
            for s in steps {
                if s.target == 1000, p1k == nil { p1k = s.progress }
                if s.target == 5000, p5k == nil { p5k = s.progress }
            }
        }
        progressTo1000Pct = p1k ?? fallback.progressTo1000Pct
        progressTo5000Pct = p5k ?? fallback.progressTo5000Pct
    }
}

private struct LadderStep: Decodable {
    var target: Double?
    var progress: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        target = c.flexDouble("target"); progress = c.flexDouble("progress_pct", "progressPct")
    }
}

extension PortfolioRiskMeters {
    /// Accepts the nested live shape (`max_risk_per_trade.pct`, `daily_loss_cap.cap_usd`, `daily_trades.count`, `ladder`)
    /// and a flat camel/snake shape.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        available = c.flexBool("available") ?? false
        stale = c.flexBool("stale") ?? false
        missingFields = c.flexArray(String.self, "missing_fields", "missingFields") ?? []
        let mr = c.flexNested("max_risk_per_trade", "maxRiskPerTrade")
        let lc = c.flexNested("daily_loss_cap", "dailyLossCap")
        let dt = c.flexNested("daily_trades", "dailyTrades")
        maxRiskPerTradePct = mr?.flexDouble("pct") ?? c.flexDouble("maxRiskPerTradePct", "max_risk_per_trade_pct") ?? 25
        maxRiskPerTradeUSD = mr?.flexDouble("usd") ?? c.flexDouble("maxRiskPerTradeUSD", "max_risk_per_trade_usd") ?? 0
        dailyLossCapPct = lc?.flexDouble("pct") ?? c.flexDouble("dailyLossCapPct", "daily_loss_cap_pct") ?? 25
        dailyLossCapUSD = lc?.flexDouble("cap_usd", "capUsd") ?? c.flexDouble("dailyLossCapUSD", "daily_loss_cap_usd") ?? 0
        dailyDrawdownUSD = lc?.flexDouble("drawdown_usd", "drawdownUsd") ?? c.flexDouble("dailyDrawdownUSD", "daily_drawdown_usd") ?? 0
        dailyLossUsedPct = lc?.flexDouble("used_pct", "usedPct") ?? c.flexDouble("dailyLossUsedPct", "daily_loss_used_pct") ?? 0
        dailyTradesCount = dt?.flexInt("count") ?? c.flexInt("dailyTradesCount", "daily_trades_count") ?? 0
        dailyTradesLimit = dt?.flexInt("limit") ?? c.flexInt("dailyTradesLimit", "daily_trades_limit") ?? 2
        let ladderKeys = ["ladder", "preservationLadder", "preservation_ladder"]
        if let k = ladderKeys.map(FlexKey.init).first(where: { c.contains($0) && (try? c.decodeNil(forKey: $0)) != true }),
           let l = try? c.decode(PreservationLadder.self, forKey: k) {
            preservationLadder = l
        } else {
            // Derive from max-risk USD / pct when the ladder is omitted.
            let eq = maxRiskPerTradePct > 0 ? maxRiskPerTradeUSD * 100 / maxRiskPerTradePct : 0
            preservationLadder = .from(equity: eq)
        }
    }
}

extension PortfolioTrade {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        symbol = sym.uppercased()
        openedAt = c.flexDate("openedAt", "opened_at")
        closedAt = c.flexDate("closedAt", "closed_at")
        id = c.flexString("id") ?? "\(symbol)-\(Int((openedAt ?? closedAt ?? .distantPast).timeIntervalSince1970))"
        strategy = c.flexString("strategy")
        dayType = c.flexString("dayType", "day_type")
        side = c.flexString("side")?.lowercased()
        qty = c.flexDouble("qty", "quantity")
        entryPrice = c.flexDouble("entryPrice", "entry_price")
        exitPrice = c.flexDouble("exitPrice", "exit_price")
        pnl = c.flexDouble("pnl")
        outcome = c.flexString("outcome")?.lowercased()
        notes = c.flexString("notes")
        thoughtProcess = TradeThoughtProcess.from(c)
    }
}

extension PortfolioStrategy {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let n = c.flexString("name") else { throw c.missing("name", String.self) }
        name = n
        rating = c.flexInt("rating").map { min(5, max(1, $0)) }
        weightPct = c.flexDouble("weightPct", "weight_pct")
        active = c.flexBool("active") ?? true
        notes = c.flexString("notes")
    }
}

extension RealPnLSide {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        closedTrades = c.flexInt("closedTrades", "closed_trades") ?? 0
        closedPnL = c.flexDouble("closedPnL", "closed_pnl") ?? 0
        winRatePct = c.flexDouble("winRatePct", "win_rate_pct")
        dayRealizedPnL = c.flexDouble("dayRealizedPnL", "day_realized_pnl")
        dayUnrealizedPnL = c.flexDouble("dayUnrealizedPnL", "day_unrealized_pnl")
    }
}

extension ShadowPnLSide {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        strategies = c.flexInt("strategies") ?? 0
        closedTrades = c.flexInt("closedTrades", "closed_trades") ?? 0
        totalPnL = c.flexDouble("totalPnL", "total_pnl") ?? 0
    }
}

extension RealVsShadowComparison {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        real = (try? c.decode(RealPnLSide.self, forKey: FlexKey("real"))) ?? RealPnLSide(closedTrades: 0, closedPnL: 0)
        shadow = (try? c.decode(ShadowPnLSide.self, forKey: FlexKey("shadow"))) ?? ShadowPnLSide(strategies: 0, closedTrades: 0, totalPnL: 0)
        deltaPnL = c.flexDouble("deltaPnL", "delta_pnl") ?? (real.closedPnL - shadow.totalPnL)
    }
}

extension PredictionScoreItem {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        headline = c.flexString("headline", "title") ?? ""
        symbol = c.flexString("symbol")
        id = c.flexString("id") ?? "\(symbol ?? "-")-\(headline.hashValue)"
        scoredBy = c.flexString("scoredBy", "scored_by")
        predictedMovePct = c.flexDouble("predictedMovePct", "predicted_move_pct")
        direction = c.flexString("direction")?.lowercased()
        actualMovePct = c.flexDouble("actualMovePct", "actual_move_pct")
        directionHit = c.flexBool("directionHit", "direction_hit")
        errorPct = c.flexDouble("errorPct", "error_pct")
        // Never call a row graded without an actual move to grade against.
        let raw = c.flexString("status").flatMap { PredictionScoreStatus(rawValue: $0.lowercased()) }
        status = (raw == .graded && actualMovePct != nil) ? .graded : .pending
        label = status == .pending ? "Pending market data" : (c.flexString("label") ?? (directionHit == true ? "Hit" : "Miss"))
    }
}

extension PortfolioHub {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func opt<T: Decodable>(_ t: T.Type, _ names: String...) -> T? {
            for n in names {
                let k = FlexKey(n)
                guard c.contains(k), (try? c.decodeNil(forKey: k)) != true else { continue }
                if let v = try? c.decode(T.self, forKey: k) { return v }
            }
            return nil
        }
        account = opt(PortfolioAccount.self, "account")
        if account == nil, c.flexNested("account") != nil, c.flexBool("synced") != false {
            throw MissionControlError.decoding("Invalid portfolio account")
        }
        synced = (c.flexBool("synced") ?? (account != nil)) && account != nil
        risk = synced ? opt(PortfolioRiskMeters.self, "risk") : nil
        trades = c.flexArray(PortfolioTrade.self, "trades") ?? []
        strategies = c.flexArray(PortfolioStrategy.self, "strategies") ?? []
        let rows = c.flexArray(LossyElement<PortfolioOpenPosition>.self, "openPositions", "open_positions", "positions")
        positionsReported = c.flexBool("positionsReported") ?? (rows != nil)
        openPositions = rows?.compactMap(\.value) ?? []
        let invalid = c.flexArray(LossyElement<String>.self, "invalid_positions")?.count ?? 0
        unreadablePositions = max(invalid, (rows?.count ?? 0) - openPositions.count, c.flexInt("unreadablePositions") ?? 0)
        if rows == nil && ["openPositions", "open_positions", "positions"].contains(where: { c.contains(FlexKey($0)) }) {
            unreadablePositions = max(1, unreadablePositions)
        }
        underlyingQuotes = [:]
        if let uq = c.flexNested("underlying_quotes", "underlyingQuotes") {
            for key in uq.allKeys {
                let sym = key.stringValue.uppercased()
                if let px = uq.flexDouble(key.stringValue), px > 0 { underlyingQuotes[sym] = px }
                else if let nested = uq.flexNested(key.stringValue), let px = nested.flexDouble("price"), px > 0 {
                    underlyingQuotes[sym] = px
                    underlyingQuoteDates[sym] = nested.flexDate("at")
                }
            }
        }
        realVsShadow = opt(RealVsShadowComparison.self, "realVsShadow", "real_vs_shadow")
        grokBotPnL = opt(GrokBotPnL.self, "grok_bot_pnl", "grokBotPnL")
        // Live shape is { rows, summary }; a bare array is accepted too.
        if let rows = c.flexArray(PredictionScoreItem.self, "predictionScorecard", "prediction_scorecard") {
            predictionScorecard = rows
        } else if let sc = c.flexNested("predictionScorecard", "prediction_scorecard") {
            predictionScorecard = sc.flexArray(PredictionScoreItem.self, "rows") ?? []
        } else {
            predictionScorecard = []
        }
    }
}
