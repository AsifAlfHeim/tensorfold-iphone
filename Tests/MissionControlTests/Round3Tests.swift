import XCTest
@testable import MissionControl

final class Round3DecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testTickerDetailFullPayload() throws {
        let json = #"""
        {"symbol":"spy","in_watchlist":true,"is_core":true,
         "snapshot":{"symbol":"SPY","price":"612.40","open":610.1,"prev_close":609.5,"day_change":2.9,"day_change_pct":0.48,
           "day_high":613,"day_low":608.8,"volume":"81234567","rvol":1.4,"atr":3.1,"rsi_14":58.2,"macd":0.4,"macd_signal":0.3,
           "macd_hist":0.1,"trend_strength":31,"vwap":611.2,"ema9":611.9,"ema20":610.8,"orb_high":612,"orb_low":609,
           "support":608,"resistance":615,"key_levels":[{"label":"PDH","price":"614.2"},{"label":"bad"}],"updated_at":"2026-12-24T14:31:00.123Z"},
         "news":[{"id":7,"title":"Fed holds","source":"Reuters","url":"https://x","published_at":"2026-12-24 13:00:00+00",
                  "sentiment":"Bullish","impact_score":"0.7","predicted_impact":"SPY +0.4%","symbols":["spy"]},{"nope":1}],
         "shadow":{"symbol":"SPY","strategies":[{"strategy":"ORB","trades":10,"wins":6,"losses":4,"win_rate":0.6,"total_pnl":"120.5",
                   "avg_pnl":12.05,"profit_factor":1.8,"status":"active"}],"total_trades":10,"total_pnl":120.5,"win_rate":60},
         "positions":[{"id":1,"symbol":"SPY","side":"long","quantity":2,"avg_entry":"611.2","target":616,"stop":609.4}]}
        """#
        let r = try decode(TickerDetailResponse.self, json)
        XCTAssertEqual(r.symbol, "SPY"); XCTAssertTrue(r.inWatchlist); XCTAssertTrue(r.isCore)
        XCTAssertEqual(r.snapshot?.price, 612.40); XCTAssertEqual(r.snapshot?.volume, 81_234_567)
        XCTAssertEqual(r.snapshot?.rsi14, 58.2); XCTAssertEqual(r.snapshot?.keyLevels.count, 1)
        XCTAssertNotNil(r.snapshot?.updatedAt)
        XCTAssertEqual(r.news.count, 1); XCTAssertEqual(r.news[0].id, "7"); XCTAssertEqual(r.news[0].sentiment, "bullish")
        XCTAssertEqual(r.news[0].impactScore, 0.7); XCTAssertEqual(r.news[0].symbols, ["SPY"]); XCTAssertNotNil(r.news[0].publishedAt)
        XCTAssertEqual(r.shadow?.strategies.first?.winRatePct ?? 0, 60, accuracy: 1e-9)
        XCTAssertEqual(r.shadow?.totalPnL, 120.5)
        XCTAssertEqual(r.positions.count, 1)
    }

    func testTickerDetailMinimalAndNullSnapshot() throws {
        let r = try decode(TickerDetailResponse.self, #"{"symbol":"TSLA","snapshot":null,"news":null}"#)
        XCTAssertEqual(r.symbol, "TSLA"); XCTAssertNil(r.snapshot); XCTAssertTrue(r.news.isEmpty)
        XCTAssertNil(r.shadow); XCTAssertTrue(r.positions.isEmpty); XCTAssertFalse(r.isCore)
        XCTAssertTrue(try decode(TickerDetailResponse.self, #"{"symbol":"QQQ"}"#).isCore)
        let s = TickerSnapshot(symbol: "X", price: 110, prevClose: 100)
        XCTAssertEqual(s.resolvedChange, 10); XCTAssertEqual(s.resolvedChangePct, 10)
    }

    func testBriefsEmptyAndPopulatedWithFlexibleMetrics() throws {
        let e = try decode(BriefsResponse.self, #"{"latest_pre_market":null,"latest_post_close":null,"briefs":[]}"#)
        XCTAssertTrue(e.isEmpty); XCTAssertNil(e.latestPreMarket); XCTAssertTrue(e.dates.isEmpty)
        XCTAssertTrue(try decode(BriefsResponse.self, "{}").isEmpty)
        XCTAssertEqual(BriefType.preMarket.waitingText, "Waiting for 9:00 AM ET Pre-Market Game Plan")
        XCTAssertEqual(BriefType.postClose.waitingText, "Waiting for 3:25 PM ET Post-Close Replay")

        let json = #"""
        {"latest_pre_market":{"id":1,"date":"2026-12-24","type":"pre_market","title":"Game Plan","regime":"trend_up","summary":"Bid",
           "bullets":["a","b"],"focus_symbols":["spy","nvda"],"metrics":{"vix":14.2,"bias":"Bullish","ok":true,"none":null,"arr":[1,2],"obj":{"a":1}},
           "lessons":[],"source":"deepseek","created_at":"2026-12-24T14:00:00Z","updated_at":"2026-12-24T14:00:00Z"},
         "latest_post_close":null,
         "briefs":[{"id":"2","date":"2026-12-23","type":"post_close","title":"Replay","summary":"x","metrics":{"realized_pnl":"86.4"},"lessons":["l1"]},
                   {"id":"3","date":"2026-12-23","type":"weird"}]}
        """#
        let r = try decode(BriefsResponse.self, json)
        let p = try XCTUnwrap(r.latestPreMarket)
        XCTAssertEqual(p.id, "1"); XCTAssertEqual(p.focusSymbols, ["SPY", "NVDA"]); XCTAssertEqual(p.bullets.count, 2)
        XCTAssertEqual(p.metrics["vix"], .number(14.2)); XCTAssertEqual(p.metrics["bias"], .string("Bullish"))
        XCTAssertEqual(p.metrics["ok"], .bool(true)); XCTAssertEqual(p.metrics["none"], .null)
        XCTAssertEqual(p.metrics["arr"]?.display, "1, 2"); XCTAssertEqual(p.metrics["obj"]?.display, "a: 1")
        XCTAssertNil(p.metric("none")); XCTAssertEqual(p.metric("vix")?.doubleValue, 14.2)
        XCTAssertEqual(r.briefs.count, 1, "unknown brief types are dropped, not fatal")
        XCTAssertEqual(r.latestPostClose?.id, "2", "latest post-close falls back to the list")
        XCTAssertEqual(r.latestPostClose?.metrics["realized_pnl"]?.doubleValue, 86.4)
        XCTAssertEqual(r.dates, ["2026-12-24", "2026-12-23"])
        XCTAssertEqual(r.brief(.postClose, on: "2026-12-23")?.id, "2")
        XCTAssertNil(r.brief(.preMarket, on: "2026-12-23"))
    }

    func testDailyControlStateAndPostResponse() throws {
        let s = try decode(DailyControlState.self, #"""
        {"trading_date":"2026-12-24","paused_new_entries":"true","risk_preference":"Aggressive","note":null,
         "reroll_requested_at":"2026-12-24T14:05:00Z","reroll_acknowledged_at":null,"reroll_pending":1,"updated_by":"ios","updated_at":"2026-12-24T14:05:00Z"}
        """#)
        XCTAssertEqual(s.tradingDate, "2026-12-24"); XCTAssertTrue(s.pausedNewEntries); XCTAssertEqual(s.riskPreference, .aggressive)
        XCTAssertNil(s.note); XCTAssertTrue(s.rerollPending); XCTAssertNotNil(s.rerollRequestedDate)
        let d = try decode(DailyControlState.self, #"{"risk_preference":"bogus"}"#)
        XCTAssertEqual(d.riskPreference, .standard); XCTAssertFalse(d.pausedNewEntries); XCTAssertFalse(d.tradingDate.isEmpty)

        let post = try decode(DailyControlPostResponse.self, #"{"ok":true,"control":{"trading_date":"2026-12-24","paused_new_entries":false,"risk_preference":"conservative","reroll_pending":false}}"#)
        XCTAssertTrue(post.ok); XCTAssertEqual(post.control.riskPreference, .conservative)
        let bare = try MissionControlClient.decodeControl(Data(#"{"trading_date":"2026-12-25","risk_preference":"standard"}"#.utf8))
        XCTAssertEqual(bare.tradingDate, "2026-12-25")

        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DailyControlUpdate(riskPreference: .aggressive, rerollPlan: true))) as! [String: Any]
        XCTAssertEqual(body["risk_preference"] as? String, "aggressive"); XCTAssertEqual(body["reroll_plan"] as? Bool, true)
        XCTAssertNil(body["paused_new_entries"]); XCTAssertNil(body["note"])
        let rt = try decode(DailyControlState.self, String(decoding: JSONEncoder().encode(s), as: UTF8.self))
        XCTAssertEqual(rt, s)
    }

    func testClientRound3Endpoints() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { req in
            let path = req.url!.path
            if path == "/api/ticker/NVDA" { return (200, Data(#"{"symbol":"NVDA","in_watchlist":false,"is_core":false,"news":[],"positions":[]}"#.utf8)) }
            if path == "/api/briefs" { return (200, Data(#"{"latest_pre_market":null,"latest_post_close":null,"briefs":[]}"#.utf8)) }
            if path == "/api/control" && req.httpMethod == "POST" {
                return (200, Data(#"{"ok":true,"control":{"trading_date":"2026-12-24","paused_new_entries":true,"risk_preference":"standard","reroll_pending":false}}"#.utf8))
            }
            if path == "/api/control" { return (200, Data(#"{"trading_date":"2026-12-24","risk_preference":"conservative"}"#.utf8)) }
            return (404, Data())
        }
        let c = try MissionControlClient(endpoint: "https://alena.example.com", apiKey: "k", session: StubProtocol.session())
        let td = try await c.fetchTickerDetail(symbol: "nvda"); XCTAssertEqual(td.symbol, "NVDA")
        let br = try await c.fetchBriefs(limit: 14); XCTAssertTrue(br.isEmpty)
        XCTAssertEqual(StubProtocol.seen.last?.url?.query, "limit=14")
        let dc = try await c.fetchDailyControl(date: "2026-12-24"); XCTAssertEqual(dc.riskPreference, .conservative)
        XCTAssertEqual(StubProtocol.seen.last?.url?.query, "date=2026-12-24")
        let s = try await c.updateDailyControl(DailyControlUpdate(pausedNewEntries: true))
        XCTAssertTrue(s.pausedNewEntries)
        let sent = try JSONSerialization.jsonObject(with: StubProtocol.seen.last!.httpBody!) as! [String: Any]
        XCTAssertEqual(sent["paused_new_entries"] as? Bool, true); XCTAssertEqual(sent.count, 1)
    }
}

final class Round3DemoServiceTests: XCTestCase {
    func testDemoTickerBriefsAndControl() async throws {
        DemoControlBox.shared.reset()
        let svc = DemoMissionControlService()
        for sym in ["SPY", "QQQ", "NVDA"] {
            let d = try await svc.fetchTickerDetail(symbol: sym.lowercased())
            XCTAssertEqual(d.symbol, sym); XCTAssertNotNil(d.snapshot?.price); XCTAssertFalse(d.news.isEmpty)
            XCTAssertTrue(d.inWatchlist)
        }
        let spy = try await svc.fetchTickerDetail(symbol: "SPY"), nvda = try await svc.fetchTickerDetail(symbol: "NVDA")
        XCTAssertTrue(spy.isCore); XCTAssertFalse(spy.positions.isEmpty); XCTAssertNotNil(spy.shadow); XCTAssertNil(nvda.shadow)

        let b = try await svc.fetchBriefs(limit: 14)
        XCTAssertNotNil(b.latestPreMarket); XCTAssertNotNil(b.latestPostClose); XCTAssertGreaterThanOrEqual(b.dates.count, 2)
        XCTAssertEqual(b.latestPreMarket?.focusSymbols, ["SPY", "QQQ", "NVDA"])

        let c0 = try await svc.fetchDailyControl(date: nil)
        XCTAssertFalse(c0.pausedNewEntries); XCTAssertEqual(c0.riskPreference, .standard)
        let c1 = try await svc.updateDailyControl(DailyControlUpdate(pausedNewEntries: true, riskPreference: .conservative, note: "Light day"))
        XCTAssertTrue(c1.pausedNewEntries); XCTAssertEqual(c1.riskPreference, .conservative); XCTAssertEqual(c1.note, "Light day")
        let c2 = try await svc.updateDailyControl(DailyControlUpdate(rerollPlan: true))
        XCTAssertNotNil(c2.rerollRequestedAt); XCTAssertNotNil(c2.rerollAcknowledgedAt); XCTAssertTrue(c2.pausedNewEntries)
        DemoControlBox.shared.reset()
    }
}

/// Scripted Round 3 service for store tests.
private final class R3Service: MissionControlService, @unchecked Sendable {
    var control = DailyControlState(tradingDate: "2026-12-24")
    var failUpdates: Error?
    var updates: [DailyControlUpdate] = []
    func heartbeats() async throws -> [MachineHeartbeat] { [] }
    func market() async throws -> [MarketIndicators] { [] }
    func positions() async throws -> [PositionMonitor] { [] }
    func shadow() async throws -> [ShadowStrategy] { [] }
    func catalysts() async throws -> [NewsHeadline] { [] }
    func packets() async throws -> [EventPacket] { [] }
    func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: true, message: "", sentAt: Date()) }
    func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse { TickerDetailResponse(symbol: symbol, inWatchlist: true) }
    func fetchBriefs(limit: Int) async throws -> BriefsResponse {
        BriefsResponse(latestPreMarket: DailyBrief(id: "1", date: "2026-12-24", type: .preMarket, title: "GP", summary: "s"))
    }
    func fetchDailyControl(date: String?) async throws -> DailyControlState { control }
    func updateDailyControl(_ u: DailyControlUpdate) async throws -> DailyControlState {
        updates.append(u)
        if let e = failUpdates { throw e }
        control = u.applied(to: control)
        if u.rerollPlan == true { control.rerollPending = true }
        return control
    }
}

@MainActor
final class Round3StoreTests: XCTestCase {
    private func store(_ svc: R3Service) -> MissionControlStore {
        MissionControlStore(defaults: UserDefaults(suiteName: "alena.r3.\(UUID())")!, secrets: InMemorySecretStore()) { _, _ in svc }
    }

    func testRefreshLoadsBriefsAndControl() async {
        let svc = R3Service(); svc.control.riskPreference = .aggressive
        let s = store(svc)
        XCTAssertTrue(s.briefs.isEmpty); XCTAssertEqual(s.dailyControl.riskPreference, .standard)
        await s.refresh()
        XCTAssertEqual(s.briefs.latestPreMarket?.id, "1"); XCTAssertEqual(s.dailyControl.riskPreference, .aggressive)
    }

    func testControlMutations() async {
        let svc = R3Service(); let s = store(svc)
        await s.setPausedNewEntries(true); XCTAssertTrue(s.dailyControl.pausedNewEntries)
        await s.setRiskPreference(.conservative); XCTAssertEqual(s.dailyControl.riskPreference, .conservative)
        await s.saveDailyNote("  CPI day  "); XCTAssertEqual(s.dailyControl.note, "CPI day")
        await s.requestRerollPlan(); XCTAssertTrue(s.dailyControl.rerollPending); XCTAssertNotNil(s.dailyControl.rerollRequestedAt)
        XCTAssertFalse(s.isUpdatingControl); XCTAssertNil(s.controlError)
        XCTAssertEqual(svc.updates.count, 4); XCTAssertEqual(svc.updates[3].rerollPlan, true)
    }

    func testControlFailureRevertsAndCancellationIsSilent() async {
        let svc = R3Service(); let s = store(svc)
        svc.failUpdates = MissionControlError.http(500)
        await s.setPausedNewEntries(true)
        XCTAssertFalse(s.dailyControl.pausedNewEntries); XCTAssertNotNil(s.controlError)
        svc.failUpdates = URLError(.cancelled)
        await s.setRiskPreference(.aggressive)
        XCTAssertNotNil(s.controlError, "previous error untouched; cancellation adds none")
        XCTAssertFalse(s.isUpdatingControl)
    }

    func testTickerDetailLoading() async {
        let s = store(R3Service())
        XCTAssertNil(s.tickerDetail("spy"))
        let ok = await s.loadTickerDetail(symbol: "spy")
        XCTAssertTrue(ok); XCTAssertEqual(s.tickerDetail("SPY")?.symbol, "SPY"); XCTAssertEqual(s.tickerDetails.count, 1)
    }

    func testDemoStoreRound3() async {
        DemoControlBox.shared.reset()
        let s = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r3.\(UUID())")!, secrets: InMemorySecretStore())
        await s.refresh()
        XCTAssertNotNil(s.briefs.latestPreMarket); XCTAssertNotNil(s.briefs.latestPostClose)
        await s.loadTickerDetail(symbol: "QQQ"); XCTAssertNotNil(s.tickerDetail("QQQ")?.snapshot)
        s.stopPolling(); DemoControlBox.shared.reset()
    }
}
