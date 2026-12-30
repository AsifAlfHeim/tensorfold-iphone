import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

/// Scriptable server for view-model tests.
private final class FakeFleetService: FleetManagerService, @unchecked Sendable {
    var snap: FleetManagerSnapshot
    var stored: [FleetReviewSession]? = []
    var statusError: Error?
    var reviewError: Error?
    var forwarded = true
    /// Runs while a status request is in flight.
    var duringStatus: (@Sendable () async -> Void)?
    init(_ s: FleetManagerSnapshot) { snap = s }

    func status() async throws -> FleetManagerSnapshot {
        let answer = snap
        await duringStatus?()
        if let statusError { throw statusError }
        return answer
    }
    func lanes() async throws -> [CodingLane] { snap.lanes }
    func laneFeed() async throws -> [LaneFeedEvent] { snap.laneFeed }
    func control(laneID: String, action: LaneControlAction, reason: String?) async throws -> LaneControlResult {
        LaneControlResult(ok: true, laneID: laneID, action: action, forwardedToRelay: forwarded, status: "accepted", message: "")
    }
    func alerts() async throws -> [FleetAlertItem] { snap.alerts }
    func triageAlert(key: String, action: FleetAlertAction) async throws -> FleetAlertTriageResult {
        FleetAlertTriageResult(ok: true, key: key, state: action == .acknowledge ? .acknowledged : .snoozed, snoozedUntil: nil)
    }
    func settings() async throws -> FleetManagerSettings { snap.settings }
    func saveSettings(_ s: FleetManagerSettings) async throws -> FleetManagerSettings { s }
    func reviews() async throws -> [FleetReviewSession] {
        guard let stored else { throw MissionControlError.http(500) }
        return stored
    }
    func saveReview(_ r: FleetReviewSession) async throws -> FleetReviewSession {
        if let reviewError { throw reviewError }
        return r
    }
    func deleteReview(id: String) async throws {}
}

@MainActor
final class FleetManagerTests: XCTestCase {
    private let now = t0
    private var demo: FleetManagerSnapshot { DemoFleetManager.snapshot(now: now) }

    override func setUp() async throws { StubProtocol.handler = nil; StubProtocol.seen = [] }

