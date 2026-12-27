import Foundation

/// Round 4 demo fixtures: P&L calendar heatmap, catalyst calendar, market internals, price alerts and a
/// 4-contract QQQ call for the House-Money Scale-Out tracker. Demo mode and UITests only.
extension DemoMissionControlService {
    /// 4x QQQ 545C @ 3.20, mark 4.85. Trim target (default trim 2) = 3.20*4/2 = 6.40.
    static func demoHouseMoneyPosition() -> PositionMonitor {
        var p = PositionMonitor(id: "pos-qqq-calls", symbol: "QQQ", side: .long, quantity: 4, entry: 3.20, last: 4.85,
                                target: 6.40, stop: 2.10)
        p.options = OptionDetails(instrumentType: "option", underlying: "QQQ", strategyName: "Long Call",
            legs: [OptionLeg(strike: 545, expiry: "2027-01-15", optionType: "call", side: "buy", qty: 4, entryPrice: 3.20, markPrice: 4.85)],
            netDebitCredit: 3.20, netType: "debit", targetPrice: 6.40, stopLoss: 2.10, livePnL: 660, dte: 19)
        p.scaledOut = false; p.initialCostRecovered = false; p.contractsTrimmed = 0
        return p
    }

    public func fetchPortfolioCalendar(month: String?) async throws -> PortfolioCalendarResponse {
        Self.demoCalendar(month: month ?? CalendarMonth.string(demoNow), now: demoNow)
    }

    static func demoCalendar(month m: String, now: Date) -> PortfolioCalendarResponse {
        let today = DailyControlState.etDateString(now)
        // Deterministic pseudo-random P&L per weekday: seeded by date so every render matches.
        var days: [PortfolioCalendarDay] = []
        for (i, d) in CalendarMonth.grid(m).enumerated() {
            guard let d, d <= today else { continue }
            let wd = i % 7
            guard wd != 0 && wd != 6 else { continue }
            let seed = d.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 9973 }
            let flat = seed % 11 == 0
            let pnl = flat ? 0 : Double((seed % 140) - 52) * 0.85
            let trades = flat ? 0 : 1 + seed % 2
            let wins = pnl > 0 ? trades : (trades > 1 ? 1 : 0), losses = trades - wins
            let tradeRows = (0..<trades).map { k in
                CalendarTrade(id: "demo-cal-\(d)-\(k)", symbol: k == 0 ? "SPY" : "QQQ", side: "long", quantity: 1,
                              entry: 610 + Double(seed % 9), exit: 610 + Double(seed % 9) + pnl / Double(trades) / 10,
                              pnl: (pnl / Double(trades) * 100).rounded() / 100, strategy: k == 0 ? "ORB + VWAP hold" : "9/20 EMA pullback")
            }
            let decisions = flat ? [CalendarDecision(id: "demo-dec-\(d)", symbol: "SPY", action: "skip",
                                                     reasoning: "Choppy inside day below VWAP; no A+ setup.", confidence: 0.7)]
                : [CalendarDecision(id: "demo-dec-\(d)", symbol: "SPY", action: "enter",
                                    reasoning: "ORB break with RVOL 1.6 and VWAP hold; 2R target.", confidence: 0.68)]
            let brief = flat ? nil : DailyBrief(id: "demo-post-cal-\(d)", date: d, type: .postClose, title: "Post-Close Replay",
                                                regime: pnl >= 0 ? "trend_up" : "chop",
                                                summary: pnl >= 0 ? "Plan followed: ORB continuation paid." : "Faded too early into strength; stop respected.",
                                                bullets: ["Flat by 3:20 PM ET", pnl >= 0 ? "Scaled a third at 1.5R" : "Cut at -1R, no revenge trade"],
                                                focusSymbols: ["SPY"], source: "demo")
            days.append(PortfolioCalendarDay(date: d, realizedPnL: (pnl * 100).rounded() / 100, realizedPnLPct: (pnl / 7.42 * 100).rounded() / 100,
                                             tradeCount: trades, wins: wins, losses: losses, decisionsCount: decisions.count,
                                             hasPostCloseBrief: brief != nil, trades: tradeRows, decisions: decisions, postCloseBrief: brief))
        }
        let net = days.reduce(0) { $0 + $1.realizedPnL }
        let w = days.reduce(0) { $0 + $1.wins }, l = days.reduce(0) { $0 + $1.losses }
        let summary = PortfolioCalendarSummary(netPnL: (net * 100).rounded() / 100, netPnLPct: (net / 7.42 * 100).rounded() / 100,
                                               tradingDays: days.count, greenDays: days.filter(\.isGreen).count,
                                               redDays: days.filter(\.isRed).count, flatDays: days.filter { !$0.isGreen && !$0.isRed }.count,
                                               totalTrades: w + l, wins: w, losses: l, winRate: w + l > 0 ? (Double(w) / Double(w + l) * 1000).rounded() / 10 : 0)
        return PortfolioCalendarResponse(month: m, summary: summary, days: days)
    }

    public func fetchCatalystCalendar(days: Int) async throws -> CatalystCalendarResponse {
        Self.demoCatalysts(now: demoNow, days: days)
    }

    static func demoCatalysts(now: Date, days: Int = 30) -> CatalystCalendarResponse {
        func d(_ n: Int) -> String { DailyControlState.etDateString(now.addingTimeInterval(Double(n) * 86_400)) }
        let all = [
            CatalystEvent(id: "demo-cpi", date: d(2), timeET: "08:30", title: "CPI (Dec)", category: .macro, impact: "high", daysUntil: 2,
                          highVolatilityExpected: true, description: "Core CPI consensus +0.3% m/m. A hot print reprices cuts."),
            CatalystEvent(id: "demo-jobless", date: d(1), timeET: "08:30", title: "Initial Jobless Claims", category: .macro, impact: "medium",
                          daysUntil: 1, description: "Consensus 225K."),
            CatalystEvent(id: "demo-fomc", date: d(9), timeET: "14:00", title: "FOMC Rate Decision", category: .macro, impact: "high",
                          daysUntil: 9, highVolatilityExpected: true, description: "Statement 2:00 PM, presser 2:30 PM ET. Trend day expected."),
            CatalystEvent(id: "demo-nvda", date: d(5), timeET: "16:20", title: "NVIDIA Earnings", category: .earnings, impact: "high", symbol: "NVDA",
                          daysUntil: 5, highVolatilityExpected: true, description: "Implied move ±7.4%."),
            CatalystEvent(id: "demo-tsla", date: d(12), timeET: "16:05", title: "Tesla Earnings", category: .earnings, impact: "medium", symbol: "TSLA",
                          daysUntil: 12, description: "Deliveries already reported."),
        ].filter { $0.daysUntil <= days }
        return CatalystCalendarResponse(generatedAt: ISO8601DateFormatter().string(from: now), daysAhead: days, events: all)
    }

    public func fetchMarketInternals() async throws -> MarketInternalsResponse { Self.demoInternals(now: demoNow) }

    static func demoInternals(now: Date) -> MarketInternalsResponse {
        let ts = ISO8601DateFormatter().string(from: now)
        let rows: [(String, String, String, Double, Double)] = [
            ("^VIX", "VIX", "macro", 14.82, -3.4), ("^TNX", "10Y", "macro", 4.21, -0.6), ("DX-Y.NYB", "DXY", "macro", 103.44, 0.12),
            ("XLK", "XLK", "sector", 241.30, 0.84), ("SMH", "SMH", "sector", 268.75, 1.62), ("XLF", "XLF", "sector", 48.12, 0.31),
            ("XLE", "XLE", "sector", 86.40, -0.72),
        ]
        let items = rows.map { r in
            MarketInternalItem(symbol: r.0, label: r.1, group: r.2, price: r.3, change: (r.3 * r.4 / 100 * 100).rounded() / 100,
                               changePct: r.4, updatedAt: ts)
        }
        return MarketInternalsResponse(updatedAt: ts, regime: .riskOn, source: "cache", items: items)
    }

    public func fetchPriceAlerts(symbol: String?) async throws -> PriceAlertsResponse {
        PriceAlertsResponse(alerts: alertsBox.list(symbol: symbol, now: demoNow))
    }

    public func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String?, note: String?) async throws -> PriceAlert {
        alertsBox.create(symbol: symbol, targetPrice: targetPrice, direction: direction, label: label, note: note, now: demoNow)
    }

    public func deletePriceAlert(id: String) async throws -> String {
        guard alertsBox.delete(id) else { throw MissionControlError.http(404) }
        return id
    }
}

