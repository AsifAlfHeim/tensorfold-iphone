import XCTest
@testable import MissionControl

final class BrokerageReadOnlyTests: XCTestCase {
    override func tearDown() {
        StubProtocol.handler = nil
        StubProtocol.seen = []
        super.tearDown()
    }

    func testPortfolioAndPositionRefreshOnlyReadFromAlena() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { request in
            switch request.url?.path {
            case "/api/portfolio": return (200, Data(#"{"synced":false}"#.utf8))
            case "/api/positions": return (200, Data("[]".utf8))
            default: return (404, Data())
            }
        }
        let client = try MissionControlClient(endpoint: "https://alena.invalid", apiKey: "test", session: StubProtocol.session())
        _ = try await client.portfolio()
        _ = try await client.positions()
        assertReads(["/api/portfolio", "/api/positions"])
    }

    func testFailedPortfolioReadsDoNotAttemptWritesOrBrokerFallback() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (403, Data()) }
        let client = try MissionControlClient(endpoint: "https://alena.invalid", apiKey: "test", session: StubProtocol.session())
        let reads: [() async throws -> Void] = [
            { _ = try await client.portfolio() },
            { _ = try await client.positions() },
            { _ = try await client.portfolioHistory(range: .oneWeek) },
            { _ = try await client.fetchPortfolioCalendar(month: "2026-03") },
            { _ = try await client.fetchCashflows() },
        ]
        for read in reads {
            do {
                try await read()
                XCTFail("Expected the denied read to fail")
            } catch {
                XCTAssertEqual(error as? MissionControlError, .unauthorized)
            }
        }
        assertReads(["/api/portfolio", "/api/positions", "/api/portfolio/history?range=1w",
                     "/api/portfolio/calendar?month=2026-03", "/api/portfolio/cashflows"])
    }

    @MainActor func testFullLiveRefreshOnlyReadsFromAlena() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { request in
            switch request.url?.path {
            case "/api/heartbeat", "/api/market", "/api/shadow", "/api/catalysts", "/api/packets": return (200, Data("[]".utf8))
            case "/api/positions": return (200, Data(#"[{"symbol":"SPY","side":"long","qty":2,"avg_entry":100}]"#.utf8))
            case "/api/portfolio":
                return (200, Data(#"{"synced":true,"account":{"account_mask":"demo","total_equity":1000,"cash":500,"buying_power":500}}"#.utf8))
            default: return (404, Data())
            }
        }
        var settings = MissionControlSettings.default
        settings.mode = .live; settings.endpoint = "https://alena.invalid"
        let suite = "alena.readonly.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(settings), forKey: "alena.missioncontrol.settings")
        let store = MissionControlStore(defaults: defaults, secrets: InMemorySecretStore(), makeService: { _, _ in
            try MissionControlClient(endpoint: "https://alena.invalid", apiKey: "test", session: StubProtocol.session())
        })
        await store.refresh()
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.snapshot.positions.map(\.symbol), ["SPY"])

        let paths = Set(StubProtocol.seen.compactMap { $0.url?.path })
        XCTAssertTrue(paths.isSuperset(of: ["/api/portfolio", "/api/positions"]), "\(paths)")
        for request in StubProtocol.seen {
            XCTAssertEqual(request.httpMethod, "GET", request.url?.path ?? "")
            XCTAssertEqual(request.url?.host, "alena.invalid")
            XCTAssertNil(request.httpBody)
        }
    }

    private func assertReads(_ paths: [String]) {
        XCTAssertEqual(StubProtocol.seen.map { $0.url?.absoluteString }, paths.map { "https://alena.invalid" + $0 })
        for request in StubProtocol.seen {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.httpBodyStream)
        }
    }
}
