import Foundation

// MARK: - Focus board (GET /api/focus)
//
// Candidate tickers posted by the watcher and the Brokerage Manager. Every numeric field is optional: a missing value
// renders as "—", never 0.

public enum FocusDirection: String, Codable, Sendable, CaseIterable, Equatable {
    case bullish, bearish, neutral, volatile
    static func parse(_ raw: String?) -> FocusDirection {
        switch raw?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "bullish", "bull", "up", "long": return .bullish
        case "bearish", "bear", "down", "short": return .bearish
        case "volatile", "vol", "two_way", "two-way": return .volatile
        default: return .neutral
        }
    }
    public var label: String { rawValue.capitalized }
}

public enum DayTypeFit: String, Codable, Sendable, CaseIterable, Equatable {
    case calmRange = "Calm/Range"
    case trendCatalyst = "Trend/Catalyst"
    case mixed = "Mixed"
    static func parse(_ raw: String?) -> DayTypeFit {
        let r = (raw ?? "").lowercased().filter { $0.isLetter }
        if r.hasPrefix("calm") || r == "range" { return .calmRange }
        if r.hasPrefix("trend") || r == "catalyst" { return .trendCatalyst }
        return .mixed
    }
}

public enum FocusSource: String, Codable, Sendable, CaseIterable, Equatable {
    case watcher
    case brokerageManager = "brokerage_manager"
    static func parse(_ raw: String?) -> FocusSource {
        let r = (raw ?? "").lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        return r.hasPrefix("brokerage") ? .brokerageManager : .watcher
    }
    public var label: String { self == .watcher ? "Watcher" : "Brokerage Manager" }
}

public struct FocusLevels: Codable, Sendable, Equatable {
    public var vwap: Double?
    public var orbHigh: Double?
    public var orbLow: Double?
    public var support: Double?
    public var resistance: Double?
    public init(vwap: Double? = nil, orbHigh: Double? = nil, orbLow: Double? = nil, support: Double? = nil, resistance: Double? = nil) {
        self.vwap = vwap; self.orbHigh = orbHigh; self.orbLow = orbLow; self.support = support; self.resistance = resistance
    }
    /// Label/value pairs in display order; values stay nil so the UI renders "—".
    public var rows: [(label: String, value: Double?)] {
        [("VWAP", vwap), ("ORB H", orbHigh), ("ORB L", orbLow), ("Support", support), ("Resistance", resistance)]
    }
    public var isEmpty: Bool { rows.allSatisfy { $0.value == nil } }
}

public struct FocusItem: Codable, Sendable, Identifiable, Equatable {
    public var symbol: String
    public var price: Double?
    public var changePct: Double?
    public var catalyst: String
    public var predictedDirection: FocusDirection
    /// 0...100, nil when unknown. A 0...1 value from the server is scaled up.
    public var confidence: Double?
    public var dayTypeFit: DayTypeFit
    public var levels: FocusLevels
    public var playbookStrategy: String
    public var source: FocusSource
    public var notes: String
    public var updatedAt: Date?
    public var id: String { "\(source.rawValue):\(symbol)" }

    public init(symbol: String, price: Double? = nil, changePct: Double? = nil, catalyst: String = "",
                predictedDirection: FocusDirection = .neutral, confidence: Double? = nil, dayTypeFit: DayTypeFit = .mixed,
                levels: FocusLevels = FocusLevels(), playbookStrategy: String = "", source: FocusSource = .watcher,
                notes: String = "", updatedAt: Date? = nil) {
        self.symbol = symbol.uppercased(); self.price = price; self.changePct = changePct; self.catalyst = catalyst
        self.predictedDirection = predictedDirection; self.confidence = confidence.map(Self.normalizeConfidence)
        self.dayTypeFit = dayTypeFit; self.levels = levels; self.playbookStrategy = playbookStrategy; self.source = source
        self.notes = notes; self.updatedAt = updatedAt
    }

    /// 0...1 -> 0...100; clamps to 0...100.
    public static func normalizeConfidence(_ v: Double) -> Double {
        let scaled = (v > 0 && v <= 1) ? v * 100 : v
        return min(100, max(0, scaled))
    }

    public var confidenceText: String { confidence.map { "\(Int($0.rounded()))%" } ?? TelemetryFormat.missing }
}

public struct FocusFeed: Codable, Sendable, Equatable {
    public var items: [FocusItem]
    public var updatedAt: Date?
    public init(items: [FocusItem] = [], updatedAt: Date? = nil) {
        self.items = FocusFeed.ordered(items); self.updatedAt = updatedAt
    }
    public static let empty = FocusFeed()

