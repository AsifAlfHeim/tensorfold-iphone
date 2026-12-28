import Foundation

/// Realistic offline data so every screen works before a server URL exists. Values drift slowly with the clock.
public struct DemoMissionControlService: MissionControlService {
    private let clock: @Sendable () -> Date
    private let watch = DemoWatchlistBox()
    let alertsBox = DemoPriceAlertBox()
    let feedbackBox = DemoFeedbackBox()
    let historyBox = DemoHistoryBox()
    let aiFleetBox = DemoAiFleetBox()
    let cashflowBox = DemoCashflowBox()
    public init(clock: @escaping @Sendable () -> Date = { Date() }) { self.clock = clock }
    var demoNow: Date { clock() }

    public func watchlist() async throws -> WatchlistResponse { watch.response() }
    public func addWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse { watch.add(symbol) }
    public func removeWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse { watch.remove(symbol) }

    // Round 6: Recent History (last 100) with single + multi-leg options, ETFs and crypto.
    public func fetchHistory(limit: Int) async throws -> TickerHistoryResponse {
        let now = clock()
        let items = historyBox.recorded() + Self.demoHistory(now: now)
        return TickerHistoryResponse(items: Array(TickerHistoryResponse(items: items).items.prefix(max(1, limit))))
    }
    public func recordHistory(symbol: String, eventType: String, source: String) async throws {
        historyBox.record(symbol: symbol, eventType: eventType, source: source, now: clock())
    }

