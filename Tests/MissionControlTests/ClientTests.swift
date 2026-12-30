import XCTest
@testable import MissionControl

final class ClientTests: XCTestCase {
    override func setUp() { StubProtocol.seen = []; StubProtocol.handler = nil }

    func client(_ endpoint: String = "https://alena.example.com/base/") throws -> MissionControlClient {
        try MissionControlClient(endpoint: endpoint, apiKey: " secret ", session: StubProtocol.session())
    }

    func testRejectsInsecureInvalidAndKeylessConfig() {
        XCTAssertThrowsError(try MissionControlClient(endpoint: "http://x.com", apiKey: "k")) { XCTAssertEqual($0 as? MissionControlError, .insecureEndpoint) }
        XCTAssertThrowsError(try MissionControlClient(endpoint: "not a url", apiKey: "k")) { XCTAssertEqual($0 as? MissionControlError, .invalidEndpoint) }
        XCTAssertThrowsError(try MissionControlClient(endpoint: "https://x.com", apiKey: "  ")) { XCTAssertEqual($0 as? MissionControlError, .missingAPIKey) }
    }

    func testRequestCarriesBearerAndKeyHeadersAndPath() throws {
        let r = try client().request(path: "/api/heartbeat")
        XCTAssertEqual(r.url?.absoluteString, "https://alena.example.com/base/api/heartbeat")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-API-Key"), "secret")
    }

    func testDecodesBareArrayHeartbeatsWithFractionalAndPlainDates() async throws {
        StubProtocol.handler = { _ in (200, Data("""
        [{"id":"studio","lastBeat":"2027-01-15T08:00:00.123Z","cpuPercent":12,"ramPercent":40,"tempC":50,"gamingMode":false,"keepalive":"active"},
         {"id":"rogster","lastBeat":"2027-01-15T08:00:01Z","cpuPercent":70,"ramPercent":80,"tempC":72,"gamingMode":true,"keepalive":"idle"}]
        """.utf8)) }
        let beats = try await client().heartbeats()
        XCTAssertEqual(beats.map(\.id), [.studio, .rogster])
        XCTAssertTrue(beats[1].gamingMode)
        XCTAssertEqual(StubProtocol.seen.first?.url?.path, "/base/api/heartbeat")
    }

    func testDecodesWrappedObjectAndEpochDates() async throws {
        StubProtocol.handler = { _ in (200, Data("""
        {"positions":[{"id":"p","symbol":"SPY","side":"long","quantity":10,"entry":100,"last":101,"target":105,"stop":99}]}
        """.utf8)) }
        let p = try await client().positions()
        XCTAssertEqual(p.first?.symbol, "SPY")

        StubProtocol.handler = { _ in (200, Data("""
        {"machines":[{"id":"proled","lastBeat":1800000000000,"cpuPercent":1,"ramPercent":1,"tempC":1,"gamingMode":false,"keepalive":"offHours"}]}
        """.utf8)) }
        let b = try await client().heartbeats()
        XCTAssertEqual(b.first?.lastBeat, t0)
    }

    func testEachEndpointHitsItsPath() async throws {
        StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
        let c = try client()
        _ = try await c.heartbeats(); _ = try await c.market(); _ = try await c.positions()
        _ = try await c.shadow(); _ = try await c.catalysts(); _ = try await c.packets()
        XCTAssertEqual(StubProtocol.seen.compactMap { $0.url?.path },
                       ["/base/api/heartbeat", "/base/api/market", "/base/api/positions", "/base/api/shadow", "/base/api/catalysts", "/base/api/packets"])
    }

    func testStatusErrors() async throws {
        let c = try client()
        StubProtocol.handler = { _ in (401, Data()) }
        do { _ = try await c.market(); XCTFail() } catch { XCTAssertEqual(error as? MissionControlError, .unauthorized) }
        StubProtocol.handler = { _ in (503, Data()) }
        do { _ = try await c.market(); XCTFail() } catch { XCTAssertEqual(error as? MissionControlError, .http(503)) }
        StubProtocol.handler = { _ in (200, Data("{\"oops\":1}".utf8)) }
        do { _ = try await c.market(); XCTFail() } catch { guard case .decoding = error as? MissionControlError else { return XCTFail("\(error)") } }
    }

    func testSendTestAlertPostsAndParses() async throws {
        StubProtocol.handler = { _ in (200, Data("{\"delivered\":true,\"message\":\"sent to Discord\"}".utf8)) }
        let r = try await client().sendTestAlert()
        XCTAssertTrue(r.delivered); XCTAssertEqual(r.message, "sent to Discord")
        let req = try XCTUnwrap(StubProtocol.seen.last)
        XCTAssertEqual(req.httpMethod, "POST"); XCTAssertEqual(req.url?.path, "/base/api/alerts/test")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }

    func testSendTestAlertAcceptsEmptyBody() async throws {
        StubProtocol.handler = { _ in (204, Data()) }
        let r = try await client().sendTestAlert()
        XCTAssertTrue(r.delivered)
    }

    func testSnapshotAggregatesAllEndpoints() async throws {
        let demo = DemoMissionControlService(clock: { t0 })
        let s = try await demo.snapshot(now: t0)
        XCTAssertEqual(s.heartbeats.count, 3); XCTAssertEqual(s.indicators.count, 4)
        XCTAssertFalse(s.positions.isEmpty); XCTAssertFalse(s.shadow.isEmpty)
        XCTAssertFalse(s.headlines.isEmpty); XCTAssertFalse(s.packets.isEmpty)
    }

    func testModelRoundTrip() throws {
        let p = samplePacket()
        let data = try MissionControlCoding.encoder().encode(p)
        XCTAssertEqual(try MissionControlCoding.decoder().decode(EventPacket.self, from: data), p)
    }

    func testSecretStoreInMemory() throws {
        let s = InMemorySecretStore()
        XCTAssertNil(s.read()); try s.write("abc"); XCTAssertEqual(s.read(), "abc"); try s.write(nil); XCTAssertNil(s.read())
    }

    @MainActor func testLiveFailureNeverRetainsDemoData() async throws {
        let defaults = UserDefaults(suiteName: "alena.tests.\(UUID())")!
        let store = MissionControlStore(defaults: defaults, secrets: InMemorySecretStore())
        XCTAssertTrue(store.isDemo)
        await store.refresh()
        XCTAssertEqual(store.snapshot.heartbeats.count, 3)
        XCTAssertEqual(store.fleet.leader, .studio)

        // Live requested but no key: error surfaces and demo data disappears immediately.
        store.settings = MissionControlSettings(endpoint: "https://alena.example.com", refreshSeconds: 15, mode: .live)
        await store.refresh()
        XCTAssertEqual(store.lastError, MissionControlError.missingAPIKey.errorDescription)
        XCTAssertTrue(store.snapshot.heartbeats.isEmpty)
        XCTAssertNil(store.lastSuccessAt)

        // Settings persist.
        let again = MissionControlStore(defaults: defaults, secrets: InMemorySecretStore())
        XCTAssertEqual(again.settings.endpoint, "https://alena.example.com")
        store.stopPolling()
    }

    @MainActor func testStoreSendTestAlertInDemoReportsDemo() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore())
        await store.sendTestAlert()
        XCTAssertTrue(store.alertStatus?.contains("Demo mode") == true)
    }
}