    /// Brokerage Manager first, then SPY/QQQ, then newest. Mirrors the server ordering so a stale cache sorts the same.
    public static func ordered(_ items: [FocusItem]) -> [FocusItem] {
        items.sorted { a, b in
            let sa = a.source == .brokerageManager ? 0 : 1, sb = b.source == .brokerageManager ? 0 : 1
            if sa != sb { return sa < sb }
            let ca = MarketSymbols.core.firstIndex(of: a.symbol) ?? 2, cb = MarketSymbols.core.firstIndex(of: b.symbol) ?? 2
            if ca != cb { return ca < cb }
            return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
        }
    }
}

extension FocusLevels {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        vwap = c.flexDouble("vwap"); orbHigh = c.flexDouble("orb_high", "orbHigh"); orbLow = c.flexDouble("orb_low", "orbLow")
        support = c.flexDouble("support"); resistance = c.flexDouble("resistance")
    }
}

extension FocusItem {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        guard let sym = c.flexString("symbol"), !sym.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw c.missing("symbol", String.self)
        }
        let levels = (try? c.decodeIfPresent(FocusLevels.self, forKey: FlexKey("levels"))) ?? nil
        self.init(symbol: sym.trimmingCharacters(in: .whitespaces),
                  price: c.flexDouble("price"),
                  changePct: c.flexDouble("change_pct", "changePct"),
                  catalyst: c.flexString("catalyst") ?? "",
                  predictedDirection: FocusDirection.parse(c.flexString("predicted_direction", "predictedDirection")),
                  confidence: c.flexDouble("confidence"),
                  dayTypeFit: DayTypeFit.parse(c.flexString("day_type_fit", "dayTypeFit")),
                  levels: levels ?? FocusLevels(),
                  playbookStrategy: c.flexString("playbook_strategy", "playbookStrategy") ?? "",
                  source: FocusSource.parse(c.flexString("source")),
                  notes: c.flexString("notes") ?? "",
                  updatedAt: c.flexDate("updated_at", "updatedAt"))
    }
}

extension FocusFeed {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        // Tolerate a bad row rather than losing the board.
        struct Lossy: Decodable { let item: FocusItem?
            init(from d: Decoder) throws { item = try? FocusItem(from: d) } }
        let rows = ((try? c.decodeIfPresent([Lossy].self, forKey: FlexKey("items"))) ?? nil)?.compactMap(\.item) ?? []
        self.init(items: rows, updatedAt: c.flexDate("updated_at", "updatedAt"))
    }
}

// MARK: - 3:20 PM ET flat-closeout rule

public enum CloseoutClock {
    public static let zone = TimeZone(identifier: "America/New_York")!
    public static let closeoutHour = FlatCloseoutClock.flatHour, closeoutMinute = FlatCloseoutClock.flatMinute

    public enum Status: Equatable, Sendable {
        /// Regular session, before 3:20 PM ET.
        case countingDown(remaining: TimeInterval)
        /// Between 3:20 and 4:00 PM ET: should already be flat.
        case pastCloseout
        /// Pre-market, after hours, weekend.
        case closed(nextSessionOpen: Date)
    }

    private static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }

    public static func status(at now: Date) -> Status {
        let cal = calendar
        let day = cal.startOfDay(for: now)
        let open = cal.date(bySettingHour: 9, minute: 30, second: 0, of: day)!
        let flat = cal.date(bySettingHour: closeoutHour, minute: closeoutMinute, second: 0, of: day)!
        let close = cal.date(bySettingHour: 16, minute: 0, second: 0, of: day)!
        let weekday = cal.component(.weekday, from: now)
        let isWeekday = weekday >= 2 && weekday <= 6
        if isWeekday && now >= open && now < flat { return .countingDown(remaining: flat.timeIntervalSince(now)) }
        if isWeekday && now >= flat && now < close { return .pastCloseout }
        return .closed(nextSessionOpen: nextOpen(after: now))
    }

    /// Next weekday 9:30 AM ET strictly after `now` (exchange holidays are not modelled).
    public static func nextOpen(after now: Date) -> Date {
        let cal = calendar
        var day = cal.startOfDay(for: now)
        for _ in 0..<8 {
            let open = cal.date(bySettingHour: 9, minute: 30, second: 0, of: day)!
            let wd = cal.component(.weekday, from: day)
            if open > now && wd >= 2 && wd <= 6 { return open }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return day
    }

    /// "1h 05m 09s" / "4m 02s".
    public static func countdownText(_ remaining: TimeInterval) -> String {
        let s = max(0, Int(remaining)), h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%dh %02dm %02ds", h, m, sec) : String(format: "%dm %02ds", m, sec)
    }

    public static func label(at now: Date) -> String {
        switch status(at: now) {
        case .countingDown(let r): return "Flat by 3:20 PM ET · \(countdownText(r))"
        case .pastCloseout: return "Past 3:20 PM ET · should be flat"
        case .closed(let next):
            let f = DateFormatter(); f.timeZone = zone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE h:mm a"
            return "Market closed · next session \(f.string(from: next)) ET"
        }
    }
}
