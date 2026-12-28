import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import MissionControl

/// Fails every request with a URLError, like a phone with no network.
final class OfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [OfflineProtocol.self]
        return URLSession(configuration: c)
    }
}

final class LiveAPIDecodingAuditTests: XCTestCase {
    func list<T: Decodable>(_ json: String, _ keys: [String], as: T.Type = T.self) throws -> [T] {
        try MissionControlClient.decodeList(Data(json.utf8), keys: keys)
    }

    func testMalformedNumbersFallBackInsteadOfCrashing() throws {
        let rows = try list(#"{"snapshots":[{"symbol":"SPY","price":"612.5","vwap":"abc","rvol":"","atr":"  3.25 ","ema9":true}]}"#,
                            ["snapshots"], as: MarketIndicators.self)
        XCTAssertEqual(rows[0].price, 612.5)
        XCTAssertEqual(rows[0].vwap, 612.5, "unparsable vwap falls back to price")
        XCTAssertEqual(rows[0].rvol, 0)
        XCTAssertEqual(rows[0].atr, 3.25)
    }

    func testMalformedRequiredPriceThrowsDecodingError() {
        XCTAssertThrowsError(try list(#"{"snapshots":[{"symbol":"SPY","price":"n/a"}]}"#, ["snapshots"], as: MarketIndicators.self)) {
            guard case .decoding = $0 as? MissionControlError else { return XCTFail("\($0)") }
        }
    }

    func testSnakeCaseAndNullableHeartbeatFields() throws {
        let b = try list(#"[{"machine_id":"PROLED","last_seen":"2026-12-28T15:00:00Z","cpu_pct":null,"ram_pct":"12.5","temp_c":null,"gaming_mode":"t"}]"#,
                         ["machines"], as: MachineHeartbeat.self)
        XCTAssertEqual(b[0].id, .proled)
        XCTAssertEqual(b[0].cpuPercent, 0)
        XCTAssertEqual(b[0].ramPercent, 12.5)
        XCTAssertTrue(b[0].gamingMode)
    }

    func testUnknownMachineIsRejected() {
        XCTAssertThrowsError(try list(#"[{"machine_id":"toaster","last_seen":"2026-12-28T15:00:00Z"}]"#, ["machines"], as: MachineHeartbeat.self))
    }

    func testEmptyCollectionsEverywhere() throws {
        XCTAssertTrue(try list("[]", ["machines"], as: MachineHeartbeat.self).isEmpty)
        XCTAssertTrue(try list(#"{"machines":[]}"#, ["machines"], as: MachineHeartbeat.self).isEmpty)
        XCTAssertTrue(try list(#"{"leaderboard":[]}"#, ["leaderboard"], as: ShadowStrategy.self).isEmpty)
    }

    func testISO8601FractionalAndPlainDates() throws {
        let dec = MissionControlCoding.decoder()
        struct W: Decodable { let d: Date }
        let plain = try dec.decode(W.self, from: Data(#"{"d":"2027-01-15T08:00:00Z"}"#.utf8)).d
        let frac = try dec.decode(W.self, from: Data(#"{"d":"2027-01-15T08:00:00.500Z"}"#.utf8)).d
        XCTAssertEqual(frac.timeIntervalSince(plain), 0.5, accuracy: 0.001)
        let secs = try dec.decode(W.self, from: Data(#"{"d":1800000000}"#.utf8)).d
        let millis = try dec.decode(W.self, from: Data(#"{"d":1800000000000}"#.utf8)).d
        XCTAssertEqual(secs, t0); XCTAssertEqual(millis, t0)
        XCTAssertThrowsError(try dec.decode(W.self, from: Data(#"{"d":"yesterday"}"#.utf8)))
        XCTAssertEqual(MissionControlCoding.iso(t0), "2027-01-15T08:00:00Z")
    }

    func testPostgresTextTimestamps() {
        XCTAssertNotNil(FlexDate.parsePostgres("2026-12-25 23:56:49.9+00"))
        XCTAssertNotNil(FlexDate.parsePostgres("2026-12-25 23:56:49"))
        XCTAssertEqual(FlexDate.parsePostgres("2026-12-25 18:56:49-05"), FlexDate.parsePostgres("2026-12-25T23:56:49Z"))
        XCTAssertNil(FlexDate.parsePostgres("garbage"))
    }

    func testRegimeParsing() {
        XCTAssertEqual(MarketRegime.parse("trend-up"), .trendUp)
        XCTAssertEqual(MarketRegime.parse("BEAR"), .trendDown)
        XCTAssertEqual(MarketRegime.parse("high"), .volatile)
        XCTAssertEqual(MarketRegime.parse(nil), .range)
        XCTAssertEqual(MarketRegime.parse("warming"), .range)
    }
}

final class ClientAuditTests: XCTestCase {
    override func setUp() { StubProtocol.seen = []; StubProtocol.handler = nil }

    func testPublicHTTPSURLsAccepted() throws {
        for e in ["https://alena.vercel.app", "  https://alena.vercel.app/  ", "HTTPS://Alena.Example.com:8443/api-root"] {
            XCTAssertNoThrow(try MissionControlClient(endpoint: e, apiKey: "k"), e)
        }
        let c = try MissionControlClient(endpoint: "https://alena.vercel.app", apiKey: "k")
        XCTAssertEqual(c.request(path: "/api/market").url?.absoluteString, "https://alena.vercel.app/api/market")
    }

    func testNonHTTPSAndHostlessRejected() {
        for e in ["http://100.64.0.1:3000", "ws://alena.example.com", "ftp://x.com"] {
            XCTAssertThrowsError(try MissionControlClient(endpoint: e, apiKey: "k")) { XCTAssertEqual($0 as? MissionControlError, .insecureEndpoint, e) }
        }
        for e in ["", "https://", "alena.example.com"] {
            XCTAssertThrowsError(try MissionControlClient(endpoint: e, apiKey: "k"), e)
        }
    }

    func testAuthHeadersAndMethodHeaders() throws {
        let c = try MissionControlClient(endpoint: "https://a.example.com", apiKey: "\n tok-123 \t")
        let g = c.request(path: "/api/heartbeat")
        XCTAssertEqual(g.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
        XCTAssertEqual(g.value(forHTTPHeaderField: "X-API-Key"), "tok-123")
        XCTAssertEqual(g.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(g.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertEqual(g.httpMethod, "GET")
        let p = c.request(path: "/api/alerts/test", method: "POST")
        XCTAssertEqual(p.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testHTTP401403And500() async throws {
        let c = try MissionControlClient(endpoint: "https://a.example.com", apiKey: "k", session: StubProtocol.session())
        for (code, want) in [(401, MissionControlError.unauthorized), (403, .unauthorized), (500, .http(500))] {
            StubProtocol.handler = { _ in (code, Data()) }
            do { _ = try await c.heartbeats(); XCTFail("\(code)") } catch { XCTAssertEqual(error as? MissionControlError, want) }
        }
    }

    func testOfflineMapsToTransportError() async throws {
        let c = try MissionControlClient(endpoint: "https://a.example.com", apiKey: "k", session: OfflineProtocol.session())
        do { _ = try await c.positions(); XCTFail() } catch {
            guard case .transport = error as? MissionControlError else { return XCTFail("\(error)") }
        }
    }

    func testErrorDescriptionsAreHuman() {
        let all: [MissionControlError] = [.invalidEndpoint, .insecureEndpoint, .missingAPIKey, .unauthorized, .http(500), .decoding("x"), .transport("offline")]
        for e in all { XCTAssertFalse((e.errorDescription ?? "").isEmpty) }
        XCTAssertTrue(MissionControlError.insecureEndpoint.errorDescription!.contains("https"))
    }
}

final class DuoLayoutAuditTests: XCTestCase {
    func testExactIPhoneDuoDimensions() {
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 466, height: 678)), .compact)   // folded
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 678, height: 466)), .landscape) // folded, rotated: 466 > 440
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 669, height: 951)), .portrait)  // unfolded
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 951, height: 669)), .landscape) // unfolded, rotated
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 951, height: 669), halfFolded: true), .tabletop)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 951, height: 440)), .tabletop)  // upper half above hinge
    }

    func testProMaxDimensions() {
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 440, height: 956)), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 430, height: 932)), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 956, height: 440)), .tabletop) // wide & short
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 932, height: 430)), .tabletop)
    }

    func testBoundariesAndHalfFoldDoesNotBeatCompact() {
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 499.9, height: 900)), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 500, height: 900)), .portrait)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 466, height: 678), halfFolded: true), .compact)
        XCTAssertEqual(DuoPosture.resolve(size: CGSize(width: 600, height: 600)), .portrait)
    }

    func testAllPosturesHaveTraits() {
        XCTAssertEqual(DuoPosture.allCases.map(\.columns), [1, 2, 3, 2])
        XCTAssertEqual(DuoPosture.allCases.filter(\.usesSideRail), [.landscape])
        XCTAssertEqual(DuoPosture.allCases.filter(\.controlsInLowerHalf), [.tabletop])
    }

    @MainActor func testFullDuoCyclePreservesPlace() {
        let lc = LayoutCoordinator()
        lc.nav = NavigationState(tab: .shadow, symbol: "QQQ")
        lc.setScrollAnchor("leaderboard", for: .shadow)
        let seq: [(CGSize, Bool, DuoPosture)] = [
            (CGSize(width: 466, height: 678), false, .compact), (CGSize(width: 669, height: 951), false, .portrait),
            (CGSize(width: 951, height: 669), false, .landscape), (CGSize(width: 951, height: 669), true, .tabletop),
            (CGSize(width: 466, height: 678), false, .compact)]
        for (s, h, p) in seq { lc.update(size: s, halfFolded: h); XCTAssertEqual(lc.posture, p) }
        XCTAssertEqual(lc.postureChanges, 5)
        XCTAssertEqual(lc.nav.tab, .focus); XCTAssertEqual(lc.nav.focusPane, .shadow); XCTAssertEqual(lc.nav.symbol, "QQQ")
        XCTAssertEqual(lc.scrollAnchor(for: .shadow), "leaderboard")
    }

    func testTabsTitlesAndIcons() {
        XCTAssertEqual(MissionControlTab.primary.map(\.title), ["Portfolio", "Watchlist", "Market", "Focus", "Fleet"])
        XCTAssertTrue(MissionControlTab.allCases.allSatisfy { !$0.systemImage.isEmpty && $0.id == $0.rawValue })
    }
}

