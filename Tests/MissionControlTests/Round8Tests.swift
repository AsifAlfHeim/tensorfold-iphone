import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

final class Round8Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: Decoding

    func testDecodesServerShapeWithAliases() throws {
        let json = """
        {"accounts":[{"account_id":"deepseek","display_name":"DeepSeek","provider":"deepseek","models":["deepseek-chat"],
          "billing_mode":"payg","monthly_cost_usd":"0","status":"ok","effective_status":"low","balance_usd":"3.10",
          "sparkline":[{"usage_date":"2026-12-27","used_pct":40}],"windows":[{"name":"5h","remaining_pct":30}]},
          {"id":"claude","name":"Claude","status":"weird_value","remaining_pct":82}],
         "best_lane":{"account_id":"claude","display_name":"Claude","reason":"Highest headroom"},
         "spend":{"paid_api_month_usd":10,"flat_subs_month_usd":20,"trading_pnl_month_usd":100},
         "sync":{"cooldown_remaining_sec":42,"pending":true}}
        """
        let r = try decode(AiFleetResponse.self, json)
        XCTAssertEqual(r.accounts.count, 2)
        XCTAssertEqual(r.accounts[0].status, .low)
        XCTAssertEqual(r.accounts[0].balanceUsd ?? 0, 3.10, accuracy: 0.001)
        XCTAssertEqual(r.accounts[0].sparkline7d.first?.date, "2026-12-27")
        XCTAssertEqual(r.accounts[0].windows.first?.usedPct ?? 0, 70, accuracy: 0.01)
        XCTAssertEqual(r.accounts[0].sparklineBars.count, 7)
        XCTAssertEqual(r.accounts[1].accountId, "claude")
        XCTAssertEqual(r.accounts[1].status, .unknown)
        XCTAssertEqual(r.bestAvailableLane?.accountId, "claude")
        XCTAssertEqual(r.spendSummary.totalAiMonthUsd, 30, accuracy: 0.001)
        XCTAssertEqual(r.sync.cooldownRemainingSec, 42)
        XCTAssertEqual(r.sync.pendingRequestId, "pending")
        XCTAssertEqual(r.alertThresholds, .default)
    }

    func testDecodesHealthSummaryAliases() throws {
        let json = """
        {"overall":"red","pillars":[{"name":"AI Accounts","level":"red","detail":"Codex needs re-auth",
          "jump_target":{"tab":"fleet","subtab":"ai-fleet","account_id":"codex_biz1"}},
          {"name":"Robinhood Sync","status":"green","detail":"ok"}],
         "jump_target":{"tab":"Portfolio","reason":"stale"}}
        """
        let h = try decode(SystemHealthSummary.self, json)
        XCTAssertEqual(h.status, .red)
        XCTAssertEqual(h.pillars[0].id, "ai")
        XCTAssertEqual(h.pillars[0].jumpTarget?.fleetSegment, .aiFleet)
        XCTAssertEqual(h.pillars[1].id, "robinhood")
        XCTAssertNil(h.pillars[1].jumpTarget)
        XCTAssertEqual(h.jumpTarget?.missionControlTab, .portfolio)
        XCTAssertNil(h.jumpTarget?.fleetSegment)
    }

    func testRoundTripEncoding() throws {
        let f = DemoRound8.aiFleet(now: now)
        let data = try MissionControlCoding.encoder().encode(f)
        let back = try MissionControlCoding.decoder().decode(AiFleetResponse.self, from: data)
        XCTAssertEqual(back.accounts.map(\.accountId), f.accounts.map(\.accountId))
        XCTAssertEqual(back.bestAvailableLane?.accountId, f.bestAvailableLane?.accountId)
    }

    // MARK: Best lane

    private func acct(_ id: String, pct: Double? = nil, bal: Double? = nil, credits: Double? = nil,
                      status: AiAccountStatus = .ok, synced: Double = 2) -> AiFleetAccount {
        AiFleetAccount(accountId: id, displayName: id, provider: id == "deepseek" ? "deepseek" : "x", status: status,
                       remainingPct: pct, balanceUsd: bal, creditsRemaining: credits, lastSyncedAt: now.addingTimeInterval(-synced * 60))
    }

    func testBestAvailableLaneSelection() {
        XCTAssertEqual(AiFleetLogic.bestAvailableLane(from: [acct("claude", pct: 90), acct("perplexity_pro", credits: 10)], now: now)?.accountId, "perplexity_pro")
        XCTAssertEqual(AiFleetLogic.bestAvailableLane(from: [acct("claude", pct: 60), acct("agy", pct: 80),
                                                             acct("x", pct: 99, status: .needsReauth)], now: now)?.accountId, "agy")
        XCTAssertEqual(AiFleetLogic.bestAvailableLane(from: [acct("deepseek", bal: 50), acct("stale", pct: 99, synced: 200)], now: now)?.accountId, "deepseek")
        XCTAssertNil(AiFleetLogic.bestAvailableLane(from: [acct("deepseek", bal: 7)], now: now))
        XCTAssertEqual(DemoRound8.aiFleet(now: now).bestAvailableLane?.accountId, "perplexity_pro")
    }

    func testEffectiveStatus() {
        XCTAssertEqual(AiFleetLogic.effectiveStatus(acct("a", pct: 50, synced: 120), now: now), .stale)
        XCTAssertEqual(AiFleetLogic.effectiveStatus(acct("deepseek", bal: 4), now: now), .low)
        var p = acct("p", pct: 10); p.isPrimary = true
        XCTAssertEqual(AiFleetLogic.effectiveStatus(p, now: now), .low)
        XCTAssertEqual(AiFleetLogic.effectiveStatus(acct("r", status: .needsReauth, synced: 999), now: now), .needsReauth)
    }

    // MARK: Formatting

    func testResetCountdownAndRelativeSync() {
        XCTAssertEqual(AiFleetFormatting.resetCountdown(from: nil, now: now), "Reset unknown")
        XCTAssertEqual(AiFleetFormatting.resetCountdown(from: now.addingTimeInterval(-5), now: now), "Resetting now")
        XCTAssertEqual(AiFleetFormatting.resetCountdown(from: now.addingTimeInterval(2 * 3600 + 15 * 60), now: now), "Resets in 2h 15m")
        XCTAssertEqual(AiFleetFormatting.resetCountdown(from: now.addingTimeInterval(3 * 86_400 + 4 * 3600), now: now), "Resets in 3d 4h")
        XCTAssertEqual(AiFleetFormatting.relativeSync(from: nil, now: now), "Never synced")
        XCTAssertEqual(AiFleetFormatting.relativeSync(from: now.addingTimeInterval(-30), now: now), "Last synced just now")
        XCTAssertEqual(AiFleetFormatting.relativeSync(from: now.addingTimeInterval(-7 * 60), now: now), "Last synced 7m ago")
        XCTAssertEqual(AiFleetFormatting.relativeSync(from: now.addingTimeInterval(-3 * 3600), now: now), "Last synced 3h ago")
        XCTAssertEqual(AiFleetFormatting.relativeSync(from: now.addingTimeInterval(-2 * 86_400), now: now), "Last synced 2d ago")
        XCTAssertEqual(AiFleetFormatting.cooldownLabel(0), "Sync Now")
        XCTAssertEqual(AiFleetFormatting.cooldownLabel(59), "Cooldown 59s")
        XCTAssertEqual(AiFleetFormatting.usd(-3.5), "-$3.50")
    }

    // MARK: Local health

    private func beats(_ ages: [Double]) -> [MachineHeartbeat] {
        zip([MachineID.studio, .rogster, .proled], ages).map { MachineHeartbeat(id: $0, lastBeat: now.addingTimeInterval(-$1), cpuPercent: 10, ramPercent: 20) }
    }

    func testComputeLocalHealthGreen() {
        let fleet = AiFleetResponse(accounts: [acct("claude", pct: 80)])
        let h = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 5, 5]), portfolioSyncedAt: now.addingTimeInterval(-60), aiFleet: fleet, now: now)
        XCTAssertEqual(h.status, .green)
        XCTAssertEqual(h.pillars.map(\.name), ["Watchers", "Robinhood Sync", "AI Accounts"])
        XCTAssertNil(h.jumpTarget)
    }

    func testComputeLocalHealthAmberJumpsToMachines() {
        let fleet = AiFleetResponse(accounts: [acct("claude", pct: 80)])
        let h = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 500, 5]), portfolioSyncedAt: now.addingTimeInterval(-60), aiFleet: fleet, now: now)
        XCTAssertEqual(h.status, .amber)
        XCTAssertEqual(h.jumpTarget?.missionControlTab, .fleet)
        XCTAssertEqual(h.jumpTarget?.fleetSegment, .machines)
    }

    func testComputeLocalHealthRedPrefersAiThenPortfolio() {
        let h = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 5, 5]), portfolioSyncedAt: nil,
                                                aiFleet: DemoRound8.aiFleet(now: now), now: now)
        // Round 10: Robinhood never synced is trading-critical (red, jumps to Portfolio); AI re-auth is only amber.
        XCTAssertEqual(h.status, .red)
        XCTAssertEqual(h.jumpTarget?.missionControlTab, .portfolio)
        XCTAssertEqual(h.pillars[2].status, .amber)
        let aiOnly = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 5, 5]), portfolioSyncedAt: now,
                                                     aiFleet: DemoRound8.aiFleet(now: now), now: now)
        XCTAssertEqual(aiOnly.status, .amber)
        XCTAssertEqual(aiOnly.jumpTarget?.fleetSegment, .aiFleet)
        XCTAssertEqual(aiOnly.jumpTarget?.accountId, "codex_biz1")
        let rh = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 5, 5]), portfolioSyncedAt: now.addingTimeInterval(-12 * 3600),
                                                 aiFleet: AiFleetResponse(accounts: [acct("claude", pct: 80)]), now: now)
        XCTAssertEqual(rh.status, .red)
        XCTAssertEqual(rh.jumpTarget?.missionControlTab, .portfolio)
        let ds = AiFleetLogic.computeLocalHealth(heartbeats: beats([5, 5, 5]), portfolioSyncedAt: now,
                                                 aiFleet: AiFleetResponse(accounts: [acct("deepseek", bal: 2)]), now: now)
        XCTAssertEqual(ds.pillars[2].status, .amber)
        XCTAssertEqual(AiFleetLogic.computeLocalHealth(heartbeats: [], portfolioSyncedAt: now, aiFleet: nil, now: now).pillars[0].status, .red)
    }

    // MARK: Demo service

    final class Clock: @unchecked Sendable { var t: Date; init(_ t: Date) { self.t = t } }

    func testDemoSyncCooldown60s() async throws {
        let c = Clock(now)
        let demo = DemoMissionControlService(clock: { c.t })
        let first = try await demo.triggerAiFleetSync()
        XCTAssertTrue(first.ok); XCTAssertEqual(first.cooldownRemainingSec, 60)
        c.t = now.addingTimeInterval(10)
        let second = try await demo.triggerAiFleetSync()
        XCTAssertFalse(second.ok); XCTAssertEqual(second.cooldownRemainingSec, 50)
        let fleet = try await demo.aiFleet()
        XCTAssertEqual(fleet.sync.cooldownRemainingSec, 50)
        c.t = now.addingTimeInterval(61)
        let third = try await demo.triggerAiFleetSync()
        XCTAssertTrue(third.ok)
    }

    func testDemoReauthSessionFlow() async throws {
        let demo = DemoMissionControlService(clock: { self.now })
        let before = try await demo.aiFleet()
        XCTAssertEqual(before.account("codex_biz1")?.status, .needsReauth)
        XCTAssertNil(before.account("codex_biz1")?.reauth)
        let r = try await demo.startAiFleetReauth(accountId: "codex_biz1")
        XCTAssertTrue(r.ok)
        XCTAssertEqual(r.session?.userCode, DemoRound8.reauthUserCode)
        XCTAssertEqual(r.session?.verificationUrl, DemoRound8.reauthVerificationURL)
        XCTAssertEqual(r.session?.statusLabel, "Awaiting you")
        let after = try await demo.aiFleet()
        XCTAssertEqual(after.account("codex_biz1")?.reauth?.id, r.session?.id)
        let health = try await demo.healthSummary()
        XCTAssertEqual(health.status, .amber)
    }

    @MainActor
    func testStoreRound8FlowAndSoftFail() async throws {
        let demo = DemoMissionControlService(clock: { self.now })
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore(),
                                        clock: { self.now }, makeService: { _, _ in demo })
        await store.refresh()
        XCTAssertEqual(store.aiFleet?.accounts.count, 8)
        XCTAssertEqual(store.healthSummary?.status, .amber)
        XCTAssertEqual(store.fleetSegment, .aiFleet)
        await store.triggerAiFleetSync()
        XCTAssertEqual(store.syncCooldownRemaining, 60)
        store.tickSyncCooldown()
        XCTAssertEqual(store.syncCooldownRemaining, 59)
        await store.triggerAiFleetSync()   // client-side cooldown: no-op
        XCTAssertEqual(store.syncCooldownRemaining, 59)
        await store.startReauth(for: "codex_biz1")
        XCTAssertEqual(store.activeReauth?.userCode, DemoRound8.reauthUserCode)
        store.dismissReauth()
        XCTAssertNil(store.activeReauth)
    }

    @MainActor
    func testOlderServerSoftFailsRound8() async throws {
        struct Old: MissionControlService {
            let base = DemoMissionControlService()
            func heartbeats() async throws -> [MachineHeartbeat] { try await base.heartbeats() }
            func market() async throws -> [MarketIndicators] { try await base.market() }
            func positions() async throws -> [PositionMonitor] { try await base.positions() }
            func shadow() async throws -> [ShadowStrategy] { try await base.shadow() }
            func catalysts() async throws -> [NewsHeadline] { try await base.catalysts() }
            func packets() async throws -> [EventPacket] { try await base.packets() }
            func sendTestAlert() async throws -> AlertTestResult { try await base.sendTestAlert() }
        }
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore(),
                                        makeService: { _, _ in Old() })
        await store.refresh()
        XCTAssertNil(store.lastError)
        XCTAssertFalse(store.snapshot.heartbeats.isEmpty)
        XCTAssertNil(store.aiFleet)
        XCTAssertNotNil(store.healthSummary, "health falls back to a local computation")
        XCTAssertEqual(store.healthSummary?.pillars.count, 3)
    }
}
