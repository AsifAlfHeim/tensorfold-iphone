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

    private func assertReads(_ paths: [String]) {
        XCTAssertEqual(StubProtocol.seen.map { $0.url?.absoluteString }, paths.map { "https://alena.invalid" + $0 })
        for request in StubProtocol.seen {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.httpBodyStream)
        }
    }
}
