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
        store.tickerDetails[symbol] = TickerDetailResponse(symbol: symbol,
            snapshot: TickerSnapshot(symbol: symbol, price: 10, dayChange: 3, updatedAt: old))
        let displayed = try XCTUnwrap(store.quoteSnapshot(symbol))
        XCTAssertEqual(displayed.price, 33)
        XCTAssertEqual(displayed.updatedAt, t0)
        XCTAssertNil(displayed.resolvedChange)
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

    func testDelayedHubAndOlderUnderlyingCannotRollBackSameAccount() async {
        var hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "A", totalEquity: 400, cash: 0, buyingPower: 0))
        hub.account?.updatedAt = t0
        hub.underlyingQuotes = ["ABC": 33]
        hub.underlyingQuoteDates = ["ABC": t0]
        service.portfolioResult = .success(hub)
        await store.refresh()
        hub.underlyingQuotes = ["ABC": 12]
        hub.underlyingQuoteDates = ["ABC": t0.addingTimeInterval(-300)]
        service.portfolioResult = .success(hub)
        await store.refresh()
        XCTAssertEqual(store.livePrice("ABC"), 33)
        XCTAssertEqual(store.quoteTime("ABC"), t0)
        hub.account?.updatedAt = t0.addingTimeInterval(-300)
        hub.account?.totalEquity = 100
        service.portfolioResult = .success(hub)
        await store.refresh()
        XCTAssertEqual(store.portfolio.account?.totalEquity, 400)
        XCTAssertNotNil(store.portfolioError)
        hub.account?.accountMask = "B"
        service.portfolioResult = .success(hub)
        await store.refresh()
        XCTAssertEqual(store.livePrice("ABC"), 12)
        XCTAssertEqual(store.portfolio.account?.totalEquity, 100)
    }

    func testOpenUnderlyingRepollsAfterExpiryAndDenialHidesPositions() async throws {
        let monitor = try MissionControlCoding.decoder().decode(PositionMonitor.self, from: Data(
            #"{"symbol":"ABC","instrument_type":"option","qty":1,"last":2,"quote_as_of":null,"updated_at":"2026-12-28T15:00:00Z"}"#.utf8))
        XCTAssertNil(monitor.markAt)
        service.monitors = [monitor]
        store.tickerDetails["ABC"] = TickerDetailResponse(symbol: "ABC",
            snapshot: TickerSnapshot(symbol: "ABC", price: 10, updatedAt: t0.addingTimeInterval(-61)))
        service.tickerResult = TickerDetailResponse(symbol: "ABC",
            snapshot: TickerSnapshot(symbol: "ABC", price: 20, updatedAt: t0), positions: [monitor])
        await store.refresh()
        await store.refreshOpenPositionQuotes()
        XCTAssertEqual(service.tickerRequests, 1)
        XCTAssertEqual(store.livePrice("ABC"), 20)
        service.portfolioResult = .failure(MissionControlError.unauthorized)
        await store.refresh()
        XCTAssertTrue(store.exposure.positions.isEmpty)
        XCTAssertTrue(store.openPositionUnderlyings.isEmpty)
        XCTAssertEqual(store.tickerDetails["ABC"]?.positions.count, 0)
        let future = t0.addingTimeInterval(5)
        XCTAssertTrue(HeaderIdentity.isStale(lastUpdate: future, now: t0))
        XCTAssertEqual(HeaderIdentity.freshness(lastUpdate: future, now: t0), "Awaiting data")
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

    func testChangedAccountInvalidatesCachedHistoryAndRejectsAnotherMask() async {
        var hub = PortfolioHub(synced: true, account: PortfolioAccount(accountMask: "A", totalEquity: 400, cash: 0, buyingPower: 0))
        service.portfolioResult = .success(hub)
        service.historyResult = PortfolioHistoryResponse(range: .all, accountMask: "A", points: [
            PortfolioHistoryPoint(id: "a", recordedAt: t0, totalEquity: 400)
        ])
        await store.refresh()
        await store.loadPortfolioHistory(range: .all)
        XCTAssertEqual(store.portfolioHistory.points.count, 1)
        hub.account?.accountMask = "B"
        service.portfolioResult = .success(hub)
        await store.refresh()
        XCTAssertTrue(store.portfolioHistory.points.isEmpty)
        await store.loadPortfolioHistory(range: .all)
        XCTAssertNotNil(store.historyError)
        XCTAssertTrue(store.portfolioHistory.points.isEmpty)
    }

    func testPanesShareRequestsAndRejectDailySubstitutes() async throws {
        let one = MarketBar(ts: t0, open: 1, high: 2, low: 1, close: 2)
        service.barsResult = MarketBarsResponse(symbol: "SPY", range: .oneDay, bars: [one])
        let subject = store
        async let a = subject.loadMarketBars(symbol: "spy", range: .oneDay)
        async let b = subject.loadMarketBars(symbol: "SPY", range: .oneDay)
        let success = await (a, b)
        XCTAssertTrue(success.0 && success.1)
        XCTAssertEqual(service.barRequests, 1)
        XCTAssertEqual(subject.bars(for: "SPY", range: .oneDay)?.bars.count, 1)
        let response = try MissionControlCoding.decoder().decode(MarketBarsResponse.self, from: Data("""
        {"symbol":"SPY","range":"1d","timeframe":"5m","fallback":"1mo-daily","is_stale":true,
         "last_bar_at":"2026-12-28T15:00:00Z","bars":[]}
        """.utf8))
        XCTAssertEqual(response.timeframe, "1d")
        XCTAssertNotNil(response.lastBarAt)
        XCTAssertEqual(response.isStale, true)
        service.barsResult = response
        await subject.loadMarketBars(symbol: "SPY", range: .oneDay)
        let key = MissionControlStore.barsKey("SPY", .oneDay)
        XCTAssertNotNil(subject.barErrors[key])
        XCTAssertEqual(subject.bars(for: "SPY", range: .oneDay)?.bars, [one])
        service.barsResult = MarketBarsResponse(symbol: "SPY", range: .oneDay, bars: [])
        service.barsResult?.note = "Temporarily unavailable"
        await subject.loadMarketBars(symbol: "SPY", range: .oneDay)
        XCTAssertEqual(subject.barErrors[key], "Temporarily unavailable")
        service.barsResult?.note = nil
        await subject.loadMarketBars(symbol: "SPY", range: .oneDay)
        XCTAssertNil(subject.barErrors[key])
        XCTAssertEqual(subject.bars(for: "SPY", range: .oneDay)?.bars, [])
    }
}
