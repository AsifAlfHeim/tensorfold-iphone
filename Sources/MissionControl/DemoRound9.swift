import Foundation

/// Round 9 demo data: cashflows (a top-up + a withdrawal inside the ALL window), a rich desk blotter across all five
/// categories, and two weeks of Sunday Night Scorecards, so every Round 9 screen is verifiable offline.
public enum DemoRound9 {
    public static func seedCashflows(now: Date) -> [PortfolioCashflow] {
        [PortfolioCashflow(id: "demo-cf1", occurredAt: now.addingTimeInterval(-20 * 86_400 - 3600), amount: 100, flowType: .deposit, note: "Top-up"),
         PortfolioCashflow(id: "demo-cf2", occurredAt: now.addingTimeInterval(-5 * 86_400 - 3600), amount: 25, flowType: .withdrawal, note: "Data fees")]
    }

    public static func blotter(now: Date, category: BlotterCategory = .all, limit: Int = 60) -> BlotterResponse {
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        let all: [BlotterEvent] = [
            BlotterEvent(id: "b1", timestamp: ago(2), category: .signals, severity: .info, symbol: "SPY", title: "ORB long trigger",
                         detail: "Close above 612.40 ORB high with RVOL 1.8", source: "ORB+VWAP"),
            BlotterEvent(id: "b2", timestamp: ago(6), category: .trades, severity: .success, symbol: "SPY", title: "Filled SPY 612C ×1",
                         detail: "Entry 1.42, stop 1.05, target 2.10", source: "Live desk"),
            BlotterEvent(id: "b3", timestamp: ago(11), category: .alerts, severity: .warn, symbol: "QQQ", title: "QQQ near 1σ upper band",
                         detail: "Price within 0.15% of expected-move high", source: "Expected move"),
            BlotterEvent(id: "b4", timestamp: ago(18), category: .system, severity: .info, title: "Robinhood sync OK",
                         detail: "Portfolio snapshot posted", source: "Sync"),
            BlotterEvent(id: "b5", timestamp: ago(32), category: .trades, severity: .success, symbol: "QQQ", title: "Closed QQQ 528P",
                         detail: "Target hit, +1.6R", source: "Live desk", pnlUsd: 18.40),
            BlotterEvent(id: "b6", timestamp: ago(47), category: .signals, severity: .info, symbol: "NVDA", title: "VWAP reclaim watch",
                         detail: "Shadow-only: NVDA reclaiming VWAP", source: "Shadow"),
            BlotterEvent(id: "b7", timestamp: ago(63), category: .alerts, severity: .critical, title: "Codex Biz 1 needs re-auth",
                         detail: "AI lane offline", source: "AI Fleet"),
            BlotterEvent(id: "b8", timestamp: ago(80), category: .trades, severity: .warn, symbol: "SPY", title: "Stopped SPY 610P",
                         detail: "Stop 0.88 hit, -1R", source: "Live desk", pnlUsd: -9.10),
            BlotterEvent(id: "b9", timestamp: ago(95), category: .system, severity: .warn, title: "Heartbeat late: rogster",
                         detail: "Last beat 48s ago", source: "Fleet"),
            BlotterEvent(id: "b10", timestamp: ago(120), category: .signals, severity: .info, symbol: "SPY", title: "Day type: trend",
                         detail: "Gap-and-go regime detected", source: "Regime"),
        ]
        let full = BlotterResponse(generatedAt: now, category: category, events: all)
        return BlotterResponse(generatedAt: now, category: category, counts: full.counts,
                               events: Array(full.filtered(category).prefix(max(1, limit))))
    }

    public static func weeks(now: Date) -> [String] {
        let thisWeek = R9Format.parseDay(WeeklyScorecard.weekStart(for: now)) ?? now
        return (0..<4).map { R9Format.day(thisWeek.addingTimeInterval(-Double($0) * 7 * 86_400 + 3600)) }
    }

