import Foundation

/// Round 3 demo fixtures: ticker detail (SPY, QQQ, NVDA + generic), pre-market / post-close briefs, daily control.
/// Demo mode only; live mode never shows any of this.
extension DemoMissionControlService {
    public func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse {
        let sym = symbol.uppercased()
        let m = try await market()
        let wl = try await watchlist()
        let ind = m.first { $0.symbol == sym }
        let snap: TickerSnapshot? = ind.map { i in
            let prev = i.price - (i.dayChange ?? 0)
            return TickerSnapshot(symbol: sym, price: i.price, open: prev + i.atr * 0.12, prevClose: prev, dayChange: i.dayChange,
                                  dayChangePct: i.dayChangePct, dayHigh: i.dayHigh, dayLow: i.dayLow, volume: i.volume.map(Double.init),
                                  rvol: i.rvol, atr: i.atr, rsi14: i.rsi14, macd: i.macd?.line, macdSignal: i.macd?.signal,
                                  macdHist: i.macd?.histogram, trendStrength: i.trendStrength, vwap: i.vwap, ema9: i.ema9, ema20: i.ema20,
                                  orbHigh: i.orbHigh, orbLow: i.orbLow, support: i.keyLevels?.support.first,
                                  resistance: i.keyLevels?.resistance.first,
                                  keyLevels: [TickerKeyLevel(label: "ORB High", price: i.orbHigh), TickerKeyLevel(label: "VWAP", price: i.vwap),
                                              TickerKeyLevel(label: "ORB Low", price: i.orbLow)],
                                  updatedAt: demoNow)
        }
        let pos = try await positions().filter { $0.symbol.uppercased() == sym }
        return TickerDetailResponse(symbol: sym, inWatchlist: wl.symbols.contains(sym), isCore: wl.coreSymbols.contains(sym),
                                    snapshot: snap, news: Self.demoTickerNews(sym, now: demoNow), shadow: Self.demoTickerShadow(sym),
                                    positions: pos)
    }

    static func demoTickerNews(_ sym: String, now: Date) -> [TickerNewsItem] {
        let rows: [String: [(String, String, String, Double, String)]] = [
            "SPY": [("Fed's Williams: policy well positioned heading into 2027", "Reuters", "bullish", 0.62, "SPY +0.4% drift into the open; VWAP hold likely"),
                    ("Treasury yields slip ahead of holiday-thin session", "Bloomberg", "bullish", 0.41, "Mild tailwind; range-to-trend bias")],
            "QQQ": [("Megacap tech extends rally on AI capex optimism", "CNBC", "bullish", 0.71, "QQQ +0.6% continuation above ORB high"),
                    ("Semis pause after record run; rotation watch", "MarketWatch", "neutral", 0.35, "Chop risk below 9 EMA")],
            "NVDA": [("NVIDIA supplier checks point to strong Q1 data-center demand", "DigiTimes", "bullish", 0.78, "NVDA +1.8% gap-and-go setup"),
                     ("Export-license chatter resurfaces for China SKUs", "Reuters", "bearish", 0.55, "Headline risk; fade spikes into resistance")],
        ]
        return (rows[sym] ?? []).enumerated().map { i, r in
            TickerNewsItem(id: "demo-\(sym)-\(i)", title: r.0, source: r.1, url: nil, publishedAt: now.addingTimeInterval(Double(-(i + 1)) * 2700),
                           sentiment: r.2, impactScore: r.3, predictedImpact: r.4, symbols: [sym])
        }
    }

    static func demoTickerShadow(_ sym: String) -> TickerShadowSummary? {
        switch sym {
        case "SPY":
            let s = [TickerShadowStrategy(strategy: "ORB Breakout", trades: 14, wins: 9, losses: 5, winRatePct: 64.3, totalPnL: 412.5, avgPnL: 29.5, profitFactor: 1.9, status: "active"),
                     TickerShadowStrategy(strategy: "VWAP Reclaim", trades: 11, wins: 6, losses: 5, winRatePct: 54.5, totalPnL: 118.2, avgPnL: 10.7, profitFactor: 1.3, status: "active")]
            return TickerShadowSummary(symbol: sym, strategies: s, totalTrades: 25, totalPnL: 530.7, winRatePct: 60)
        case "QQQ":
            let s = [TickerShadowStrategy(strategy: "9/20 EMA Pullback", trades: 12, wins: 7, losses: 5, winRatePct: 58.3, totalPnL: 268.4, avgPnL: 22.4, profitFactor: 1.6, status: "active"),
                     TickerShadowStrategy(strategy: "ORB Fade", trades: 8, wins: 3, losses: 5, winRatePct: 37.5, totalPnL: -96.0, avgPnL: -12.0, profitFactor: 0.7, status: "probation")]
            return TickerShadowSummary(symbol: sym, strategies: s, totalTrades: 20, totalPnL: 172.4, winRatePct: 50)
        default: return nil
        }
    }

