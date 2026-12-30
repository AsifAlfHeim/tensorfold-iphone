import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

/// Scriptable service: snapshot endpoints succeed or throw `failWith`; watchlist is in-memory.
final class ScriptedService: MissionControlService, @unchecked Sendable {
    var portfolioResult: Result<PortfolioHub, Error> = .success(.unsynced)
    var historyResult: PortfolioHistoryResponse?
    var monthResult: PortfolioCalendarResponse?
    var ledgerResult: CashflowsResponse?
    var indicators = [sampleIndicators()]
    var monitors: [PositionMonitor] = []
    var tickerResult: TickerDetailResponse?
    var tickerRequests = 0
    func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse {
        tickerRequests += 1
        guard let tickerResult else { throw MissionControlError.http(503) }
        return tickerResult
    }
    var barsResult: MarketBarsResponse?
    var barRequests = 0
    func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse {
        barRequests += 1
        try await Task.sleep(for: .milliseconds(20))
        guard let barsResult else { throw MissionControlError.http(503) }
        return barsResult
    }
    func portfolio() async throws -> PortfolioHub { try portfolioResult.get() }
    func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse {
        guard let historyResult else { throw MissionControlError.http(503) }
        return historyResult
    }
    func fetchPortfolioCalendar(month: String?) async throws -> PortfolioCalendarResponse {
        guard let monthResult else { throw MissionControlError.http(503) }
        return monthResult
    }
    func fetchCashflows() async throws -> CashflowsResponse {
        guard let ledgerResult else { throw MissionControlError.http(503) }
        return ledgerResult
    }
    var failWith: Error?
    var watchlistError: Error?
    var symbols = ["SPY", "QQQ", "VIX"]
    var calls: [String] = []
    private func check() throws { if let e = failWith { throw e } }
    func heartbeats() async throws -> [MachineHeartbeat] { try check(); return [hb(.studio)] }
    func market() async throws -> [MarketIndicators] { try check(); return indicators }
    func positions() async throws -> [PositionMonitor] { try check(); return monitors }
    func shadow() async throws -> [ShadowStrategy] { try check(); return [] }
    func catalysts() async throws -> [NewsHeadline] { try check(); return [] }
    func packets() async throws -> [EventPacket] { try check(); return [] }
    func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: true, message: "") }
    private func resp() -> WatchlistResponse { WatchlistResponse(symbols: symbols, coreSymbols: ["SPY", "QQQ", "VIX"]) }
    func watchlist() async throws -> WatchlistResponse { if let e = watchlistError { throw e }; return resp() }
    func addWatchlistSymbol(_ s: String) async throws -> WatchlistResponse {
        calls.append("add:\(s)"); if let e = failWith { throw e }; symbols.append(s); return resp()
    }
    func removeWatchlistSymbol(_ s: String) async throws -> WatchlistResponse {
        calls.append("remove:\(s)"); if let e = failWith { throw e }; symbols.removeAll { $0 == s }; return resp()
    }
}