    static func demoHistory(now: Date) -> [TickerHistoryEntry] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = FlatCloseoutClock.zone
        let exp = { (d: Int) -> String in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = FlatCloseoutClock.zone; f.dateFormat = "yyyy-MM-dd"
            return f.string(from: cal.date(byAdding: .day, value: d, to: now) ?? now)
        }
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        return [
            TickerHistoryEntry(id: "demo-h1", symbol: "SPY", eventType: "traded", assetClass: .option, source: "watcher", price: 0.42,
                               strategy: "0DTE Bear Call Credit Spread",
                               legs: [OptionLegSummary(side: "sell", right: "call", strike: 600, expiry: exp(0), qty: 1),
                                      OptionLegSummary(side: "buy", right: "call", strike: 602, expiry: exp(0), qty: 1)], ts: ago(12)),
            TickerHistoryEntry(id: "demo-h2", symbol: "QQQ", eventType: "traded", assetClass: .option, source: "watcher", price: 1.85,
                               strategy: "Call Debit Spread",
                               legs: [OptionLegSummary(side: "buy", right: "call", strike: 520, expiry: exp(7), qty: 2),
                                      OptionLegSummary(side: "sell", right: "call", strike: 525, expiry: exp(7), qty: 2)], ts: ago(38)),
            TickerHistoryEntry(id: "demo-h3", symbol: "NVDA", eventType: "traded", assetClass: .option, source: "watcher", price: 3.10,
                               strategy: "Long Call",
                               legs: [OptionLegSummary(side: "buy", right: "call", strike: 140, expiry: exp(14), qty: 1)], ts: ago(65)),
            TickerHistoryEntry(id: "demo-h4", symbol: "SPY", eventType: "traded", assetClass: .etf, source: "watcher", price: 598.42, ts: ago(90)),
            TickerHistoryEntry(id: "demo-h5", symbol: "QQQ", eventType: "viewed", assetClass: .etf, source: "ios", price: 518.77, ts: ago(105)),
            TickerHistoryEntry(id: "demo-h6", symbol: "BTC", eventType: "viewed", assetClass: .crypto, source: "web", price: 97_450.00, ts: ago(140)),
            TickerHistoryEntry(id: "demo-h7", symbol: "TSLA", eventType: "viewed", assetClass: .stock, source: "ios", price: 421.06, ts: ago(185)),
            TickerHistoryEntry(id: "demo-h8", symbol: "NVDA", eventType: "viewed", assetClass: .stock, source: "ios", price: 137.71, ts: ago(240)),
        ]
    }

    private func wave(_ period: Double, _ amp: Double, phase: Double = 0) -> Double {
        sin(clock().timeIntervalSinceReferenceDate / period + phase) * amp
    }

    public func heartbeats() async throws -> [MachineHeartbeat] {
        let now = clock()
        return [
            MachineHeartbeat(id: .studio, lastBeat: now.addingTimeInterval(-3), cpuPercent: 18 + wave(7, 6),
                             ramPercent: 41 + wave(31, 3), tempC: 49 + wave(13, 3),
                             gpuPercent: 12 + wave(9, 4), ramUsedGB: 26.2, ramTotalGB: 64, uptimeSeconds: 162_000,
                             powerState: "ac", keepalive: .active),
            MachineHeartbeat(id: .rogster, lastBeat: now.addingTimeInterval(-5), cpuPercent: 63 + wave(5, 12, phase: 1),
                             ramPercent: 72 + wave(23, 4), tempC: 71 + wave(11, 5),
                             gpuPercent: 88 + wave(6, 8), ramUsedGB: 23.0, ramTotalGB: 32, uptimeSeconds: 2_520,
                             powerState: "battery", batteryPercent: 84, gamingMode: true, keepalive: .idle),
            MachineHeartbeat(id: .proled, lastBeat: now.addingTimeInterval(-4), cpuPercent: 9 + wave(9, 3, phase: 2),
                             ramPercent: 33 + wave(29, 2), tempC: nil,
                             ramUsedGB: 5.3, ramTotalGB: 16, uptimeSeconds: 41_400, powerState: "ac", keepalive: .active),
        ]
    }

    private static let bases: [(String, Double, MarketRegime, Double)] = [
        ("SPY", 612.40, .trendUp, 3.1), ("QQQ", 538.75, .trendUp, 4.2),
        ("NVDA", 187.20, .volatile, 4.9), ("TSLA", 341.60, .range, 9.8),
    ]

    public func market() async throws -> [MarketIndicators] {
        let now = clock()
        return Self.bases.enumerated().map { i, b in
            let price = b.1 + wave(40, b.3 * 0.35, phase: Double(i))
            var m = MarketIndicators(
                symbol: b.0, price: price, vwap: b.1 - b.3 * 0.1, orbHigh: b.1 + b.3 * 0.25, orbLow: b.1 - b.3 * 0.45,
                ema9: price - b.3 * 0.06 * (b.2 == .trendDown ? -1 : 1), ema20: b.1 - b.3 * 0.12,
                rvol: max(0.4, 1.35 + Double(i) * 0.3 + wave(50, 0.15, phase: Double(i))), atr: b.3, regime: b.2, asOf: now)
            let prev = b.1 - b.3 * 0.3
            m.dayChange = price - prev; m.dayChangePct = (price - prev) / prev * 100
            m.dayHigh = max(price, b.1 + b.3 * 0.4); m.dayLow = min(price, b.1 - b.3 * 0.6)
            m.volume = Int64(12_000_000 + i * 3_500_000)
            m.rsi14 = 52 + wave(60, 9, phase: Double(i))
            m.macd = MACDIndicator(line: 0.42, signal: 0.31, histogram: 0.11)
            m.trendStrength = b.2 == .range ? 18 : 31
            m.keyLevels = KeyLevels(support: [b.1 - b.3 * 0.5, b.1 - b.3], resistance: [b.1 + b.3 * 0.5, b.1 + b.3])
            return m
        }
    }

    public func positions() async throws -> [PositionMonitor] {
        let m = try await market()
        let spy = m[0].price, nvda = m[2].price
        return [
            PositionMonitor(id: "pos-spy", symbol: "SPY", side: .long, quantity: 40, entry: 611.20, last: spy,
                            target: 616.00, stop: 609.40),
            PositionMonitor(id: "pos-nvda", symbol: "NVDA", side: .short, quantity: 60, entry: 188.90, last: nvda,
                            target: 183.50, stop: 191.20),
            {
                var p = PositionMonitor(id: "pos-spy-vert", symbol: "SPY", side: .long, quantity: 1, entry: 2.15, last: 2.60,
                                        target: 3.50, stop: 1.10)
                p.options = OptionDetails(instrumentType: "multi_leg_option", underlying: "SPY", strategyName: "Bull Call Spread",
                    legs: [OptionLeg(strike: 610, expiry: "2027-01-15", optionType: "call", side: "buy", qty: 1, entryPrice: 6.40, markPrice: 7.10),
                           OptionLeg(strike: 615, expiry: "2027-01-15", optionType: "call", side: "sell", qty: 1, entryPrice: 4.25, markPrice: 4.50)],
                    netDebitCredit: 2.15, netType: "debit", targetPrice: 3.50, stopLoss: 1.10, livePnL: 45, dte: 20)
                return p
            }(),
            Self.demoHouseMoneyPosition(),
        ]
    }

    public func shadow() async throws -> [ShadowStrategy] {
        let now = clock()
        func trades(_ prefix: String, _ rows: [(String, PositionSide, Double, Double, Double)]) -> [ShadowTrade] {
            rows.enumerated().map { i, r in
                ShadowTrade(id: "\(prefix)-\(i)", symbol: r.0, side: r.1, entry: r.2, exit: r.3, pnl: r.4,
                            closedAt: now.addingTimeInterval(-Double(i + 1) * 5400))
            }
        }
        return [
            ShadowStrategy(id: "orb-vwap", name: "ORB + VWAP hold", summary: "Opening-range breakout that must hold above VWAP.",
                           virtualPnL: 1842.50, winRate: 0.64, maxDrawdown: 410,
                           trades: trades("a", [("SPY", .long, 608.10, 611.40, 330), ("NVDA", .long, 184.20, 186.90, 270),
                                                ("QQQ", .short, 541.00, 538.80, 220), ("TSLA", .long, 338.00, 336.20, -180)])),
            ShadowStrategy(id: "ema-pull", name: "9/20 EMA pullback", summary: "Buy pullbacks to the 9 EMA while 9 > 20.",
                           virtualPnL: 1215.00, winRate: 0.58, maxDrawdown: 620,
                           trades: trades("b", [("QQQ", .long, 535.40, 538.10, 270), ("SPY", .long, 609.80, 608.90, -90),
                                                ("NVDA", .long, 185.00, 187.60, 260)])),
            ShadowStrategy(id: "rvol-fade", name: "RVOL exhaustion fade", summary: "Fade moves where RVOL > 2.5 and price is stretched 2 ATR from VWAP.",
                           virtualPnL: -265.00, winRate: 0.41, maxDrawdown: 980,
                           trades: trades("c", [("TSLA", .short, 345.00, 348.20, -320), ("NVDA", .short, 190.10, 187.90, 220),
                                                ("TSLA", .short, 339.40, 341.30, -190)])),
            ShadowStrategy(id: "wide-stop", name: "Wide stop, 3R target", summary: "What-if: the live setup with the stop doubled and a 3R target.",
                           virtualPnL: 760.00, winRate: 0.47, maxDrawdown: 540,
                           trades: trades("d", [("SPY", .long, 608.10, 614.40, 630), ("QQQ", .long, 538.50, 536.00, -250)])),
        ]
    }

    public func catalysts() async throws -> [NewsHeadline] {
        let now = clock()
        func h(_ i: Int, _ title: String, _ src: String, _ min: Double, _ syms: [String], _ p: MovePrediction?) -> NewsHeadline {
            NewsHeadline(id: "news-\(i)", title: title, source: src, publishedAt: now.addingTimeInterval(-min * 60), symbols: syms, prediction: p)
        }
        return [
            h(1, "Fed minutes show officials open to a slower pace of cuts", "Reuters", 4, ["SPY", "QQQ"],
              MovePrediction(direction: .bearish, impact: .high, confidence: 0.71, rationale: "Hawkish tilt reprices rate-cut odds; growth indices are most rate-sensitive.")),
            h(2, "NVIDIA lifts data-center guidance on strong Blackwell demand", "Bloomberg", 18, ["NVDA"],
              MovePrediction(direction: .bullish, impact: .high, confidence: 0.82, rationale: "Guidance above consensus; supply constraints easing.")),
            h(3, "Tesla recalls 120k vehicles over software fault", "CNBC", 41, ["TSLA"],
              MovePrediction(direction: .bearish, impact: .medium, confidence: 0.55, rationale: "Over-the-air fix limits cost; headline risk is short-lived.")),
            h(4, "Jobless claims in line with expectations", "MarketWatch", 66, ["SPY"],
              MovePrediction(direction: .neutral, impact: .low, confidence: 0.63, rationale: "No surprise versus consensus.")),
            h(5, "Chip export rules to be clarified next week, sources say", "WSJ", 95, ["NVDA", "QQQ"], nil),
            h(6, "Treasury 10-year yield slips to a two-week low", "Reuters", 130, ["SPY", "QQQ"],
              MovePrediction(direction: .bullish, impact: .medium, confidence: 0.6, rationale: "Lower yields support long-duration equities.")),
        ]
    }

    public func packets() async throws -> [EventPacket] {
        let heads = try await catalysts()
        let ind = try await market()
        return heads.compactMap { hl -> EventPacket? in
            guard let p = hl.prediction, let sym = hl.symbols.first else { return nil }
            return EventPacket(id: "pkt-\(hl.id)", createdAt: hl.publishedAt.addingTimeInterval(30), symbol: sym,
                               headline: hl.title, source: hl.source, prediction: p,
                               indicators: ind.first { $0.symbol == sym },
                               notes: ["Paper context only; no order was placed.", "Related symbols: \(hl.symbols.joined(separator: ", "))"])
        }
    }

    public func sendTestAlert() async throws -> AlertTestResult {
        try await Task.sleep(nanoseconds: 400_000_000)
        return AlertTestResult(delivered: true, message: "Demo mode: no webhook was sent. Switch to Live to send a real one.", sentAt: clock())
    }

    /// Demo-only sample portfolio (Demo mode is badged everywhere; live mode never uses this).
    public func portfolio() async throws -> PortfolioHub {
        let now = clock()
        let account = PortfolioAccount(accountMask: "0642", totalEquity: 742.18, cash: 312.40, buyingPower: 312.40,
                                       dayRealizedPnL: 38.50, dayUnrealizedPnL: -12.25, openPositionsCount: 1,
                                       dailyTradesCount: 1, dailyTradesLimit: 0, updatedAt: now.addingTimeInterval(-40))
        let capUSD = (account.totalEquity * 0.25 * 100).rounded() / 100
        let risk = PortfolioRiskMeters(maxRiskPerTradePct: 25, maxRiskPerTradeUSD: (account.totalEquity * 25).rounded() / 100,
                                       dailyLossCapPct: 25, dailyLossCapUSD: capUSD, dailyDrawdownUSD: 0, dailyLossUsedPct: 0,
                                       dailyTradesCount: 1, dailyTradesLimit: 0, preservationLadder: .from(equity: account.totalEquity))
        return PortfolioHub(
            synced: true, account: account, risk: risk,
            trades: Self.demoTradesWithThoughts([
                PortfolioTrade(id: "demo-t1", symbol: "SPY", strategy: "ORB + VWAP hold", dayType: "trend", side: "long", qty: 1,
                               entryPrice: 610.20, exitPrice: 614.05, pnl: 38.50, outcome: "win", notes: "Held VWAP retest.",
                               openedAt: now.addingTimeInterval(-9000), closedAt: now.addingTimeInterval(-7200)),
                PortfolioTrade(id: "demo-t2", symbol: "NVDA", strategy: "9/20 EMA pullback", dayType: "trend", side: "long", qty: 2,
                               entryPrice: 187.40, outcome: "open", openedAt: now.addingTimeInterval(-1800)),
            ]),
            strategies: [
                PortfolioStrategy(name: "ORB + VWAP hold", rating: 4, weightPct: 50, notes: "Primary setup."),
                PortfolioStrategy(name: "9/20 EMA pullback", rating: 3, weightPct: 35),
                PortfolioStrategy(name: "RVOL exhaustion fade", rating: 2, weightPct: 15, active: false),
            ],
            realVsShadow: RealVsShadowComparison(real: RealPnLSide(closedTrades: 1, closedPnL: 38.50, winRatePct: 100,
                                                                   dayRealizedPnL: 38.50, dayUnrealizedPnL: -12.25),
                                                 shadow: ShadowPnLSide(strategies: 4, closedTrades: 12, totalPnL: 3552.50)),
            predictionScorecard: [
                PredictionScoreItem(id: "demo-p1", symbol: "NVDA", headline: "NVIDIA lifts data-center guidance", scoredBy: "deepseek",
                                    predictedMovePct: 2.4, direction: "up", actualMovePct: 3.1, status: .graded, directionHit: true, errorPct: 0.7),
                PredictionScoreItem(id: "demo-p2", symbol: "SPY", headline: "Fed minutes show officials open to slower cuts",
                                    scoredBy: "deepseek", predictedMovePct: -0.6, direction: "down"),
            ],
            // Trades only (excludes deposits): demo-t1 closed +$38.50, NVDA open at -$12.25.
            grokBotPnL: GrokBotPnL(totalPnL: 26.25, realizedPnL: 38.50, unrealizedPnL: -12.25, closedTradesCount: 1,
                                   openPositionsCount: 1, wins: 1, losses: 0, winRatePct: 100, excludesDeposits: true))
    }

    public func focus() async throws -> FocusFeed {
        let now = clock()
        let m = try await market()
        func px(_ sym: String) -> Double? { m.first { $0.symbol == sym }?.price }
        func chg(_ sym: String, _ base: Double) -> Double? { px(sym).map { ($0 - base) / base * 100 } }
        return FocusFeed(items: [
            FocusItem(symbol: "SPY", price: px("SPY"), changePct: chg("SPY", 609.10), catalyst: "CPI cooler than expected; futures bid into the open.",
                      predictedDirection: .bullish, confidence: 68, dayTypeFit: .trendCatalyst,
                      levels: FocusLevels(vwap: 611.10, orbHigh: 613.20, orbLow: 610.80, support: 609.50, resistance: 615.00),
                      playbookStrategy: "ORB", source: .brokerageManager, notes: "Long only above ORB H with VWAP holding.",
                      updatedAt: now.addingTimeInterval(-120)),
            FocusItem(symbol: "QQQ", price: px("QQQ"), changePct: chg("QQQ", 536.20), catalyst: "Mega-cap tech leading; semis strong.",
                      predictedDirection: .bullish, confidence: 0.61, dayTypeFit: .mixed,
                      levels: FocusLevels(vwap: 537.90, orbHigh: 540.10, orbLow: 536.80, support: nil, resistance: 542.00),
                      playbookStrategy: "EMA 9/20 Trend", source: .watcher, notes: "", updatedAt: now.addingTimeInterval(-300)),
            FocusItem(symbol: "NVDA", price: px("NVDA"), changePct: chg("NVDA", 189.40), catalyst: "Export-rule headline; two-way tape.",
                      predictedDirection: .volatile, confidence: nil, dayTypeFit: .calmRange,
                      levels: FocusLevels(vwap: 187.60), playbookStrategy: "VWAP Reclaim", source: .watcher,
                      notes: "Watch only; no shadow strategy on single names.", updatedAt: now.addingTimeInterval(-900)),
        ], updatedAt: now)
    }
}

