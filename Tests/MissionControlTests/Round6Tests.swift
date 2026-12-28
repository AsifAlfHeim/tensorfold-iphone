import XCTest
@testable import MissionControl

final class Round6Tests: XCTestCase {
    private func et(_ s: String) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = FlatCloseoutClock.zone
        f.dateFormat = "yyyy-MM-dd HH:mm"; return f.date(from: s)!
    }

    // MARK: Themes

    func testProThemesFiveSelectableWithTitles() {
        XCTAssertEqual(AlenaProTheme.allCases.map(\.rawValue), ["oled", "obsidian", "emerald", "amber", "slate"])
        XCTAssertEqual(AlenaProTheme.allCases.map(\.title),
                       ["OLED Pure Black", "Obsidian Terminal", "Midnight Emerald", "Bloomberg Amber", "Slate Glass"])
        XCTAssertEqual(AlenaProTheme.storageKey, "alena.theme")
        XCTAssertEqual(AlenaProTheme.stored(nil), .oled)
        XCTAssertEqual(AlenaProTheme.stored("bogus"), .oled)
        XCTAssertEqual(AlenaProTheme.stored("amber"), .amber)
        XCTAssertTrue(AlenaProTheme.allCases.allSatisfy { $0.id == $0.rawValue })
    }

    // MARK: 5-tab IA

    func testWatchlistTabAndFiveTabLimit() {
        XCTAssertEqual(MissionControlTab.primary, [.portfolio, .watchlist, .market, .focus, .fleet])
        XCTAssertEqual(MissionControlTab.primary.count, MissionControlTab.maxTabBarItems)
        XCTAssertTrue(MissionControlTab.watchlist.isPrimary)
        XCTAssertFalse(MissionControlTab.shadow.isPrimary)
        XCTAssertEqual(MissionControlTab.shadow.hostTab, .focus)
        XCTAssertEqual(FocusPane.allCases.map(\.title), ["Plan", "News", "Shadow"])
    }

    @MainActor func testShadowDeepLinkOpensFocusShadowSegment() {
        let c = LayoutCoordinator()
        c.select(.shadow)
        XCTAssertEqual(c.nav.tab, .focus); XCTAssertEqual(c.nav.focusPane, .shadow)
        c.select(.watchlist); XCTAssertEqual(c.nav.tab, .watchlist)
        let s = NavigationState(tab: .shadow)
        XCTAssertEqual(s.tab, .focus); XCTAssertEqual(s.focusPane, .shadow)
        // Legacy persisted top-level Shadow decodes onto Focus > Shadow.
        let legacy = Data(#"{"tab":"shadow","focusPane":"focus"}"#.utf8)
        let d = try! JSONDecoder().decode(NavigationState.self, from: legacy)
        XCTAssertEqual(d.tab, .focus); XCTAssertEqual(d.focusPane, .shadow)
    }

    @MainActor func testKeyboardSizedHeightNeverChangesCompactPosture() {
        // Duo closed 466x678; the layout reads the keyboard-ignoring size, but even a squashed height stays compact.
        let c = LayoutCoordinator()
        c.update(size: CGSize(width: 466, height: 678))
        let n = c.postureChanges
        c.update(size: CGSize(width: 466, height: 330))
        XCTAssertEqual(c.posture, .compact); XCTAssertEqual(c.postureChanges, n)
    }

    // MARK: History

    func testTickerHistoryDecodingMultiLegAndFilters() throws {
        let json = """
        {"items":[
          {"id":"1","symbol":"spy","event_type":"traded","asset_class":"option","price":"0.42","strategy":"0DTE Credit Spread",
           "legs":[{"side":"sell","right":"call","strike":600,"expiry":"2026-12-28","qty":1},
                   {"side":"buy","type":"call","strike":"602","qty":1}],"created_at":"2026-12-27T15:00:00Z"},
          {"id":2,"symbol":"QQQ","event_type":"viewed","asset_class":"etf","ts":"2026-12-27T16:00:00.123Z"},
          {"symbol":"BTC","eventType":"viewed","assetClass":"crypto","price":97450,"timestamp":1798387200}
        ]}
        """
        let r = try MissionControlCoding.decoder().decode(TickerHistoryResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.items.count, 3)
        let spy = try XCTUnwrap(r.items.first { $0.symbol == "SPY" })
        XCTAssertTrue(spy.isMultiLeg); XCTAssertEqual(spy.assetClass, .option); XCTAssertEqual(spy.price, 0.42)
        XCTAssertEqual(spy.legSummary, "-1 600C / +1 602C")
        XCTAssertEqual(r.items.first { $0.symbol == "QQQ" }?.id, "2")
        XCTAssertEqual(HistoryFilter.options.apply(r.items).map(\.symbol), ["SPY"])
        XCTAssertEqual(HistoryFilter.crypto.apply(r.items).map(\.symbol), ["BTC"])
        XCTAssertEqual(HistoryFilter.stocks.apply(r.items).map(\.symbol), ["QQQ"])
        XCTAssertEqual(HistoryFilter.viewed.apply(r.items).count, 2)
        XCTAssertEqual(HistoryFilter.traded.apply(r.items).count, 1)
        XCTAssertEqual(HistoryFilter.allCases.map(\.title), ["All", "Viewed", "Traded", "Options", "Stocks & ETFs", "Crypto"])
        // Bare arrays are accepted and capped at 100.
        let many = "[" + (0..<130).map { #"{"symbol":"S\#($0)","ts":\#(1_798_000_000 + $0)}"# }.joined(separator: ",") + "]"
        XCTAssertEqual(try MissionControlCoding.decoder().decode(TickerHistoryResponse.self, from: Data(many.utf8)).items.count, 100)
    }

    func testHistoryPostBody() throws {
        let body = try MissionControlClient.historyBody(symbol: "amd", eventType: "viewed", source: "ios")
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"event_type":"viewed","source":"ios","symbol":"AMD"}"#)
    }

    func testDemoHistoryIncludesRequiredMixAndRecordsViews() async throws {
        let demo = DemoMissionControlService()
        let h = try await demo.fetchHistory(limit: 100).items
        XCTAssertTrue(h.contains { $0.symbol == "SPY" && $0.isMultiLeg && $0.strategy?.contains("0DTE") == true })
        XCTAssertTrue(h.contains { $0.symbol == "QQQ" && $0.isMultiLeg })
        XCTAssertTrue(h.contains { $0.symbol == "NVDA" && $0.assetClass == .option && $0.legs.count == 1 })
        XCTAssertTrue(h.contains { $0.symbol == "BTC" && $0.assetClass == .crypto })
        XCTAssertTrue(h.contains { $0.assetClass == .etf })
        try await demo.recordHistory(symbol: "amd", eventType: "viewed", source: "ios")
        let after = try await demo.fetchHistory(limit: 100).items
        XCTAssertEqual(after.first?.symbol, "AMD")
    }

    // MARK: Extended-hours sessions

    func testMarketBarSessionDecodingAndSummary() throws {
        let json = """
        {"symbol":"spy","range":"1d","currentSession":"after_hours","extendedHours":{"enabled":true},
         "bars":[{"ts":"2026-12-28T13:00:00Z","close":600,"session":"pre"},
                 {"ts":"2026-12-28T15:00:00Z","close":601,"session":"regular"},
                 {"ts":"2026-12-28T21:30:00Z","close":602,"session":"post"},
                 {"ts":"2026-12-29T02:00:00Z","close":603,"session":"overnight"},
                 {"ts":"2026-12-28T15:05:00Z","close":601}]}
        """
        let r = try MissionControlCoding.decoder().decode(MarketBarsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.currentSession, "post"); XCTAssertEqual(r.extendedHours, true)
        XCTAssertEqual(r.bars.map(\.session), ["pre", "regular", nil, "post", "overnight"])
        XCTAssertEqual(r.bars[2].resolvedSession, .regular)   // derived from ET clock (10:05 AM)
        XCTAssertEqual(r.sessionBands.map(\.session), [.pre, .post, .overnight])
        XCTAssertEqual(r.flatDeadlines.count, 1)
        // Older payloads without session still decode.
        let old = try MissionControlCoding.decoder().decode(MarketBarsResponse.self, from: Data(#"{"bars":[{"ts":0,"close":1}]}"#.utf8))
        XCTAssertNil(old.bars[0].session); XCTAssertNil(old.currentSession)
    }

    func testSessionClockET() {
        XCTAssertEqual(MarketSession.at(et("2026-12-28 05:00")), .pre)
        XCTAssertEqual(MarketSession.at(et("2026-12-28 09:30")), .regular)
        XCTAssertEqual(MarketSession.at(et("2026-12-28 16:30")), .post)
        XCTAssertEqual(MarketSession.at(et("2026-12-28 21:00")), .overnight)
        XCTAssertEqual(MarketSession.at(et("2026-12-29 02:00")), .overnight)
        XCTAssertEqual(MarketSession.at(et("2026-12-26 12:00")), .closed)   // Saturday
        XCTAssertEqual(MarketSession.at(et("2027-01-01 21:00")), .closed)   // Friday night
        XCTAssertEqual(MarketSession.at(et("2026-12-27 21:00")), .overnight) // Sunday night
        XCTAssertEqual(MarketSession.allCases.map(\.pillLabel), ["EXTENDED", "LIVE", "EXTENDED", "OVERNIGHT", "CLOSED"])
        XCTAssertEqual(MarketSession.pre.chartTag, "PRE"); XCTAssertEqual(MarketSession.post.chartTag, "AH")
        XCTAssertEqual(MarketSession.overnight.chartTag, "OVN"); XCTAssertNil(MarketSession.regular.chartTag)
    }

    func testDemoBarsIncludeExtendedHours() async throws {
        let monday3pm = et("2026-12-28 19:00")
        let demo = DemoMissionControlService(clock: { monday3pm })
        let r = try await demo.marketBars(symbol: "SPY", range: .oneDay)
        let sessions = Set(r.bars.compactMap(\.session))
        XCTAssertTrue(sessions.isSuperset(of: ["pre", "regular", "post"]))
        XCTAssertTrue(r.sessionBands.contains { $0.session == .pre })
        XCTAssertFalse(r.flatDeadlines.isEmpty)
    }

    // MARK: Layout + formatting

    func testLayoutInsetsAndCompactHeader() {
        XCTAssertEqual(LayoutMetrics.horizontalInset(width: 360), 12)
        XCTAssertEqual(LayoutMetrics.horizontalInset(width: 430), 16)
        XCTAssertEqual(LayoutMetrics.horizontalInset(width: 900), 22)
        XCTAssertTrue(LayoutMetrics.isCompactHeader(width: 400)); XCTAssertFalse(LayoutMetrics.isCompactHeader(width: 430))
    }

    func testCurrencyGrouping() {
        XCTAssertEqual(Fmt.money(1842.5), "+$1,842.50")
        XCTAssertEqual(Fmt.money(-12), "-$12.00")
        XCTAssertEqual(Fmt.currency(1705, signed: false, cents: false), "$1,705")
        XCTAssertEqual(Fmt.currency(1_234_567.891, signed: false), "$1,234,567.89")
    }
}