@MainActor
final class CancellationSwallowTests: XCTestCase {
    private func makeStore(_ svc: ScriptedService) -> MissionControlStore {
        MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore()) { _, _ in svc }
    }

    func testHelperRecognisesCancellations() {
        XCTAssertTrue(isCancellationError(CancellationError()))
        XCTAssertTrue(isCancellationError(URLError(.cancelled)))
        XCTAssertTrue(isCancellationError(NSError(domain: NSURLErrorDomain, code: -999)))
        let wrapped = NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)])
        XCTAssertTrue(isCancellationError(wrapped))
        XCTAssertFalse(isCancellationError(URLError(.timedOut)))
        XCTAssertFalse(isCancellationError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        XCTAssertFalse(isCancellationError(MissionControlError.http(500)))
    }

    private func assertSwallowed(_ error: Error, file: StaticString = #filePath, line: UInt = #line) async {
        let svc = ScriptedService()
        let store = makeStore(svc)
        await store.refresh()
        XCTAssertFalse(store.snapshot.heartbeats.isEmpty, file: file, line: line)
        svc.failWith = error
        await store.refresh()
        XCTAssertNil(store.lastError, file: file, line: line)
        XCTAssertFalse(store.snapshot.heartbeats.isEmpty, "existing data preserved", file: file, line: line)
        XCTAssertEqual(store.snapshot.indicators.first?.symbol, "SPY", file: file, line: line)
    }

    func testCancellationErrorDoesNotSetLastError() async { await assertSwallowed(CancellationError()) }
    func testURLErrorCancelledDoesNotSetLastError() async { await assertSwallowed(URLError(.cancelled)) }
    func testNSErrorMinus999DoesNotSetLastError() async { await assertSwallowed(NSError(domain: NSURLErrorDomain, code: -999)) }

    func testRealErrorsStillSetLastError() async {
        for err: Error in [MissionControlError.http(503), URLError(.notConnectedToInternet), MissionControlError.unauthorized] {
            let svc = ScriptedService()
            let store = makeStore(svc)
            await store.refresh()
            svc.failWith = err
            await store.refresh()
            XCTAssertEqual(store.lastError, err.localizedDescription)
            let denied = (err as? MissionControlError) == .unauthorized
            XCTAssertEqual(store.isShowingStaleData, !denied)
            XCTAssertEqual(store.portfolioDenied, denied)
        }
    }

    func testCancelledWatchlistMutationIsSilent() async {
        let svc = ScriptedService()
        let store = makeStore(svc)
        await store.refresh()
        svc.failWith = URLError(.cancelled)
        await store.addWatchlistSymbol("NVDA")
        XCTAssertNil(store.lastError)
        svc.failWith = MissionControlError.http(500)
        await store.addWatchlistSymbol("NVDA")
        XCTAssertNotNil(store.lastError)
    }

    func testClientMapsURLCancelToCancellation() async {
        StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
        let client = try! MissionControlClient(endpoint: "https://alena.example.com", apiKey: "k", session: StubProtocol.session())
        let t = Task { try await client.heartbeats() }
        t.cancel()
        do { _ = try await t.value } catch { XCTAssertTrue(isCancellationError(error), "\(error)") }
    }
}