/// Demo-only in-memory watchlist so add/remove works offline.
final class DemoWatchlistBox: @unchecked Sendable {
    private let lock = NSLock()
    private var custom: [String] = ["NVDA", "TSLA"]
    func response() -> WatchlistResponse {
        lock.lock(); defer { lock.unlock() }
        let core = WatchlistResponse.defaultCore
        return WatchlistResponse(symbols: core + custom, coreSymbols: core,
                                 items: core.map { WatchlistItem(symbol: $0, core: true) } + custom.map { WatchlistItem(symbol: $0, addedBy: "demo") })
    }
    func add(_ s: String) -> WatchlistResponse {
        let u = s.uppercased()
        lock.lock(); if !custom.contains(u) && !WatchlistResponse.defaultCore.contains(u) { custom.append(u) }; lock.unlock()
        return response()
    }
    func remove(_ s: String) -> WatchlistResponse {
        let u = s.uppercased()
        lock.lock(); custom.removeAll { $0 == u }; lock.unlock()
        return response()
    }
}

final class DemoHistoryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [TickerHistoryEntry] = []
    func recorded() -> [TickerHistoryEntry] { lock.lock(); defer { lock.unlock() }; return items }
    func record(symbol: String, eventType: String, source: String, now: Date) {
        let u = symbol.uppercased()
        let cls: HistoryAssetClass = ["SPY", "QQQ", "IWM", "DIA"].contains(u) ? .etf : (u == "BTC" || u == "ETH" ? .crypto : .stock)
        lock.lock(); defer { lock.unlock() }
        items.insert(TickerHistoryEntry(id: "demo-rec-\(items.count)-\(u)", symbol: u, eventType: eventType, assetClass: cls,
                                        source: source, ts: now), at: 0)
        if items.count > TickerHistoryResponse.limit { items.removeLast(items.count - TickerHistoryResponse.limit) }
    }
}
