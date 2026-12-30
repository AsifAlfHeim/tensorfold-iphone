import XCTest

/// End-to-end sweep of Alena on iPhone Duo and iPhone 18 Pro Max simulators (Xcode 27.3 / iOS 27.3 SDK).
/// Elements are found by accessibility identifier first (`alena.tab.*`) and fall back to visible labels.
final class AlenaUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let tabs: [(id: String, label: String)] = [
        ("alena.tab.portfolio", "Portfolio"), ("alena.tab.watchlist", "Watchlist"), ("alena.tab.market", "Market"),
        ("alena.tab.focus", "Focus"), ("alena.tab.fleet", "Fleet"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-mode"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Alena did not reach the foreground")
    }

    override func tearDownWithError() throws {
        if isDuo { XCUIDevice.shared.hinge?.angle = Double.pi }
        XCUIDevice.shared.orientation = .portrait
        app?.terminate()
    }

    // MARK: Helpers

    /// iPhone Duo is the only simulator with a working hinge; on Pro Max the window is never wider than ~500 pt in portrait.
    private var isDuo: Bool {
        let name = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        return name.localizedCaseInsensitiveContains("Duo")
    }

    private func element(id: String, label: String) -> XCUIElement {
        let byID = app.descendants(matching: .any).matching(identifier: id).firstMatch
        if byID.waitForExistence(timeout: 1) { return byID }
        let tabButton = app.tabBars.buttons[label]
        if tabButton.exists { return tabButton }
        let button = app.buttons[label]
        if button.waitForExistence(timeout: 2) { return button }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func openTab(_ id: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = element(id: id, label: label)
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Missing tab \(label)", file: file, line: line)
        XCTAssertTrue(tab.isHittable, "Tab \(label) is not hittable", file: file, line: line)
        tab.tap()
        assertAlive(file: file, line: line)
    }

    private func assertAlive(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "Alena crashed or left the foreground", file: file, line: line)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.exists, file: file, line: line)
        XCTAssertGreaterThan(window.frame.width, 0, file: file, line: line)
        XCTAssertGreaterThan(app.staticTexts.count + app.buttons.count, 0, "UI is empty", file: file, line: line)
    }

    private func isSelected(_ id: String, _ label: String) -> Bool {
        let e = element(id: id, label: label)
        return e.exists && (e.isSelected || (e.value as? String) == "1")
    }

    private func tapIfPresent(_ predicate: NSPredicate, limit: Int = 4) {
        let matches = app.buttons.matching(predicate)
        let win = app.windows.firstMatch.frame
        for i in 0..<min(matches.count, limit) {
            let b = matches.element(boundBy: i)
            guard b.exists, b.isEnabled else { continue }
            let f = b.frame
            // Off-screen or zero-size controls can throw "Activation point invalid" from isHittable.
            guard f.width > 1, f.height > 1, win.intersects(f) else { continue }
            b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            dismissSheets()
            assertAlive()
        }
    }

    /// Share sheets, alerts and the copy confirmation must not strand the sweep.
    private func dismissSheets() {
        if app.alerts.firstMatch.waitForExistence(timeout: 0.5) {
            let a = app.alerts.firstMatch
            (a.buttons["OK"].exists ? a.buttons["OK"] : a.buttons.firstMatch).tap()
        }
        for id in ["alena.ambient.close", "alena.quickSearch.done", "alena.health.close", "alena.aifleet.reauth.done", "alena.guide.done", "alena.settings.done"] {
            let b = app.buttons[id].firstMatch
            if b.exists && b.isHittable { b.tap() }
        }
        let confluenceDone = app.buttons["alena.confluence.done"].firstMatch
        if confluenceDone.exists {
            confluenceDone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Done", "Cancel"])).firstMatch
        if close.exists && close.isHittable { close.tap() }
        // Confluence factor popover has no Done button; tap its dismiss region.
        let pop = app.otherElements["PopoverDismissRegion"].firstMatch
        if pop.exists {
            pop.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.08)).tap()
        }
        // Compact layouts present confluence as a sheet. Swipe the grabber down if it is still up.
        let grabber = app.buttons["SheetGrabber"].firstMatch
        if grabber.exists {
            grabber.swipeDown()
        }
        if app.descendants(matching: .any)["alena.confluence.detail"].firstMatch.exists {
            app.swipeDown(velocity: .fast)
        }
        if app.keyboards.firstMatch.exists {
            if app.keyboards.buttons["Done"].firstMatch.exists { app.keyboards.buttons["Done"].firstMatch.tap() }
            else if app.keyboards.buttons["return"].firstMatch.exists { app.keyboards.buttons["return"].firstMatch.tap() }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap() }
        }
        let other = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if other.otherElements["ActivityListView"].exists { app.swipeDown(velocity: .fast) }
    }

    private func snapshot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        // Optional: also write PNGs when ALENA_SCREENSHOT_DIR is set (e.g. by simctl / CI).
        if let dir = ProcessInfo.processInfo.environment["ALENA_SCREENSHOT_DIR"], !dir.isEmpty {
            let device = (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "device").replacingOccurrences(of: " ", with: "_")
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name.replacingOccurrences(of: " ", with: "_")).png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        }
    }


    /// Drags the tab content up until the marker chip sits inside the window.
    private func scrollMarkerIntoView(_ id: String) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        _ = e.waitForExistence(timeout: 4)
        let win = app.windows.firstMatch
        for _ in 0..<8 {
            guard e.exists else { break }
            let f = e.frame
            if f.width > 1, f.height > 1, f.minY > win.frame.minY + 80, f.maxY < win.frame.maxY - 90, f.minX >= win.frame.minX - 1 { break }
            let start = win.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.72))
            let end = win.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.32))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        return e
    }

    /// Round 10: Portfolio is split into Live | Analytics | Journal sub-tabs.
    private func openPortfolioPane(_ pane: String) {
        let seg = find("portfolio.subtab.\(pane)", timeout: 5)
        XCTAssertTrue(seg.exists, "Portfolio sub-tab \(pane) missing")
        if seg.isHittable { seg.tap() }
        assertAlive()
    }

    private func find(_ id: String, timeout: TimeInterval = 8) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        _ = e.waitForExistence(timeout: timeout)
        return e
    }

    /// Scrolls the current tab until the identifier appears (charts and feeds may sit below the fold).
    private func scrollTo(_ id: String, maxSwipes: Int = 8) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        var n = 0
        while !e.waitForExistence(timeout: 1.5) && n < maxSwipes { app.swipeUp(); n += 1 }
        return e
    }

    /// Scrolls until the element's top is actually visible inside the window viewport.
    private func scrollIntoView(_ id: String, maxSwipes: Int = 14) -> XCUIElement {
        let e = scrollTo(id, maxSwipes: maxSwipes)
        let win = app.windows.firstMatch.frame
        var n = 0
        while e.exists && n < maxSwipes {
            let f = e.frame
            if f.height > 0 && f.minY < win.maxY - 160 && f.maxY > win.minY + 100 { break }
            if f.minY >= win.maxY - 160 { app.swipeUp() } else { app.swipeDown() }
            n += 1
        }
        return e
    }

    // MARK: Round 1: Trade Companion

    func testBrandingShowsTradeCompanion() throws {
        openTab("alena.tab.market", "Market")
        let brand = app.staticTexts["Alena: Trade Companion"].firstMatch
        let shortBrand = app.staticTexts["Alena"].firstMatch
        XCTAssertTrue(brand.waitForExistence(timeout: 5) || shortBrand.exists || find("alena.brand").exists, "Trade Companion branding missing")
    }

    func testMarketInteractiveChart() throws {
        openTab("alena.tab.market", "Market")
        let chart = scrollTo("alena.market.chart")
        XCTAssertTrue(chart.exists, "Market chart missing")
        for r in ["1d", "5d", "1m"] {
            let pill = find("alena.market.range.\(r)")
            XCTAssertTrue(pill.exists, "Range pill \(r) missing")
            if pill.isHittable { pill.tap(); assertAlive() }
        }
        // Round 10: extra overlays live behind the Layers toggle (default chart is uncluttered).
        let layers = scrollTo("alena.market.layers", maxSwipes: 4)
        XCTAssertTrue(layers.exists, "Layers toggle missing")
        if !layers.isHittable { app.swipeUp() }
        layers.tap()
        for o in ["VWAP", "EMA9", "EMA20", "ORB", "SR", "Position"] {
            XCTAssertTrue(find("alena.market.overlay.\(o)", timeout: 2).exists, "Overlay chip \(o) missing")
        }
        let orb = find("alena.market.overlay.ORB", timeout: 2)
        if orb.isHittable { orb.tap() }
        let price = find("alena.market.chart.price")
        if price.exists && price.isHittable {
            let start = price.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            let end = price.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            start.press(forDuration: 0.3, thenDragTo: end)
        }
        XCTAssertTrue(find("alena.market.statstrip", timeout: 3).exists, "Stat strip missing")
        let sub = find("alena.market.subpane.toggle", timeout: 2)
        if sub.isHittable { sub.tap(); sub.tap() }
        assertAlive()
        snapshot("Market chart")
    }

    func testPortfolioEquityCurveAndDecisions() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("analytics")
        let eq = scrollTo("alena.portfolio.equity")
        XCTAssertTrue(eq.exists, "Equity curve missing")
        for r in ["1d", "1w", "1m", "all"] {
            let pill = find("alena.portfolio.equity.range.\(r)", timeout: 2)
            XCTAssertTrue(pill.exists, "Equity range \(r) missing")
            if pill.isHittable { pill.tap(); assertAlive() }
        }
        let ms = find("alena.portfolio.equity.milestones", timeout: 2)
        if ms.isHittable { ms.tap(); ms.tap() }
        snapshot("Portfolio equity curve")

        openPortfolioPane("journal")
        let thought = scrollTo("alena.thought.toggle.demo-t1")
        if thought.exists && thought.isHittable {
            thought.tap()
            XCTAssertTrue(find("alena.thought.details.demo-t1", timeout: 3).exists, "Thought process did not expand")
        }

        let decisions = scrollTo("alena.portfolio.decisions")
        XCTAssertTrue(decisions.exists, "Decisions feed missing")
        for f in ["all", "enter", "skip", "trim", "exit"] {
            let pill = scrollTo("alena.decisions.filter.\(f)", maxSwipes: 2)
            XCTAssertTrue(pill.exists, "Decision filter \(f) missing")
            if pill.isHittable { pill.tap(); assertAlive() }
        }
        snapshot("Portfolio decisions")
    }

    // MARK: Round 2: payoff lab, preservation ladder, strategy scorecard

    func testRound2PayoffLadderScorecard() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("live")

        let payoff = scrollIntoView("alena.options.payoff")
        XCTAssertTrue(payoff.exists, "Options payoff lab missing")
        let whatIf = scrollIntoView("alena.options.payoff.mode.whatif", maxSwipes: 6)
        if whatIf.exists {
            if !whatIf.isHittable { app.swipeUp() }
            whatIf.tap(); assertAlive()
        }
        if !find("alena.options.payoff.preset.IronCondor", timeout: 2).exists {
            let again = scrollIntoView("alena.options.payoff.mode.whatif", maxSwipes: 6)
            if again.exists && again.isHittable { again.tap(); assertAlive() }
        }
        for p in ["IronCondor", "0DTECall", "CallDebit", "BullPut"] {
            let chip = scrollTo("alena.options.payoff.preset.\(p)", maxSwipes: 4)
            XCTAssertTrue(chip.exists, "What-If preset \(p) missing")
            if chip.isHittable { chip.tap(); assertAlive() }
        }
        let pct = find("alena.options.payoff.pct", timeout: 2)
        XCTAssertTrue(pct.exists, "% toggle missing")
        if pct.isHittable { pct.tap(); assertAlive() }
        XCTAssertTrue(find("alena.options.payoff.flat", timeout: 2).exists, "3:20 PM ET flat countdown missing")
        let chart = scrollMarkerIntoView("alena.options.payoff.chart")
        // A horizontal scrub that starts on the lower half of a chart sitting over the tab bar can land on Focus.
        // Keep the scrub in the upper part of the chart, and restore Portfolio if the tab bar still received it.
        if chart.exists && chart.isHittable {
            let tabBar = app.tabBars.firstMatch
            if tabBar.exists && chart.frame.maxY > tabBar.frame.minY - 8 {
                let win = app.windows.firstMatch
                let start = win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
                let end = win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.28))
                .press(forDuration: 0.3, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.28)))
        }
        let portfolioTab = app.tabBars.buttons["Portfolio"].firstMatch
        if portfolioTab.exists && !portfolioTab.isSelected {
            portfolioTab.tap()
            _ = scrollMarkerIntoView("alena.options.payoff")
        }
        XCTAssertTrue(scrollTo("alena.options.payoff.heatmap", maxSwipes: 8).exists, "Time-decay heatmap missing")
        snapshot("round2-options-payoff")
        if pct.exists && pct.isHittable { pct.tap() }

        openPortfolioPane("analytics")
        let ladder = scrollIntoView("alena.portfolio.ladder")
        XCTAssertTrue(ladder.exists, "Preservation ladder missing")
        XCTAssertTrue(scrollTo("alena.portfolio.ladder.losscap", maxSwipes: 3).exists, "Loss-cap bar missing")
        XCTAssertTrue(scrollTo("alena.portfolio.ladder.track", maxSwipes: 3).exists, "Ladder track missing")
        snapshot("round2-preservation-ladder")

        openPortfolioPane("journal")
        let score = scrollIntoView("alena.portfolio.scorecard", maxSwipes: 16)
        XCTAssertTrue(score.exists, "Strategy scorecard missing")
        let spct = scrollTo("alena.scorecard.pct", maxSwipes: 2)
        if spct.exists && spct.isHittable { spct.tap(); assertAlive(); spct.tap() }
        let legend = find("alena.scorecard.legend.shadow-QQQ", timeout: 2)
        if legend.exists && legend.isHittable { legend.tap(); legend.tap(); assertAlive() }
        snapshot("round2-strategy-scorecard")

        openShadowSegment()
        XCTAssertTrue(scrollTo("alena.shadow.livevsshadow").exists, "Live vs. shadow comparison missing on Shadow Lab")
        assertAlive()
    }

    // MARK: Round 3: ticker detail, daily briefs, daily control

    func testRound3TickerDetail() throws {
        openTab("alena.tab.market", "Market")
        let open = scrollIntoView("alena.market.detail.SPY", maxSwipes: 4)
        XCTAssertTrue(open.exists, "SPY ticker detail entry missing on Market")
        open.tap()
        let detail = find("ticker.detail.view", timeout: 8)
        XCTAssertTrue(detail.exists, "TickerDetailView did not open")
        XCTAssertTrue(find("ticker.detail.header", timeout: 4).exists, "Ticker header missing")
        XCTAssertTrue(find("ticker.detail.watchlist", timeout: 2).exists, "Watchlist button missing")
        XCTAssertTrue(scrollTo("ticker.detail.stats", maxSwipes: 4).exists, "Day stats missing")
        assertAlive()
        snapshot("round3-ticker-detail")
        XCTAssertTrue(scrollTo("ticker.detail.news", maxSwipes: 8).exists, "News section missing")
        XCTAssertTrue(scrollTo("ticker.detail.shadow", maxSwipes: 8).exists, "Shadow section missing")
        let done = find("ticker.detail.done", timeout: 2)
        if done.exists && done.isHittable { done.tap() } else { app.swipeDown(velocity: .fast) }
        assertAlive()
    }

    func testRound3DailyBriefsAndControl() throws {
        openTab("alena.tab.focus", "Focus")
        let focusSeg = find("alena.focus.segment.focus", timeout: 2)
        if focusSeg.exists && focusSeg.isHittable { focusSeg.tap() }

        let control = scrollIntoView("daily.control.card", maxSwipes: 6)
        XCTAssertTrue(control.exists, "Daily control panel missing")
        let pause = find("control.pause.toggle", timeout: 3)
        XCTAssertTrue(pause.exists, "Pause toggle missing")
        if pause.isHittable {
            let target = pause.switches.firstMatch.exists ? pause.switches.firstMatch : pause
            target.tap(); assertAlive()
        }
        let picker = find("control.risk.picker", timeout: 3)
        XCTAssertTrue(picker.exists, "Risk picker missing")
        let aggressive = picker.buttons["Aggressive"].exists ? picker.buttons["Aggressive"] : app.buttons["Aggressive"]
        if aggressive.waitForExistence(timeout: 2) && aggressive.isHittable { aggressive.tap(); assertAlive() }
        XCTAssertTrue(find("control.note.field", timeout: 2).exists, "Note field missing")
        let reroll = scrollIntoView("control.reroll.button", maxSwipes: 3)
        XCTAssertTrue(reroll.exists, "Reroll button missing")
        if reroll.isHittable { reroll.tap(); assertAlive() }
        XCTAssertTrue(find("control.reroll.status", timeout: 5).exists, "Reroll confirmation timestamp missing")
        snapshot("round3-daily-control")

        let briefs = scrollIntoView("daily.briefs.card", maxSwipes: 6)
        XCTAssertTrue(briefs.exists, "Daily briefs missing")
        XCTAssertTrue(scrollTo("daily.briefs.premarket", maxSwipes: 3).exists, "Pre-market game plan missing in demo")
        snapshot("round3-daily-briefs")
        XCTAssertTrue(scrollTo("daily.briefs.postclose", maxSwipes: 6).exists, "Post-close replay missing in demo")
        let chip = scrollTo("ticker.chip.SPY", maxSwipes: 3)
        if chip.exists && chip.isHittable {
            chip.tap()
            XCTAssertTrue(find("ticker.detail.view", timeout: 8).exists, "Focus chip did not open ticker detail")
            let done = find("ticker.detail.done", timeout: 2)
            if done.exists && done.isHittable { done.tap() }
        }
        assertAlive()
    }

    // MARK: Tests

    func testTabAndButtonSweep() throws {
        let refresh = NSPredicate(format: "identifier CONTAINS[c] 'refresh' OR label CONTAINS[c] 'Refresh'")
        let actions = NSPredicate(format: """
            identifier BEGINSWITH 'alena.' AND NOT identifier BEGINSWITH 'alena.tab.' AND NOT identifier BEGINSWITH 'alena.optionsChain.' AND NOT identifier BEGINSWITH 'alena.confluence.' AND NOT identifier BEGINSWITH 'alena.feedback.' AND NOT identifier BEGINSWITH 'alena.button.settings' AND NOT identifier BEGINSWITH 'alena.ambient.' AND NOT identifier BEGINSWITH 'alena.quickSearch.' AND NOT identifier BEGINSWITH 'alena.health.' AND NOT identifier ENDSWITH '.addTicker' AND NOT identifier BEGINSWITH 'alena.guide.' AND NOT identifier BEGINSWITH 'alena.aifleet.reauth.' AND NOT identifier BEGINSWITH 'alena.priceAlert.' \
            OR label CONTAINS[c] 'Copy' OR label CONTAINS[c] 'Export' OR label CONTAINS[c] 'Filter' \
            OR label CONTAINS[c] 'All' OR label CONTAINS[c] 'Markdown' OR label CONTAINS[c] 'JSON'
            """)
        for (id, label) in Self.tabs {
            openTab(id, label)
            tapIfPresent(refresh, limit: 1)
            tapIfPresent(actions)
            dismissSheets()
            app.swipeUp(); app.swipeDown()
            assertAlive()
        }
    }

    /// Exactly five bar tabs; iOS must never add a "More" tab.
    func testFiveTabsNoMoreOverflow() throws {
        for (id, label) in Self.tabs {
            let tab = element(id: id, label: label)
            XCTAssertTrue(tab.waitForExistence(timeout: 5), "Missing tab \(label)")
            XCTAssertTrue(tab.isHittable, "Tab \(label) not 1-tap reachable")
        }
        XCTAssertFalse(app.tabBars.buttons["More"].exists, "Tab bar overflowed into More")
        if app.tabBars.firstMatch.exists { XCTAssertLessThanOrEqual(app.tabBars.firstMatch.buttons.count, 5) }
        XCTAssertFalse(app.tabBars.buttons["Settings"].exists, "Settings must be a header gear, not a tab")
        XCTAssertFalse(app.tabBars.buttons["News"].exists, "News lives inside Focus")
    }

    func testFocusNewsSegmentSwitch() throws {
        openTab("alena.tab.focus", "Focus")
        let seg = app.segmentedControls.firstMatch
        XCTAssertTrue(seg.waitForExistence(timeout: 5), "Focus | News segmented control missing")
        seg.buttons["News"].tap(); assertAlive()
        XCTAssertTrue(seg.buttons["News"].isSelected)
        openTab("alena.tab.market", "Market")
        openTab("alena.tab.focus", "Focus")
        XCTAssertTrue(app.segmentedControls.firstMatch.buttons["News"].isSelected, "Focus | News place was lost")
        app.segmentedControls.firstMatch.buttons["Plan"].tap(); assertAlive()
        XCTAssertTrue(app.segmentedControls.firstMatch.buttons["Plan"].isSelected)
    }

    func testSettingsGearOpensSheet() throws {
        let gear = app.buttons["alena.button.settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5), "Settings gear missing from header")
        XCTAssertTrue(gear.isHittable)
        gear.tap(); assertAlive()
        XCTAssertTrue(app.descendants(matching: .any)["alena.settings.demoMode"].waitForExistence(timeout: 5), "Settings did not open")
        do {
            // Toggles and pickers in Settings; flip each twice so the persisted state is unchanged.
            let toggles = app.switches
            for i in 0..<min(toggles.count, 4) {
                let t = toggles.element(boundBy: i)
                guard t.exists, t.isHittable, t.isEnabled else { continue }
                t.tap(); assertAlive(); t.tap(); assertAlive()
            }
            let segments = app.segmentedControls.firstMatch
            if segments.exists {
                for i in 0..<segments.buttons.count where segments.buttons.element(boundBy: i).isHittable {
                    segments.buttons.element(boundBy: i).tap(); assertAlive()
                }
            }
            // Return to Demo so the rest of the sweep does not depend on a live endpoint.
            let demo = app.buttons["Demo"]
            if demo.exists && demo.isHittable { demo.tap() }
        }
        let done = app.buttons["alena.settings.done"]
        if done.exists { done.tap() } else { app.swipeDown(velocity: .fast) }
        assertAlive()
        XCTAssertTrue(element(id: "alena.tab.portfolio", label: "Portfolio").waitForExistence(timeout: 5))
    }

    func testTickerSheetKeepsChartRangeAcrossRotation() throws {
        openTab("alena.tab.market", "Market")
        scrollIntoView("alena.market.detail.SPY").tap()
        let sheet = find("ticker.detail.view")
        XCTAssertTrue(sheet.exists)
        let range = sheet.descendants(matching: .any)["alena.market.range.1m"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        range.tap()
        XCTAssertTrue(range.isSelected)
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(sheet.exists)
            XCTAssertTrue(range.isSelected)
        }
    }

    func testChartRangeAndOffsetAcrossRotation() throws {
        openTab("alena.tab.market", "Market")
        let range = scrollIntoView("alena.market.range.1m")
        XCTAssertTrue(range.isHittable)
        range.tap()
        XCTAssertTrue(range.isSelected)
        let chart = find("alena.market.chart")
        let viewport = find("alena.scroll.market")
        Thread.sleep(forTimeInterval: 0.8)
        // Move the top edge just inside this chart, off the section boundary.
        let dy = chart.frame.minY - viewport.frame.minY + 32
        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: dy >= 0 ? 0.85 : 0.15))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -dy)),
                    withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.5)
        let before = chart.frame.minY - viewport.frame.minY
        XCTAssertLessThan(before, -2)
        XCTAssertGreaterThan(before, -chart.frame.height)
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(range.isSelected)
            XCTAssertEqual(chart.frame.minY - viewport.frame.minY, before, accuracy: 4)
        }
    }

    func testDuoPosturesAndPlacePreservation() throws {
        let duo = isDuo
        let place = Self.tabs[3] // Shadow: not the default tab, so a reset would be visible
        openTab(place.id, place.label)
        XCTAssertTrue(isSelected(place.id, place.label) || app.navigationBars[place.label].exists || app.staticTexts[place.label].exists)

        struct Step { let name: String; let angle: Double; let orientation: UIDeviceOrientation }
        let steps: [Step] = duo ? [
            Step(name: "Folded portrait", angle: 0, orientation: .portrait),
            Step(name: "Unfolded portrait", angle: Double.pi, orientation: .landscapeLeft),
            Step(name: "Unfolded landscape", angle: Double.pi, orientation: .portrait),
            Step(name: "Tabletop", angle: Double.pi / 2, orientation: .portrait),
            Step(name: "Unfolded portrait (return)", angle: Double.pi, orientation: .landscapeLeft),
        ] : [
            Step(name: "Portrait", angle: 0, orientation: .portrait),
            Step(name: "Landscape", angle: 0, orientation: .landscapeLeft),
            Step(name: "Portrait (return)", angle: 0, orientation: .portrait),
        ]
        var widths: [String: CGFloat] = [:]
        for s in steps {
            if duo { XCUIDevice.shared.hinge?.angle = s.angle } // radians only
            XCUIDevice.shared.orientation = s.orientation
            Thread.sleep(forTimeInterval: 1.5) // let the window resize and the posture settle
            assertAlive()
            let frame = app.windows.firstMatch.frame
            widths[s.name] = frame.width
            XCTAssertFalse(frame.isEmpty, s.name)
            let tab = element(id: place.id, label: place.label)
            XCTAssertTrue(tab.waitForExistence(timeout: 5), "Tab control vanished in \(s.name)")
            XCTAssertTrue(isSelected(place.id, place.label) || app.staticTexts[place.label].exists,
                          "Selected place was lost in \(s.name)")
            XCTAssertTrue(app.buttons["alena.button.settings"].firstMatch.waitForExistence(timeout: 5), "Settings gear missing in \(s.name)")
            XCTAssertFalse(app.tabBars.buttons["More"].exists, "More overflow in \(s.name)")
            snapshot(s.name)
        }

        guard duo else {
            // iPhone 18 Pro Max and other slabs: rotation only, no hinge-specific frame checks.
            return
        }
        let folded = widths["Folded portrait"] ?? 0, unfolded = widths["Unfolded portrait"] ?? 0
        XCTAssertLessThan(folded, 500, "Folded Duo should be compact (466 pt)")
        XCTAssertGreaterThanOrEqual(unfolded, 500, "Unfolded Duo should be wider than compact (669 pt)")
        XCTAssertGreaterThan(widths["Unfolded landscape"] ?? 0, unfolded)
    }

    // MARK: Round 4: internals, alerts, P&L calendar, catalysts, house money

    func testRound4MarketInternalsAndTapToAlert() throws {
        openTab("alena.tab.market", "Market")
        let strip = find("market-internals-strip", timeout: 8)
        XCTAssertTrue(strip.exists, "Market internals strip missing on Market")
        XCTAssertTrue(find("market-internals-regime", timeout: 3).exists, "Regime badge missing")
        XCTAssertTrue(find("market-internals-VIX", timeout: 3).exists, "VIX pill missing")
        snapshot("round4-market-internals")
        let alerts = scrollIntoView("price-alerts-section", maxSwipes: 6)
        XCTAssertTrue(alerts.exists, "Price alerts section missing under chart")
        let before = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'price-alert-row-'")).count
        let orb = find("price-alert-level-ORBHigh", timeout: 3)
        if orb.exists && orb.isHittable && orb.isEnabled {
            orb.tap()
            let grew = NSPredicate { _, _ in
                self.app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'price-alert-row-'")).count > before
            }
            expectation(for: grew, evaluatedWith: nil); waitForExpectations(timeout: 5)
        }
        assertAlive()
        snapshot("round4-price-alerts")
        let del = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'price-alert-delete-'")).firstMatch
        if del.exists && del.isHittable { del.tap() }
        assertAlive()
        openTab("alena.tab.focus", "Focus")
        XCTAssertTrue(find("market-internals-strip", timeout: 6).exists, "Market internals strip missing on Focus")
    }

    func testRound4PortfolioCalendarHeatmap() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("analytics")
        let cal = scrollIntoView("portfolio-calendar-heatmap", maxSwipes: 12)
        XCTAssertTrue(cal.exists, "Monthly P&L calendar missing")
        app.swipeUp()
        XCTAssertTrue(find("portfolio-calendar-summary", timeout: 3).exists, "Calendar summary missing")
        snapshot("round4-pnl-calendar")
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'portfolio-calendar-day-2'")).allElementsBoundByIndex
            .first { $0.isEnabled && $0.isHittable }
        if let day {
            day.tap()
            XCTAssertTrue(find("portfolio-calendar-day-detail", timeout: 5).exists, "Day drawer did not open")
            snapshot("round4-pnl-calendar-day")
            let done = find("portfolio-calendar-day-done", timeout: 2)
            if done.exists && done.isHittable { done.tap() } else { app.swipeDown(velocity: .fast) }
        }
        let title = find("portfolio-calendar-title", timeout: 3).label
        let prev = find("portfolio-calendar-prev", timeout: 3)
        if prev.exists && prev.isHittable {
            prev.tap()
            XCTAssertNotEqual(find("portfolio-calendar-title", timeout: 3).label, title, "Prev month did not change the title")
        }
        assertAlive()
    }

    func testRound4CatalystCalendar() throws {
        openTab("alena.tab.focus", "Focus")
        let sec = scrollIntoView("catalyst-calendar-section", maxSwipes: 10)
        XCTAssertTrue(sec.exists, "Catalyst calendar missing on Focus")
        XCTAssertTrue(find("catalyst-event-demo-fomc", timeout: 4).exists || find("catalyst-event-demo-cpi", timeout: 2).exists,
                      "Demo macro catalysts missing")
        snapshot("round4-catalyst-calendar")
        let earnings = app.segmentedControls.buttons["Earnings"]
        if earnings.exists && earnings.isHittable {
            earnings.tap()
            XCTAssertTrue(find("ticker.chip.NVDA", timeout: 4).exists, "NVDA earnings chip missing")
            snapshot("round4-catalyst-earnings")
        }
        assertAlive()
        openTab("alena.tab.market", "Market")
        XCTAssertTrue(scrollTo("catalyst-calendar-section", maxSwipes: 10).exists, "Catalyst calendar missing on Market")
    }

    func testRound4HouseMoneyScaleOut() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("live")
        let card = scrollIntoView("house-money-tracker", maxSwipes: 8)
        XCTAssertTrue(card.exists, "House-Money tracker missing")
        XCTAssertTrue(find("house-money-target", timeout: 3).exists, "Trim target missing")
        XCTAssertTrue(find("house-money-progress", timeout: 3).exists, "Cost-basis progress missing")
        let stepper = find("house-money-trim-stepper", timeout: 3)
        if stepper.exists {
            let target = find("house-money-target", timeout: 1).label
            let inc = stepper.buttons.element(boundBy: 1)
            if inc.exists && inc.isHittable && inc.isEnabled {
                inc.tap()
                XCTAssertNotEqual(find("house-money-target", timeout: 2).label, target, "Trim stepper did not move the target")
            }
        }
        assertAlive()
        snapshot("round4-house-money")
    }

    // MARK: Round 5

    func testRound5LiveActivityToggleOffByDefault() throws {
        let gear = app.buttons["alena.button.settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5)); gear.tap()
        let toggle = scrollIntoView("alena.settings.liveActivityToggle", maxSwipes: 6)
        XCTAssertTrue(toggle.exists, "Live Activity toggle missing")
        let sw = app.switches["alena.settings.liveActivityToggle"].firstMatch
        let value = (sw.exists ? sw.value : toggle.value) as? String
        XCTAssertTrue(value == "0" || value == "Off" || value == "false", "Live Activity must default OFF (got \(value ?? "nil"))")
        XCTAssertTrue(app.staticTexts["Lock Screen & Dynamic Island P&L + 3:20 PM ET closeout countdown"].exists, "Helper copy missing")
        snapshot("round5-live-activity-off")
        let done = app.buttons["alena.settings.done"]
        if done.exists { done.tap() } else { app.swipeDown(velocity: .fast) }
        assertAlive()
    }

    func testRound5MarketTradeMarkersConfluenceAndChain() throws {
        openTab("alena.tab.market", "Market")
        XCTAssertTrue(find("alena.market.chart", timeout: 8).exists)
        let markers = scrollIntoView("alena.market.tradeMarkers.toggle", maxSwipes: 4)
        XCTAssertTrue(markers.exists, "Trade Markers pill missing on 5m chart")
        let entry = scrollMarkerIntoView("alena.market.tradeMarker.entry")
        if entry.exists {
            entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let detail = find("alena.market.tradeMarker.detail", timeout: 4)
            XCTAssertTrue(detail.exists, "Marker popover missing")
            snapshot("round5-trade-marker-popover")
            dismissSheets()
        }
        let badge = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'alena.confluence.badge.'")).firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "Confluence badge missing on Market")
        badge.tap()
        XCTAssertTrue(find("alena.confluence.detail", timeout: 4).exists, "Confluence factor sheet missing")
        snapshot("round5-confluence-detail")
        dismissSheets(); assertAlive()
        if app.otherElements["PopoverDismissRegion"].exists { dismissSheets() }

        dismissSheets()
        var chain = scrollIntoView("alena.optionsChain.open.SPY", maxSwipes: 10)
        XCTAssertTrue(chain.waitForExistence(timeout: 5), "Options chain launcher missing")
        if chain.isHittable { chain.tap() }
        else {
            let f = chain.frame
            let win = app.windows.firstMatch.frame
            if f.width > 1 && win.intersects(f) {
                chain.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            } else {
                app.swipeUp()
                chain = scrollIntoView("alena.optionsChain.open.SPY", maxSwipes: 4)
                if chain.isHittable { chain.tap() }
                else { chain.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            }
        }
        XCTAssertTrue(find("alena.optionsChain.table", timeout: 6).exists, "Chain table missing")
        XCTAssertTrue(find("alena.optionsChain.expiries", timeout: 3).exists, "Expiry pills missing")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'alena.optionsChain.row.call.'")).element(boundBy: 6)
        if row.exists && row.isHittable { row.tap() }
        let preview = scrollIntoView("alena.optionsChain.preview", maxSwipes: 8)
        XCTAssertTrue(preview.exists, "Preview in OptionStrat missing")
        if preview.isEnabled && preview.isHittable {
            preview.tap()
            XCTAssertTrue(find("alena.options.payoff", timeout: 6).exists, "Payoff did not open with sandbox legs")
            snapshot("round5-chain-preview")
        }
        assertAlive()
    }

    func testRound5PortfolioGreeksAnalyticsFeedback() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("live")
        XCTAssertTrue(scrollIntoView("alena.greeks.meter", maxSwipes: 10).exists, "Greeks meter missing")
        XCTAssertTrue(find("alena.greeks.thetaHour", timeout: 3).exists || scrollIntoView("alena.greeks.thetaHour", maxSwipes: 3).exists, "Hourly theta missing")
        snapshot("round5-greeks")
        openPortfolioPane("analytics")
        XCTAssertTrue(scrollIntoView("alena.analytics.breakdown", maxSwipes: 20).exists, "Win/Loss analytics missing")
        XCTAssertTrue(find("alena.analytics.bucket.open_drive", timeout: 3).exists, "Open-drive bucket missing")
        snapshot("round5-analytics")
        openPortfolioPane("journal")
        let open = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'alena.feedback.trade.' AND identifier ENDSWITH '.open'")).firstMatch
        if !open.exists { _ = scrollIntoView("alena.feedback.trade.demo-t1.open", maxSwipes: 20) }
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Feedback composer missing on trade card")
        XCTAssertTrue(find("alena.feedback.trade.demo-t1.saved", timeout: 3).exists, "Seeded feedback note missing")
        assertAlive()
    }

    func testRound5NewsAccuracy() throws {
        openTab("alena.tab.focus", "Focus")
        let news = app.segmentedControls.buttons["News"]
        if news.waitForExistence(timeout: 4) { news.tap() }
        XCTAssertTrue(find("alena.news.accuracy", timeout: 6).exists, "DeepSeek News Edge pill missing")
        XCTAssertTrue(find("alena.news.outcome.news-1", timeout: 4).exists || scrollTo("alena.news.outcome.news-1", maxSwipes: 6).exists,
                      "Per-headline hit/miss badge missing")
        snapshot("round5-news-accuracy")
        assertAlive()
    }

    // MARK: Round 6

    /// Shadow is no longer a top-level tab: Focus > Shadow segment.
    private func openShadowSegment() {
        openTab("alena.tab.focus", "Focus")
        let seg = element(id: "alena.focus.segment.shadow", label: "Shadow")
        XCTAssertTrue(seg.waitForExistence(timeout: 5), "Focus > Shadow segment missing")
        seg.tap()
        assertAlive()
    }

    func testRound6AddTickerSearchStaysOpenAndAddsSymbol() throws {
        openTab("alena.tab.market", "Market")
        let add = find("alena.market.addTicker")
        XCTAssertTrue(add.waitForExistence(timeout: 8), "Add Ticker button missing")
        add.tap()
        let field = find("alena.market.addTicker.field", timeout: 5)
        XCTAssertTrue(field.exists, "Add Ticker field did not open")
        // Tapping inside the field must keep it open and focused (keyboard up never swaps the shell).
        field.tap()
        sleep(1)
        XCTAssertTrue(field.exists && field.isHittable, "Add Ticker field disappeared after tapping inside it")
        XCTAssertTrue((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? (app.keyboards.count > 0), "Field lost focus")
        // Survive at least one 3s live polling refresh while typing.
        field.typeText("AM")
        sleep(4)
        XCTAssertTrue(field.exists, "Add Ticker field closed during a polling refresh")
        field.typeText("D")
        let submit = find("alena.market.addTicker.submit", timeout: 3)
        XCTAssertTrue(submit.exists && submit.isEnabled, "Add button missing or disabled")
        submit.tap()
        XCTAssertTrue(find("alena.market.chip.AMD", timeout: 8).exists, "AMD chip not added to the watchlist")
        openTab("alena.tab.watchlist", "Watchlist")
        XCTAssertTrue(find("alena.watchlist.row.AMD", timeout: 8).exists, "AMD missing from Watchlist tab")
        snapshot("round6-add-ticker")

        // Same flow from the Watchlist tab's own bar.
        find("alena.watchlist.addTicker").tap()
        let wf = find("alena.watchlist.addTicker.field", timeout: 5)
        XCTAssertTrue(wf.exists, "Watchlist Add Ticker field did not open")
        wf.tap(); sleep(1)
        XCTAssertTrue(wf.exists && wf.isHittable, "Watchlist Add Ticker field disappeared on tap")
        wf.typeText("PLTR")
        find("alena.watchlist.addTicker.submit", timeout: 3).tap()
        XCTAssertTrue(find("alena.watchlist.row.PLTR", timeout: 8).exists, "PLTR missing after Watchlist add")
        assertAlive()
    }

    func testRound6DuoClosedNoLeftEdgeClipping() throws {
        // Cold-launch while Duo is ALREADY closed (angle = 0) to catch any initial-layout overflow loop.
        if XCUIDevice.shared.hinge != nil {
            app.terminate()
            XCUIDevice.shared.hinge?.angle = 0
            XCUIDevice.shared.orientation = .portrait
            sleep(1)
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Alena did not relaunch on Duo cover screen")
            sleep(1)
        }
        let win = app.windows.firstMatch.frame
        XCTAssertGreaterThan(win.width, 0)
        for t in Self.tabs {
            openTab(t.id, t.label)
            sleep(1)
            // Header title and brand must never clip past the left/right edge or truncate.
            let title = find("alena.header.title", timeout: 3)
            XCTAssertTrue(title.exists, "Missing header title on \(t.label)")
            XCTAssertFalse(title.label.contains("…") || title.label.contains("..."), "Header title truncated on \(t.label)")
            XCTAssertGreaterThanOrEqual(title.frame.minX, win.minX - 0.5, "Header title clipped on left on \(t.label): \(title.frame)")
            XCTAssertLessThanOrEqual(title.frame.maxX, win.maxX + 0.5, "Header title clipped on right on \(t.label): \(title.frame)")
            // Round 7: Quick-Search pill + live freshness pulse must sit fully inside the 466pt cover.
            for hid in ["alena.quickSearch.pill", "alena.header.identity", "alena.button.settings"] {
                let h = find(hid, timeout: 2)
                XCTAssertTrue(h.exists, "Missing \(hid) on \(t.label)")
                XCTAssertGreaterThanOrEqual(h.frame.minX, win.minX - 0.5, "\(hid) clipped on left on \(t.label): \(h.frame)")
                XCTAssertLessThanOrEqual(h.frame.maxX, win.maxX + 0.5, "\(hid) clipped on right on \(t.label): \(h.frame)")
                XCTAssertLessThanOrEqual(title.frame.maxX, h.frame.minX + 0.5, "Header title overlaps \(hid) on \(t.label)")
            }
            let brand = find("alena.brand", timeout: 2)
            if brand.exists {
                XCTAssertGreaterThanOrEqual(brand.frame.minX, win.minX - 0.5, "Brand clipped on left on \(t.label): \(brand.frame)")
            }
            if t.id == "alena.tab.portfolio" {
                let wg = app.staticTexts["WORK GLANCE"].firstMatch
                if wg.exists {
                    XCTAssertGreaterThanOrEqual(wg.frame.minX, win.minX - 0.5, "WORK GLANCE clipped on left: \(wg.frame)")
                }
            }
            let visible = app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@",
                [XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.button.rawValue].map { NSNumber(value: $0) }))
            let n = min(visible.count, 120)
            var offenders: [String] = []
            for i in 0..<n {
                let e = visible.element(boundBy: i)
                guard e.exists else { continue }
                let f = e.frame
                guard f.width > 1, f.height > 1, f.maxY > win.minY + 1, f.minY < win.maxY - 1 else { continue }
                let partiallyLeft = f.minX < win.minX - 0.5 && f.maxX > win.minX + 0.5
                let partiallyRight = f.maxX > win.maxX + 0.5 && f.minX < win.maxX - 0.5
                let inTopHScroll = f.minY < 145 && partiallyRight && !partiallyLeft
                // Internals pills are a horizontal scroller. Their identified parents are already excluded,
                // but SwiftUI still exposes the inner label (e.g. "XLK") with an empty identifier, and that
                // child can straddle the window edge while the pill itself is scrolled off and clipped by the strip.
                let internalsChild = e.identifier.isEmpty && ["VIX", "10Y", "DXY", "XLK", "SMH", "XLF", "XLE"].contains(e.label)
                if (partiallyLeft || (partiallyRight && !inTopHScroll)) && !e.identifier.contains(".chip.") && !e.identifier.contains("history.filter") && !e.identifier.hasPrefix("market-internals-") && !internalsChild {
                    offenders.append("\(e.identifier.isEmpty ? e.label : e.identifier) \(f)")
                }
            }
            XCTAssertTrue(offenders.isEmpty, "Edge-clipped elements on \(t.label): \(offenders.prefix(5))")
            snapshot("round6-noclip-\(t.label.lowercased())")
        }
        // Also verify Settings sheet on Duo closed has zero left-edge clipping.
        let gear = find("alena.button.settings", timeout: 3)
        if gear.exists && gear.isHittable {
            gear.tap()
            sleep(1)
            let ds = app.staticTexts["DATA SOURCE"].firstMatch
            if ds.exists {
                XCTAssertGreaterThanOrEqual(ds.frame.minX, win.minX - 0.5, "Settings DATA SOURCE clipped on left: \(ds.frame)")
            }
            snapshot("round6-noclip-settings")
            let done = find("alena.settings.done", timeout: 2)
            if done.exists { done.tap() }
        }
        openShadowSegment()
        assertAlive()
    }

    func testRound6WatchlistAndHistoryFilters() throws {
        openTab("alena.tab.watchlist", "Watchlist")
        XCTAssertTrue(find("alena.watchlist.row.SPY", timeout: 8).exists, "SPY row missing")
        XCTAssertEqual(app.tabBars.buttons["More"].exists, false, "iOS showed a More tab")
        XCTAssertTrue(scrollTo("alena.watchlist.history", maxSwipes: 8).exists, "Recent History missing")
        for f in ["viewed", "traded", "options", "stocks", "crypto", "all"] {
            let pill = scrollTo("alena.history.filter.\(f)", maxSwipes: 2)
            XCTAssertTrue(pill.exists, "Missing history filter \(f)")
            if pill.isHittable { pill.tap() }
            assertAlive()
        }
        let row = scrollTo("alena.watchlist.row.QQQ", maxSwipes: 0)
        if row.exists && row.isHittable {
            row.tap()
            XCTAssertTrue(isSelected("alena.tab.market", "Market"), "Tapping a watchlist row did not open Market")
        }
        snapshot("round6-watchlist-history")
    }

    func testRound6ThemeSwitcher() throws {
        let gear = find("alena.button.settings", timeout: 5)
        let settings = gear.exists ? gear : app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "Settings gear missing")
        settings.tap()
        for t in ["obsidian", "emerald", "amber", "slate", "oled"] {
            let b = scrollTo("alena.settings.theme.\(t)", maxSwipes: 6)
            XCTAssertTrue(b.exists, "Theme \(t) missing")
            b.tap()
            assertAlive()
        }
        XCTAssertTrue(scrollTo("alena.settings.deskDisplay", maxSwipes: 4).exists, "Desk Display toggle missing")
        snapshot("round6-themes")
        let done = find("alena.settings.done", timeout: 3)
        if done.exists { done.tap() }
        assertAlive()
    }

    /// The header and a card must take the new colours while the tab, chart range and scroll offset stay put.
    func testThemeChangeRecoloursHeaderAndCardInPlace() throws {
        chooseTheme("oled")   // the theme persists between launches
        addTeardownBlock { @MainActor [self] in chooseTheme("oled") }
        openTab("alena.tab.market", "Market")
        let range = scrollIntoView("alena.market.range.1m")
        XCTAssertTrue(range.isHittable)
        range.tap()
        let title = find("alena.header.title"), chart = find("alena.market.chart")
        Thread.sleep(forTimeInterval: 0.8)
        let place = chart.frame
        let window = app.windows.firstMatch.frame
        // Both points are plain background: the header's left margin, and the card's padding beside its top visible row.
        let header = CGPoint(x: window.minX + 3, y: title.frame.midY)
        let card = CGPoint(x: place.minX + 5, y: max(place.minY + 40, title.frame.maxY + 60))
        let before = try (pixel(at: header), pixel(at: card))

        chooseTheme("slate")
        Thread.sleep(forTimeInterval: 0.8)
        let after = try (pixel(at: header), pixel(at: card))
        XCTAssertNotEqual(after.0, before.0, "Header kept the old colours")
        XCTAssertNotEqual(after.1, before.1, "Card kept the old colours")
        XCTAssertTrue(range.isSelected, "Chart range was reset")
        XCTAssertEqual(chart.frame.minY, place.minY, accuracy: 4, "Scroll position moved")
        snapshot("theme-in-place")
    }

    private func chooseTheme(_ theme: String) {
        let gear = find("alena.button.settings", timeout: 5)
        XCTAssertTrue(gear.exists, "Settings gear missing")
        gear.tap()
        let choice = scrollTo("alena.settings.theme.\(theme)", maxSwipes: 6)
        XCTAssertTrue(choice.exists, "Theme \(theme) missing")
        choice.tap()
        find("alena.settings.done", timeout: 3).tap()
        assertAlive()
    }

    /// RGBA of one point on screen.
    private func pixel(at point: CGPoint) throws -> [UInt8] {
        let shot = XCUIScreen.main.screenshot().image
        let image = try XCTUnwrap(shot.cgImage?.cropping(to: CGRect(x: point.x * shot.scale, y: point.y * shot.scale, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba
    }

    // MARK: Round 7

    private func assertInsideWindow(_ e: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let win = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(e.frame.minX, win.minX - 0.5, "\(what) clipped on left: \(e.frame)", file: file, line: line)
        XCTAssertLessThanOrEqual(e.frame.maxX, win.maxX + 0.5, "\(what) clipped on right: \(e.frame)", file: file, line: line)
    }

    func testRound7AmbientModeOpensAndClosesCleanly() throws {
        openTab("alena.tab.market", "Market")
        let open = scrollTo("alena.ambient.open", maxSwipes: 3)
        XCTAssertTrue(open.exists, "Ambient button missing on Market")
        assertInsideWindow(open, "Ambient button")
        open.tap()
        let view = find("alena.ambient.view", timeout: 6)
        XCTAssertTrue(view.exists, "Ambient Desk did not open")
        for id in ["alena.ambient.price", "alena.ambient.openPnL", "alena.ambient.todayPnL", "alena.ambient.countdown", "alena.header.session"] {
            let e = find(id, timeout: 4)
            XCTAssertTrue(e.exists, "Ambient missing \(id)")
            assertInsideWindow(e, id)
        }
        XCTAssertTrue(find("alena.ambient.countdown").label.contains("3:20"), "Hard-close countdown should reference 3:20 PM ET")
        let qqq = find("alena.ambient.symbol.QQQ", timeout: 3)
        if qqq.exists && qqq.isHittable { qqq.tap(); assertAlive() }
        XCTAssertTrue(scrollTo("alena.market.chart", maxSwipes: 3).exists, "Ambient chart missing")
        snapshot("round7-ambient")
        app.swipeDown(); app.swipeDown()
        let close = find("alena.ambient.close", timeout: 4)
        XCTAssertTrue(close.exists && close.isHittable, "Ambient close button missing")
        close.tap()
        XCTAssertTrue(find("alena.ambient.view", timeout: 1).waitForNonExistence(timeout: 5), "Ambient Desk did not close")
        XCTAssertTrue(find("alena.button.settings", timeout: 4).exists)
        assertAlive()
    }

    func testRound7QuickSearchPillAndActions() throws {
        let pill = find("alena.quickSearch.pill", timeout: 5)
        XCTAssertTrue(pill.exists && pill.isHittable, "Quick-Search pill missing from header")
        assertInsideWindow(pill, "Quick-Search pill")
        pill.tap()
        XCTAssertTrue(find("alena.quickSearch.sheet", timeout: 5).exists, "Quick-Search sheet did not open")
        let field = find("alena.quickSearch.field", timeout: 3)
        XCTAssertTrue(field.exists)
        field.tap(); field.typeText("PLT")
        XCTAssertTrue(find("alena.quickSearch.result.PLTR", timeout: 4).exists, "PLTR autocomplete missing")
        let pin = find("alena.quickSearch.pin.PLTR", timeout: 3)
        XCTAssertTrue(pin.exists); pin.tap(); assertAlive()
        let jump = find("alena.quickSearch.jump.PLTR", timeout: 3)
        XCTAssertTrue(jump.exists); jump.tap()
        XCTAssertTrue(isSelected("alena.tab.market", "Market"), "Jump to Chart did not switch to Market")
        XCTAssertTrue(find("alena.market.chip.PLTR", timeout: 6).exists, "PLTR not selectable on Market")
        XCTAssertTrue(scrollTo("alena.market.chart", maxSwipes: 3).exists, "PLTR chart missing")

        find("alena.quickSearch.pill", timeout: 3).tap()
        let f2 = find("alena.quickSearch.field", timeout: 3)
        f2.tap(); f2.typeText("NVDA260117C190")
        let payoff = find("alena.quickSearch.payoff.NVDA260117C190", timeout: 4)
        XCTAssertTrue(payoff.exists, "Payoff Lab action missing")
        payoff.tap()
        XCTAssertTrue(find("alena.optionsChain", timeout: 6).exists, "Payoff Lab preview did not open")
        snapshot("round7-quicksearch-payoff")
        dismissSheets()
        assertAlive()
    }

    func testRound7DensityAndSectionPreferences() throws {
        let gear = find("alena.button.settings", timeout: 5)
        XCTAssertTrue(gear.exists); gear.tap()
        let density = scrollTo("alena.settings.density", maxSwipes: 8)
        XCTAssertTrue(density.exists, "Density picker missing")
        assertInsideWindow(density, "Density picker")
        let compact = density.buttons["Compact"]
        if compact.exists { compact.tap() } else { app.buttons["Compact"].firstMatch.tap() }
        assertAlive()
        let sections = scrollTo("alena.settings.sections", maxSwipes: 6)
        XCTAssertTrue(sections.exists, "Dashboard Sections editor missing")
        let up = scrollTo("alena.settings.sections.up.payoff", maxSwipes: 4)
        XCTAssertTrue(up.exists); for _ in 0..<3 where up.isHittable { up.tap() }
        let toggle = scrollTo("alena.settings.sections.toggle.briefs", maxSwipes: 4)
        XCTAssertTrue(toggle.exists); if toggle.isHittable { toggle.tap() }
        assertInsideWindow(toggle, "Section toggle")
        let chimes = scrollTo("alena.settings.tradeChimes", maxSwipes: 4)
        XCTAssertTrue(chimes.exists, "Trade chimes toggle missing")
        XCTAssertEqual(chimes.value as? String, "0", "Trade chimes must be OFF by default")
        XCTAssertTrue(scrollTo("alena.settings.tradeChimes.test", maxSwipes: 2).exists, "Test Chime button missing")
        snapshot("round7-settings-density")
        let reset = scrollTo("alena.settings.sections.reset", maxSwipes: 0)
        if !reset.exists { app.swipeDown(); app.swipeDown() }
        let r = scrollTo("alena.settings.sections.reset", maxSwipes: 4)
        if r.exists && r.isHittable { r.tap() }
        let done = find("alena.settings.done", timeout: 3)
        if done.exists { done.tap() }
        openTab("alena.tab.portfolio", "Portfolio")
        XCTAssertTrue(find("alena.button.settings", timeout: 4).exists)
        // Back to Spacious for the remaining tests.
        find("alena.button.settings", timeout: 3).tap()
        let d2 = scrollTo("alena.settings.density", maxSwipes: 8)
        if d2.buttons["Spacious"].exists { d2.buttons["Spacious"].tap() } else { app.buttons["Spacious"].firstMatch.tap() }
        find("alena.settings.done", timeout: 3).tap()
        assertAlive()
    }

    // MARK: Round 8: AI Fleet + System Health

    private func openAiFleet() {
        openTab("alena.tab.fleet", "Fleet")
        let seg = find("alena.fleet.segment", timeout: 5)
        XCTAssertTrue(seg.exists, "Missing Fleet segmented control")
        let ai = seg.buttons["AI Fleet"].exists ? seg.buttons["AI Fleet"] : app.buttons["AI Fleet"].firstMatch
        if ai.exists && !ai.isSelected { ai.tap() }
    }

    func testRound8AiFleetAndSyncCooldown() throws {
        openAiFleet()
        XCTAssertTrue(find("alena.aifleet.bestLane").exists, "Missing Best Available Lane")
        XCTAssertTrue(find("alena.aifleet.spend", timeout: 3).exists, "Missing spend strip")
        let sync = find("alena.aifleet.syncNow", timeout: 3)
        XCTAssertTrue(sync.exists)
        XCTAssertTrue(sync.label.contains("Sync Now") || sync.label.contains("Cooldown"), sync.label)
        if sync.label.contains("Sync Now") { sync.tap() }
        let cooling = NSPredicate(format: "label BEGINSWITH 'Cooldown'")
        expectation(for: cooling, evaluatedWith: sync)
        waitForExpectations(timeout: 5)
        let first = sync.label
        sleep(2)
        XCTAssertNotEqual(sync.label, first, "Cooldown should tick down every second")
        let card = scrollTo("alena.aifleet.card.claude")
        XCTAssertTrue(card.exists, "Missing Claude account card")
        XCTAssertTrue(find("alena.aifleet.sparkline.claude", timeout: 2).exists, "Missing 7-day sparkline")
        let win = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(card.frame.minX, win.minX - 0.5, "AI card clipped left: \(card.frame)")
        XCTAssertLessThanOrEqual(card.frame.maxX, win.maxX + 0.5, "AI card clipped right: \(card.frame)")
        // Machines segment still shows the classic fleet.
        let machines = app.buttons["Machines"].firstMatch
        XCTAssertTrue(machines.waitForExistence(timeout: 3) || { app.swipeDown(); app.swipeDown(); return machines.waitForExistence(timeout: 3) }())
        machines.tap()
        XCTAssertTrue(app.staticTexts["Failover leader"].firstMatch.waitForExistence(timeout: 3)
                      || app.staticTexts["FAILOVER LEADER"].firstMatch.waitForExistence(timeout: 2), "Machines segment missing leader card")
        assertAlive()
    }

    func testRound8SystemHealthDotAndJump() throws {
        openTab("alena.tab.market", "Market")
        let dot = find("alena.health.dot", timeout: 5)
        XCTAssertTrue(dot.exists, "Missing system health dot")
        let win = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(dot.frame.minX, win.minX - 0.5, "Health dot clipped left: \(dot.frame)")
        XCTAssertLessThanOrEqual(dot.frame.maxX, win.maxX + 0.5, "Health dot clipped right: \(dot.frame)")
        let settings = find("alena.button.settings", timeout: 2)
        if settings.exists { XCTAssertLessThanOrEqual(dot.frame.maxX, settings.frame.minX + 0.5, "Dot overlaps settings") }
        dot.tap()
        XCTAssertTrue(find("alena.health.sheet", timeout: 5).exists, "Health sheet did not open")
        for name in ["Watchers", "Robinhood Sync", "AI Accounts"] {
            XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 2), "Missing pillar \(name)")
        }
        let jump = find("alena.health.jump", timeout: 3)
        XCTAssertTrue(jump.exists, "Demo health is red; Jump to Issue must show")
        jump.tap()
        XCTAssertFalse(find("alena.health.sheet", timeout: 2).exists && find("alena.health.jump", timeout: 1).isHittable, "Sheet should dismiss")
        XCTAssertTrue(find("alena.fleet.segment", timeout: 5).exists, "Jump should land on Fleet")
        XCTAssertTrue(find("alena.aifleet.bestLane", timeout: 5).exists, "Jump should select AI Fleet segment")
        assertAlive()
    }

    func testRound8MobileReauthCard() throws {
        openAiFleet()
        let reauth = scrollIntoView("alena.aifleet.reauth.codex_biz1")
        XCTAssertTrue(reauth.exists, "Missing Re-auth on iPhone button")
        reauth.tap()
        let card = scrollIntoView("alena.aifleet.reauthSheet")
        XCTAssertTrue(card.exists, "Re-auth card did not appear")
        XCTAssertTrue(app.staticTexts["ALENA-8421"].firstMatch.waitForExistence(timeout: 3), "Missing user code")
        XCTAssertTrue(app.links["Open in Safari"].firstMatch.exists || app.buttons["Open in Safari"].firstMatch.exists, "Missing Safari link")
        let copy = find("alena.aifleet.reauth.copy", timeout: 3)
        XCTAssertTrue(copy.exists)
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].firstMatch.waitForExistence(timeout: 2), "Copy did not confirm")
        find("alena.aifleet.reauth.done", timeout: 2).tap()
        XCTAssertFalse(find("alena.aifleet.reauthSheet", timeout: 2).exists, "Done should dismiss the re-auth card")
        assertAlive()
    }

    // MARK: Round 9

    func testRound9MarketSplitViewAndExpectedMove() throws {
        openTab("alena.tab.market", "Market")
        let toggle = scrollIntoView("alena.market.splitViewToggle")
        XCTAssertTrue(toggle.exists, "Split view toggle missing")
        assertInsideWindow(toggle, "Split view toggle")
        // Round 10: unified 1-up | 2-up | 4-up chart-mode control.
        let twoUp = toggle.buttons["2-up"].firstMatch
        if twoUp.exists { twoUp.tap() } else { toggle.tap() }
        let split = scrollTo("alena.market.splitView")
        XCTAssertTrue(split.exists, "Split view grid missing")
        XCTAssertTrue(find("alena.market.splitView.pane.0", timeout: 5).exists, "SPY pane missing")
        XCTAssertTrue(find("alena.chart.expectedMove", timeout: 8).exists, "Expected move 1σ tag missing on SPY/QQQ")
        snapshot("round9-split-expected-move")
        assertInsideWindow(split, "Split view")
        let back = scrollIntoView("alena.market.splitViewToggle")
        let oneUp = back.buttons["1-up"].firstMatch
        if oneUp.exists && oneUp.isHittable { oneUp.tap() }
        assertAlive()
    }

    func testRound9SessionPhaseBarOnFocus() throws {
        openTab("alena.tab.focus", "Focus")
        let bar = find("alena.sessionPhase.bar", timeout: 6)
        XCTAssertTrue(bar.exists, "Session phase bar missing")
        snapshot("round9-session-phase")
        assertInsideWindow(bar, "Session phase bar")
        assertAlive()
    }

    func testRound9PortfolioCashflowToggleAndSheet() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("analytics")
        let mode = scrollIntoView("alena.equity.modeToggle")
        XCTAssertTrue(mode.exists, "Raw/Trading toggle missing")
        let trading = mode.buttons["Trading Return %"].firstMatch
        if trading.exists && trading.isHittable { trading.tap(); assertAlive() }
        snapshot("round9-equity-trading-return")
        let raw = mode.buttons["Raw Equity"].firstMatch
        if raw.exists && raw.isHittable { raw.tap() }
        let add = find("alena.equity.addCashflow", timeout: 3)
        XCTAssertTrue(add.exists, "Add cashflow button missing")
        add.tap()
        let amount = find("alena.cashflow.amount", timeout: 4)
        XCTAssertTrue(amount.exists, "Cashflow sheet did not open")
        snapshot("round9-cashflow-sheet")
        amount.tap(); amount.typeText("50")
        let save = find("alena.cashflow.save", timeout: 2)
        XCTAssertTrue(save.exists)
        save.tap()
        XCTAssertFalse(find("alena.cashflow.amount", timeout: 2).isHittable, "Sheet should dismiss after save")
        assertAlive()
    }

    func testRound9MilestonesScorecardRecapBlotter() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("analytics")
        let ms = scrollIntoView("alena.milestones.card", maxSwipes: 20)
        XCTAssertTrue(ms.exists, "Milestone card missing")
        snapshot("round9-milestones")
        assertInsideWindow(ms, "Milestone card")
        let wk = scrollIntoView("alena.weeklyScorecard.card", maxSwipes: 20)
        XCTAssertTrue(wk.exists, "Weekly scorecard missing")
        XCTAssertTrue(find("alena.weeklyScorecard.aiSpend", timeout: 4).exists, "AI spend row missing")
        snapshot("round9-weekly-scorecard")
        openPortfolioPane("journal")
        let recap = scrollIntoView("alena.recap.card", maxSwipes: 20)
        XCTAssertTrue(recap.exists, "Recap card missing")
        let mask = find("alena.recap.maskToggle", timeout: 4)
        XCTAssertTrue(mask.exists, "Mask toggle missing")
        snapshot("round9-recap-masked")
        XCTAssertTrue(app.staticTexts["$•••"].firstMatch.waitForExistence(timeout: 2), "Recap should be masked by default")
        if mask.isHittable { mask.tap() }
        let blotter = scrollIntoView("alena.blotter.view", maxSwipes: 20)
        XCTAssertTrue(blotter.exists, "Blotter missing")
        snapshot("round9-blotter")
        for c in ["all", "trades", "signals", "alerts", "system"] {
            let pill = find("alena.blotter.filter.\(c)", timeout: 2)
            XCTAssertTrue(pill.exists, "Blotter filter \(c) missing")
            if pill.isHittable { pill.tap(); assertAlive() }
        }
        assertAlive()
    }

    func testRound9PreFlightAndWhatIf() throws {
        openTab("alena.tab.portfolio", "Portfolio")
        openPortfolioPane("live")
        let badge = scrollIntoView("alena.preflight.badge", maxSwipes: 20)
        XCTAssertTrue(badge.exists, "Pre-flight badge missing")
        badge.tap()
        XCTAssertTrue(find("alena.preflight.details", timeout: 3).exists, "Pre-flight checks did not expand")
        snapshot("round9-preflight")
        let expand = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "alena.whatif.expand.")).firstMatch
        if expand.waitForExistence(timeout: 3) && expand.isHittable { expand.tap() }
        let slider = scrollIntoView("alena.whatif.slider", maxSwipes: 20)
        XCTAssertTrue(slider.exists, "What-if slider missing")
        let preset = find("alena.whatif.preset.+1.0", timeout: 3)
        if preset.isHittable { preset.tap() }
        XCTAssertTrue(find("alena.whatif.pnl", timeout: 2).exists)
        snapshot("round9-whatif")
        assertAlive()
    }

    // MARK: Fleet Manager Parity (Web + iOS) + Duo 4-Posture Sweep

    func testFleetManagerParityAndDuoPostures() throws {
        openTab("alena.tab.fleet", "Fleet")
        let strip = find("alena.fm.sectionStrip", timeout: 5)
        XCTAssertTrue(strip.exists, "Missing Fleet Manager section strip")

        // Walk through the ported Fleet Manager sections
        let sections: [String] = ["overview", "lanes", "topology", "services", "models", "alerts", "review", "settings"]
        for sec in sections {
            let pill = find("alena.fm.section.\(sec)", timeout: 3)
            if !pill.exists { strip.swipeLeft() }
            if pill.waitForExistence(timeout: 3) && pill.isHittable {
                pill.tap()
                assertAlive()
            }
        }

        // Launch and close Starship Desk Mode
        let deskBtn = find("alena.fm.deskMode.button", timeout: 4)
        XCTAssertTrue(deskBtn.exists, "Missing Fleet Desk Mode button")
        deskBtn.tap()
        assertAlive()
        let closeDesk = find("alena.fm.desk.close", timeout: 5)
        XCTAssertTrue(closeDesk.exists, "Missing Fleet Desk Mode close button")
        closeDesk.tap()
        assertAlive()

        // On iPhone Duo, verify 4 distinct postures preserve Fleet section state
        if isDuo {
            // Select Lanes and verify it survives compact -> portrait -> landscape -> tabletop
            let lanesPill = find("alena.fm.section.lanes", timeout: 3)
            if !lanesPill.exists { strip.swipeRight() }
            XCTAssertTrue(lanesPill.waitForExistence(timeout: 3))
            if !lanesPill.isHittable { strip.swipeRight() }
            XCTAssertTrue(lanesPill.isHittable)
            lanesPill.tap()
            XCTAssertTrue(lanesPill.isSelected)
            let field = scrollIntoView("alena.fm.lanes.search")
            XCTAssertTrue(field.isHittable)
            field.tap()
            field.typeText("ios")
            func assertLanePlace() {
                XCTAssertTrue(lanesPill.isSelected)
                XCTAssertEqual(find("alena.fm.lanes.search").value as? String, "ios")
            }
            assertLanePlace()

            // 1. Compact (closed portrait, hinge 0)
            XCUIDevice.shared.hinge?.angle = 0
            XCUIDevice.shared.orientation = .portrait
            Thread.sleep(forTimeInterval: 1.0)
            assertAlive()
            assertLanePlace()

            // 2. Unfolded portrait (hinge pi, landscapeLeft)
            XCUIDevice.shared.hinge?.angle = Double.pi
            XCUIDevice.shared.orientation = .landscapeLeft
            Thread.sleep(forTimeInterval: 1.0)
            assertAlive()
            assertLanePlace()

            // 3. Unfolded landscape (hinge pi, portrait)
            XCUIDevice.shared.hinge?.angle = Double.pi
            XCUIDevice.shared.orientation = .portrait
            Thread.sleep(forTimeInterval: 1.0)
            assertAlive()
            assertLanePlace()

            // 4. Tabletop (hinge pi/2, portrait)
            XCUIDevice.shared.hinge?.angle = Double.pi / 2
            XCUIDevice.shared.orientation = .portrait
            Thread.sleep(forTimeInterval: 1.0)
            assertAlive()
            assertLanePlace()
            XCTAssertTrue(find("alena.fm.sectionStrip", timeout: 4).exists, "Fleet Manager section strip lost after 4-posture sweep")
        }
    }
}