    public func fetchBriefs(limit: Int) async throws -> BriefsResponse {
        let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
        let today = demoNow
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let d0 = DailyControlState.etDateString(today), d1 = DailyControlState.etDateString(yesterday)
        func pre(_ d: String, vix: Double, regime: String) -> DailyBrief {
            DailyBrief(id: "demo-pre-\(d)", date: d, type: .preMarket, title: "Pre-Market Game Plan", regime: regime,
                       summary: "Futures modestly bid after a quiet overnight. VIX \(String(format: "%.1f", vix)) keeps us in standard sizing; favor ORB + VWAP continuation on SPY/QQQ, fade only at key levels.",
                       bullets: ["8:30 AM ET jobless claims: consensus 225K", "NVDA supplier checks strong into the open",
                                 "Holiday-thin liquidity: expect wider spreads after 2 PM", "Flat by 3:20 PM ET, max 2 trades"],
                       focusSymbols: ["SPY", "QQQ", "NVDA"],
                       metrics: ["vix": .number(vix), "es_overnight_pct": .number(0.32), "bias": .string("Bullish"), "max_trades": .number(2)],
                       source: "demo", createdAt: today, updatedAt: today)
        }
        func post(_ d: String, pnl: Double) -> DailyBrief {
            DailyBrief(id: "demo-post-\(d)", date: d, type: .postClose, title: "Post-Close Replay", regime: "trend_up",
                       summary: "Trend day delivered. The ORB long on SPY ran to 2R; the NVDA short was stopped on a headline squeeze.",
                       bullets: ["Worked: SPY ORB break + VWAP retest (2.1R)", "Failed: NVDA fade into strength (-1R)",
                                 "Flat at 3:18 PM ET, rules respected"],
                       focusSymbols: ["SPY", "NVDA"],
                       metrics: ["realized_pnl": .number(pnl), "trades": .number(2), "win_rate": .string("50%"), "rules_followed": .bool(true)],
                       lessons: ["Don't fade a catalyst stock before 10:30 AM ET", "Scale a third at 1.5R on trend days"],
                       source: "demo", createdAt: yesterday, updatedAt: yesterday)
        }
        let all = [pre(d0, vix: 14.2, regime: "trend_up"), post(d1, pnl: 86.40), pre(d1, vix: 15.1, regime: "range")]
        return BriefsResponse(latestPreMarket: all[0], latestPostClose: all[1], briefs: Array(all.prefix(max(0, limit))))
    }

    public func fetchDailyControl(date: String?) async throws -> DailyControlState {
        DemoControlBox.shared.state(date ?? DailyControlState.etDateString(demoNow))
    }

    public func updateDailyControl(_ update: DailyControlUpdate) async throws -> DailyControlState {
        DemoControlBox.shared.apply(update, date: DailyControlState.etDateString(demoNow), now: demoNow)
    }
}

/// Demo-only in-memory control state so the panel works offline.
final class DemoControlBox: @unchecked Sendable {
    static let shared = DemoControlBox()
    private let lock = NSLock()
    private var current: DailyControlState?
    func state(_ date: String) -> DailyControlState {
        lock.lock(); defer { lock.unlock() }
        if current?.tradingDate != date { current = DailyControlState(tradingDate: date, note: nil, updatedBy: "demo") }
        return current!
    }
    func apply(_ u: DailyControlUpdate, date: String, now: Date) -> DailyControlState {
        var s = state(date)
        lock.lock(); defer { lock.unlock() }
        s = u.applied(to: s, now: now)
        if u.rerollPlan == true { s.rerollAcknowledgedAt = MissionControlCoding.iso(now.addingTimeInterval(2)) ; s.rerollPending = false }
        current = s
        return s
    }
    func reset() { lock.lock(); current = nil; lock.unlock() }
}