/// Demo-only in-memory price alerts (seeded with SPY ORB High / QQQ support + one triggered NVDA alert).
final class DemoPriceAlertBox: @unchecked Sendable {
    private let lock = NSLock()
    private var alerts: [PriceAlert]?
    private var counter = 0

    private func seed(_ now: Date) -> [PriceAlert] {
        let ts = ISO8601DateFormatter().string(from: now)
        return [
            PriceAlert(id: "demo-alert-spy-orb", symbol: "SPY", targetPrice: 614.50, direction: .above, label: "ORB High", createdAt: ts),
            PriceAlert(id: "demo-alert-spy-sup", symbol: "SPY", targetPrice: 608.90, direction: .below, label: "Support", createdAt: ts),
            PriceAlert(id: "demo-alert-qqq-res", symbol: "QQQ", targetPrice: 545.00, direction: .above, label: "Resistance", createdAt: ts),
            PriceAlert(id: "demo-alert-nvda-vwap", symbol: "NVDA", targetPrice: 187.60, direction: .below, label: "VWAP", active: false,
                       triggeredAt: ISO8601DateFormatter().string(from: now.addingTimeInterval(-1200)), triggeredPrice: 187.55, createdAt: ts),
        ]
    }
    func list(symbol: String?, now: Date) -> [PriceAlert] {
        lock.lock(); defer { lock.unlock() }
        if alerts == nil { alerts = seed(now) }
        guard let s = symbol?.uppercased(), !s.isEmpty else { return alerts! }
        return alerts!.filter { $0.symbol == s }
    }
    func create(symbol: String, targetPrice: Double, direction: String, label: String?, note: String?, now: Date) -> PriceAlert {
        lock.lock(); defer { lock.unlock() }
        if alerts == nil { alerts = seed(now) }
        counter += 1
        let a = PriceAlert(id: "demo-alert-new-\(counter)", symbol: symbol.uppercased(), targetPrice: targetPrice,
                           direction: PriceAlertDirection(rawValue: direction) ?? .above, label: label, note: note,
                           createdAt: ISO8601DateFormatter().string(from: now))
        alerts!.append(a); return a
    }
    func delete(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let i = alerts?.firstIndex(where: { $0.id == id }) else { return false }
        alerts!.remove(at: i); return true
    }
}
