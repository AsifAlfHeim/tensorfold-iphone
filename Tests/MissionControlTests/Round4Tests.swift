import XCTest
@testable import MissionControl

private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
    try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
}

final class HouseMoneyEngineTests: XCTestCase {
    func testOptionDefaultTrim() throws {
        let h = try XCTUnwrap(HouseMoneyScaleOut(quantity: 4, avgEntry: 3.20, markPrice: 4.85, isOption: true))
        XCTAssertEqual(h.trimQty, 2); XCTAssertEqual(h.multiplier, 100)
        XCTAssertEqual(h.totalCostBasis, 1280, accuracy: 1e-9)
        XCTAssertEqual(h.trimTargetPrice, 6.40, accuracy: 1e-9)
        XCTAssertEqual(h.remainingRunners, 2)
        XCTAssertFalse(h.isRiskFreeRunner); XCTAssertFalse(h.targetReached)
        XCTAssertEqual(h.progressPct, (4.85 - 3.20) / (6.40 - 3.20), accuracy: 1e-9)
    }

    func testEquityOddQtyAndClamp() throws {
        let h = try XCTUnwrap(HouseMoneyScaleOut(quantity: 5, avgEntry: -10, markPrice: nil, isOption: false))
        XCTAssertEqual(h.trimQty, 3); XCTAssertEqual(h.multiplier, 1)
        XCTAssertEqual(h.totalCostBasis, 50, accuracy: 1e-9)
        XCTAssertEqual(h.trimTargetPrice, 50.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(h.withTrim(99).trimQty, 4); XCTAssertEqual(h.withTrim(0).trimQty, 1)
        XCTAssertEqual(h.withTrim(4).trimTargetPrice, 12.5, accuracy: 1e-9)
        XCTAssertEqual(h.withTrim(4).remainingRunners, 1)
        XCTAssertEqual(h.progressPct, 0)
        XCTAssertEqual(HouseMoneyScaleOut.defaultTrim(for: 2), 1)
    }

    func testIneligibleAndRiskFree() throws {
        XCTAssertNil(HouseMoneyScaleOut(quantity: 1, avgEntry: 2, isOption: true))
        XCTAssertNil(HouseMoneyScaleOut(quantity: 3, avgEntry: 0, isOption: true))
        let h = try XCTUnwrap(HouseMoneyScaleOut(quantity: 2, avgEntry: 1, markPrice: 1, isOption: true, initialCostRecovered: true))
        XCTAssertTrue(h.isRiskFreeRunner); XCTAssertEqual(h.progressPct, 1)
        XCTAssertTrue(HouseMoneyScaleOut(quantity: 2, avgEntry: 1, isOption: false, scaledOut: true)!.isPartialTrim)
    }

    func testScaleOutFieldsDecodeAndRoundTrip() throws {
        let json = #"{"id":"p1","symbol":"QQQ","side":"long","quantity":4,"entry":3.2,"instrument_type":"option","net_debit_credit":3.2,"scaled_out":true,"initial_cost_recovered":false,"contracts_trimmed":2}"#
        let p = try decode(PositionMonitor.self, json)
        XCTAssertEqual(p.scaledOut, true); XCTAssertEqual(p.initialCostRecovered, false); XCTAssertEqual(p.contractsTrimmed, 2)
        XCTAssertEqual(p.houseMoney()?.isRiskFreeRunner, false)
        XCTAssertEqual(p.houseMoney()?.isPartialTrim, true)
        let again = try MissionControlCoding.decoder().decode(PositionMonitor.self, from: try MissionControlCoding.encoder().encode(p))
        XCTAssertEqual(again.contractsTrimmed, 2); XCTAssertEqual(again.scaledOut, true)
        let legacy = try decode(PositionMonitor.self, #"{"symbol":"SPY","quantity":2,"entry":600}"#)
        XCTAssertNil(legacy.scaledOut); XCTAssertNil(legacy.contractsTrimmed)
        let open = try decode(PortfolioOpenPosition.self, #"{"symbol":"SPY","quantity":10,"avg_entry":600,"mark_price":610,"contracts_trimmed":null,"initial_cost_recovered":true}"#)
        XCTAssertEqual(open.initialCostRecovered, true); XCTAssertNil(open.contractsTrimmed)
        XCTAssertEqual(open.houseMoney()?.trimTargetPrice ?? 0, 1200, accuracy: 1e-9)
    }
}

final class Round4DecodingTests: XCTestCase {
    func testPortfolioCalendar() throws {
        let json = #"""
        {"month":"2026-12","summary":{"net_pnl":120.5,"net_pnl_pct":1.6,"trading_days":3,"green_days":2,"red_days":1,"flat_days":0,"total_trades":4,"wins":3,"losses":1,"win_rate":75},
         "days":[{"date":"2026-12-01","realized_pnl":80,"realized_pnl_pct":1.1,"trade_count":2,"wins":2,"losses":0,"decisions_count":1,"has_post_close_brief":true,
                  "trades":[{"id":9,"symbol":"SPY","pnl":"40.5","strategy":"ORB"}],"decisions":[{"id":"d1","action":"enter","reasoning":"ORB break"}],
                  "post_close_brief":{"id":"b1","date":"2026-12-01","type":"post_close","title":"Replay","summary":"Good day"}},
                 {"date":"2026-12-02","realized_pnl":-20,"trades":[],"decisions":[],"post_close_brief":null},
                 {"bad":true}]}
        """#
        let r = try decode(PortfolioCalendarResponse.self, json)
        XCTAssertEqual(r.month, "2026-12"); XCTAssertEqual(r.summary.winRate, 75); XCTAssertEqual(r.summary.greenDays, 2)
        XCTAssertEqual(r.days.count, 2)
        XCTAssertEqual(r.days[0].trades.first?.pnl, 40.5); XCTAssertEqual(r.days[0].trades.first?.id, "9")
        XCTAssertEqual(r.days[0].decisions.first?.reasoning, "ORB break"); XCTAssertEqual(r.days[0].postCloseBrief?.id, "b1")
        XCTAssertTrue(r.days[0].isGreen); XCTAssertTrue(r.days[1].isRed); XCTAssertFalse(r.days[1].hasPostCloseBrief)
        XCTAssertEqual(r.day("2026-12-02")?.dayOfMonth, 2)
    }

    func testCalendarMonthMath() {
        XCTAssertEqual(CalendarMonth.shift("2026-12", by: 1), "2027-01")
        XCTAssertEqual(CalendarMonth.shift("2026-01", by: -1), "2025-12")
        XCTAssertEqual(CalendarMonth.daysIn("2028-02"), 29)
        XCTAssertEqual(CalendarMonth.firstWeekday("2026-12"), 2) // Dec 1 2026 is a Tuesday
        let g = CalendarMonth.grid("2026-12")
        XCTAssertEqual(g.count % 7, 0); XCTAssertNil(g[1]); XCTAssertEqual(g[2], "2026-12-01"); XCTAssertEqual(g.compactMap { $0 }.count, 31)
        XCTAssertEqual(CalendarMonth.title("2026-12"), "December 2026")
    }

    func testCatalystCalendar() throws {
        let json = #"{"generated_at":"2026-12-27T08:00:00Z","days_ahead":30,"events":[{"id":"e2","date":"2026-12-31","time_et":null,"title":"NVDA Earnings","category":"earnings","impact":"high","symbol":"NVDA","days_until":4,"high_volatility_expected":true,"description":null},{"id":"e1","date":"2026-12-29","time_et":"08:30","title":"CPI","category":"macro","impact":"high","symbol":null,"days_until":2,"high_volatility_expected":true,"description":"hot"}]}"#
        let r = try decode(CatalystCalendarResponse.self, json)
        XCTAssertEqual(r.daysAhead, 30); XCTAssertEqual(r.events.count, 2)
        XCTAssertEqual(r.filtered(.all).map(\.id), ["e1", "e2"])
        XCTAssertEqual(r.filtered(.earnings).map(\.symbol), ["NVDA"])
        XCTAssertEqual(r.filtered(.macro).first?.timeET, "08:30")
        XCTAssertEqual(r.events[0].countdownLabel, "in 4d"); XCTAssertTrue(r.events[0].isHighImpact)
    }

    func testMarketInternalsOrderingAndTint() throws {
        let json = #"{"updated_at":null,"regime":"Risk-Off","source":"watcher","items":[{"symbol":"XLE","label":"XLE","group":"sector","price":86,"change":1,"change_pct":1.2,"updated_at":null},{"symbol":"^VIX","label":"VIX","group":"macro","price":22,"change":2,"change_pct":9.5,"updated_at":null},{"symbol":"^TNX","label":"10Y","group":"macro","price":null,"change":null,"change_pct":null,"updated_at":null}]}"#
        let r = try decode(MarketInternalsResponse.self, json)
        XCTAssertEqual(r.regime, .riskOff); XCTAssertEqual(r.source, "watcher")
        XCTAssertEqual(r.items.map(\.symbol), ["^VIX", "^TNX", "XLE"])
        XCTAssertEqual(r.items[0].isFavorable, false); XCTAssertNil(r.items[1].isFavorable); XCTAssertEqual(r.items[2].isFavorable, true)
    }

    func testPriceAlerts() throws {
        let json = #"{"alerts":[{"id":"a1","symbol":"spy","target_price":614.5,"direction":"above","label":"ORB High","note":null,"active":true,"triggered_at":null,"triggered_price":null,"created_at":"2026-12-27T08:00:00Z"},{"id":"a2","symbol":"NVDA","target_price":"187.6","direction":"below","label":null,"note":null,"active":false,"triggered_at":"2026-12-27T09:00:00Z","triggered_price":187.55,"created_at":""},{"id":"bad"}]}"#
        let r = try decode(PriceAlertsResponse.self, json)
        XCTAssertEqual(r.alerts.count, 2); XCTAssertEqual(r.alerts[0].symbol, "SPY"); XCTAssertEqual(r.alerts[1].targetPrice, 187.6)
        XCTAssertTrue(r.alerts[1].isTriggered); XCTAssertFalse(r.alerts[0].isTriggered)
        let body = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(
            CreatePriceAlertRequest(symbol: "qqq", targetPrice: 545, direction: "above", label: "Resistance"))) as! [String: Any]
        XCTAssertEqual(body["target_price"] as? Double, 545); XCTAssertEqual(body["symbol"] as? String, "QQQ")
        XCTAssertEqual(PriceAlert.direction(target: 600, current: 610), .below)
        XCTAssertEqual(PriceAlert.direction(target: 620, current: 610), .above)
        let m = try decode(PriceAlertMutationResponse.self, #"{"ok":true,"alert":{"id":"x","symbol":"SPY","target_price":1,"direction":"above","active":true,"created_at":""},"apns_sent":true}"#)
        XCTAssertEqual(m.alert?.id, "x"); XCTAssertEqual(m.apnsSent, true)
    }
}

final class DemoRound4Tests: XCTestCase {
    func testDemoFixtures() async throws {
        let svc = DemoMissionControlService(clock: { t0 })
        let hm = try await svc.positions().first { $0.id == "pos-qqq-calls" }
        XCTAssertEqual(hm?.quantity, 4); XCTAssertEqual(hm?.houseMoney()?.trimTargetPrice ?? 0, 6.40, accuracy: 1e-9)
        let cal = try await svc.fetchPortfolioCalendar(month: nil)
        XCTAssertFalse(cal.days.isEmpty); XCTAssertEqual(cal.summary.tradingDays, cal.days.count)
        XCTAssertEqual(cal.summary.netPnL, (cal.days.reduce(0) { $0 + $1.realizedPnL } * 100).rounded() / 100, accuracy: 0.011)
        let cat = try await svc.fetchCatalystCalendar(days: 30)
        XCTAssertTrue(cat.events.contains { $0.id == "demo-fomc" && $0.highVolatilityExpected })
        XCTAssertTrue(cat.events.contains { $0.symbol == "NVDA" && $0.category == .earnings })
        let i = try await svc.fetchMarketInternals()
        XCTAssertEqual(i.items.map(\.symbol), MarketInternalsResponse.symbolOrder)
        let a = try await svc.fetchPriceAlerts(symbol: "spy")
        XCTAssertEqual(a.alerts.count, 2)
        let new = try await svc.createPriceAlert(symbol: "spy", targetPrice: 612, direction: "above", label: "VWAP", note: nil)
        let n3 = try await svc.fetchPriceAlerts(symbol: "SPY").alerts.count; XCTAssertEqual(n3, 3)
        _ = try await svc.deletePriceAlert(id: new.id)
        let n2 = try await svc.fetchPriceAlerts(symbol: "SPY").alerts.count; XCTAssertEqual(n2, 2)
    }
}

final class Round4ClientTests: XCTestCase {
    func testRequestsPaths() throws {
        let c = try MissionControlClient(endpoint: "https://alena.example.com", apiKey: "k")
        let r = c.request(path: "/api/price-alerts", method: "DELETE", query: [URLQueryItem(name: "id", value: "a1")])
        XCTAssertEqual(r.url?.absoluteString, "https://alena.example.com/api/price-alerts?id=a1")
        XCTAssertEqual(r.httpMethod, "DELETE")
    }
}

/// Scripted Round 4 service for store tests.
private final class R4Service: MissionControlService, @unchecked Sendable {
    var alerts: [PriceAlert] = [PriceAlert(id: "a1", symbol: "SPY", targetPrice: 614.5, direction: .above, label: "ORB High")]
    var failDelete = false
    var months: [String?] = []
    func heartbeats() async throws -> [MachineHeartbeat] { [] }
    func market() async throws -> [MarketIndicators] { [] }
    func positions() async throws -> [PositionMonitor] { [] }
    func shadow() async throws -> [ShadowStrategy] { [] }
    func catalysts() async throws -> [NewsHeadline] { [] }
    func packets() async throws -> [EventPacket] { [] }
    func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: true, message: "", sentAt: Date()) }
    func fetchPortfolioCalendar(month: String?) async throws -> PortfolioCalendarResponse {
        months.append(month)
        return PortfolioCalendarResponse(month: month ?? "2026-12", days: [PortfolioCalendarDay(date: "2026-12-01", realizedPnL: 10)])
    }
    func fetchCatalystCalendar(days: Int) async throws -> CatalystCalendarResponse {
        CatalystCalendarResponse(daysAhead: days, events: [CatalystEvent(id: "c", date: "2026-12-29", title: "CPI", category: .macro, daysUntil: 2)])
    }
    func fetchMarketInternals() async throws -> MarketInternalsResponse {
        MarketInternalsResponse(regime: .riskOn, items: [MarketInternalItem(symbol: "^VIX", label: "VIX", group: "macro", changePct: -2)])
    }
    func fetchPriceAlerts(symbol: String?) async throws -> PriceAlertsResponse {
        PriceAlertsResponse(alerts: alerts.filter { symbol == nil || $0.symbol == symbol!.uppercased() })
    }
    func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String?, note: String?) async throws -> PriceAlert {
        let a = PriceAlert(id: "a\(alerts.count + 1)", symbol: symbol, targetPrice: targetPrice, direction: PriceAlertDirection(rawValue: direction)!, label: label)
        alerts.append(a); return a
    }
    func deletePriceAlert(id: String) async throws -> String {
        if failDelete { throw MissionControlError.http(500) }
        alerts.removeAll { $0.id == id }; return id
    }
}

@MainActor
final class Round4StoreTests: XCTestCase {
    private func store(_ svc: R4Service) -> MissionControlStore {
        MissionControlStore(defaults: UserDefaults(suiteName: "alena.r4.\(UUID())")!, secrets: InMemorySecretStore()) { _, _ in svc }
    }

    func testRefreshLoadsRound4Feeds() async {
        let svc = R4Service(); let s = store(svc)
        await s.refresh()
        XCTAssertEqual(s.marketInternals.regime, .riskOn); XCTAssertEqual(s.catalystCalendar.events.count, 1)
        XCTAssertEqual(s.portfolioCalendar.month, "2026-12"); XCTAssertEqual(s.priceAlerts.count, 1)
        await s.fetchPortfolioCalendar(month: "2026-11")
        XCTAssertEqual(s.portfolioCalendar.month, "2026-11"); XCTAssertEqual(svc.months.last, "2026-11")
    }

    func testAlertCreateDeleteAndRevert() async {
        let svc = R4Service(); let s = store(svc)
        await s.fetchPriceAlerts()
        let a = await s.createPriceAlert(symbol: "qqq", targetPrice: 545, direction: "above", label: "Resistance")
        XCTAssertNotNil(a); XCTAssertEqual(s.priceAlerts(for: "QQQ").count, 1); XCTAssertEqual(s.priceAlerts.count, 2)
        let ok = await s.deletePriceAlert(id: "a1")
        XCTAssertTrue(ok); XCTAssertEqual(s.priceAlerts.map(\.id), [a!.id])
        svc.failDelete = true
        let bad = await s.deletePriceAlert(id: a!.id)
        XCTAssertFalse(bad); XCTAssertEqual(s.priceAlerts.count, 1, "failed delete restores the alert"); XCTAssertNotNil(s.priceAlertError)
    }

    func testSymbolFetchMerges() async {
        let svc = R4Service(); let s = store(svc)
        _ = await s.createPriceAlert(symbol: "QQQ", targetPrice: 540, direction: "below")
        await s.fetchPriceAlerts(symbol: "SPY")
        XCTAssertEqual(Set(s.priceAlerts.map(\.symbol)), ["SPY", "QQQ"])
    }

    func testDemoStoreRound4() async {
        let s = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r4.\(UUID())")!, secrets: InMemorySecretStore())
        await s.refresh()
        XCTAssertEqual(s.marketInternals.items.count, 7); XCTAssertFalse(s.catalystCalendar.events.isEmpty)
        XCTAssertFalse(s.portfolioCalendar.days.isEmpty); XCTAssertFalse(s.priceAlerts.isEmpty)
        XCTAssertTrue(s.snapshot.positions.contains { $0.houseMoney() != nil && $0.isOption })
        s.stopPolling()
    }
}
