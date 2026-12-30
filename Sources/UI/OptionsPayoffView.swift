#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// OptionStrat-style payoff lab: P&L curve (Exp + T+0), time-decay heatmap, DTE + 3:20 PM ET flat countdown,
/// and a What-If preview anchored to live SPY / QQQ. Read-only: nothing here places an order.
struct OptionsPayoffView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    /// Live option positions (may be empty: the view opens in What-If mode).
    let positions: [OptionStrategyView]

    @State private var whatIf = false
    @State private var selectedID: String?
    @State private var preset: WhatIfPreset = .spyBullPut
    @State private var offset: Double?
    @State private var width: Double = 1
    @State private var contracts: Double = 1
    @State private var dte: Double = 5
    @State private var ivPct: Double = 0
    @State private var useCustomPremium = false
    @State private var netPremium: Double = 1.00
    @State private var showPct = false
    @State private var scrubPrice: Double?
    @State private var haptics = HapticScrubController()

    private var vix: Double? { store.livePrice("VIX") }
    private var isWhatIf: Bool { whatIf || positions.isEmpty }
    private var equity: Double {
        store.portfolio.account?.totalEquity ?? (isWhatIf ? WhatIfPreset.defaultEquity : 0)
    }

    private var selectedPosition: OptionStrategyView? { positions.first { $0.id == selectedID } ?? positions.first }

    private func liveStrategy() -> OptionsStrategy? {
        let p = selectedPosition
        guard let p, p.valuationError == nil, let spot = store.livePrice(p.underlying) else { return nil }
        return p.payoffStrategy(spot: spot, vix: vix)
    }

    /// Scale-out plan when the strategy carries 2+ contracts (premium per contract as the entry).
    private func houseMoney(_ s: OptionsStrategy) -> HouseMoneyScaleOut? {
        if isWhatIf {
            return HouseMoneyScaleOut(quantity: contracts, avgEntry: abs(s.netPremium), markPrice: abs(s.netPremium), isOption: true)
        }
        let p = selectedPosition
        guard let p, let q = p.quantity, let e = p.netDebitCredit else { return nil }
        let mark = p.livePnL.map { abs(e) + $0 / (q * 100) }
        return HouseMoneyScaleOut(quantity: q, avgEntry: e, markPrice: mark, isOption: true)
    }

    private func whatIfStrategy() -> OptionsStrategy? {
        guard let spot = store.livePrice(preset.underlying), spot.isFinite, spot > 0 else { return nil }
        let iv = ivPct > 0 ? ivPct / 100 : OptionIV.resolve(vix: vix)
        var s = preset.strategy(spot: spot, iv: iv, dte: dte, offset: offset,
                                width: preset == .qqq0DTECall ? nil : width, contracts: contracts, equity: equity)
        if useCustomPremium {
            let credit = preset == .spyBullPut || preset == .spyIronCondor
            s.netPremiumOverride = credit ? -abs(netPremium) : abs(netPremium)
        }
        return s
    }

    var body: some View {
        let strategy = isWhatIf ? whatIfStrategy() : liveStrategy()
        VStack(alignment: .leading, spacing: 12) {
            header(strategy)
            modePicker
            if !isWhatIf, let issue = (positions.first { $0.id == selectedID } ?? positions.first)?.valuationError {
                Text("Payoff unavailable · " + issue).foregroundStyle(Alena.amber)
            } else if let s = strategy {
                let a = OptionsPayoffEngine.analyze(s, steps: 100, heatRows: layout.posture == .compact ? 7 : 9)
                // Dec 28: no per-trade cap; warn only when a defined max loss exceeds available buying power (or loss is unlimited).
                if exceedsBuyingPower(a) { riskWarning(a) }
                pills(a, s)
                let wide = layout.posture == .landscape || layout.posture == .tabletop
                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        payoffChart(a, s).frame(maxWidth: .infinity)
                        HeatmapGrid(map: a.heatmap, spot: s.spot).frame(maxWidth: .infinity)
                    }
                } else {
                    payoffChart(a, s)
                    HeatmapGrid(map: a.heatmap, spot: s.spot)
                }
                GreeksMeterView(title: s.name, underlying: s.underlying, legs: s.legs.map { var leg = $0; leg.qty *= s.contracts; return leg }, dteDays: isWhatIf ? s.dte : nil, embedded: true)
                // Round 9: instant what-if underlying move, repriced through the payoff engine.
                WhatIfSliderView(symbol: s.underlying, underlying: s.spot, quantity: s.contracts, multiplier: 100,
                                 positionValue: abs(s.netPremium * 100 * s.contracts), accountEquity: equity,
                                 pnlAtPrice: { s.currentPnL(at: $0) })
                if isWhatIf { controls(s) }
                if let hm = houseMoney(s) { HouseMoneyCardView(symbol: s.underlying, base: hm, title: isWhatIf ? "What-If scale-out" : "House-Money Scale-Out") }
            } else {
                Text("Waiting for a live \(isWhatIf ? preset.underlying : (positions.first?.underlying ?? "SPY")) price to anchor the payoff.")
                    .font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 80)
                if isWhatIf { presetChips }
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.options.payoff")
        .onChange(of: preset) { _, p in
            offset = nil
            width = p.defaultWidth
            dte = p.defaultDTE
            scrubPrice = nil
        }
    }

    private var buyingPower: Double? { store.portfolio.account?.buyingPower }

    private func exceedsBuyingPower(_ a: PayoffAnalysis) -> Bool {
        guard let bp = buyingPower, bp > 0 else { return false }
        guard let l = a.maxLoss else { return true }
        return abs(l) > bp + 0.005
    }

    private func riskWarning(_ analysis: PayoffAnalysis) -> some View {
        let known = (buyingPower ?? 0) > 0
        let loss = analysis.maxLoss.map { PortfolioView.usd(abs($0)) } ?? "Unlimited"
        let color = known ? Alena.red : Alena.amber
        return VStack(alignment: .leading, spacing: 4) {
            Label(known ? "Max loss exceeds buying power" : "Cannot verify buying power", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
            Text(known ? "Max loss: \(loss). Buying power: \(PortfolioView.usd(buyingPower ?? 0)). No per-trade cap."
                       : "Max loss: \(loss). Account equity unavailable.")
                .font(.footnote)
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.options.payoff.guardrail")
    }

    // MARK: Header / countdown

    private func header(_ s: OptionsStrategy?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Options payoff", trailing: isWhatIf ? "What-If preview" : s.map { AlenaUIFormat.humanize($0.name) })
            AlenaFlowLayout {
                InfoPopoverButton(topicID: AlenaGuideCatalog.topicID(forStrategyName: s?.name ?? preset.rawValue), label: "Strategy")
                InfoPopoverButton(topicID: "risk_per_trade", label: "Risk guardrails")
                if s == nil { InfoPopoverButton(topicID: "greeks", label: "Greeks") }
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let days = isWhatIf ? s.map { Int($0.dte.rounded()) } : selectedPosition?.dte
                let st = FlatCloseoutClock.status(at: ctx.date)
                let c: Color = { switch st { case .countingDown(let r): return r < 900 ? Alena.amber : Alena.cyan; case .flatWindow: return Alena.red; case .marketClosed: return Alena.textMuted } }()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { dteBadge(days); if days == 0 { flatBadge(ctx.date, c) }; Spacer(minLength: 0) }
                    VStack(alignment: .leading, spacing: 6) { dteBadge(days); if days == 0 { flatBadge(ctx.date, c) } }
                }
            }
        }
    }

    @ViewBuilder private func dteBadge(_ days: Int?) -> some View {
        if let days {
            Badge(text: days < 0 ? "Expired" : days == 0 ? "0DTE" : "\(days) DTE", color: days <= 0 ? Alena.amber : Alena.violet)
                .accessibilityIdentifier("alena.options.payoff.dte")
        }
    }

    private func flatBadge(_ now: Date, _ c: Color) -> some View {
        Text(FlatCloseoutClock.label(at: now))
            .font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit())
            .foregroundStyle(c).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(c.opacity(0.14))).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("alena.options.payoff.flat")
    }

    private var modePicker: some View {
        HStack(spacing: 6) {
            if !positions.isEmpty {
                chip("Live", !whatIf, "alena.options.payoff.mode.live") { whatIf = false; scrubPrice = nil }
                if positions.count > 1 && !whatIf {
                    Menu {
                        ForEach(positions) { p in Button("\(p.underlying) · \(AlenaUIFormat.humanize(p.strategyName))") { selectedID = p.id } }
                    } label: { Image(systemName: "chevron.down.circle").foregroundStyle(Alena.cyan).frame(minWidth: 32, minHeight: 32) }
                }
            }
            chip("What-If", isWhatIf, "alena.options.payoff.mode.whatif") { whatIf = true; scrubPrice = nil }
            Spacer(minLength: 0)
            chip(showPct ? "%" : "$", showPct, "alena.options.payoff.pct") { showPct.toggle() }
        }
    }

    private func chip(_ t: String, _ on: Bool, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.subheadline.weight(.bold)).frame(minWidth: 44, minHeight: 32).padding(.horizontal, 6)
                .foregroundStyle(on ? Color.black : Alena.textMuted)
                .background(Capsule().fill(on ? Alena.green : Alena.cardRaised))
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
    }

    // MARK: Pills

    private func pills(_ a: PayoffAnalysis, _ s: OptionsStrategy) -> some View {
        let items: [(String, String, Color)] = [
            ("Max profit", a.maxProfit.map { Fmt.money($0) } ?? "Unlimited", Alena.green),
            ("Max loss", a.maxLoss.map { Fmt.money($0) } ?? "Unlimited", Alena.red),
            ("R:R", a.riskRewardRatio.map { String(format: "%.2f", $0) } ?? "—", Alena.cyan),
            ("Breakeven", a.breakevens.isEmpty ? "—" : a.breakevens.map { Fmt.price($0) }.joined(separator: " / "), Alena.amber),
            (s.isCredit ? "Credit" : "Debit", PortfolioView.usd(s.netPremiumUSD), Alena.text),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.0) { i in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(i.0).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                        Text(i.1).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(i.2).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Alena.cardRaised))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityIdentifier("alena.options.payoff.pills")
    }

    // MARK: Chart

    @ViewBuilder private func payoffChart(_ a: PayoffAnalysis, _ s: OptionsStrategy) -> some View {
        let pts = a.points
        let sp = scrubPrice.flatMap { p in pts.min { abs($0.price - p) < abs($1.price - p) } }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("@ \(Fmt.price(sp?.price ?? s.spot))").font(.system(.caption, design: .monospaced).weight(.bold)).foregroundStyle(Alena.text)
                let e = sp.map { showPct ? $0.expirationPct : $0.expirationPnl } ?? (showPct ? s.expirationPnL(at: s.spot) / s.capitalBasis * 100 : s.expirationPnL(at: s.spot))
                let c = sp.map { showPct ? $0.currentPct : $0.currentPnl } ?? (showPct ? s.currentPnL(at: s.spot) / s.capitalBasis * 100 : s.currentPnL(at: s.spot))
                Text("Exp \(fmt(e))").font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(e))
                Text("T+0 \(fmt(c))").font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(c))
                Spacer(minLength: 0)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine).accessibilityIdentifier("alena.options.payoff.readout")
            #if canImport(Charts)
            Chart {
                ForEach(pts) { p in
                    let y = showPct ? p.expirationPct : p.expirationPnl
                    AreaMark(x: .value("Price", p.price), yStart: .value("Zero", 0), yEnd: .value("Profit", max(0, y)), series: .value("Fill", "profit"))
                        .foregroundStyle(Alena.green.opacity(0.22))
                    AreaMark(x: .value("Price", p.price), yStart: .value("Zero", 0), yEnd: .value("Loss", min(0, y)), series: .value("Fill", "loss"))
                        .foregroundStyle(Alena.red.opacity(0.22))
                }
                ForEach(pts) { p in
                    LineMark(x: .value("Price", p.price), y: .value("P&L", showPct ? p.expirationPct : p.expirationPnl), series: .value("Curve", "Exp"))
                        .foregroundStyle(Alena.text).lineStyle(StrokeStyle(lineWidth: 2))
                }
                ForEach(pts) { p in
                    LineMark(x: .value("Price", p.price), y: .value("P&L", showPct ? p.currentPct : p.currentPnl), series: .value("Curve", "T+0"))
                        .foregroundStyle(Alena.cyan).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Alena.hairline)
                ForEach(a.breakevens, id: \.self) { b in
                    RuleMark(x: .value("Breakeven", b)).foregroundStyle(Alena.amber.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top) { Text(Fmt.price(b)).font(.caption2.weight(.semibold)).foregroundStyle(Alena.amber) }
                }
                RuleMark(x: .value("Spot", s.spot)).foregroundStyle(Alena.violet)
                    .annotation(position: .bottom) { Text("\(s.underlying) \(Fmt.price(s.spot))").font(.caption2.weight(.bold)).foregroundStyle(Alena.violet) }
                if let sp {
                    RuleMark(x: .value("Scrub", sp.price)).foregroundStyle(Alena.textMuted)
                    PointMark(x: .value("Scrub", sp.price), y: .value("P&L", showPct ? sp.expirationPct : sp.expirationPnl)).foregroundStyle(Alena.text)
                    PointMark(x: .value("Scrub", sp.price), y: .value("P&L", showPct ? sp.currentPct : sp.currentPnl)).foregroundStyle(Alena.cyan)
                }
            }
            .padding(.top, 18)
            .chartXScale(domain: (pts.first?.price ?? 0)...(pts.last?.price ?? 1))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Alena.hairline); AxisValueLabel().foregroundStyle(Alena.textDim) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Alena.hairline); AxisValueLabel().foregroundStyle(Alena.textDim) } }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if let frame = proxy.plotFrame {
                                    let x = v.location.x - geo[frame].origin.x
                                    if let p: Double = proxy.value(atX: x) {
                                        scrubPrice = p
                                        // Round 7: one crisp tick per curve sample (~0.25 steps), never faster than 45ms.
                                        if let near = pts.min(by: { abs($0.price - p) < abs($1.price - p) }) { haptics.tick(near.price) }
                                    }
                                }
                            }
                            .onEnded { _ in scrubPrice = nil; haptics.end() })
                }
            }
            .frame(height: layout.posture == .tabletop ? 170 : (layout.posture == .compact ? 200 : 230))
            .accessibilityIdentifier("alena.options.payoff.chart")
            #endif
            HStack(spacing: 12) {
                legend(Alena.text, "At expiration", dashed: false); legend(Alena.cyan, "T+0 (today)", dashed: true)
                Spacer(minLength: 0)
            }
        }
    }

    private func legend(_ c: Color, _ t: String, dashed: Bool) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(c).frame(width: dashed ? 8 : 14, height: 2)
            Text(t).font(.caption2).foregroundStyle(Alena.textMuted)
        }
    }

    private func fmt(_ v: Double) -> String { showPct ? Fmt.signedPct(v) : Fmt.money(v) }

    // MARK: What-If controls

    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(WhatIfPreset.allCases) { p in
                    Button { preset = p } label: {
                        Text(p.rawValue).font(.caption.weight(.bold)).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 32)
                            .foregroundStyle(preset == p ? Color.black : Alena.textMuted)
                            .background(Capsule().fill(preset == p ? Alena.cyan : Alena.cardRaised))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.options.payoff.preset.\(p.shortLabel.replacingOccurrences(of: " ", with: ""))")
                }
            }
        }
    }

    private func controls(_ strategy: OptionsStrategy) -> some View {
        // Keep the engine's risk-sized strike until the user moves the slider.
        let strike = strategy.legs.first?.strike ?? strategy.spot.rounded()
        let delta = strike - strategy.spot.rounded()
        let automatic = preset == .spyBullPut ? -delta : (preset == .spyIronCondor ? 8 : delta)
        let strikeOffset = Binding<Double>(get: { offset ?? automatic }, set: { offset = $0 })
        return VStack(alignment: .leading, spacing: 8) {
            presetChips
            AdaptiveGrid(columns: layout.posture == .compact ? 1 : 2) {
                slider(preset == .spyCallDebit ? "Long strike offset" : (preset == .qqq0DTECall ? "Strike offset" : "Short strike offset"), strikeOffset, -15...20, 1, "%+.0f")
                if preset != .qqq0DTECall { slider("Spread width", $width, 1...20, 1, "$%.0f") }
                slider("DTE", $dte, 0...45, preset == .qqq0DTECall ? 0.25 : 1, "%.2f")
                slider(ivPct > 0 ? "IV" : "IV (live VIX)", $ivPct, 0...80, 1, "%.0f%%")
                Stepper(value: $contracts, in: 1...20, step: 1) {
                    Text("Qty \(Int(contracts))").font(.system(.subheadline, design: .monospaced)).foregroundStyle(Alena.text)
                }.accessibilityIdentifier("alena.options.payoff.qty")
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $useCustomPremium) {
                        Text(preset == .spyBullPut || preset == .spyIronCondor ? "Net credit override" : "Net debit override")
                            .font(.caption).foregroundStyle(Alena.textMuted)
                    }.tint(Alena.green)
                    if useCustomPremium {
                        Stepper(value: $netPremium, in: 0.05...20, step: 0.05) {
                            Text(Fmt.price(netPremium)).font(.system(.subheadline, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                        }
                    }
                }.accessibilityIdentifier("alena.options.payoff.premium")
            }
        }
        .accessibilityIdentifier("alena.options.payoff.whatif")
    }

    private func slider(_ name: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, _ f: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
                Spacer(minLength: 4)
                Text(String(format: f, v.wrappedValue)).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
            }
            Slider(value: v, in: r, step: step).tint(Alena.cyan)
        }
    }
}

