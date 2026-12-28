import Foundation

/// Round 8 demo data: a realistic AI fleet where Codex Biz 1 needs re-auth, so the badge, the red health dot and
/// "Jump to Issue" are verifiable in UI tests immediately.
public enum DemoRound8 {
    public static let reauthUserCode = "ALENA-8421"
    public static let reauthVerificationURL = "https://auth.openai.com/codex/device"

    static func sparkline(_ used: [Double], now: Date, spend: Double = 0, credits: Double = 0) -> [AiDailyPoint] {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "America/New_York"); f.dateFormat = "yyyy-MM-dd"
        return used.enumerated().map { i, u in
            let d = now.addingTimeInterval(-Double(used.count - 1 - i) * 86_400)
            return AiDailyPoint(date: f.string(from: d), usedPct: u, spendUsd: spend * u / 100, creditsUsed: credits * u / 100)
        }
    }

    /// Rolling reset: the next multiple of `period` seconds after `now` (+ offset), so countdowns always look live.
    static func rolling(_ now: Date, period: Double, offset: Double) -> Date {
        let t = now.timeIntervalSince1970 + offset
        return Date(timeIntervalSince1970: (floor(t / period) + 1) * period - offset)
    }

    public static func aiFleet(now: Date, cooldownRemaining: Int = 0, lastRequestedAt: Date? = nil,
                               reauth: AiReauthSession? = nil) -> AiFleetResponse {
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        let week = rolling(now, period: 7 * 86_400, offset: 3 * 3600)
        let fiveH = rolling(now, period: 5 * 3600, offset: 0)
        let month = now.addingTimeInterval(13 * 86_400 + 6 * 3600)
        var accounts: [AiFleetAccount] = [
            AiFleetAccount(accountId: "perplexity_pro", displayName: "Perplexity Pro", provider: "perplexity",
                           models: ["Sonar Pro", "Computer"], billingMode: "subscription", monthlyCostUsd: 20, status: .ok,
                           remainingPct: 100, creditsRemaining: 4000, primaryWindow: "monthly",
                           windows: [AiAccountWindow(kind: "monthly", label: "Monthly", remainingPct: 100, resetsAt: month, credits: 4000)],
                           resetsAt: month, source: "collector", collectorMachine: "studio", isPrimary: true,
                           lastSyncedAt: ago(3), sparkline7d: sparkline([12, 18, 9, 22, 15, 6, 0], now: now, credits: 400)),
            AiFleetAccount(accountId: "deepseek", displayName: "DeepSeek", provider: "deepseek", models: ["deepseek-chat", "deepseek-reasoner"],
                           billingMode: "payg", monthlyCostUsd: 0, status: .ok, balanceUsd: 123.20, source: "api",
                           collectorMachine: "studio", detail: "API-key billed", lastSyncedAt: ago(4),
                           sparkline7d: sparkline([30, 42, 25, 55, 38, 47, 20], now: now, spend: 4)),
            AiFleetAccount(accountId: "agy", displayName: "Agy", provider: "google", models: ["Gemini 3 Pro"], billingMode: "subscription",
                           monthlyCostUsd: 20, status: .ok, remainingPct: 74, primaryWindow: "weekly",
                           windows: [AiAccountWindow(kind: "weekly", label: "Weekly", remainingPct: 74, resetsAt: week),
                                     AiAccountWindow(kind: "5h", label: "5h", remainingPct: 100, resetsAt: fiveH)],
                           resetsAt: week, source: "collector", collectorMachine: "studio", lastSyncedAt: ago(6),
                           sparkline7d: sparkline([10, 14, 8, 20, 12, 18, 4], now: now)),
            AiFleetAccount(accountId: "claude", displayName: "Claude Code", provider: "anthropic", models: ["Opus", "Sonnet"],
                           billingMode: "subscription", monthlyCostUsd: 100, status: .ok, remainingPct: 82, primaryWindow: "5h",
                           windows: [AiAccountWindow(kind: "5h", label: "5h", remainingPct: 82, resetsAt: fiveH),
                                     AiAccountWindow(kind: "weekly", label: "Weekly", remainingPct: 64, resetsAt: week)],
                           resetsAt: fiveH, source: "collector", collectorMachine: "studio", lastSyncedAt: ago(5),
                           sparkline7d: sparkline([40, 55, 62, 48, 70, 35, 18], now: now)),
            AiFleetAccount(accountId: "codex_plus", displayName: "Codex Plus", provider: "openai", models: ["GPT-5 Codex"],
                           billingMode: "subscription", monthlyCostUsd: 20, status: .ok, remainingPct: 91, primaryWindow: "5h",
                           windows: [AiAccountWindow(kind: "5h", label: "5h", remainingPct: 91, resetsAt: fiveH)],
                           resetsAt: fiveH, source: "collector", collectorMachine: "rogster", lastSyncedAt: ago(7),
                           sparkline7d: sparkline([22, 30, 18, 26, 34, 12, 9], now: now)),
            AiFleetAccount(accountId: "codex_biz1", displayName: "Codex Biz 1", provider: "openai", models: ["GPT-5 Codex"],
                           billingMode: "subscription", monthlyCostUsd: 30, status: .needsReauth, remainingPct: nil, primaryWindow: "5h",
                           resetsAt: fiveH, source: "collector", collectorMachine: "studio", detail: "Session token expired",
                           lastSyncedAt: ago(42), sparkline7d: sparkline([35, 28, 44, 30, 0, 0, 0], now: now)),
            AiFleetAccount(accountId: "codex_biz2", displayName: "Codex Biz 2", provider: "openai", models: ["GPT-5 Codex"],
                           billingMode: "subscription", monthlyCostUsd: 30, status: .ok, remainingPct: 88, primaryWindow: "5h",
                           windows: [AiAccountWindow(kind: "5h", label: "5h", remainingPct: 88, resetsAt: fiveH)],
                           resetsAt: fiveH, source: "collector", collectorMachine: "studio", lastSyncedAt: ago(5),
                           sparkline7d: sparkline([15, 20, 26, 19, 31, 24, 12], now: now)),
            AiFleetAccount(accountId: "xultra", displayName: "X Ultra", provider: "xai", models: ["Grok 4"], billingMode: "subscription",
                           monthlyCostUsd: 40, status: .ok, remainingPct: 65, primaryWindow: "weekly",
                           windows: [AiAccountWindow(kind: "weekly", label: "Weekly", remainingPct: 65, resetsAt: week)],
                           resetsAt: week, source: "collector", collectorMachine: "proled", lastSyncedAt: ago(9),
                           sparkline7d: sparkline([8, 12, 20, 15, 9, 30, 14], now: now)),
        ]
        if let reauth, let i = accounts.firstIndex(where: { $0.accountId == reauth.accountId }) { accounts[i].reauth = reauth }
        let flat = accounts.filter { $0.billingMode == "subscription" }.reduce(0) { $0 + $1.monthlyCostUsd }
        let paid = 18.40, pnl = 412.75
        return AiFleetResponse(
            accounts: accounts,
            bestAvailableLane: AiFleetLogic.bestAvailableLane(from: accounts, now: now),
            spendSummary: AiSpendSummary(paidApiMonthUsd: paid, flatSubsMonthUsd: flat, totalAiMonthUsd: paid + flat,
                                         tradingPnlMonthUsd: pnl, netAfterAiUsd: pnl - paid - flat, deepseekBalanceUsd: 123.20),
            sync: AiFleetSyncState(lastRequestedAt: lastRequestedAt, cooldownRemainingSec: cooldownRemaining),
            alertThresholds: .default)
    }

    public static func healthSummary(now: Date, fleet: AiFleetResponse? = nil) -> SystemHealthSummary {
        let beats = [MachineID.studio, .rogster, .proled].enumerated().map { i, id in
            MachineHeartbeat(id: id, lastBeat: now.addingTimeInterval(-Double(3 + i)), cpuPercent: 20, ramPercent: 40)
        }
        return AiFleetLogic.computeLocalHealth(heartbeats: beats, portfolioSyncedAt: now.addingTimeInterval(-40),
                                               aiFleet: fleet ?? aiFleet(now: now), now: now)
    }
}