final class SanityAuditTests: XCTestCase {
    func testFailoverStrictOrderStudioRogsterProled() {
        XCTAssertEqual(MachineID.allCases.sorted(), [.studio, .rogster, .proled])
        XCTAssertEqual(FailoverResolver.resolve([hb(.proled), hb(.rogster), hb(.studio)], now: t0).leader, .studio)
        XCTAssertEqual(FailoverResolver.resolve([hb(.proled), hb(.rogster)], now: t0).leader, .rogster)
        XCTAssertEqual(FailoverResolver.resolve([hb(.proled)], now: t0).leader, .proled)
        XCTAssertNil(FailoverResolver.resolve([], now: t0).leader)
        let s = FailoverResolver.resolve([hb(.studio, age: 46), hb(.rogster, gaming: true), hb(.proled)], now: t0)
        XCTAssertEqual(s.leader, .proled)
        XCTAssertEqual(s.entries.map(\.role), [.down, .gaming, .leader])
    }

    func testEventPacketExportStable() throws {
        let p = samplePacket()
        let json = p.jsonString()
        XCTAssertTrue(json.contains("\"createdAt\" : \"2027-01-15T08:00:00Z\""))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(json.utf8)))
        XCTAssertTrue(p.markdown().contains("- Confidence: 71%"))
        XCTAssertEqual(Fmt.money(-3.456), "-$3.46"); XCTAssertEqual(Fmt.money(0), "+$0.00"); XCTAssertEqual(Fmt.percent(0.715), "72%")
    }

    func testPushRegistrationPayloadAndStates() throws {
        let d = try JSONEncoder().encode(DeviceRegistrationPayload(deviceToken: "ab", environment: .sandbox))
        let o = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual(o["device_token"] as? String, "ab"); XCTAssertEqual(o["environment"] as? String, "sandbox")
        XCTAssertEqual(APNsTokenEncoding.hexString(from: Data()), "")
        let r = try JSONDecoder().decode(DeviceRegistrationResult.self, from: Data(#"{"ok":true,"registered":true,"token_prefix":"abcd"}"#.utf8))
        XCTAssertEqual(r.tokenPrefix, "abcd")
        XCTAssertTrue(PushRegistrationState.registered(tokenPrefix: "abcd").isRegistered)
        XCTAssertFalse(PushRegistrationState.denied.needsPermissionPrompt)
        XCTAssertTrue(PushRegistrationState.unknown.needsPermissionPrompt)
        XCTAssertTrue(PushRegistrationState.failed("x").label.contains("x"))
    }

    func testDemoServiceProducesFullNonEmptySnapshot() async throws {
        let demo = DemoMissionControlService(clock: { t0 })
        let beats = try await demo.heartbeats()
        XCTAssertEqual(Set(beats.map(\.id)), Set(MachineID.allCases))
        let market = try await demo.market(); XCTAssertFalse(market.isEmpty)
        let shadow = try await demo.shadow(); XCTAssertFalse(shadow.isEmpty)
        let catalysts = try await demo.catalysts(); XCTAssertFalse(catalysts.isEmpty)
        let packets = try await demo.packets()
        XCTAssertFalse(packets.isEmpty)
        XCTAssertTrue(packets.allSatisfy { !$0.markdown().isEmpty && $0.jsonString() != "{}" })
        let r = try await demo.registerDevice(token: "abcdef0123", environment: .sandbox, label: nil)
        XCTAssertFalse(r.registered); XCTAssertEqual(r.tokenPrefix, "abcdef01"); XCTAssertEqual(r.environment, "sandbox")
    }
}