/// Price x Time grid with green/neutral/red shading.
struct HeatmapGrid: View {
    let map: TimeDecayHeatmap
    let spot: Double

    var body: some View {
        let nearest = map.prices.enumerated().min { abs($0.element - spot) < abs($1.element - spot) }?.offset
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                Text("Price").frame(width: 64, alignment: .leading)
                ForEach(Array(map.columns.enumerated()), id: \.offset) { _, c in Text(c.label).frame(maxWidth: .infinity) }
            }
            .font(.caption2.weight(.bold)).textCase(.uppercase).foregroundStyle(Alena.textDim)
            ForEach(Array(map.prices.enumerated()), id: \.offset) { r, p in
                HStack(spacing: 3) {
                    Text(Fmt.price(p)).font(.system(.caption2, design: .monospaced).weight(r == nearest ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(r == nearest ? Alena.violet : Alena.textMuted).frame(width: 64, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
                    ForEach(0..<map.columns.count, id: \.self) { c in
                        let cell = map.cell(row: r, column: c)
                        let h = cell?.heat ?? 0
                        Text(cell.map { Self.compact($0.pnl) } ?? "—")
                            .font(.system(.caption2, design: .monospaced).weight(.semibold).monospacedDigit())
                            .foregroundStyle(abs(h) > 0.55 ? Color.black : Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Self.color(h)))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.options.payoff.heatmap")
    }

    static func color(_ h: Double) -> Color {
        if abs(h) < 0.04 { return Alena.cardRaised }
        return (h > 0 ? Alena.green : Alena.red).opacity(0.18 + 0.72 * min(1, abs(h)))
    }
    static func compact(_ v: Double) -> String {
        let a = abs(v); let s = v < 0 ? "-" : (v > 0 ? "+" : "")
        return a >= 1000 ? "\(s)$\(String(format: "%.1f", a / 1000))K" : "\(s)$\(Int(a.rounded()))"
    }
}
#endif
