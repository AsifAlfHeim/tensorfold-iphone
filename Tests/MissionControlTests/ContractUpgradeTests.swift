import Foundation
import XCTest
@testable import MissionControl

/// Shared API contracts: temp_c null, SPY default + VIX exclusion, /api/focus, 3:15 PM ET closeout, 5-tab bar.
final class ContractUpgradeTests: XCTestCase {

    // MARK: temp_c / thermal_state

    func testTempNullDecodesAsNilAndRendersDash() throws {
        let json = #"{"machines":[{"machine_id":"studio","last_seen":"2026-12-26T15:00:00Z","cpu_pct":12,"ram_pct":40,"temp_c":null,"thermal_state":"serious"}]}"#
        let beats: [MachineHeartbeat] = try MissionControlClient.decodeList(Data(json.utf8), keys: ["machines"])
        XCTAssertNil(beats[0].tempC)
        XCTAssertEqual(beats[0].tempText, "—")
        XCTAssertNotEqual(beats[0].tempText, "0°C")
        XCTAssertEqual(beats[0].thermalState, .serious)
        XCTAssertTrue(beats[0].thermalState!.isElevated)
    }

    func testTempMissingAndPresentFormatting() throws {
        let json = #"[{"machine_id":"proled","last_seen":"2026-12-26T15:00:00Z","temp_c":48.64},{"machine_id":"rogster","last_seen":"2026-12-26T15:00:00Z","thermal_state":"bogus"}]"#
        let beats: [MachineHeartbeat] = try MissionControlClient.decodeList(Data(json.utf8), keys: ["machines"])
        XCTAssertEqual(beats[0].tempText, "48.6°C")
        XCTAssertNil(beats[1].tempC); XCTAssertNil(beats[1].thermalState)
        XCTAssertEqual(TelemetryFormat.temperature(nil), "—")
        XCTAssertEqual(TelemetryFormat.temperature(0), "0.0°C") // a real 0 reading is still a reading
        XCTAssertFalse(ThermalState.nominal.isElevated)
    }

    // MARK: Market default + ordering

    private func ind(_ s: String) -> MarketIndicators {
        MarketIndicators(symbol: s, price: 1, vwap: 1, orbHigh: 1, orbLow: 1, ema9: 1, ema20: 1, rvol: 1, atr: 1, regime: .range, asOf: Date())
    }

    func testMarketOrdersSpyQqqFirstAndDefaultsToSpy() {
        let list = [ind("VIX"), ind("NVDA"), ind("QQQ"), ind("SPY")]
        XCTAssertEqual(MarketSymbols.ordered(list).map(\.symbol), ["SPY", "QQQ", "VIX", "NVDA"])
        XCTAssertEqual(MarketSymbols.selected(list, persisted: nil)?.symbol, "SPY")
        XCTAssertEqual(MarketSymbols.selected(list, persisted: "GONE")?.symbol, "SPY")
        XCTAssertEqual(MarketSymbols.selected(list, persisted: "nvda")?.symbol, "NVDA")
        XCTAssertEqual(MarketSymbols.selected([ind("VIX"), ind("QQQ")], persisted: nil)?.symbol, "QQQ")
    }

    // MARK: Shadow VIX exclusion

    func testShadowExcludesVix() {
        func s(_ id: String, _ name: String, trades: [String] = []) -> ShadowStrategy {
            ShadowStrategy(id: id, name: name, summary: "", virtualPnL: 0, winRate: 0, maxDrawdown: 0,
                           trades: trades.enumerated().map { ShadowTrade(id: "\($0.offset)", symbol: $0.element, side: .long, entry: 1, exit: 1, pnl: 0, closedAt: Date()) })
        }
        let input = [s("orb:spy", "ORB SPY"), s("orb:vix", "ORB VIX"), s("ema:VIX", "EMA 9/20 Trend"), s("vwap:qqq", "VWAP Reclaim QQQ"),
                     s("vwap-vix", "VWAP Reclaim"), s("mixed", "EMA 9/20 Trend", trades: ["SPY", "VIX"]), s("vixonly", "x", trades: ["VIX"])]
        let out = ShadowLeaderboard.spyQqqOnly(input)
        XCTAssertEqual(out.map(\.id), ["orb:spy", "vwap:qqq", "mixed"])
        XCTAssertEqual(out.last?.trades.map(\.symbol), ["SPY"])
    }

    func testSnapshotNormalizationAppliesContracts() async throws {
        let snap = try await DemoMissionControlService().snapshot()
        XCTAssertEqual(Array(snap.indicators.prefix(2)).map(\.symbol), ["SPY", "QQQ"])
        XCTAssertFalse(snap.shadow.contains { $0.trades.contains { $0.symbol == "VIX" } })
        XCTAssertFalse(snap.focus.items.isEmpty)
    }

