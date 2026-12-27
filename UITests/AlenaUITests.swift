import XCTest

/// End-to-end sweep of Alena on iPhone Duo and iPhone 18 Pro Max simulators (Xcode 27.3 / iOS 27.3 SDK).
/// Elements are found by accessibility identifier first (`alena.tab.*`) and fall back to visible labels.
final class AlenaUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let tabs: [(id: String, label: String)] = [
        ("alena.tab.portfolio", "Portfolio"), ("alena.tab.focus", "Focus"), ("alena.tab.market", "Market"),
        ("alena.tab.shadow", "Shadow"), ("alena.tab.fleet", "Fleet"),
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
        let chart = find("alena.options.payoff.chart", timeout: 2)
        if chart.exists && chart.isHittable {
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
                .press(forDuration: 0.3, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        }
        XCTAssertTrue(scrollTo("alena.options.payoff.heatmap", maxSwipes: 3).exists, "Time-decay heatmap missing")
        snapshot("round2-options-payoff")
        if pct.exists && pct.isHittable { pct.tap() }

        let ladder = scrollIntoView("alena.portfolio.ladder")
        XCTAssertTrue(ladder.exists, "Preservation ladder missing")
        XCTAssertTrue(scrollTo("alena.portfolio.ladder.losscap", maxSwipes: 3).exists, "Loss-cap bar missing")
        XCTAssertTrue(scrollTo("alena.portfolio.ladder.track", maxSwipes: 3).exists, "Ladder track missing")
        snapshot("round2-preservation-ladder")

        let score = scrollIntoView("alena.portfolio.scorecard", maxSwipes: 16)
        XCTAssertTrue(score.exists, "Strategy scorecard missing")
        let spct = scrollTo("alena.scorecard.pct", maxSwipes: 2)
        if spct.exists && spct.isHittable { spct.tap(); assertAlive(); spct.tap() }
        let legend = find("alena.scorecard.legend.shadow-QQQ", timeout: 2)
        if legend.exists && legend.isHittable { legend.tap(); legend.tap(); assertAlive() }
        snapshot("round2-strategy-scorecard")

        openTab("alena.tab.shadow", "Shadow")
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
            identifier BEGINSWITH 'alena.' AND NOT identifier BEGINSWITH 'alena.tab.' AND NOT identifier BEGINSWITH 'alena.optionsChain.' AND NOT identifier BEGINSWITH 'alena.confluence.' AND NOT identifier BEGINSWITH 'alena.feedback.' AND NOT identifier BEGINSWITH 'alena.button.settings' \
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
        app.segmentedControls.firstMatch.buttons["Focus"].tap(); assertAlive()
        XCTAssertTrue(app.segmentedControls.firstMatch.buttons["Focus"].isSelected)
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
        XCTAssertTrue(scrollIntoView("alena.greeks.meter", maxSwipes: 10).exists, "Greeks meter missing")
        XCTAssertTrue(find("alena.greeks.thetaHour", timeout: 3).exists || scrollIntoView("alena.greeks.thetaHour", maxSwipes: 3).exists, "Hourly theta missing")
        snapshot("round5-greeks")
        XCTAssertTrue(scrollIntoView("alena.analytics.breakdown", maxSwipes: 20).exists, "Win/Loss analytics missing")
        XCTAssertTrue(find("alena.analytics.bucket.open_drive", timeout: 3).exists, "Open-drive bucket missing")
        snapshot("round5-analytics")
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
}

