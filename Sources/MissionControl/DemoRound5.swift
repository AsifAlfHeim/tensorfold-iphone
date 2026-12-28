import Foundation

/// Round 5 demo fixtures: win/loss breakdown, DeepSeek news accuracy, feedback notes, SPY/QQQ options chain and
/// 5m trade replay markers. Demo mode and UITests only.
extension DemoMissionControlService {
    public func fetchAnalyticsBreakdown() async throws -> AnalyticsBreakdownResponse { Self.demoAnalytics }

    static let demoAnalytics = AnalyticsBreakdownResponse(
        byTimeOfDay: [
            AnalyticsBucket(key: "open_drive", label: "9:30–11:00 ET", tradeCount: 18, wins: 12, losses: 6, winRate: 66.7, netPnL: 742.50, avgPnL: 41.25),
            AnalyticsBucket(key: "midday", label: "11:00–13:00 ET", tradeCount: 9, wins: 3, losses: 6, winRate: 33.3, netPnL: -218.40, avgPnL: -24.27),
            AnalyticsBucket(key: "power_hour", label: "13:00–15:20 ET", tradeCount: 7, wins: 4, losses: 3, winRate: 57.1, netPnL: 131.10, avgPnL: 18.73),
            AnalyticsBucket(key: "other", label: "Other / Extended", tradeCount: 1, wins: 0, losses: 1, winRate: 0, netPnL: -35.00, avgPnL: -35.00),
        ],
        byDayType: [
            AnalyticsBucket(key: "calm_range", label: "Calm/Range", tradeCount: 14, wins: 6, losses: 8, winRate: 42.9, netPnL: -96.20, avgPnL: -6.87),
            AnalyticsBucket(key: "trend_catalyst", label: "Trend/Catalyst", tradeCount: 19, wins: 13, losses: 6, winRate: 68.4, netPnL: 761.40, avgPnL: 40.07),
            AnalyticsBucket(key: "unclassified", label: "Unclassified", tradeCount: 2, wins: 0, losses: 2, winRate: 0, netPnL: -45.00, avgPnL: -22.50),
        ],
        totalClosedTrades: 35)

    public func fetchNewsAccuracy() async throws -> NewsAccuracyResponse { Self.demoNewsAccuracy }

    static let demoNewsAccuracy = NewsAccuracyResponse(
        summary: NewsAccuracySummary(totalScored: 42, evaluated15m: 38, hits15m: 24, hitRate15m: 63.2, evaluated60m: 35, hits60m: 20, hitRate60m: 57.1),
        pending: [NewsAccuracyRecord(id: "news-0", symbol: "SPY", direction: "up", priceAtAlert: 611.40, outcome15m: .pending, outcome60m: .pending)],
        recent: [
            NewsAccuracyRecord(id: "news-1", symbol: "NVDA", direction: "up", priceAtAlert: 186.90, price15m: 188.10, price60m: 189.30,
                               move15mPct: 0.64, move60mPct: 1.28, outcome15m: .hit, outcome60m: .hit),
            NewsAccuracyRecord(id: "news-2", symbol: "QQQ", direction: "down", priceAtAlert: 538.20, price15m: 539.00, price60m: 540.40,
                               move15mPct: 0.15, move60mPct: 0.41, outcome15m: .miss, outcome60m: .miss),
            NewsAccuracyRecord(id: "news-3", symbol: "TSLA", direction: "up", priceAtAlert: 412.00, price15m: 414.80,
                               move15mPct: 0.68, outcome15m: .hit, outcome60m: .pending),
        ])

    public func fetchFeedback(unreadOnly: Bool, targetType: FeedbackTargetType?, targetID: String?) async throws -> FeedbackListResponse {
        feedbackBox.list(unreadOnly: unreadOnly, type: targetType, id: targetID, now: demoNow)
    }

    public func submitFeedback(targetType: FeedbackTargetType, targetID: String, symbol: String?, reaction: String?, note: String) async throws -> TradeFeedbackItem {
        feedbackBox.add(type: targetType, id: targetID, symbol: symbol, reaction: reaction, note: note, now: demoNow)
    }

    public func fetchOptionsChain(symbol: String, expiry: String?) async throws -> OptionsChainResponse {
        Self.demoChain(symbol: symbol, expiry: expiry, now: demoNow)
    }

