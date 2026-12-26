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
            if let d = try? decode(Double.self, forKey: k) { return d }
            if let s = try? decode(String.self, forKey: k) {
                let t = s.trimmingCharacters(in: .whitespaces)
                if let d = Double(t) { return d }
            }
        }
        return nil
    }

    func flexInt(_ names: String...) -> Int? { flexDouble(Array(names)).map { Int($0) } }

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

    /// US equities regular session, Mon-Fri 9:30-16:00 America/New_York (holidays not modelled).
    static func isRegularSession(_ date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let wd = cal.component(.weekday, from: date)
        guard (2...6).contains(wd) else { return false }
        let m = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        return m >= 570 && m < 960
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
        cpuPercent = c.flexDouble("cpuPercent", "cpu_pct", "cpu") ?? 0
        ramPercent = c.flexDouble("ramPercent", "ram_pct", "ram") ?? 0
        tempC = c.flexDouble("tempC", "temp_c", "temp") ?? 0
        gamingMode = c.flexBool("gamingMode", "gaming_mode", "paused") ?? false
        if let k = c.flexString("keepalive"), let state = KeepaliveState(rawValue: k) {
            keepalive = state
        } else if let meta = c.flexNested("meta"), let k = meta.flexString("keepalive"), let state = KeepaliveState(rawValue: k) {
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
        case "volatile", "high", "high_volatility": return .volatile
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
        asOf = c.flexDate("asOf", "updated_at", "updatedAt", "as_of") ?? Date()
    }
}

// MARK: - Positions

extension PositionMonitor {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol") else { throw c.missing("symbol", String.self) }
        let sideRaw = (c.flexString("side") ?? "long").lowercased()
        symbol = sym
        side = sideRaw == "short" ? .short : .long
        id = c.flexString("id", "position_id") ?? "\(sym)-\(side.rawValue)"
        quantity = c.flexDouble("quantity", "qty") ?? 0
        entry = c.flexDouble("entry", "avg_entry", "avgEntry", "entry_price") ?? 0
        // The live table stores no last price; fall back to entry until the market snapshot fills it in.
        if let l = c.flexDouble("last", "last_price", "current_price", "price") { last = l; lastIsLive = true }
        else { last = entry; lastIsLive = false }
        target = c.flexDouble("target", "target_price", "targetPrice") ?? entry
        stop = c.flexDouble("stop", "stop_price", "stopPrice", "trailing_stop") ?? entry
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: FlexKey.self)
        try c.encode(id, forKey: FlexKey("id")); try c.encode(symbol, forKey: FlexKey("symbol"))
        try c.encode(side, forKey: FlexKey("side")); try c.encode(quantity, forKey: FlexKey("quantity"))
        try c.encode(entry, forKey: FlexKey("entry")); try c.encode(last, forKey: FlexKey("last"))
        try c.encode(target, forKey: FlexKey("target")); try c.encode(stop, forKey: FlexKey("stop"))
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
