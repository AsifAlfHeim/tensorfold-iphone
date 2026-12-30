import Foundation

extension DemoMissionControlService {
    static let demoThoughts: [String: TradeThoughtProcess] = [
        "demo-t1": TradeThoughtProcess(dayType: "trend", strategy: "ORB + VWAP hold",
            catalystSummary: "CPI in line; futures bid into the open.",
            technicalTriggers: ["ORB high break", "VWAP retest held", "RVOL 1.6x"],
            riskMath: TradeRiskMath(accountEquity: 742.18, riskPct: 10, riskUSD: 74, entry: 610.20, stop: 608.40, target: 614.00, rewardRisk: 2.1, positionSize: 1),
            rationale: "Trend day with a clean opening-range break; the VWAP retest held so risk was defined below the ORB low.",
            postTradeLesson: "Scaling at 2R would have kept more of the move."),
        "demo-t2": TradeThoughtProcess(dayType: "trend", strategy: "9/20 EMA pullback",
            catalystSummary: "Data-center guidance raised last week.",
            technicalTriggers: ["EMA 9 > EMA 20", "Pullback to EMA 20", "RSI 52"],
            riskMath: TradeRiskMath(accountEquity: 742.18, riskPct: 10, riskUSD: 70, entry: 187.40, stop: 185.80, target: 191.00, rewardRisk: 2.25, positionSize: 2),
            rationale: "Shallow pullback into the rising EMA 20 on above-average volume."),
    ]

    static func demoTradesWithThoughts(_ trades: [PortfolioTrade]) -> [PortfolioTrade] {
        trades.map { var t = $0; t.thoughtProcess = demoThoughts[t.id]; return t }
    }

