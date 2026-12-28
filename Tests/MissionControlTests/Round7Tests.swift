import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

final class Round7Tests: XCTestCase {
    private func et(_ s: String) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = FlatCloseoutClock.zone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.date(from: s)!
    }
    private let customTickers = ["NVDA", "TSLA", "AMD", "PLTR", "IWM", "BTC-USD"]

    // MARK: Custom tickers load cleanly (demo)

    func testCustomTickersLoadOwnBarsChainsAndSparklines() async throws {
        let demo = DemoMissionControlService(clock: { self.et("2026-12-28 11:00:00") })
        let spy = try await demo.marketBars(symbol: "SPY", range: .oneDay)
        for sym in customTickers {
            XCTAssertNotNil(WatchlistSymbol.normalize(sym), sym)
            let bars = try await demo.marketBars(symbol: sym, range: .oneDay)
            XCTAssertFalse(bars.bars.isEmpty, sym)
            XCTAssertNotEqual(bars.bars.last?.close, spy.bars.last?.close, "\(sym) must not borrow SPY's tape")
            let ref = ReferenceQuotes.price(sym)
            XCTAssertEqual(bars.bars.last!.close, ref, accuracy: ref * 0.1, sym)
            let chain = try await demo.fetchOptionsChain(symbol: sym, expiry: nil)
            XCTAssertFalse(chain.calls.isEmpty, sym); XCTAssertFalse(chain.puts.isEmpty, sym)
        }
        let sp = try await demo.fetchSparklines(symbols: customTickers)
        XCTAssertEqual(Set(sp.sparklines.keys), Set(customTickers))
        XCTAssertTrue(sp.sparklines.values.allSatisfy { $0.points.count >= 2 })
        XCTAssertTrue(ReferenceQuotes.isCrypto("BTC-USD")); XCTAssertFalse(ReferenceQuotes.isCrypto("AMD"))
        XCTAssertGreaterThan(ReferenceQuotes.price("ZZZZ"), 0)
        XCTAssertEqual(ReferenceQuotes.price("ZZZZ"), ReferenceQuotes.price("zzzz"))
    }

    // MARK: Sparklines decoding, batching, fallback

    func testSparklinesDecodeEveryShape() throws {
        let dec = MissionControlCoding.decoder()
        let wrapped = Data(#"{"sparklines":[{"symbol":"nvda","points":[1,2,3]},{"ticker":"AMD","closes":[{"close":5},{"c":4}]}]}"#.utf8)
        let a = try dec.decode(SparklinesResponse.self, from: wrapped)
        XCTAssertEqual(a["NVDA"]?.points, [1, 2, 3]); XCTAssertEqual(a["amd"]?.points, [5, 4])
        XCTAssertEqual(a["NVDA"]?.isUp, true); XCTAssertEqual(a["AMD"]?.isUp, false)
        let map = try dec.decode(SparklinesResponse.self, from: Data(#"{"PLTR":[10,11],"BTC-USD":{"values":[1,1]}}"#.utf8))
        XCTAssertEqual(map["PLTR"]?.points, [10, 11]); XCTAssertEqual(map["BTC-USD"]?.points, [1, 1])
        let bare = try dec.decode(SparklinesResponse.self, from: Data(#"[{"symbol":"IWM","values":[2]}]"#.utf8))
        XCTAssertNil(bare["IWM"]?.isUp, "fewer than 2 points is flat")
        XCTAssertNil(bare["IWM"]?.changePct)
        let empty = try dec.decode(SparklinesResponse.self, from: Data(#"{"sparklines":[]}"#.utf8))
        XCTAssertTrue(empty.isEmpty)
        // Round-trips.
        let back = try dec.decode(SparklinesResponse.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
    }

    func testBatchSymbolsDedupesAndCollapsesOptions() {
        XCTAssertEqual(SparklinesResponse.batchSymbols(["nvda", "NVDA", "NVDA250117C00190000", "SPY 250117C600", "btc-usd", "", "  "]),
                       ["NVDA", "SPY", "BTC-USD"])
    }

    func testClientRequestsOneBatchedSparklinesCall() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (200, Data(#"{"sparklines":[{"symbol":"NVDA","points":[1,2]}]}"#.utf8)) }
        let c = try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session())
        let r = try await c.fetchSparklines(symbols: ["NVDA", "nvda", "AMD", "BTC-USD"])
        XCTAssertEqual(r["NVDA"]?.points, [1, 2])
        let hits = StubProtocol.seen.filter { $0.url?.path == "/api/market/sparklines" }
        XCTAssertEqual(hits.count, 1)
        let q = URLComponents(url: hits[0].url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "symbols" }?.value
        XCTAssertEqual(q, "NVDA,AMD,BTC-USD")
        StubProtocol.seen = []
        let none = try await c.fetchSparklines(symbols: [])
        XCTAssertTrue(none.isEmpty); XCTAssertTrue(StubProtocol.seen.isEmpty)
    }

    @MainActor func testStoreSparklinesBatchOnceAndFallBackNonFatally() async {
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (500, Data()) }
        var s = MissionControlSettings.default; s.mode = .live; s.endpoint = "https://mc.example.com"
        let defaults = UserDefaults(suiteName: "alena.r7.\(UUID())")!
        defaults.set(try! JSONEncoder().encode(s), forKey: "alena.missioncontrol.settings")
        let store = MissionControlStore(defaults: defaults, secrets: InMemorySecretStore(), makeService: { _, _ in
            try MissionControlClient(endpoint: "https://mc.example.com", apiKey: "k", session: StubProtocol.session())
        })
        let ok = await store.loadSparklines(for: ["NVDA", "AMD", "NVDA", "TSLA"])
        XCTAssertFalse(ok)
        XCTAssertEqual(store.sparklineRequests, 1)
        XCTAssertNil(store.chartError, "sparkline failures never raise a chart error")
        XCTAssertNil(store.lastError)
        XCTAssertTrue(store.sparklines.isEmpty)
        XCTAssertNil(store.quotePrice("PLTR"))

        // Demo: batched + populated for every custom ticker.
        let demo = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r7.\(UUID())")!, secrets: InMemorySecretStore())
        let demoOK = await demo.loadSparklines(for: customTickers + ["NVDA250117C00190000"])
        XCTAssertTrue(demoOK)
        XCTAssertEqual(demo.sparklineRequests, 1)
        for t in customTickers { XCTAssertNotNil(demo.sparkline(t), t); XCTAssertNotNil(demo.quotePrice(t), t) }
        XCTAssertNotNil(demo.sparkline("NVDA250117C00190000"))
    }

    // MARK: Hard-close countdown

    func testHardCloseCountdownMath() {
        let c = HardCloseCountdown(at: et("2026-12-28 14:05:30"))   // Monday
        XCTAssertEqual(c.phase, .counting)
        XCTAssertEqual(c.remaining, 74 * 60 + 30, accuracy: 0.5)
        XCTAssertEqual(HardCloseCountdown.format(c.remaining), "1:14:30")
        XCTAssertFalse(c.isUrgent)
        let urgent = HardCloseCountdown(at: et("2026-12-28 15:10:00"))
        XCTAssertTrue(urgent.isUrgent); XCTAssertEqual(HardCloseCountdown.format(urgent.remaining), "10:00")
        XCTAssertTrue(urgent.label.contains("3:20 PM ET"))
        XCTAssertEqual(HardCloseCountdown(at: et("2026-12-28 15:30:00")).phase, .flatWindow)
        XCTAssertEqual(HardCloseCountdown(at: et("2026-12-28 08:00:00")).phase, .closed)
        XCTAssertEqual(HardCloseCountdown(at: et("2026-12-26 12:00:00")).phase, .closed)   // Saturday
        XCTAssertEqual(HardCloseCountdown.format(-5), "00:00")
    }

    // MARK: OLED pixel shift

    func testPixelShiftStaysWithinFourPoints() {
        var seen = Set<String>()
        for step in -50...200 {
            let o = PixelShift.offset(step: step)
            XCTAssertLessThanOrEqual(abs(o.x), 4); XCTAssertLessThanOrEqual(abs(o.y), 4)
            seen.insert("\(o.x),\(o.y)")
        }
        XCTAssertGreaterThan(seen.count, 4, "it actually drifts")
        let d = PixelShift.offset(at: Date())
        XCTAssertLessThanOrEqual(abs(d.x), PixelShift.maxOffset)
        XCTAssertEqual(PixelShift.clamp(9), 4); XCTAssertEqual(PixelShift.clamp(-9), -4)
        let small = PixelShift.offset(step: 1, maxOffset: 2); XCTAssertLessThanOrEqual(abs(small.x), 2)
    }

    // MARK: Session freshness

    func testQuoteFreshnessLabels() {
        let now = et("2026-12-28 11:00:00")
        XCTAssertEqual(QuoteFreshness.label(session: .regular, lastUpdate: now.addingTimeInterval(-4), now: now), "● LIVE · 4s ago")
        XCTAssertEqual(QuoteFreshness.label(session: .post, lastUpdate: now.addingTimeInterval(-12), now: now), "EXTENDED · 12s ago")
        XCTAssertEqual(QuoteFreshness.label(session: .overnight, lastUpdate: now.addingTimeInterval(-90), now: now), "OVERNIGHT · 1m ago")
        XCTAssertEqual(QuoteFreshness.label(session: .closed, lastUpdate: now, now: now), "CLOSED")
        XCTAssertEqual(QuoteFreshness.label(session: .regular, lastUpdate: nil, now: now), "● LIVE")
    }

    // MARK: Symbol search

    func testSymbolSearchAutocompleteAndTypedTickers() {
        let e = SymbolSearchEngine(watched: ["spy", "qqq", "PLTR"], history: ["NVDA", "BTC"])
        XCTAssertEqual(e.search("").prefix(3).map(\.symbol), ["SPY", "QQQ", "PLTR"])
        let n = e.search("n")
        XCTAssertEqual(n.first?.symbol, "NVDA"); XCTAssertEqual(n.first?.kind, .history)
        XCTAssertTrue(n.map(\.symbol).contains("NFLX"))
        XCTAssertEqual(e.search("pl").first?.kind, .watched)
        XCTAssertEqual(e.search("btc").map(\.symbol).prefix(2), ["BTC", "BTC-USD"])
        let typed = e.search("zzzq")
        XCTAssertEqual(typed.map(\.symbol), ["ZZZQ"]); XCTAssertEqual(typed.first?.kind, .typed)
        XCTAssertTrue(e.search("!!!").isEmpty)
        for t in ["NVDA", "TSLA", "AMD", "PLTR", "IWM", "BTC-USD", "ETH-USD", "SMH", "XLF"] {
            XCTAssertTrue(SymbolSearchEngine.popular.contains(t), t)
            XCTAssertEqual(e.search(t).first?.symbol, t)
        }
        XCTAssertEqual(SymbolSearchEngine.popular.count, 21)
    }

    func testSymbolSearchOptionParsing() {
        let occ = SymbolSearchEngine.parseOption("NVDA250117C00190000")
        XCTAssertEqual(occ, ParsedOptionContract(underlying: "NVDA", expiry: "2025-01-17", right: "C", strike: 190))
        XCTAssertEqual(SymbolSearchEngine.parseOption("spy 250117p600")?.strike, 600)
        XCTAssertEqual(SymbolSearchEngine.parseOption("SPY 250117P600")?.right, "P")
        XCTAssertEqual(SymbolSearchEngine.parseOption("SPY C600"), ParsedOptionContract(underlying: "SPY", expiry: nil, right: "C", strike: 600))
        XCTAssertNil(SymbolSearchEngine.parseOption("AAPL"))
        XCTAssertNil(SymbolSearchEngine.parseOption("BTC-USD"))
        XCTAssertNil(SymbolSearchEngine.parseOption("NVDA251317C190"))   // month 13
        let r = SymbolSearchEngine().search("NVDA250117C00190000")
        XCTAssertEqual(r.first?.kind, .option); XCTAssertEqual(r.first?.base, "NVDA")
        XCTAssertEqual(SymbolSearchEngine.baseSymbol("nvda250117c00190000"), "NVDA")
        XCTAssertEqual(SymbolSearchEngine.baseSymbol("AMD"), "AMD")
        XCTAssertEqual(SymbolSearchEngine.baseSymbol("BTC-USD"), "BTC-USD")
    }

    // MARK: Display preferences

    func testDisplayPreferencesDensityReorderHidePersist() throws {
        let d = UserDefaults(suiteName: "alena.r7.\(UUID())")!
        XCTAssertEqual(AlenaDisplayPreferences.load(d), .default)
        XCTAssertEqual(AlenaDisplayPreferences.default.density, .spacious)
        XCTAssertFalse(AlenaDisplayPreferences.default.tradeChimesEnabled)
        XCTAssertLessThan(AlenaDensity.compact.sectionSpacing, AlenaDensity.spacious.sectionSpacing)
        XCTAssertLessThan(AlenaDensity.compact.cardPadding, AlenaDensity.spacious.cardPadding)
        XCTAssertGreaterThanOrEqual(AlenaDensity.compact.rowMinHeight, 44)

        var p = AlenaDisplayPreferences.default
        p.density = .compact
        p.move(.payoff, by: -10)
        XCTAssertEqual(p.sectionOrder.first, .payoff)
        p.move(.payoff, by: 1); XCTAssertEqual(p.sectionOrder[1], .payoff)
        p.move(.briefs, by: 5); XCTAssertEqual(p.sectionOrder.last, .briefs)
        p.setVisible(.calendar, false); p.setVisible(.houseMoney, false)
        XCTAssertFalse(p.visibleSections.contains(.calendar)); XCTAssertEqual(p.visibleSections.count, DashboardSectionID.allCases.count - 2)
        p.setVisible(.houseMoney, true); XCTAssertTrue(p.isVisible(.houseMoney))
        p.tradeChimesEnabled = true
        p.save(d)
        let back = AlenaDisplayPreferences.load(d)
        XCTAssertEqual(back, p)
        p.resetLayout()
        XCTAssertEqual(p.sectionOrder, DashboardSectionID.allCases); XCTAssertTrue(p.hiddenSections.isEmpty)
        XCTAssertEqual(p.density, .compact, "reset layout keeps density")

        // Older stored orders gain new sections; unknown ids and duplicates are dropped.
        let legacy = Data(#"{"density":"compact","sectionOrder":["payoff","bogus","payoff"],"hiddenSections":["nope","briefs"]}"#.utf8)
        let l = try JSONDecoder().decode(AlenaDisplayPreferences.self, from: legacy)
        XCTAssertEqual(l.sectionOrder.first, .payoff); XCTAssertEqual(l.sectionOrder.count, DashboardSectionID.allCases.count)
        XCTAssertEqual(l.hiddenSections, [.briefs]); XCTAssertFalse(l.tradeChimesEnabled)
    }

    @MainActor func testStorePersistsDisplayPreferences() {
        let d = UserDefaults(suiteName: "alena.r7.\(UUID())")!
        let a = MissionControlStore(defaults: d, secrets: InMemorySecretStore())
        a.displayPreferences.density = .compact
        a.displayPreferences.setVisible(.payoff, false)
        let b = MissionControlStore(defaults: d, secrets: InMemorySecretStore())
        XCTAssertEqual(b.displayPreferences.density, .compact)
        XCTAssertFalse(b.displayPreferences.isVisible(.payoff))
    }

    // MARK: Haptics

    func testHapticScrubControllerRateLimits() {
        var now = Date(timeIntervalSince1970: 0)
        let h = HapticScrubController(clock: { now })
        XCTAssertEqual(HapticScrubController.minInterval, 0.045)
        XCTAssertTrue(h.tick(1))
        XCTAssertFalse(h.tick(1), "same value never re-ticks")
        now += 0.010; XCTAssertFalse(h.tick(2), "inside 45ms")
        now += 0.040; XCTAssertTrue(h.tick(2))
        now += 0.046; XCTAssertTrue(h.tick(3))
        for i in 0..<20 { now += 0.005; h.tick(100 + i) }   // fast scrub: 100ms of 5ms moves
        XCTAssertLessThanOrEqual(h.fireCount, 3 + 3)
        h.end(); now += 1; XCTAssertTrue(h.tick(3), "after end the same value can tick again")
    }

    // MARK: Trade chimes

    func testTradeChimeEngineDetectsOpenTrimClose() {
        var e = TradeChimeEngine()
        XCTAssertEqual(e.observe(["a": 2]), [], "first observation is a baseline")
        XCTAssertEqual(e.observe(["a": 2]), [])
        XCTAssertEqual(e.observe(["a": 2, "b": -3]), [.open])
        XCTAssertEqual(e.observe(["a": 1, "b": -3]), [.trim])
        XCTAssertEqual(e.observe(["a": 1, "b": -4]), [], "adding is not a trim")
        XCTAssertEqual(e.observe(["b": -4]), [.close])
        XCTAssertEqual(e.observe(["b": 0]), [.close], "qty 0 is closed")
        XCTAssertNotEqual(TradeChimeEngine.systemSoundID(.open), TradeChimeEngine.systemSoundID(.close))
        TradeChimeEngine.play(.open)   // no-op off iOS
    }

    @MainActor func testStoreTradeChimesDefaultOff() async {
        let store = MissionControlStore(defaults: UserDefaults(suiteName: "alena.r7.\(UUID())")!, secrets: InMemorySecretStore())
        XCTAssertFalse(store.displayPreferences.tradeChimesEnabled)
        await store.refresh()
        XCTAssertEqual(store.lastTradeTransitions, [], "first refresh is the baseline")
        XCTAssertNotNil(store.lastQuoteAt)
    }
}
