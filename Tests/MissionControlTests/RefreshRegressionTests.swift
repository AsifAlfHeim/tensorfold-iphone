import XCTest
@testable import MissionControl

@MainActor
final class RefreshRegressionTests: XCTestCase {
    private let service = ScriptedService()
    private lazy var store = MissionControlStore(
        defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!,
        secrets: InMemorySecretStore(), clock: { t0 }, makeService: { [service] _, _ in service })

    func testPriceAndTimeStayPairedAcrossPolls() async throws {
        let old = t0.addingTimeInterval(-3600)
        service.indicators[0].asOf = old
        let symbol = service.indicators[0].symbol
        var hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "test", totalEquity: 400, cash: 0, buyingPower: 0))
        hub.underlyingQuotes = [symbol: 33]
        hub.underlyingQuoteDates = [symbol: t0]
        service.portfolioResult = .success(hub)
        await store.refresh()
        XCTAssertEqual(store.lastQuoteAt, old)
        XCTAssertEqual(store.lastSuccessAt, t0)
        XCTAssertEqual(store.livePrice(symbol), 33)
        XCTAssertEqual(store.markTime(symbol), t0)
        service.indicators[0].asOf = .distantPast
        await store.refresh()
        XCTAssertEqual(store.lastQuoteAt, old)

        let quote = try MissionControlCoding.decoder().decode(MarketIndicators.self, from: Data(
            #"{"symbol":"QQQ","price":1,"quote_as_of":"2026-12-28T15:00:00Z","updated_at":"2026-12-28T16:00:00Z"}"#.utf8))
        XCTAssertEqual(quote.asOf, ISO8601DateFormatter().date(from: "2026-12-28T15:00:00Z"))
        let undated = try MissionControlCoding.decoder().decode(MarketIndicators.self, from: Data(
            #"{"symbol":"QQQ","price":1,"quote_as_of":null,"updated_at":"2026-12-28T16:00:00Z"}"#.utf8))
        XCTAssertEqual(undated.asOf, .distantPast)
    }

    func testPortfolioOutageDenialAndFirstSyncAreDistinct() async {
        let hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "test", totalEquity: 400, cash: 100, buyingPower: 100))
        service.portfolioResult = .success(hub)
        await store.refresh()
        service.portfolioResult = .failure(MissionControlError.http(503))
        await store.refresh()
        XCTAssertEqual(store.portfolio, hub)
        XCTAssertNotNil(store.portfolioError)
        XCTAssertNil(store.lastError)
        service.portfolioResult = .failure(MissionControlError.unauthorized)
        await store.refresh()
        XCTAssertTrue(store.portfolioDenied)
        XCTAssertNil(store.portfolio.account)
        service.portfolioResult = .success(.unsynced)
        await store.refresh()
        XCTAssertFalse(store.portfolioDenied)
        XCTAssertEqual(store.portfolio, .unsynced)
        XCTAssertNil(store.portfolioError)
    }

    func testCredentialChangeInvalidatesSnapshotAndHubImmediately() async {
        await store.refresh()
        XCTAssertFalse(store.snapshot.indicators.isEmpty)
        let old = store.generation
        store.setAPIKey("fixture")
        XCTAssertEqual(store.generation, old + 1)
        XCTAssertEqual(store.snapshot, .empty)
        XCTAssertNil(store.lastSuccessAt)
        XCTAssertNil(store.healthSummary)
    }

    func testHistoryCalendarAndLedgerRequireMatchingSuccessfulResponses() async {
        service.monthResult = PortfolioCalendarResponse(month: "2026-12")
        await store.fetchPortfolioCalendar(month: "2026-12")
        XCTAssertEqual(store.portfolioCalendar.month, "2026-12")
        await store.fetchPortfolioCalendar(month: "2026-11")
        XCTAssertNotNil(store.calendarError)
        XCTAssertTrue(store.portfolioCalendar.month.isEmpty)
        service.historyResult = PortfolioHistoryResponse(range: .all, accountMask: nil, points: [
            PortfolioHistoryPoint(id: "a", recordedAt: t0, totalEquity: 100)
        ])
        await store.loadPortfolioHistory(range: .all)
        XCTAssertFalse(store.canAdjustHistory)
        service.ledgerResult = .empty
        await store.loadCashflows()
        XCTAssertTrue(store.canAdjustHistory)
        service.ledgerResult = CashflowsResponse(cashflows: (0..<500).map {
            PortfolioCashflow(id: String($0), occurredAt: t0.addingTimeInterval(1), amount: 1, flowType: .deposit)
        })
        await store.loadCashflows()
        XCTAssertFalse(store.canAdjustHistory)
        service.ledgerResult = nil
        await store.loadCashflows()
        XCTAssertFalse(store.cashflowsLoaded)
        await store.loadPortfolioHistory(range: .oneDay)
        XCTAssertTrue(store.portfolioHistory.points.isEmpty)
        XCTAssertNotNil(store.historyError)
    }
}