    /// 5-minute stamps from 4:00 AM ET of the latest weekday session up to min(now, 8:00 PM ET).
    static func extendedDayStamps(end: Date, step: TimeInterval) -> [Date] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = FlatCloseoutClock.zone
        var day = cal.startOfDay(for: end)
        func start(_ d: Date) -> Date { cal.date(bySettingHour: 4, minute: 0, second: 0, of: d)! }
        // Weekend or before 4:30 AM: show the previous full weekday.
        while !(2...6).contains(cal.component(.weekday, from: day)) || end < start(day).addingTimeInterval(1800) {
            day = cal.date(byAdding: .day, value: -1, to: day)!
            if end.timeIntervalSince(day) > 10 * 86_400 { break }
        }
        let s = start(day)
        let close = cal.date(bySettingHour: 20, minute: 0, second: 0, of: day)!
        let last = min(end, close.addingTimeInterval(-step))
        var out: [Date] = []
        var t = s
        while t <= last { out.append(t); t = t.addingTimeInterval(step) }
        return out.isEmpty ? [end] : out
    }

    private static func bucket(_ range: ChartRange) -> (count: Int, step: TimeInterval) {
        switch range { case .oneDay: return (78, 300); case .fiveDay: return (130, 900); case .oneMonth: return (22, 86_400) }
    }

    /// Deterministic synthetic bars around the demo price with real VWAP/EMA/RSI math.
    public func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse {
        let sym = symbol.uppercased()
        let m = try await market()
        let ind = m.first { $0.symbol == sym } ?? Self.referenceIndicator(sym, asOf: demoNow)
        let (n0, step) = Self.bucket(range)
        let end = demoNow
        // Round 6: 1D spans the full extended day (4:00 AM - 8:00 PM ET) so pre/post shading shows in the Simulator.
        let stamps: [Date] = range == .oneDay ? Self.extendedDayStamps(end: end, step: step)
                                              : (0..<n0).map { end.addingTimeInterval(-Double(n0 - 1 - $0) * step) }
        let n = stamps.count
        let seed = Double(sym.unicodeScalars.reduce(0) { $0 + Int($1.value) })
        let scale = ind.atr * (range == .oneMonth ? 1.2 : 0.18)
        var closes: [Double] = []
        var px = ind.price - ind.atr * 0.4
        for i in 0..<n {
            px += sin(Double(i) / 6 + seed) * scale * 0.5 + cos(Double(i) / 2.3 + seed) * scale * 0.3
            closes.append(px)
        }
        let shift = ind.price - (closes.last ?? ind.price); closes = closes.map { $0 + shift }
        var bars: [MarketBar] = []
        var pv = 0.0, vol = 0.0, e9: Double?, e20: Double?, gains: [Double] = [], losses: [Double] = []
        var prev = closes.first ?? ind.price
        for (i, c) in closes.enumerated() {
            let o = i == 0 ? c - scale * 0.2 : prev
            let h = max(o, c) + abs(sin(Double(i) + seed)) * scale * 0.4
            let l = min(o, c) - abs(cos(Double(i) + seed)) * scale * 0.4
            let v = 200_000 + abs(sin(Double(i) / 3 + seed)) * 900_000
            pv += (h + l + c) / 3 * v; vol += v
            e9 = e9.map { $0 + (c - $0) * 2 / 10 } ?? c; e20 = e20.map { $0 + (c - $0) * 2 / 21 } ?? c
            gains.append(max(0, c - prev)); losses.append(max(0, prev - c))
            var rsi: Double?
            if gains.count >= 14 {
                let g = gains.suffix(14).reduce(0, +) / 14, lo = losses.suffix(14).reduce(0, +) / 14
                rsi = lo == 0 ? 100 : 100 - 100 / (1 + g / lo)
            }
            bars.append(MarketBar(ts: stamps[i], open: o, high: h, low: l, close: c,
                                  volume: v.rounded(), vwap: pv / vol, ema9: e9, ema20: e20, rsi14: rsi,
                                  session: MarketSession.at(stamps[i]).rawValue))
            prev = c
        }
        let pos = try await positions().first { $0.symbol == sym && !$0.isOption }
        let overlays = MarketBarOverlays(orbHigh: ind.orbHigh, orbLow: ind.orbLow,
                                         support: ind.keyLevels?.support ?? [], resistance: ind.keyLevels?.resistance ?? [],
                                         position: pos.flatMap {
                                             guard let target = $0.target, let stop = $0.stop else { return nil }
                                             return MarketBarPositionOverlay(entry: $0.entry, target: target, stop: stop,
                                                                                       side: $0.side.rawValue, strategyName: $0.strategyName) })
        let last = bars.last
        let stats = MarketBarStats(price: ind.price, dayChange: ind.dayChange, dayChangePct: ind.dayChangePct,
                                   dayHigh: bars.map(\.high).max(), dayLow: bars.map(\.low).min(), rvol: ind.rvol, atr: ind.atr,
                                   vwap: last?.vwap, ema9: last?.ema9, ema20: last?.ema20, rsi14: last?.rsi14)
        return MarketBarsResponse(symbol: sym, range: range, source: "demo", overlays: overlays, stats: stats, bars: bars)
    }

    public func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse {
        let now = demoNow
        let (n, step): (Int, TimeInterval) = {
            switch range { case .oneDay: return (26, 900); case .oneWeek: return (35, 14_400); case .oneMonth: return (30, 86_400); case .all: return (60, 86_400) }
        }()
        let endEq = 742.18
        let startEq = range == .all ? 500.0 : endEq - Double(n) * 2.1
        let pts = (0..<n).map { i -> PortfolioHistoryPoint in
            let f = Double(i) / Double(max(1, n - 1))
            let eq = i == n - 1 ? endEq : startEq + (endEq - startEq) * f + sin(Double(i) / 2.5) * 9
            return PortfolioHistoryPoint(id: "demo-h\(i)", recordedAt: now.addingTimeInterval(-Double(n - 1 - i) * step),
                                         totalEquity: (eq * 100).rounded() / 100, cash: 312.40, buyingPower: 312.40,
                                         totalPnl: ((eq - startEq) * 100).rounded() / 100)
        }
        return PortfolioHistoryResponse(range: range, accountMask: "0642", points: pts)
    }

    public func decisions(symbol: String? = nil, action: DecisionAction? = nil, limit: Int = 50) async throws -> DecisionsResponse {
        let now = demoNow
        var all: [TradeDecision] = [
            TradeDecision(id: "demo-d1", timestamp: now.addingTimeInterval(-9000), symbol: "SPY", action: .enter, thought: Self.demoThoughts["demo-t1"]!, tradeId: "demo-t1"),
            TradeDecision(id: "demo-d2", timestamp: now.addingTimeInterval(-8100), symbol: "SPY", action: .trim,
                          thought: TradeThoughtProcess(dayType: "trend", strategy: "ORB + VWAP hold", technicalTriggers: ["1R reached"],
                                                       rationale: "Took half off at 1R and moved the stop to breakeven."), tradeId: "demo-t1"),
            TradeDecision(id: "demo-d3", timestamp: now.addingTimeInterval(-7200), symbol: "SPY", action: .exit,
                          thought: TradeThoughtProcess(dayType: "trend", strategy: "ORB + VWAP hold", technicalTriggers: ["Target 614 hit"],
                                                       rationale: "Target hit into prior-day high resistance.", postTradeLesson: "Exit plan worked; no chasing."), tradeId: "demo-t1"),
            TradeDecision(id: "demo-d4", timestamp: now.addingTimeInterval(-5400), symbol: "TSLA", action: .skip,
                          thought: TradeThoughtProcess(dayType: "range", strategy: "VWAP Reclaim", catalystSummary: "Delivery chatter, no confirmation.",
                                                       technicalTriggers: ["RVOL 0.8x", "Inside VWAP band"],
                                                       rationale: "Range day with low RVOL; the setup did not meet the 2R minimum.")),
            TradeDecision(id: "demo-d5", timestamp: now.addingTimeInterval(-1800), symbol: "NVDA", action: .enter, thought: Self.demoThoughts["demo-t2"]!, tradeId: "demo-t2"),
        ]
        all.sort { $0.timestamp > $1.timestamp }
        let counts = DecisionCounts(decisions: all)
        var out = all
        if let symbol, !symbol.isEmpty { out = out.filter { $0.symbol == symbol.uppercased() } }
        if let action { out = out.filter { $0.action == action } }
        return DecisionsResponse(decisions: Array(out.prefix(max(0, limit))), counts: counts)
    }
}
