import XCTest
@testable import MissionControl

/// PROLED is an optional standby machine (Dec 28, 2026): offline/stale PROLED never degrades Watchers or the
/// System Health Dot, and never counts as a stale-machine alert. Mirrors mission-control/tests/proled-standby.test.ts.
final class ProledStandbyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func hb(_ id: MachineID, ageMin: Double) -> MachineHeartbeat {
        MachineHeartbeat(id: id, lastBeat: now.addingTimeInterval(-ageMin * 60), cpuPercent: 10, ramPercent: 20)
    }
    private func health(_ beats: [MachineHeartbeat]) -> SystemHealthSummary {
        return AiFleetLogic.computeLocalHealth(heartbeats: beats, portfolioSyncedAt: now.addingTimeInterval(-120),
                                               aiFleet: AiFleetResponse(accounts: [claude()]), now: now)
    }
    private func claude() -> AiFleetAccount {
        AiFleetAccount(accountId: "claude", displayName: "Claude", provider: "anthropic", status: .ok,
                       remainingPct: 80, lastSyncedAt: now.addingTimeInterval(-300))
    }
    private func watchers(_ h: SystemHealthSummary) -> HealthPillar { h.pillars.first { $0.name == "Watchers" }! }
    private func machine(_ h: SystemHealthSummary, _ id: String) -> MachineHealth? { h.machines?.first { $0.machineId == id } }

    func testOptionalStandbyClassification() {
        for id in ["proled", "PROLED", " Proled ", "proled-mbp", "PROLED_MBP"] { XCTAssertTrue(OptionalStandbyMachine.isOptional(id), id) }
        for id in ["studio", "rogster", "macbook", "m5-mbp", ""] { XCTAssertFalse(OptionalStandbyMachine.isOptional(id), id) }
        XCTAssertFalse(OptionalStandbyMachine.isOptional(nil as String?))
        XCTAssertTrue(OptionalStandbyMachine.isOptional(MachineID.proled))
    }

    func test1StudioAndRogsterHealthyProledStale() {
        let h = health([hb(.studio, ageMin: 0.2), hb(.rogster, ageMin: 0.3), hb(.proled, ageMin: 33)])
        XCTAssertEqual(watchers(h).status, .green)
        XCTAssertTrue(watchers(h).detail.contains("PROLED standby"))
        XCTAssertEqual(h.status, .green)
        XCTAssertNil(h.jumpTarget)
        XCTAssertNil(watchers(h).jumpTarget)
        XCTAssertEqual(h.staleMachineAlerts ?? [], [])
        XCTAssertEqual(machine(h, "proled")?.status, .standby)
        XCTAssertEqual(machine(h, "proled")?.standby, true)
        XCTAssertEqual(machine(h, "studio")?.status, .healthy)
    }

    func test2StudioHealthyRogsterAbsentProledStale() {
        let h = health([hb(.studio, ageMin: 0.2), hb(.proled, ageMin: 600)])
        XCTAssertEqual(watchers(h).status, .green)
        XCTAssertEqual(h.status, .green)
        XCTAssertEqual(h.staleMachineAlerts ?? [], [])
    }

    func test2bStudioHealthyRogsterStaleProledStaleKeepsPrimaryAmber() {
        let h = health([hb(.studio, ageMin: 0.2), hb(.rogster, ageMin: 20), hb(.proled, ageMin: 33)])
        XCTAssertEqual(watchers(h).status, .amber)
        XCTAssertTrue(watchers(h).detail.hasPrefix("ROGSTER #2 stale"), watchers(h).detail)
        XCTAssertEqual(h.staleMachineAlerts?.map(\.machineId), ["rogster"])
        XCTAssertEqual(h.jumpTarget?.fleetSegment, .machines)
    }

    func test3RogsterHealthyStudioAbsentProledStale() {
        let h = health([hb(.rogster, ageMin: 0.3), hb(.proled, ageMin: 45)])
        XCTAssertEqual(watchers(h).status, .green)
        XCTAssertEqual(h.status, .green)
        XCTAssertEqual(h.staleMachineAlerts ?? [], [])
    }

    func test3bRogsterHealthyStudioStaleProledStaleKeepsPrimaryAmber() {
        let h = health([hb(.studio, ageMin: 15), hb(.rogster, ageMin: 0.3), hb(.proled, ageMin: 45)])
        XCTAssertEqual(watchers(h).status, .amber)
        XCTAssertTrue(watchers(h).detail.hasPrefix("Studio #1 stale"), watchers(h).detail)
        XCTAssertEqual(h.staleMachineAlerts?.map(\.machineId), ["studio"])
    }

    func test4BothPrimariesStaleProledStaleIsRedAlertsPrimariesOnly() {
        let h = health([hb(.studio, ageMin: 15), hb(.rogster, ageMin: 20), hb(.proled, ageMin: 45)])
        XCTAssertEqual(watchers(h).status, .red)
        XCTAssertEqual(h.status, .red)
        XCTAssertEqual(Set(h.staleMachineAlerts?.map(\.machineId) ?? []), ["studio", "rogster"])
    }

    func test4bOnlyStaleProledIsRedWithoutProledAlert() {
        let h = health([hb(.proled, ageMin: 45)])
        XCTAssertEqual(watchers(h).status, .red)
        XCTAssertEqual(h.staleMachineAlerts ?? [], [])
    }

    func test4cPrimariesStaleProledLiveIsAmber() {
        let h = health([hb(.studio, ageMin: 15), hb(.rogster, ageMin: 20), hb(.proled, ageMin: 0.1)])
        XCTAssertEqual(watchers(h).status, .amber)
        XCTAssertEqual(machine(h, "proled")?.status, .healthy)
    }

    func test5ProledHeartbeatingShownHealthy() {
        let h = health([hb(.studio, ageMin: 0.2), hb(.rogster, ageMin: 0.3), hb(.proled, ageMin: 0.1)])
        XCTAssertEqual(watchers(h).status, .green)
        XCTAssertEqual(watchers(h).detail, "3 machines live")
        XCTAssertEqual(machine(h, "proled")?.status, .healthy)
        XCTAssertEqual(machine(h, "proled")?.standby, false)
    }

    func testDecodesServerMachinesAndStaleAlerts() throws {
        let json = """
        {"overall":"green","pillars":[{"name":"Watchers","level":"green","detail":"2 machines live · PROLED standby","jump_target":null}],
         "jump_target":null,"generated_at":"2026-12-28T15:26:37.578Z",
         "machines":[{"machine_id":"studio","label":"Studio","optional":false,"standby":false,"status":"healthy","age_seconds":1,"last_seen":"2026-12-28T15:26:34.702Z"},
                     {"machine_id":"proled","label":"PROLED","optional":true,"standby":true,"status":"standby","age_seconds":1995,"last_seen":"2026-12-28T14:53:21.212Z"}],
         "stale_machine_alerts":[]}
        """
        let h = try MissionControlCoding.decoder().decode(SystemHealthSummary.self, from: Data(json.utf8))
        XCTAssertEqual(h.status, .green)
        XCTAssertEqual(h.machines?.count, 2)
        XCTAssertEqual(h.machines?.last?.status, .standby)
        XCTAssertEqual(h.machines?.last?.optional, true)
        XCTAssertEqual(h.staleMachineAlerts, [])
    }

    func testChainDescriptionShowsStandbyForRestingProled() {
        let beats = [hb(.studio, ageMin: 0.1), hb(.rogster, ageMin: 0.1), hb(.proled, ageMin: 60)]
        let s = FailoverResolver.resolve(beats, now: now)
        XCTAssertTrue(s.chainDescription.contains("PROLED (standby)"), s.chainDescription)
        XCTAssertFalse(s.chainDescription.contains("PROLED (down)"))
    }
}