/// Demo sync cooldown + reauth session state (shared by the store's singleton demo service).
final class DemoAiFleetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSync: Date?
    private var session: AiReauthSession?
    private var counter = 0

    func cooldown(now: Date) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let l = lastSync else { return 0 }
        return max(0, AiFleetLogic.syncCooldownSeconds - Int(now.timeIntervalSince(l).rounded(.down)))
    }
    func lastRequested() -> Date? { lock.lock(); defer { lock.unlock() }; return lastSync }
    func requestSync(now: Date) -> AiFleetSyncResult {
        lock.lock(); defer { lock.unlock() }
        if let l = lastSync {
            let rem = AiFleetLogic.syncCooldownSeconds - Int(now.timeIntervalSince(l).rounded(.down))
            if rem > 0 { return AiFleetSyncResult(ok: false, cooldownRemainingSec: rem, error: "Sync cooldown active") }
        }
        lastSync = now; counter += 1
        return AiFleetSyncResult(ok: true, id: "demo-sync-\(counter)", cooldownRemainingSec: AiFleetLogic.syncCooldownSeconds)
    }
    func startReauth(accountId: String, now: Date) -> AiReauthSession {
        lock.lock(); defer { lock.unlock() }
        counter += 1
        let s = AiReauthSession(id: "demo-reauth-\(counter)", accountId: accountId, status: "awaiting_user",
                                verificationUrl: DemoRound8.reauthVerificationURL, userCode: DemoRound8.reauthUserCode,
                                instructions: "Open the link in Safari, sign in, and enter the code. The Studio collector finishes the login.",
                                expiresAt: now.addingTimeInterval(15 * 60))
        session = s
        return s
    }
    func currentSession() -> AiReauthSession? { lock.lock(); defer { lock.unlock() }; return session }
}

extension DemoMissionControlService {
    public func aiFleet() async throws -> AiFleetResponse {
        let now = demoNow
        return DemoRound8.aiFleet(now: now, cooldownRemaining: aiFleetBox.cooldown(now: now),
                                  lastRequestedAt: aiFleetBox.lastRequested(), reauth: aiFleetBox.currentSession())
    }
    public func triggerAiFleetSync() async throws -> AiFleetSyncResult { aiFleetBox.requestSync(now: demoNow) }
    public func startAiFleetReauth(accountId: String) async throws -> AiFleetReauthResult {
        AiFleetReauthResult(ok: true, session: aiFleetBox.startReauth(accountId: accountId, now: demoNow))
    }
    public func healthSummary() async throws -> SystemHealthSummary {
        DemoRound8.healthSummary(now: demoNow, fleet: try await aiFleet())
    }
}