final class RichMarketDecodingTests: XCTestCase {
    func testDecodesRichIndicators() throws {
        let json = #"""
        {"snapshots":[{"symbol":"SPY","price":"612.40","vwap":611.9,"day_change":3.25,"day_change_pct":"0.53","day_high":613.1,
          "day_low":608.2,"volume":"48211000","rsi_14":61.4,"macd":{"line":0.42,"signal":"0.31","histogram":0.11},
          "trend_strength":28.5,"key_levels":{"support":[610,"607.5"],"resistance":[615.25]}}]}
        """#
        let list: [MarketIndicators] = try MissionControlClient.decodeList(Data(json.utf8), keys: ["snapshots"])
        let m = try XCTUnwrap(list.first)
        XCTAssertEqual(m.dayChange, 3.25); XCTAssertEqual(m.dayChangePct, 0.53)
        XCTAssertEqual(m.dayHigh, 613.1); XCTAssertEqual(m.dayLow, 608.2)
        XCTAssertEqual(m.volume, 48_211_000); XCTAssertEqual(m.rsi14, 61.4); XCTAssertEqual(m.trendStrength, 28.5)
        XCTAssertEqual(m.macd, MACDIndicator(line: 0.42, signal: 0.31, histogram: 0.11))
        XCTAssertEqual(m.keyLevels, KeyLevels(support: [610, 607.5], resistance: [615.25]))
    }

    func testLegacyMarketRowLeavesRichFieldsNil() throws {
        let m = try JSONDecoder().decode(MarketIndicators.self, from: Data(#"{"symbol":"QQQ","price":538.7,"macd":null}"#.utf8))
        XCTAssertNil(m.dayChange); XCTAssertNil(m.volume); XCTAssertNil(m.rsi14); XCTAssertNil(m.macd); XCTAssertNil(m.keyLevels)
        XCTAssertEqual(Fmt.price(m.dayHigh), "—")
        XCTAssertEqual(Fmt.volume(m.volume), "—")
        XCTAssertEqual(Fmt.signedPct(m.dayChangePct), "—")
    }

    func testRichIndicatorsRoundTrip() throws {
        var m = sampleIndicators()
        m.rsi14 = 55; m.macd = MACDIndicator(line: 1, signal: 0.5, histogram: 0.5); m.keyLevels = KeyLevels(support: [600], resistance: [620])
        m.volume = 123
        let back = try MissionControlCoding.decoder().decode(MarketIndicators.self, from: MissionControlCoding.encoder().encode(m))
        XCTAssertEqual(back.rsi14, 55); XCTAssertEqual(back.macd, m.macd); XCTAssertEqual(back.keyLevels, m.keyLevels); XCTAssertEqual(back.volume, 123)
    }

    func testFormatting() {
        XCTAssertEqual(Fmt.volume(48_211_000), "48.21M")
        XCTAssertEqual(Fmt.levels([610, 607.5]), "610.00 · 607.50")
        XCTAssertEqual(Fmt.netDebitCredit(-1.2, type: nil), "1.20 credit")
        XCTAssertEqual(Fmt.netDebitCredit(2.15, type: "debit"), "2.15 debit")
    }
}

final class OptionPositionDecodingTests: XCTestCase {
    let legacy = #"{"id":7,"symbol":"SPY","side":"long","qty":"40","avg_entry":"611.20","target_price":"616","stop_price":"609.4"}"#
    let single = #"""
    {"id":"o1","symbol":"SPY","instrument_type":"option","underlying":"SPY","strategy_name":"Long Call","qty":2,
     "legs":[{"option_symbol":"SPY270115C00610000","strike":610,"expiry":"2027-01-15","option_type":"call","side":"buy","qty":2,"entry_price":"6.40","mark_price":7.1}],
     "net_debit_credit":6.4,"net_type":"debit","profit_target":9.5,"stop_loss":3.2,"unrealized_pnl":140,"dte":20}
    """#
    let multi = #"""
    {"id":"o2","underlying":"QQQ","instrument_type":"multi_leg_option","strategy_name":"Iron Condor","qty":1,
     "legs":[{"strike":520,"expiry":"2027-01-15","option_type":"put","side":"buy","qty":1},
             {"strike":525,"expiry":"2027-01-15","option_type":"put","side":"sell","qty":1},
             {"strike":555,"expiry":"2027-01-15","option_type":"call","side":"sell","qty":1},
             {"strike":560,"expiry":"2027-01-15","option_type":"call","side":"buy","qty":1}],
     "net_debit_credit":-1.85,"net_type":"credit","target_price":0.9,"stop_price":3.7,"live_pnl":-22.5,"dte":"20"}
    """#

    func testPositionMonitorLegacyEquity() throws {
        let p = try JSONDecoder().decode(PositionMonitor.self, from: Data(legacy.utf8))
        XCTAssertEqual(p.symbol, "SPY"); XCTAssertEqual(p.quantity, 40); XCTAssertEqual(p.target, 616); XCTAssertEqual(p.stop, 609.4)
        XCTAssertFalse(p.isOption); XCTAssertTrue(p.legs.isEmpty); XCTAssertNil(p.instrumentType); XCTAssertNil(p.livePnL)
    }

    func testPositionMonitorSingleLeg() throws {
        let p = try JSONDecoder().decode(PositionMonitor.self, from: Data(single.utf8))
        XCTAssertTrue(p.isOption); XCTAssertEqual(p.instrumentType, "option"); XCTAssertEqual(p.strategyName, "Long Call")
        XCTAssertEqual(p.legs.count, 1)
        let leg = p.legs[0]
        XCTAssertEqual(leg.optionSymbol, "SPY270115C00610000"); XCTAssertEqual(leg.strike, 610); XCTAssertEqual(leg.optionType, "call")
        XCTAssertEqual(leg.side, "buy"); XCTAssertEqual(leg.qty, 2); XCTAssertEqual(leg.entryPrice, 6.4); XCTAssertEqual(leg.markPrice, 7.1)
        XCTAssertEqual(leg.summary, "BUY 2 610C 2027-01-15")
        XCTAssertEqual(p.targetPrice, 9.5); XCTAssertEqual(p.stopLoss, 3.2); XCTAssertEqual(p.livePnL, 140); XCTAssertEqual(p.dte, 20)
        XCTAssertEqual(p.netType, "debit")
    }

    func testPositionMonitorMultiLegWithUnderlyingOnly() throws {
        let p = try JSONDecoder().decode(PositionMonitor.self, from: Data(multi.utf8))
        XCTAssertEqual(p.symbol, "QQQ"); XCTAssertEqual(p.underlying, "QQQ")
        XCTAssertTrue(p.options.isMultiLeg); XCTAssertEqual(p.legs.count, 4)
        XCTAssertEqual(p.legs.filter { !$0.isBuy }.count, 2)
        XCTAssertEqual(p.netDebitCredit, -1.85); XCTAssertEqual(p.netType, "credit")
        XCTAssertEqual(p.targetPrice, 0.9); XCTAssertEqual(p.stopLoss, 3.7); XCTAssertEqual(p.livePnL, -22.5); XCTAssertEqual(p.dte, 20)
        let back = try JSONDecoder().decode(PositionMonitor.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.legs, p.legs); XCTAssertEqual(back.strategyName, "Iron Condor"); XCTAssertEqual(back.dte, 20)
    }

    func testPortfolioOpenPositionsAllShapes() throws {
        let hubJSON = #"{"synced":true,"account":{"total_equity":742.18},"open_positions":[\#(legacy),\#(single),\#(multi)]}"#
        let hub = try MissionControlClient.decodePortfolio(Data(hubJSON.utf8))
        XCTAssertEqual(hub.openPositions.count, 3)
        let eq = hub.openPositions[0]
        XCTAssertEqual(eq.symbol, "SPY"); XCTAssertEqual(eq.avgEntry, 611.2); XCTAssertFalse(eq.details.isOption)
        let s = hub.openPositions[1]
        XCTAssertEqual(s.instrumentType, "option"); XCTAssertEqual(s.legs.first?.strike, 610); XCTAssertEqual(s.livePnL, 140)
        let m = hub.openPositions[2]
        XCTAssertEqual(m.symbol, "QQQ"); XCTAssertEqual(m.legs.count, 4); XCTAssertEqual(m.stopLoss, 3.7); XCTAssertEqual(m.targetPrice, 0.9)
    }

    func testLegacyPortfolioHasNoOpenPositions() throws {
        let hub = try MissionControlClient.decodePortfolio(Data(#"{"synced":false}"#.utf8))
        XCTAssertTrue(hub.openPositions.isEmpty)
    }

    func testMergeDeduplicatesAcrossSources() throws {
        let p = try JSONDecoder().decode(PositionMonitor.self, from: Data(single.utf8))
        var o = try JSONDecoder().decode(PortfolioOpenPosition.self, from: Data(single.utf8))
        o.livePnL = 999
        let m = try JSONDecoder().decode(PortfolioOpenPosition.self, from: Data(multi.utf8))
        let eq = try JSONDecoder().decode(PositionMonitor.self, from: Data(legacy.utf8))
        let merged = OptionStrategyView.merge(positions: [p, eq], open: [o, m])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].livePnL, 140, "first source wins; duplicates are not repeated")
        XCTAssertEqual(merged[1].strategyName, "Iron Condor")
        XCTAssertEqual(OptionStrategyView.merge(positions: [p], open: [m], underlying: "QQQ").map(\.underlying), ["QQQ"])
    }

    func testDemoHasMultiLegStrategy() async throws {
        let ps = try await DemoMissionControlService(clock: { t0 }).positions()
        XCTAssertTrue(ps.contains { $0.options.isMultiLeg })
    }
}

final class WatchlistClientTests: XCTestCase {
    private let body = #"{"symbols":["SPY","QQQ","VIX","NVDA"],"core_symbols":["SPY","QQQ","VIX"],"items":[{"symbol":"NVDA","core":false,"added_by":"ios","notes":null,"added_at":"2026-12-26T10:00:00Z"}]}"#
    private func client() throws -> MissionControlClient {
        try MissionControlClient(endpoint: "https://alena.example.com", apiKey: "ingest-key", session: StubProtocol.session())
    }

    func testGetAddRemoveRequests() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { [body] _ in (200, Data(body.utf8)) }
        let c = try client()
        let w = try await c.watchlist()
        XCTAssertEqual(w.symbols, ["SPY", "QQQ", "VIX", "NVDA"]); XCTAssertEqual(w.coreSymbols, ["SPY", "QQQ", "VIX"])
        XCTAssertEqual(w.items.first?.addedBy, "ios")
        _ = try await c.addWatchlistSymbol("nvda")
        _ = try await c.removeWatchlistSymbol("NVDA")
        let reqs = StubProtocol.seen
        XCTAssertEqual(reqs.count, 3)
        XCTAssertEqual(reqs[0].httpMethod, "GET"); XCTAssertEqual(reqs[0].url?.path, "/api/watchlist")
        XCTAssertEqual(reqs[1].httpMethod, "POST")
        XCTAssertEqual(reqs[1].value(forHTTPHeaderField: "Authorization"), "Bearer ingest-key")
        let sent = try JSONSerialization.jsonObject(with: reqs[1].httpBody ?? Data()) as? [String: String]
        XCTAssertEqual(sent, ["symbol": "NVDA"])
        XCTAssertEqual(reqs[2].httpMethod, "DELETE")
        XCTAssertEqual(reqs[2].url?.query, "symbol=NVDA")
        XCTAssertEqual(reqs[2].value(forHTTPHeaderField: "Authorization"), "Bearer ingest-key")
    }

    func testWatchlistDefaultsCoreWhenMissing() throws {
        let w = try JSONDecoder().decode(WatchlistResponse.self, from: Data(#"{"symbols":["spy","amd"]}"#.utf8))
        XCTAssertEqual(w.symbols, ["SPY", "AMD"]); XCTAssertEqual(w.coreSymbols, ["SPY", "QQQ", "VIX"])
    }

    func testSymbolNormalisation() {
        XCTAssertEqual(WatchlistSymbol.normalize(" nvda "), "NVDA")
        XCTAssertEqual(WatchlistSymbol.normalize("BRK.B"), "BRK.B")
        XCTAssertNil(WatchlistSymbol.normalize(""))
        XCTAssertNil(WatchlistSymbol.normalize("NV DA"))
        XCTAssertNil(WatchlistSymbol.normalize("ABCDEFGHIJK"))
    }

    func testChipOrder() {
        XCTAssertEqual(MarketWatchlist.chips(watchlist: ["NVDA", "SPY"], core: ["SPY", "QQQ", "VIX"], marketSymbols: ["TSLA", "QQQ"]),
                       ["SPY", "QQQ", "VIX", "NVDA", "TSLA"])
    }
}

@MainActor
final class WatchlistStoreTests: XCTestCase {
    private func makeStore(_ svc: ScriptedService) -> MissionControlStore {
        MissionControlStore(defaults: UserDefaults(suiteName: "alena.tests.\(UUID())")!, secrets: InMemorySecretStore()) { _, _ in svc }
    }

    func testRefreshLoadsWatchlistAndAddRemove() async {
        let svc = ScriptedService()
        let store = makeStore(svc)
        await store.refresh()
        XCTAssertEqual(store.watchlist, ["SPY", "QQQ", "VIX"]); XCTAssertEqual(store.coreSymbols, ["SPY", "QQQ", "VIX"])
        await store.addWatchlistSymbol(" nvda")
        XCTAssertEqual(store.watchlist, ["SPY", "QQQ", "VIX", "NVDA"])
        await store.addWatchlistSymbol("NVDA")   // duplicate: no call
        await store.removeWatchlistSymbol("SPY") // core: never removed
        XCTAssertEqual(svc.calls, ["add:NVDA"])
        await store.removeWatchlistSymbol("nvda")
        XCTAssertEqual(store.watchlist, ["SPY", "QQQ", "VIX"])
        XCTAssertEqual(svc.calls, ["add:NVDA", "remove:NVDA"])
        XCTAssertNil(store.lastError)
    }

    func testMissingWatchlistEndpointIsNonFatal() async {
        let svc = ScriptedService()
        svc.watchlistError = MissionControlError.http(404)
        let store = makeStore(svc)
        await store.refresh()
        XCTAssertNil(store.lastError)
        XCTAssertTrue(store.watchlist.isEmpty)
        XCTAssertEqual(store.coreSymbols, ["SPY", "QQQ", "VIX"])
        XCTAssertFalse(store.snapshot.indicators.isEmpty)
    }

    func testInvalidSymbolSetsError() async {
        let store = makeStore(ScriptedService())
        await store.addWatchlistSymbol("bad symbol!")
        XCTAssertNotNil(store.lastError)
    }

    func testDemoWatchlistFlow() async throws {
        let demo = DemoMissionControlService(clock: { t0 })
        var w = try await demo.addWatchlistSymbol("AMD")
        XCTAssertTrue(w.symbols.contains("AMD"))
        w = try await demo.removeWatchlistSymbol("AMD")
        XCTAssertFalse(w.symbols.contains("AMD"))
        w = try await demo.removeWatchlistSymbol("SPY")
        XCTAssertTrue(w.symbols.contains("SPY"))
    }
}