    private func client(relay: Bool = false) throws -> FleetManagerClient {
        var c = try FleetManagerClient(endpoint: "https://alena.example", apiKey: "alena-key",
                                       relay: relay ? FleetRelayConfiguration(token: "relay-token") : nil, session: StubProtocol.session())
        c.retryDelay = 0
        return c
    }
    private func model(_ service: FakeFleetService) async -> FleetManagerViewModel {
        let when = now
        let vm = FleetManagerViewModel(clock: { when }, makeClient: { _, _ in service })
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        return vm
    }
    private func demoModel() async -> FleetManagerViewModel {
        let when = now
        let vm = FleetManagerViewModel(clock: { when })
        await vm.refresh(baseURL: "", token: "", isDemo: true)
        return vm
    }
    private func lane(_ id: String, _ status: CodingLaneStatus = .running, parent: String? = nil, needs: [String] = []) -> CodingLane {
        CodingLane(id: id, name: id, engine: "claude", model: "Opus", repo: "alena", branch: id, machine: "studio", status: status, task: "",
                   startedAt: now.addingTimeInterval(-600), updatedAt: now, elapsedSec: 500, progressPct: 10, parentID: parent, dependsOn: needs, canControl: true)
    }
    private func body(_ r: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r?.httpBody)) as? [String: Any])
    }

    // MARK: 1. Burn chart

    func testBurnChartHasSevenConsecutiveDays() {
        let s = demo
        XCTAssertEqual(s.burnHistory.count, 7)
        XCTAssertEqual(s.burnHistory.map(\.date), s.burnHistory.map(\.date).sorted())
        XCTAssertEqual(Set(s.burnHistory.map(\.date)).count, 7)
        XCTAssertEqual(s.burnHistory.last?.date, "2027-01-15") // t0 in New York
        XCTAssertEqual(s.burnTotalUSD, 100.99, accuracy: 0.001)
        XCTAssertEqual(s.burnPeakUSD, 22.91)
        XCTAssertEqual(FleetManagerSnapshot.empty.burnPeakUSD, 0)
    }

    // MARK: 2. Pacer

    func testPaceThresholds() {
        func status(_ used: Double, _ t: Double) -> PaceStatus { FleetPacerEngine.computePace(usedPct: used, elapsedFraction: t).status }
        XCTAssertEqual(status(50, 0.5), .onTrack)
        XCTAssertEqual(status(64.9, 0.5), .onTrack)
        XCTAssertEqual(status(65, 0.5), .hot)
        XCTAssertEqual(status(80, 0.5), .critical)
        XCTAssertEqual(FleetPacerEngine.computePace(usedPct: 60, elapsedFraction: 0.5, threshold: 10).status, .hot)
        XCTAssertEqual(status(40, 0.5), .under)
        XCTAssertEqual(status(95, 1), .critical, "nearly used up is critical even at the end of the window")
        XCTAssertEqual(status(2, 0.01), .onTrack, "a little use right after a reset is not alarming")
        XCTAssertEqual(FleetPacerEngine.computePace(usedPct: 60, elapsedFraction: 0.5).projectedEndPct, 120)
        XCTAssertEqual(FleetPacerEngine.computePace(usedPct: 1, elapsedFraction: 0).projectedEndPct, 50, "projection is floored at 2% elapsed")
        XCTAssertTrue(FleetPacerEngine.computePace(usedPct: .nan, elapsedFraction: .infinity).projectedEndPct.isFinite)
    }

    func testWeeklyPacerFromResetTime() {
        let p = FleetPacerEngine.pacer(accountID: "a", displayName: "A", provider: "x", usedPct: 65, resetAt: now.addingTimeInterval(84 * 3600), now: now)
        XCTAssertEqual(p.hoursUntilReset, 84)
        XCTAssertEqual(p.expectedPct, 50); XCTAssertEqual(p.deltaPct, 15); XCTAssertEqual(p.status, .hot)
        let past = FleetPacerEngine.pacer(accountID: "a", displayName: "A", provider: "x", usedPct: 60, resetAt: now.addingTimeInterval(-60), now: now)
        XCTAssertEqual(past.hoursUntilReset, 0); XCTAssertEqual(past.deltaPct, 0, "the window has rolled over, so there is no pace to judge")
        let unknown = FleetPacerEngine.pacer(accountID: "a", displayName: "A", provider: "x", usedPct: 60, resetAt: nil, now: now)
        XCTAssertEqual(unknown.status, .onTrack); XCTAssertNil(unknown.hoursUntilReset)
        XCTAssertEqual(Set(demo.pacers.map(\.status)), [.under, .onTrack, .hot, .critical])
        XCTAssertTrue(demo.pacers.allSatisfy { $0.usageLink != nil })
    }

    // MARK: 3-4. Lanes: filter, groups, graph, clock

    func testLaneFilterAndGrouping() {
        let lanes = demo.lanes
        XCTAssertEqual(lanes.count, 5)
        XCTAssertEqual(FleetLaneFilter().apply(to: lanes), lanes)
        XCTAssertEqual(FleetLaneFilter(searchText: " OPUS swift ").apply(to: lanes).map(\.id), ["fm-lane3-ios-core"])
        XCTAssertEqual(FleetLaneFilter(statusFilter: .running).apply(to: lanes).count, 2)
        XCTAssertTrue(FleetLaneFilter(searchText: "opus", statusFilter: .paused).apply(to: lanes).isEmpty)
        XCTAssertEqual(FleetLaneFilter(groupBy: .machine).groups(for: lanes).map(\.title), ["rogster", "studio"])
        XCTAssertEqual(FleetLaneFilter(groupBy: .status).groups(for: lanes).map(\.title), ["Running", "Paused", "Blocked", "Completed"])
        XCTAssertEqual(FleetLaneFilter(groupBy: .repo).groups(for: lanes).flatMap(\.lanes).count, 5)
        XCTAssertTrue(FleetLaneFilter(searchText: "nothing").groups(for: lanes).isEmpty)
    }

    func testLaneGraph() {
        let g = FleetLaneGraph(lanes: demo.lanes)
        XCTAssertEqual(g.depth["fm-lane1-web-api"], 0)
        XCTAssertEqual(g.depth["fm-lane3-ios-core"], 1)
        XCTAssertEqual(g.depth["fm-lane4-ios-ui"], 2)
        XCTAssertEqual(g.edges.filter { $0.kind == .dependency }.count, 2)
        XCTAssertEqual(g.edges.filter { $0.kind == .parent }.count, 3)
        XCTAssertEqual(demo.lane("fm-lane4-ios-ui").map { FleetLaneGraph.unmetDependencies(of: $0, in: demo.lanes).map(\.id) }, ["fm-lane3-ios-core"])
        // Dangling, self and circular references neither crash nor hang.
        let odd = FleetLaneGraph(lanes: [lane("a", needs: ["b", "gone", "a"]), lane("b", needs: ["a"])])
        XCTAssertEqual(odd.edges.count, 2)
        XCTAssertLessThan(odd.depth.values.max() ?? 0, 2)
    }

    func testLaneClock() {
        XCTAssertEqual(lane("a").elapsed(at: now), 600)
        XCTAssertEqual(lane("a", .paused).elapsed(at: now.addingTimeInterval(999)), 500)
        XCTAssertEqual(CodingLane.clock(245), "4m 05s"); XCTAssertEqual(CodingLane.clock(7620), "2h 07m"); XCTAssertEqual(CodingLane.clock(97_200), "1d 03h")
    }

    // MARK: 5. Lane control

    func testAvailableActions() {
        XCTAssertEqual(LaneControlAction.available(for: lane("a")), [.pause, .restart])
        XCTAssertEqual(LaneControlAction.available(for: lane("a", .paused)), [.resume, .restart])
        XCTAssertEqual(demo.lanes.first { !$0.canControl }.map(LaneControlAction.available(for:)), [])
    }

    func testDemoControlUpdatesLaneAndFeed() async {
        let vm = await demoModel()
        let count = vm.snapshot.laneFeed.count
        let r = await vm.sendLaneControl(laneID: "fm-lane3-ios-core", action: .pause)
        XCTAssertEqual(r?.ok, true)
        XCTAssertEqual(vm.snapshot.lane("fm-lane3-ios-core")?.status, .paused)
        XCTAssertEqual(vm.snapshot.laneFeed.count, count + 1)
        XCTAssertEqual(vm.snapshot.laneFeed.first?.eventType, "control")
        await vm.refresh(baseURL: "", token: "", isDemo: true)
        XCTAssertEqual(vm.snapshot.lane("fm-lane3-ios-core")?.status, .paused, "demo changes survive a refresh")
    }

    func testControlThatNeverReachedTheRelayDoesNotChangeTheLane() async {
        let s = FakeFleetService(demo); s.forwarded = false
        let vm = await model(s)
        await vm.sendLaneControl(laneID: "fm-lane3-ios-core", action: .pause)
        XCTAssertEqual(vm.snapshot.lane("fm-lane3-ios-core")?.status, .running)
        XCTAssertEqual(vm.statusMessage?.contains("did not receive"), true)
        s.forwarded = true
        await vm.sendLaneControl(laneID: "fm-lane3-ios-core", action: .pause)
        XCTAssertEqual(vm.snapshot.lane("fm-lane3-ios-core")?.status, .paused)
    }

    func testRelayDryRunIsNotShownAsAChange() async throws {
        StubProtocol.handler = { r in
            r.url?.host == "alena.example"
                ? (503, Data(#"{"ok":false,"lane_id":"l1","action":"pause","forwarded_to_relay":false,"status":"unconfigured","message":""}"#.utf8))
                : (202, Data(#"{"accepted":true,"dryRun":true}"#.utf8))
        }
        let r = try await client(relay: true).control(laneID: "l1", action: .pause)
        XCTAssertEqual(StubProtocol.seen.count, 2)
        XCTAssertEqual(r.status, "dry_run"); XCTAssertFalse(r.changedLane)
        XCTAssertTrue(DemoFleetManager.control(lane: lane("a"), action: .pause).changedLane)
    }

    func testControlGuards() async {
        let vm = await demoModel()
        let locked = await vm.sendLaneControl(laneID: "fm-lane1-web-api", action: .restart)
        XCTAssertNil(locked)
        vm.snapshot.settings.controlsEnabled = false
        let off = await vm.sendLaneControl(laneID: "fm-lane3-ios-core", action: .pause)
        XCTAssertNil(off)
        XCTAssertEqual(vm.snapshot.lane("fm-lane3-ios-core")?.status, .running)
    }

    func testControlRequestAndRelayFallback() async throws {
        let reply = #"{"ok":true,"lane_id":"l1","action":"pause","forwarded_to_relay":%@,"status":"recorded","message":"","recorded_at":"2026-12-29T12:00:00Z"}"#
        StubProtocol.handler = { r in
            r.url?.host == "alena.example" ? (200, Data(String(format: reply, "false").utf8)) : (202, Data(#"{"accepted":true}"#.utf8))
        }
        let recorded = try await client().control(laneID: "l1", action: .pause, reason: "lunch")
        XCTAssertFalse(recorded.forwardedToRelay)
        let sent = try body(StubProtocol.seen.first)
        XCTAssertEqual(sent["lane_id"] as? String, "l1"); XCTAssertEqual(sent["action"] as? String, "pause"); XCTAssertEqual(sent["reason"] as? String, "lunch")

        StubProtocol.seen = []
        let relayed = try await client(relay: true).control(laneID: "l1", action: .pause)
        XCTAssertTrue(relayed.ok && relayed.forwardedToRelay)
        let direct = try XCTUnwrap(StubProtocol.seen.last)
        XCTAssertEqual(direct.url?.absoluteString, "https://live-minimap-ak.fly.dev/fleet/v1/control")
        XCTAssertEqual(direct.value(forHTTPHeaderField: "Authorization"), "Bearer relay-token")
        XCTAssertNil(direct.value(forHTTPHeaderField: "X-API-Key"), "the Alena key never goes to the relay")
        XCTAssertEqual(try body(direct)["laneId"] as? String, "l1")

        StubProtocol.handler = { _ in (200, Data(String(format: reply, "true").utf8)) }
        StubProtocol.seen = []
        _ = try await client(relay: true).control(laneID: "l1", action: .pause)
        XCTAssertEqual(StubProtocol.seen.count, 1, "already forwarded, so not sent twice")
    }

    func testRelayIsNotUsedToBypassARefusalOrRepeatARestart() async throws {
        StubProtocol.handler = { r in
            r.url?.host == "alena.example"
                ? (403, Data(#"{"ok":false,"lane_id":"l1","action":"pause","forwarded_to_relay":false,"status":"disabled","message":"Controls are off"}"#.utf8))
                : (202, Data(#"{"accepted":true}"#.utf8))
        }
        let refused = try await client(relay: true).control(laneID: "l1", action: .pause)
        XCTAssertFalse(refused.ok); XCTAssertEqual(refused.message, "Controls are off"); XCTAssertEqual(StubProtocol.seen.count, 1)

        func answer(_ status: String, forwarded: Bool = false) -> LaneControlResult {
            LaneControlResult(ok: false, laneID: "l1", action: .restart, forwardedToRelay: forwarded, status: status, message: "")
        }
        XCTAssertTrue(FleetManagerClient.mayUseRelay(after: answer("unconfigured"), action: .restart), "the server has no relay token")
        XCTAssertTrue(FleetManagerClient.mayUseRelay(after: answer("unreachable"), action: .pause))
        XCTAssertFalse(FleetManagerClient.mayUseRelay(after: answer("unreachable"), action: .restart), "it may already have restarted")
        XCTAssertFalse(FleetManagerClient.mayUseRelay(after: answer("rejected", forwarded: true), action: .pause))

        XCTAssertTrue(FleetManagerClient.mayUseRelay(after: .http(404), action: .restart))
        XCTAssertTrue(FleetManagerClient.mayUseRelay(after: .http(502), action: .pause))
        XCTAssertFalse(FleetManagerClient.mayUseRelay(after: .http(502), action: .restart))
        XCTAssertFalse(FleetManagerClient.mayUseRelay(after: .transport("timeout"), action: .restart))
        XCTAssertFalse(FleetManagerClient.mayUseRelay(after: .unauthorized, action: .pause))
    }

    func testRelayConfiguration() throws {
        for u in ["https://r.example", "https://r.example/fleet", "https://r.example/fleet/v1/status", "https://r.example/fleet/v1/control/"] {
            XCTAssertEqual(try FleetRelayConfiguration(url: u, token: "t").controlURL.absoluteString, "https://r.example/fleet/v1/control", u)
        }
        XCTAssertThrowsError(try FleetRelayConfiguration(url: "http://r.example", token: "t"))
        XCTAssertThrowsError(try FleetRelayConfiguration(token: "  "))
    }

    // MARK: 6. Services and routines

    func testServicesAndRoutines() {
        let s = demo.services
        XCTAssertEqual(Set(s.map(\.kind)), ["service", "routine"])
        XCTAssertTrue(s.filter(\.isRoutine).allSatisfy { ($0.nextRunAt ?? .distantPast) > now && ($0.lastRunAt ?? .distantFuture) < now })
        XCTAssertEqual(s.first { $0.machine == "proled" }?.status, "standby")
    }

    // MARK: 7. Topology

    func testTopology() throws {
        let t = demo.topology
        XCTAssertEqual(t.node("studio")?.role, "leader")
        let proled = try XCTUnwrap(t.node("proled")), rogster = try XCTUnwrap(t.node("rogster"))
        XCTAssertTrue(proled.isOptionalStandby); XCTAssertFalse(proled.needsAttention)
        XCTAssertTrue(rogster.isGaming); XCTAssertEqual(rogster.badges, ["AI", "Gaming"])
        let tb5 = try XCTUnwrap(t.links.first { $0.kind == "tb5_rdma" })
        XCTAssertEqual(tb5.bandwidthGbps, 80); XCTAssertEqual([tb5.fromID, tb5.toID], ["studio", "proled"])
        for l in t.links { XCTAssertNotNil(t.node(l.fromID)); XCTAssertNotNil(t.node(l.toID)) }
        XCTAssertTrue(t.nodes.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        XCTAssertFalse(TopologyNode(id: "proled", label: "", role: "down", status: "offline", host: "", x: 0, y: 0).needsAttention)
        XCTAssertTrue(TopologyNode(id: "studio", label: "", role: "down", status: "offline", host: "", x: 0, y: 0).needsAttention)
    }

    // MARK: 8. Models

    func testModels() {
        XCTAssertEqual(Set(demo.models.map(\.location)), ["local", "cloud"])
        XCTAssertEqual(Set(demo.models.map(\.status)), ["loaded", "unloaded", "available", "rate_limited"])
        XCTAssertTrue(demo.models.filter(\.isLocal).allSatisfy { $0.vramGB != nil && $0.quantization != nil })
    }

    // MARK: 9. Alerts

    func testAcknowledgeAndOneHourSnooze() async {
        let vm = await demoModel()
        let key = "pace:codex_plus"
        XCTAssertEqual(vm.activeAlerts.map(\.key), [key, "lane:fm-lane4-ios-ui"], "worst first, PROLED muted, snoozed and acknowledged hidden")
        await vm.triageAlert(key: key, action: .snooze1h)
        let a = vm.snapshot.alerts.first { $0.key == key }
        XCTAssertEqual(a?.snoozedUntil, now.addingTimeInterval(3600))
        XCTAssertEqual(a?.effectiveState(at: now.addingTimeInterval(3599)), .snoozed)
        XCTAssertEqual(a?.effectiveState(at: now.addingTimeInterval(3600)), .active, "a finished snooze is active again")
        await vm.triageAlert(key: key, action: "unsnooze")
        XCTAssertEqual(vm.activeAlerts.first?.key, key)
        await vm.triageAlert(key: key, action: "snooze")
        XCTAssertEqual(vm.snapshot.alerts.first { $0.key == key }?.snoozedUntil, now.addingTimeInterval(3600))
        await vm.triageAlert(key: key, action: "acknowledge")
        XCTAssertFalse(vm.activeAlerts.contains { $0.key == key })
        let bad = await vm.triageAlert(key: key, action: "explode"), gone = await vm.triageAlert(key: "gone", action: .acknowledge)
        XCTAssertFalse(bad || gone)
        vm.snapshot.settings.muteOptionalStandby = false
        XCTAssertTrue(vm.activeAlerts.contains { $0.source == "proled" })
    }

    func testAlertRequest() async throws {
        StubProtocol.handler = { _ in (200, Data(#"{"ok":true,"key":"k","state":"snoozed","snoozed_until":"2026-12-29T13:00:00.000Z"}"#.utf8)) }
        let r = try await client().triageAlert(key: "k", action: .snooze1h)
        XCTAssertEqual(r.state, .snoozed); XCTAssertNotNil(r.snoozedUntil)
        XCTAssertEqual(try body(StubProtocol.seen.first)["action"] as? String, "snooze_1h")
    }

    // MARK: 10. Settings and Desk Mode

    func testSettingsRequestAndValidation() async throws {
        StubProtocol.handler = { r in
            let sent = (try? JSONSerialization.jsonObject(with: r.httpBody ?? Data())) ?? [:]
            return (200, (try? JSONSerialization.data(withJSONObject: ["ok": true, "settings": sent])) ?? Data())
        }
        let mine = FleetManagerSettings(controlsEnabled: true, laneFeedPollSec: 45, accountTapAction: .preferApp, lowCreditThresholdUSD: 12)
        let saved = try await client().saveSettings(mine)
        XCTAssertEqual(saved, mine)
        let sent = try body(StubProtocol.seen.first)
        XCTAssertEqual(StubProtocol.seen.first?.httpMethod, "PUT")
        XCTAssertNil(sent["relay_token_set"])
        XCTAssertEqual((sent["alert_prefs"] as? [String: Any])?["low_credit_threshold_usd"] as? Double, 12)

        StubProtocol.handler = { _ in (400, Data(#"{"error":"invalid relay_url"}"#.utf8)) }
        do { _ = try await client().saveSettings(mine); XCTFail("expected an error") }
        catch { XCTAssertEqual((error as? LocalizedError)?.errorDescription, "invalid relay_url") }

        let vm = await demoModel()
        let insecure = await vm.saveSettings(FleetManagerSettings(relayURL: "http://relay.example"))
        XCTAssertFalse(insecure)
        let ok = await vm.saveSettings(FleetManagerSettings(laneFeedPollSec: 0, deskDimStartHour: 40, lowCreditThresholdUSD: .nan))
        XCTAssertTrue(ok)
        XCTAssertEqual(vm.snapshot.settings.laneFeedPollSec, 5)
        XCTAssertEqual(vm.snapshot.settings.deskDimStartHour, 23)
        XCTAssertEqual(vm.snapshot.settings.lowCreditThresholdUSD, 5)
    }

    func testDeskDimmingAndBurnIn() {
        func dim(_ h: Int, _ s: Int = 22, _ e: Int = 6, on: Bool = true) -> Double { FleetDeskEngine.dimmingOpacity(hour: h, startHour: s, endHour: e, enabled: on) }
        for h in [22, 23, 0, 5] { XCTAssertGreaterThan(dim(h), 0, "\(h)") }
        for h in [6, 12, 21] { XCTAssertEqual(dim(h), 0, "\(h)") }
        XCTAssertGreaterThan(dim(2, 1, 5), 0); XCTAssertEqual(dim(5, 1, 5), 0)
        XCTAssertEqual(dim(23, on: false), 0); XCTAssertEqual(dim(8, 8, 8), 0)

        let cycle = (0..<9).map(FleetDeskEngine.burnInOffset(tick:))
        XCTAssertEqual(Set(cycle.map { "\($0.dx),\($0.dy)" }).count, 9)
        XCTAssertEqual(cycle.reduce(0) { $0 + $1.dx }, 0); XCTAssertEqual(cycle.reduce(0) { $0 + $1.dy }, 0)
        XCTAssertTrue(cycle.allSatisfy { abs($0.dx) <= 2 && abs($0.dy) <= 2 })
        XCTAssertEqual(FleetDeskEngine.burnInOffset(tick: 9).dx, cycle[0].dx)
        XCTAssertEqual(FleetDeskEngine.burnInOffset(tick: -1).dx, cycle[8].dx)
        XCTAssertEqual(FleetDeskEngine.burnInOffset(tick: .min).dx.magnitude <= 2, true)
    }

    // MARK: 11. Reviews

    func testReviewPacketRoundTrip() throws {
        let s = try XCTUnwrap(demo.reviews.first), image = Data([1, 2, 3])
        let p = try FleetReviewCodec.decodePacket(FleetReviewCodec.encode(s, imageA: image))
        XCTAssertEqual(p.session, s); XCTAssertEqual(p.imageA, image); XCTAssertNil(p.imageB)
        XCTAssertEqual(demo.reviews.count, 2)
        // The Review screen shares the bare session.
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        XCTAssertEqual(try FleetReviewCodec.decode(e.encode(s)), s)
    }

    func testReviewPacketRejectsBadInput() throws {
        func error(_ d: Data) -> FleetReviewCodecError? {
            do { _ = try FleetReviewCodec.decode(d); return nil } catch { return error as? FleetReviewCodecError }
        }
        XCTAssertEqual(error(Data("nope".utf8)), .notAReview)
        XCTAssertEqual(error(Data(#"{"kind":"other","version":1}"#.utf8)), .notAReview)
        XCTAssertEqual(error(Data(#"{"kind":"alena.fleet.review","version":9}"#.utf8)), .unsupportedVersion(9))
        XCTAssertEqual(error(Data(#"{"kind":"alena.fleet.review","version":1}"#.utf8)), .invalidContent)
        let outside = ReviewStroke(tool: "pen", colorHex: "#fff", lineWidth: 2, points: [.init(x: 4, y: 0)])
        XCTAssertThrowsError(try FleetReviewCodec.encode(FleetReviewSession(title: "x", strokes: [outside])))
        XCTAssertThrowsError(try FleetReviewCodec.encode(FleetReviewSession(title: "x", status: "maybe")))
    }

    func testDeepLinks() async throws {
        func parse(_ s: String) -> FleetDeepLink? { URL(string: s).flatMap(FleetDeepLink.init(url:)) }
        XCTAssertEqual(parse("alena://fleet"), .section(.overview))
        XCTAssertEqual(parse("ALENA://Fleet/ai-fleet"), .section(.aiFleet))
        XCTAssertEqual(parse("alena://fleet/lanes?id=l1"), .lane(id: "l1"))
        XCTAssertEqual(parse("alena://fleet/lanes/l1"), .lane(id: "l1"))
        XCTAssertEqual(parse("alena://fleet/desk"), .desk)
        for bad in ["https://fleet/lanes", "alena://market/lanes", "alena://fleet/bogus", "alena://fleet/a/b/c", "alena://fleet/review?id=", "alena://fleet/review?id=%0A"] {
            XCTAssertNil(parse(bad), bad)
        }
        for s in FleetSection.allCases { XCTAssertEqual(FleetDeepLink.section(s).url.flatMap(FleetDeepLink.init(url:)), .section(s)) }
        let odd = "a b&c=d/é"
        XCTAssertEqual(FleetReviewCodec.deepLink(reviewID: odd).flatMap(FleetReviewCodec.reviewID(from:)), odd)

        let vm = await demoModel()
        XCTAssertTrue(vm.handleDeepLink(try XCTUnwrap(URL(string: "alena://fleet/review?id=demo-review-desk"))))
        XCTAssertEqual(vm.selectedSection, .review); XCTAssertEqual(vm.selectedReview?.title, "Desk Mode at night")
        XCTAssertFalse(vm.handleDeepLink(try XCTUnwrap(URL(string: "alena://fleet/bogus"))))
        XCTAssertEqual(vm.selectedSection, .review, "an unknown link leaves the screen alone")
    }

    func testReviewSaveKeepsEditsWhenOffline() async throws {
        let s = FakeFleetService(demo); s.reviewError = MissionControlError.http(503)
        let vm = await model(s)
        let review = FleetReviewSession(id: "r1", title: "Mine", notes: "keep me")
        let failed = await vm.saveReview(review)
        XCTAssertFalse(failed); XCTAssertEqual(vm.unsavedReviewIDs, ["r1"])
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertEqual(vm.snapshot.reviews.first?.notes, "keep me", "a refresh must not drop unsaved work")
        s.reviewError = nil
        let saved = await vm.saveReview(review)
        XCTAssertTrue(saved); XCTAssertTrue(vm.unsavedReviewIDs.isEmpty)
    }

    func testImportKeepsNewerLocalCopy() async throws {
        let vm = await demoModel()
        var r = try XCTUnwrap(vm.snapshot.reviews.first)
        r.notes = "older"; r.updatedAt = r.updatedAt.addingTimeInterval(-60)
        XCTAssertTrue(vm.importReview(try FleetReviewCodec.encode(r)))
        XCTAssertNotEqual(vm.selectedReview?.notes, "older")
        r.notes = "newer"; r.updatedAt = now
        XCTAssertTrue(vm.importReview(try FleetReviewCodec.encode(r)))
        XCTAssertEqual(vm.selectedReview?.notes, "newer")
        XCTAssertFalse(vm.importReview(Data()))
    }

    func testReviewRequestAndServerShape() async throws {
        StubProtocol.handler = { r in
            r.httpMethod == "GET"
                ? (200, Data(##"{"reviews":[{"id":"r","title":"T","notes":"","status":"open","image_a":null,"annotations":[{"web":"shape"},{"id":"s","tool":"pen","color_hex":"#fff","line_width":2,"points":[{"x":0.1,"y":0.2}]}],"updated_at":"2026-12-29T12:00:00Z"}]}"##.utf8))
                : (200, Data(#"{"ok":true,"review":{"id":"r","title":"T","notes":"n","status":"open","annotations":[],"updated_at":"2026-12-29T12:00:00Z"}}"#.utf8))
        }
        let list = try await client().reviews()
        XCTAssertEqual(list.first?.strokes.map(\.id), ["s"], "another client's annotation shape doesn't hide the review")
        let mine = FleetReviewSession(id: "r", title: "T", notes: "n", imageALabel: "Old", strokes: list[0].strokes, diffMode: .slider)
        let saved = try await client().saveReview(mine)
        XCTAssertEqual(saved.imageALabel, "Old"); XCTAssertEqual(saved.diffMode, .slider); XCTAssertEqual(saved.strokes, mine.strokes)
        XCTAssertEqual((try body(StubProtocol.seen.last)["annotations"] as? [Any])?.count, 1)
    }

    // MARK: Handoff

    func testHandoffPayload() async throws {
        let s = try XCTUnwrap(demo.reviews.first), small = try FleetReviewCodec.encode(s)
        let inline = try XCTUnwrap(ReviewHandoffPayload(userInfo: ReviewHandoffPayload(session: s, packet: small, offer: ReviewPeerOffer()).userInfo))
        XCTAssertEqual(inline.packet, small); XCTAssertNil(inline.offer, "no key is shared when none is needed")
        let m = ReviewHandoffManager()
        let received = try await m.receive(inline)
        XCTAssertEqual(try FleetReviewCodec.decode(received), s); XCTAssertEqual(m.state, .received)

        let offer = ReviewPeerOffer()
        XCTAssertEqual(offer.key.count, 32); XCTAssertNotEqual(offer.key, ReviewPeerOffer().key)
        let large = ReviewHandoffPayload(session: s, packet: Data(count: 5000), offer: offer)
        XCTAssertNil(large.packet); XCTAssertEqual(ReviewHandoffPayload(userInfo: large.userInfo)?.offer, offer)
        XCTAssertNil(ReviewHandoffPayload(userInfo: ["title": "no id"]))
        XCTAssertNil(ReviewPeerOffer(id: offer.id, key: Data(count: 8)))

        let swapped = try XCTUnwrap(ReviewHandoffPayload(userInfo: ["review_id": "someone-else", "packet": small]))
        do { _ = try await m.receive(swapped); XCTFail("accepted a different review") } catch {}
        guard case .failed = m.state else { return XCTFail("\(m.state)") }
        XCTAssertEqual(ReviewHandoffManager.activityType, "com.asifalfheim.tensorfold.fleet.review")
        XCTAssertEqual(ReviewPeerOffer.serviceType, "_pf-review._tcp")
    }

    func testFrameLengthLimits() {
        XCTAssertEqual(ReviewFrame.length(ReviewFrame.header(for: 70_000)), 70_000)
        XCTAssertNil(ReviewFrame.length(Data([0xff, 0xff, 0xff, 0xff]))); XCTAssertNil(ReviewFrame.length(Data([0, 0, 0, 1]))); XCTAssertNil(ReviewFrame.length(Data()))
    }

    func testExportedFileOpens() throws {
        let s = FleetReviewSession(title: "../a/b", updatedAt: now)
        let url = try ReviewHandoffManager().exportFile(s)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "pfreview")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, FileManager.default.temporaryDirectory.standardizedFileURL.path)
        XCTAssertEqual(try FleetReviewCodec.decode(Data(contentsOf: url)), s)
    }

    // MARK: Wire format

    func testServerContractDecodes() throws {
        let json = #"""
        {"generated_at":"2026-12-29T12:00:00.000Z","relay_configured":true,"relay_url":"https://r","relay_status":"connected","overview":{"active_lanes":1},
         "burn":{"period_days":7,"daily":[{"date":"2026-12-29","cost_usd":"4.50","units":12,"by_account":{"claude":4.5}}],
          "pacers":[{"account_id":"claude","display_name":"Claude","provider":"anthropic","used_pct":70,"expected_pct":50,"delta_pct":20,"status":"on_track","reset_at":null,"hours_until_reset":null,"projected_end_pct":140,"usage_url":null}]},
         "lanes":[{"id":"l","name":"L","engine":"e","model":"m","repo":"r","branch":"b","machine":"studio","status":"running","task":"t","started_at":"2026-12-29T11:00:00Z","updated_at":"2026-12-29T12:00:00Z","elapsed_sec":3600,"progress_pct":50,"parent_id":null,"depends_on":["k"],"tokens_used":9,"cost_usd":1.5,"can_control":true}],
         "lane_feed":[{"id":"f","lane_id":"l","lane_name":"L","event_type":"started","message":"m","timestamp":"2026-12-29T11:00:00Z","machine":"studio"}],
         "services":[],"topology":{"nodes":[{"id":"studio","label":"S","role":"leader","status":"online","ip_or_host":"studio.local","badges":[],"cpu_pct":1,"ram_pct":null,"gpu_pct":null,"x":0.5,"y":0.5}],
          "links":[{"id":"k","from":"studio","to":"proled","label":"TB5","kind":"tb5_rdma","status":"active","bandwidth_gbps":80,"latency_ms":null}]},
         "models":[],"alerts":[],"settings":{"relay_url":"https://r","controls_enabled":true,"alert_prefs":{"mute_optional_standby":false,"snooze_default_minutes":30}}}
        """#
        let s = try MissionControlCoding.decoder().decode(FleetManagerSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(s.burnHistory.first?.costUSD, 4.5); XCTAssertEqual(s.pacers.first?.status, .onTrack)
        XCTAssertEqual(s.lanes.first?.dependsOn, ["k"]); XCTAssertEqual(s.topology.nodes.first?.host, "studio.local")
        XCTAssertEqual(s.topology.links.first?.toID, "proled"); XCTAssertFalse(s.settings.muteOptionalStandby)
        XCTAssertEqual(s.settings.snoozeDefaultMinutes, 30); XCTAssertTrue(s.reviews.isEmpty)
        let broken = json.replacingOccurrences(of: #""status":"running""#, with: #""status":"mystery""#)
        XCTAssertThrowsError(try MissionControlCoding.decoder().decode(FleetManagerSnapshot.self, from: Data(broken.utf8)))
    }

    func testSnapshotRoundTripAndDeterminism() throws {
        XCTAssertEqual(demo, DemoFleetManager.snapshot(now: now))
        let data = try MissionControlCoding.encoder().encode(demo)
        XCTAssertEqual(try MissionControlCoding.decoder().decode(FleetManagerSnapshot.self, from: data), demo)
    }

    func testClientErrorsAndRetry() async throws {
        StubProtocol.handler = { _ in (401, Data()) }
        do { _ = try await client().status(); XCTFail("expected an error") } catch { XCTAssertEqual(error as? MissionControlError, .unauthorized) }
        XCTAssertEqual(StubProtocol.seen.count, 1)
        StubProtocol.seen = []
        StubProtocol.handler = { _ in StubProtocol.seen.count == 1 ? (503, Data()) : (200, Data(#"{"lanes":[],"generated_at":"2026-12-29T12:00:00Z"}"#.utf8)) }
        let lanes = try await client().lanes()
        XCTAssertTrue(lanes.isEmpty); XCTAssertEqual(StubProtocol.seen.count, 2)
        XCTAssertEqual(StubProtocol.seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer alena-key")
    }

    // MARK: View model state

    func testDemoRowsNeverPassForLiveData() async {
        let s = FakeFleetService(demo); s.statusError = MissionControlError.http(500)
        let when = now
        let vm = FleetManagerViewModel(clock: { when }, makeClient: { _, _ in s })
        await vm.refresh(baseURL: "", token: "", isDemo: true)
        XCTAssertFalse(vm.snapshot.lanes.isEmpty)
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertTrue(vm.snapshot.lanes.isEmpty); XCTAssertNotNil(vm.statusMessage); XCTAssertFalse(vm.isLoading)
    }

    func testFirstLiveRefreshRejectsSeedEvenWhenClientCreationFails() async {
        let vm = FleetManagerViewModel(snapshot: demo)
        vm.selectedSection = .overview
        await vm.refresh(baseURL: "https://alena.example", token: "", isDemo: false)
        XCTAssertEqual(vm.snapshot, .empty)
        XCTAssertEqual(vm.statusMessage, MissionControlError.missingAPIKey.errorDescription)
        XCTAssertEqual(vm.selectedSection, .overview)
    }

    func testDuplicateGraphIDsKeepLastValidSnapshot() async {
        let service = FakeFleetService(demo)
        let vm = await model(service)
        let good = vm.snapshot
        service.snap.topology = FleetTopology(nodes: demo.topology.nodes + [demo.topology.nodes[0]])
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertEqual(vm.snapshot, good)
        XCTAssertNotNil(vm.statusMessage)
        service.snap = demo
        service.snap.lanes.append(demo.lanes[0])
        await vm.refreshLaneFeed()
        XCTAssertEqual(vm.snapshot, good)
        XCTAssertTrue(vm.statusMessage?.contains("Duplicate") == true)
        vm.invalidateIdentity()
        XCTAssertEqual(vm.snapshot, .empty)
    }

    func testFailedRefreshKeepsLastData() async {
        let s = FakeFleetService(demo); s.stored = demo.reviews
        let vm = await model(s)
        s.stored = nil
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertEqual(vm.snapshot.reviews.count, 2, "a reviews outage keeps the last list")
        s.statusError = MissionControlError.http(500)
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertEqual(vm.snapshot.lanes.count, 5); XCTAssertNotNil(vm.statusMessage)
    }

    func testRefreshInFlightDoesNotUndoATriage() async {
        let s = FakeFleetService(demo)
        let vm = await model(s)
        s.duringStatus = { await vm.triageAlert(key: "pace:codex_plus", action: .acknowledge) }
        await vm.refresh(baseURL: "https://alena.example", token: "k", isDemo: false)
        XCTAssertEqual(vm.snapshot.alerts.first { $0.key == "pace:codex_plus" }?.state, .acknowledged)
        XCTAssertFalse(vm.isLoading)
    }

    func testDuoPostureChangesKeepThePlace() async {
        let vm = await demoModel(), layout = LayoutCoordinator()
        vm.selectedSection = .lanes; vm.selectedLaneID = "fm-lane3-ios-core"; vm.selectedReviewID = "demo-review-desk"
        vm.laneFilter = FleetLaneFilter(searchText: "ios", groupBy: .machine); vm.showDeskMode = true
        let sizes = [CGSize(width: 380, height: 800), CGSize(width: 740, height: 1000), CGSize(width: 1000, height: 740), CGSize(width: 1000, height: 400)]
        var seen: [DuoPosture] = []
        for size in sizes {
            layout.update(size: size); seen.append(layout.posture)
            await vm.refresh(baseURL: "", token: "", isDemo: true)
            XCTAssertEqual(vm.selectedSection, .lanes); XCTAssertEqual(vm.selectedLane?.id, "fm-lane3-ios-core")
            XCTAssertEqual(vm.selectedReview?.id, "demo-review-desk"); XCTAssertTrue(vm.showDeskMode)
            XCTAssertEqual(vm.visibleLanes.count, 2); XCTAssertEqual(vm.laneGroups.count, 2)
        }
        XCTAssertEqual(seen, [.compact, .portrait, .landscape, .tabletop])
    }

    func testSectionsHaveTitlesAndIcons() {
        XCTAssertEqual(FleetSection.allCases.count, 10)
        XCTAssertEqual(Set(FleetSection.allCases.map(\.title)).count, 10)
        XCTAssertEqual(Set(FleetSection.allCases.map(\.systemImage)).count, 10)
    }
}