    // MARK: /api/focus

    func testFocusDecodingAndOrdering() throws {
        let json = #"""
        {"items":[
          {"symbol":"nvda","price":"187.2","change_pct":-1.2,"catalyst":"Export rule","predicted_direction":"volatile","confidence":null,
           "day_type_fit":"Mixed","levels":{"vwap":187.6,"orb_high":null},"playbook_strategy":"VWAP Reclaim","source":"watcher","notes":"","updated_at":"2026-12-26T15:10:00Z"},
          {"symbol":"QQQ","price":null,"change_pct":null,"catalyst":"","predicted_direction":"bearish","confidence":0.62,
           "day_type_fit":"Calm/Range","levels":{},"playbook_strategy":"EMA 9/20 Trend","source":"watcher","notes":"","updated_at":"2026-12-26T15:00:00Z"},
          {"symbol":"SPY","price":612.4,"change_pct":0.42,"catalyst":"CPI","predicted_direction":"bullish","confidence":71,
           "day_type_fit":"Trend/Catalyst","levels":{"vwap":611.1,"orb_high":613.2,"orb_low":610.8,"support":609.5,"resistance":615},
           "playbook_strategy":"ORB","source":"brokerage_manager","notes":"A+ setup","updated_at":"2026-12-26T14:00:00.123Z"},
          {"price":1}
        ],"updated_at":"2026-12-26T15:10:00Z"}
        """#
        let feed = try MissionControlClient.decodeFocus(Data(json.utf8))
        XCTAssertEqual(feed.items.map(\.symbol), ["SPY", "QQQ", "NVDA"])   // BM first, then SPY/QQQ, then newest; bad row dropped
        let spy = feed.items[0], qqq = feed.items[1], nvda = feed.items[2]
        XCTAssertEqual(spy.source, .brokerageManager); XCTAssertEqual(spy.dayTypeFit, .trendCatalyst)
        XCTAssertEqual(spy.levels.resistance, 615); XCTAssertEqual(spy.confidence, 71)
        XCTAssertEqual(qqq.confidence ?? 0, 62, accuracy: 0.001)            // 0..1 scaled to 0..100
        XCTAssertNil(qqq.price); XCTAssertNil(qqq.changePct); XCTAssertTrue(qqq.levels.isEmpty)
        XCTAssertEqual(qqq.predictedDirection, .bearish); XCTAssertEqual(qqq.dayTypeFit, .calmRange)
        XCTAssertEqual(nvda.price, 187.2); XCTAssertNil(nvda.confidence); XCTAssertEqual(nvda.confidenceText, "—")
        XCTAssertEqual(nvda.predictedDirection, .volatile); XCTAssertNil(nvda.levels.orbHigh)
        XCTAssertNotNil(feed.updatedAt)
    }

    func testFocusEndpointPathAndAuth() async throws {
        StubProtocol.handler = { _ in (200, Data(#"{"items":[],"updated_at":null}"#.utf8)) }
        StubProtocol.seen = []
        let c = try MissionControlClient(endpoint: "https://alena.example.com", apiKey: "k", session: StubProtocol.session())
        let feed = try await c.focus()
        XCTAssertTrue(feed.items.isEmpty)
        let req = try XCTUnwrap(StubProtocol.seen.last)
        XCTAssertEqual(req.url?.path, "/api/focus")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer k")
    }

    // MARK: 3:15 PM ET closeout

    private func et(_ s: String) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = CloseoutClock.zone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.date(from: s)!
    }

    func testCloseoutCountdownDuringSession() {
        XCTAssertEqual(CloseoutClock.status(at: et("2026-12-28 14:00:00")), .countingDown(remaining: 4800))   // Monday
        XCTAssertEqual(CloseoutClock.countdownText(4509), "1h 15m 09s")
        XCTAssertEqual(CloseoutClock.countdownText(65), "1m 05s")
        XCTAssertTrue(CloseoutClock.label(at: et("2026-12-28 15:14:00")).hasPrefix("Flat by 3:20 PM ET"))
        XCTAssertEqual(CloseoutClock.status(at: et("2026-12-28 15:30:00")), .pastCloseout)
    }

    func testCloseoutAfterHoursAndWeekend() {
        // Saturday -> Monday 9:30 ET; Friday after close -> Monday; Monday pre-market -> same day.
        XCTAssertEqual(CloseoutClock.status(at: et("2026-12-26 12:00:00")), .closed(nextSessionOpen: et("2026-12-28 09:30:00")))
        XCTAssertEqual(CloseoutClock.status(at: et("2026-12-25 16:30:00")), .closed(nextSessionOpen: et("2026-12-28 09:30:00")))
        XCTAssertEqual(CloseoutClock.status(at: et("2026-12-28 08:00:00")), .closed(nextSessionOpen: et("2026-12-28 09:30:00")))
        XCTAssertTrue(CloseoutClock.label(at: et("2026-12-26 12:00:00")).contains("next session Mon 9:30 AM ET"))
        // DST: July is EDT (UTC-4); 14:00 ET is 18:00Z.
        XCTAssertEqual(CloseoutClock.status(at: et("2026-07-15 14:00:00")), .countingDown(remaining: 4800))
    }

    // MARK: 5-tab bar, no "More"

    func testFiveTabsNoMoreOverflow() {
        XCTAssertEqual(MissionControlTab.primary, [.portfolio, .watchlist, .market, .focus, .fleet])
        XCTAssertLessThanOrEqual(MissionControlTab.primary.count, MissionControlTab.maxTabBarItems)
        XCTAssertFalse(MissionControlTab.primary.contains(.settings)); XCTAssertFalse(MissionControlTab.primary.contains(.news))
        XCTAssertFalse(MissionControlTab.primary.contains(.shadow))
        XCTAssertEqual(MissionControlTab.primary.map(\.systemImage),
                       ["briefcase.fill", "list.star", "chart.xyaxis.line", "scope", "desktopcomputer"])
        XCTAssertEqual(Set(MissionControlTab.primary).count, 5)
    }

    @MainActor func testSelectNewsLandsOnFocusSegmentAndSurvivesPostureChanges() {
        let c = LayoutCoordinator(defaults: nil)
        c.select(.news)
        XCTAssertEqual(c.nav.tab, .focus); XCTAssertEqual(c.nav.focusPane, .news)
        c.select(.settings)                       // a sheet, never a tab
        XCTAssertEqual(c.nav.tab, .focus)
        for size in [CGSize(width: 390, height: 840), CGSize(width: 951, height: 669), CGSize(width: 951, height: 400), CGSize(width: 669, height: 951)] {
            c.update(size: size)
            XCTAssertEqual(c.nav.tab, .focus); XCTAssertEqual(c.nav.focusPane, .news)
        }
        XCTAssertEqual(NavigationState(tab: .settings).tab, .portfolio)
    }

    func testLegacyPersistedSettingsTabMapsIntoBar() throws {
        let s = try JSONDecoder().decode(NavigationState.self, from: Data(#"{"tab":"settings"}"#.utf8))
        XCTAssertTrue(s.tab.isPrimary)
        let round = try JSONDecoder().decode(NavigationState.self, from: JSONEncoder().encode(NavigationState(tab: .focus, focusPane: .news)))
        XCTAssertEqual(round.focusPane, .news)
    }
}

final class TradeFollowingTests: XCTestCase {
    func testTradeFeedFiltersAndStrategyStats() {
        let t = [
            PortfolioTrade(id: "1", symbol: "SPY", strategy: "ORB", pnl: 40, outcome: "win", closedAt: Date(timeIntervalSince1970: 300)),
            PortfolioTrade(id: "2", symbol: "QQQ", strategy: "ORB", pnl: -20, outcome: "loss", closedAt: Date(timeIntervalSince1970: 200)),
            PortfolioTrade(id: "3", symbol: "SPY", strategy: "VWAP Reclaim", entryPrice: 600, openedAt: Date(timeIntervalSince1970: 400)),
        ]
        XCTAssertEqual(TradeFeed.filtered(t, .all).map(\.id), ["3", "1", "2"])
        XCTAssertEqual(TradeFeed.filtered(t, .wins).map(\.id), ["1"])
        XCTAssertEqual(TradeFeed.filtered(t, .losses).map(\.id), ["2"])
        XCTAssertEqual(TradeFeed.filtered(t, .open).map(\.id), ["3"])
        XCTAssertEqual(TradeFeed.filtered(t, .all, strategy: "ORB").count, 2)
        let stats = TradeFeed.stats(t)
        XCTAssertEqual(stats.map(\.strategy), ["ORB"])          // open trade has no P&L yet: no fake row
        XCTAssertEqual(stats[0].winRatePct, 50); XCTAssertEqual(stats[0].netPnL, 20)
        XCTAssertNil(StrategyStats(strategy: "x", closed: 0, wins: 0, netPnL: 0).winRatePct)
    }

    func testPositionHouseMoneyAndNoFakePct() {
        var p = PositionMonitor(id: "p", symbol: "SPY", side: .long, quantity: 2, entry: 600, last: 603, target: 606, stop: 597)
        XCTAssertTrue(p.isHouseMoney); XCTAssertEqual(p.initialRiskUSD, 6)
        XCTAssertEqual(p.unrealizedPct ?? 0, 0.5, accuracy: 0.0001)
        p.lastIsLive = false
        XCTAssertNil(p.unrealizedPct); XCTAssertFalse(p.isHouseMoney)
    }
}