    /// Deterministic Black-Scholes chain around a fixed spot so strikes, Greeks and spreads are realistic.
    static func demoChain(symbol: String, expiry: String?, now: Date) -> OptionsChainResponse {
        let sym = symbol.uppercased()
        let spot: Double = ["SPY": 612.40, "QQQ": 538.60, "NVDA": 188.20, "TSLA": 412.50][sym] ?? ReferenceQuotes.price(sym)
        let step: Double = spot > 300 ? 5 : (spot > 100 ? 2.5 : 1)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "America/New_York")
        let expirations = [0, 1, 3, 7, 14, 28].map { f.string(from: now.addingTimeInterval(Double($0) * 86400)) }
        let exp = expiry.flatMap { expirations.contains($0) ? $0 : nil } ?? expirations[0]
        let dte = max(0.25, Double(expirations.firstIndex(of: exp).map { [0, 1, 3, 7, 14, 28][$0] } ?? 0))
        let atm = (spot / step).rounded() * step
        func row(_ k: Double, _ call: Bool) -> OptionChainContract {
            let iv = 0.16 + abs(k - spot) / spot * 0.9 + (call ? 0 : 0.02)
            let px = max(0.01, BlackScholes.price(spot: spot, strike: k, years: dte / 365, vol: iv, isCall: call))
            let spr = max(0.01, (px * 0.04 * 100).rounded() / 100)
            let bid = max(0.01, ((px - spr / 2) * 100).rounded() / 100), ask = ((px + spr / 2) * 100).rounded() / 100
            let mid = ((bid + ask) / 2 * 100).rounded() / 100
            let d = BlackScholes.delta(spot: spot, strike: k, years: dte / 365, vol: iv, isCall: call)
            let ks = String(format: "%08d", Int(k * 1000))
            let seed = Int(k * 7) % 97
            return OptionChainContract(contractSymbol: "\(sym)\(exp.replacingOccurrences(of: "-", with: "").dropFirst(2))\(call ? "C" : "P")\(ks)",
                                       strike: k, kind: call ? "call" : "put", expiry: exp, bid: bid, ask: ask, last: mid, mid: mid,
                                       spread: ((ask - bid) * 100).rounded() / 100, spreadPct: mid > 0 ? ((ask - bid) / mid * 10000).rounded() / 100 : nil,
                                       iv: (iv * 10000).rounded() / 10000, delta: (d * 1000).rounded() / 1000,
                                       volume: Double(1200 + seed * 85), openInterest: Double(4000 + seed * 210), inTheMoney: call ? k < spot : k > spot)
        }
        let strikes = (-6...6).map { atm + Double($0) * step }
        return OptionsChainResponse(symbol: sym, underlyingPrice: spot, expiry: exp, expirations: expirations,
                                    calls: strikes.map { row($0, true) }, puts: strikes.map { row($0, false) }, source: "demo", updatedAt: now)
    }

    /// Entry → trim → exit on today's 5m SPY tape (demo-t1 trade).
    public static func demoReplayMarkers(now: Date = Date()) -> [TradeReplayMarker] {
        TradeReplayMarker.markers(entryAt: now.addingTimeInterval(-9000), entryPrice: 610.20, exitAt: now.addingTimeInterval(-7200),
                                  exitPrice: 614.05, pnl: 38.50, trims: [(now.addingTimeInterval(-8100), 612.60, 24.00)])
    }
}

/// Demo-only in-memory feedback store so notes persist for a session offline.
final class DemoFeedbackBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [TradeFeedbackItem]?
    private var counter = 0
    private func seed(_ now: Date) -> [TradeFeedbackItem] {
        [TradeFeedbackItem(id: "demo-fb-1", targetType: .trade, targetID: "demo-t1", symbol: "SPY", reaction: "good",
                           note: "Clean VWAP retest — size up next time.", unread: true, createdAt: now.addingTimeInterval(-6000))]
    }
    func list(unreadOnly: Bool, type: FeedbackTargetType?, id: String?, now: Date) -> FeedbackListResponse {
        lock.lock(); defer { lock.unlock() }
        if items == nil { items = seed(now) }
        let all = items!
        let filtered = all.filter { (!unreadOnly || $0.unread) && (type == nil || $0.targetType == type) && (id == nil || $0.targetID == id) }
        return FeedbackListResponse(feedback: filtered, unreadCount: all.filter(\.unread).count)
    }
    func add(type: FeedbackTargetType, id: String, symbol: String?, reaction: String?, note: String, now: Date) -> TradeFeedbackItem {
        lock.lock(); defer { lock.unlock() }
        if items == nil { items = seed(now) }
        counter += 1
        let item = TradeFeedbackItem(id: "demo-fb-new-\(counter)", targetType: type, targetID: id, symbol: symbol?.uppercased(),
                                     reaction: reaction, note: note, unread: true, createdAt: now)
        items!.insert(item, at: 0)
        return item
    }
}