    public static func weeklyScorecard(now: Date, week: String?) -> WeeklyScorecard {
        let weeks = weeks(now: now)
        let ws = week.flatMap { weeks.contains($0) ? $0 : nil } ?? weeks[0]
        let idx = Double(weeks.firstIndex(of: ws) ?? 0)
        let start = R9Format.parseDay(ws) ?? now
        let end = R9Format.day(start.addingTimeInterval(4 * 86_400 + 3600))
        let pnl = [42.36, -12.80, 27.15, 8.90][Int(idx)]
        let startEq = 700 - idx * 30
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "America/New_York"); f.dateFormat = "MMM d"
        return WeeklyScorecard(weekStart: ws, weekEnd: end, label: "Week of \(f.string(from: start))", generatedAt: now, availableWeeks: weeks,
                               tradingPnlUsd: pnl, tradingReturnPct: pnl / startEq * 100, netCashflowUsd: idx == 0 ? -25 : 0,
                               startEquityUsd: startEq, endEquityUsd: startEq + pnl + (idx == 0 ? -25 : 0),
                               tradeCount: 9, winCount: pnl > 0 ? 6 : 3, lossCount: pnl > 0 ? 3 : 6,
                               bestStrategy: WeeklyStrategyLine(name: "ORB + VWAP hold", pnlUsd: abs(pnl) + 12, winRatePct: 71, trades: 7),
                               worstStrategy: WeeklyStrategyLine(name: "Midday fade", pnlUsd: -9.4, winRatePct: 33, trades: 3),
                               livePnlUsd: pnl, shadowPnlUsd: pnl + 6.2,
                               aiSpendByProvider: [WeeklyProviderSpend(provider: "deepseek", spendUsd: 3.12),
                                                   WeeklyProviderSpend(provider: "openai", spendUsd: 1.48),
                                                   WeeklyProviderSpend(provider: "perplexity", spendUsd: 0.60)],
                               summaryNote: pnl > 0 ? "Disciplined week: ORB carried, midday fades cut." : "Choppy week; size stayed inside the cap.")
    }
}

final class DemoCashflowBox: @unchecked Sendable {
    private let lock = NSLock()
    private var added: [PortfolioCashflow] = []
    private var deleted: Set<String> = []
    func all(now: Date) -> [PortfolioCashflow] {
        lock.lock(); defer { lock.unlock() }
        return (DemoRound9.seedCashflows(now: now) + added).filter { !deleted.contains($0.id) }
    }
    func add(_ r: CashflowCreateRequest, now: Date) -> PortfolioCashflow {
        lock.lock(); defer { lock.unlock() }
        let cf = PortfolioCashflow(id: "demo-cf-\(added.count + 100)", occurredAt: r.occurredAt ?? now, amount: r.amount,
                                   flowType: r.flowType, note: r.note, createdAt: now)
        added.append(cf); return cf
    }
    func delete(_ id: String) { lock.lock(); deleted.insert(id); lock.unlock() }
}

extension DemoMissionControlService {
    public func fetchCashflows() async throws -> CashflowsResponse { CashflowsResponse(cashflows: cashflowBox.all(now: demoNow)) }
    public func createCashflow(_ r: CashflowCreateRequest) async throws -> CashflowMutationResult {
        let cf = cashflowBox.add(r, now: demoNow)
        return CashflowMutationResult(ok: true, cashflow: cf, summary: .compute(cashflowBox.all(now: demoNow)))
    }
    public func deleteCashflow(id: String) async throws -> CashflowMutationResult {
        cashflowBox.delete(id)
        return CashflowMutationResult(ok: true, deletedId: id, summary: .compute(cashflowBox.all(now: demoNow)))
    }
    public func fetchBlotter(category: BlotterCategory, limit: Int) async throws -> BlotterResponse {
        DemoRound9.blotter(now: demoNow, category: category, limit: limit)
    }
    public func fetchWeeklyScorecard(week: String?) async throws -> WeeklyScorecard { DemoRound9.weeklyScorecard(now: demoNow, week: week) }
    public func generateWeeklyScorecard(week: String?) async throws -> WeeklyScorecard { DemoRound9.weeklyScorecard(now: demoNow, week: week) }
}
