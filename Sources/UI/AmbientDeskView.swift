#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Compact header/Market/Settings button that opens the Always-On Desk. 36pt square so it fits the 466pt Duo header.
struct AmbientOpenButton: View {
    @EnvironmentObject private var ui: UIState
    var height: CGFloat = 36
    var showsLabel = false
    var body: some View {
        Button {
            if ui.showSettings {
                // Let the Settings sheet finish dismissing before presenting the full-screen cover.
                ui.showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ui.showAmbient = true }
            } else { ui.showAmbient = true }
        } label: {
            Group {
                if showsLabel {
                    Label("Ambient Desk", systemImage: "sparkles.tv").font(.subheadline.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 12)
                } else {
                    Image(systemName: "sparkles.tv").frame(minWidth: min(44, height))
                }
            }
            .foregroundStyle(Alena.text)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Ambient Desk")
        .accessibilityIdentifier("alena.ambient.open")
    }
}

/// Always-On Desk: big live chart with extended-hours shading, live price with 300ms tick flash + session pulse,
/// open/today P&L, a ticking 3:20 PM ET hard-close countdown, and a ±4pt OLED pixel-shift drift. Keeps the screen
/// awake only while it is showing.
struct AmbientDeskView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var ui: UIState
    @State private var symbol: String = "SPY"

    private var symbols: [String] {
        MarketWatchlist.chips(watchlist: store.watchlist, core: store.coreSymbols, marketSymbols: store.marketOrdered.map(\.symbol))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let shift = PixelShift.offset(at: ctx.date)
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        topBar(now: ctx.date)
                        symbolSwitcher
                        priceBlock
                        pnlRow
                        countdown(now: ctx.date)
                        MarketChartView(symbol: symbol, compact: geo.size.width < 520).id("ambient-chart-\(symbol)")
                    }
                    .padding(.horizontal, LayoutMetrics.horizontalInset(width: geo.size.width))
                    .padding(.vertical, 12)
                    .frame(width: geo.size.width, alignment: .top)
                    .offset(x: CGFloat(shift.x), y: CGFloat(shift.y))
                    .animation(.easeInOut(duration: 2), value: shift.x + shift.y * 10)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.ambient.view")
        .onAppear {
            symbol = (layout.nav.symbol?.uppercased()).flatMap { symbols.contains($0) ? $0 : nil } ?? symbols.first ?? "SPY"
            setIdle(true)
        }
        .onDisappear { setIdle(false) }
        .task(id: symbol) { _ = await store.loadMarketBars(symbol: symbol, range: .oneDay) }
    }

    private func setIdle(_ on: Bool) {
        #if canImport(UIKit)
        // Restore to the user's Desk Display preference (false by default) when the desk closes.
        UIApplication.shared.isIdleTimerDisabled = on ? true : UserDefaults.standard.bool(forKey: "alena.deskDisplay")
        #endif
    }

    private func topBar(now: Date) -> some View {
        HStack(spacing: 8) {
            Text("Ambient Desk").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            SessionPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt, compact: layout.isCompactHeader)
            DataIdentityPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt, compact: true)
            Spacer(minLength: 4)
            Button { ui.showAmbient = false } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(Alena.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Ambient Desk")
            .accessibilityIdentifier("alena.ambient.close")
        }
    }

    private var symbolSwitcher: some View {
        InsetHScroll(spacing: 6) {
            ForEach(symbols, id: \.self) { s in
                let sel = s == symbol
                Button { symbol = s; layout.nav.symbol = s } label: {
                    Text(s).font(.caption.weight(.bold).monospaced()).lineLimit(1).fixedSize()
                        .foregroundStyle(sel ? Color.black : Alena.text)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sel ? .isSelected : [])
                .accessibilityIdentifier("alena.ambient.symbol.\(s)")
            }
        }
    }

    private var priceBlock: some View {
        let price = store.quotePrice(symbol)
        let ind = store.snapshot.indicators.first { $0.symbol.uppercased() == symbol }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(symbol).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.textMuted)
                .lineLimit(1).fixedSize()
            Text(Fmt.price(price)).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.5)
                .priceTickFlash(price, enabled: MarketSession.at(Date()).isTrading)
                .accessibilityIdentifier("alena.ambient.price")
            Spacer(minLength: 0)
            if let pct = ind?.dayChangePct {
                Text(Fmt.signedPct(pct)).font(.system(.headline, design: .monospaced).monospacedDigit())
                    .foregroundStyle(pnlColor(pct)).lineLimit(1).fixedSize()
            }
        }
    }

    private var pnlRow: some View {
        let positions = store.snapshot.positions
        let options = OptionStrategyView.merge(positions: positions, open: store.portfolio.openPositions)
        let equities = positions.filter { !$0.isOption }
        var open: Double? = nil
        for e in equities where e.lastIsLive { open = (open ?? 0) + e.unrealizedPnL }
        for o in options { if let lp = o.livePnL { open = (open ?? 0) + lp } }
        let today: Double? = store.currentRisk == nil ? nil : store.portfolio.account.map { $0.dayRealizedPnL + $0.dayUnrealizedPnL }
        return HStack(spacing: 10) {
            tile("Open P&L", open, "alena.ambient.openPnL")
            tile("Today's P&L", today, "alena.ambient.todayPnL")
        }
    }

    private func tile(_ label: String, _ v: Double?, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(Fmt.money(v)).font(.system(.title3, design: .monospaced).weight(.bold).monospacedDigit())
                .foregroundStyle(v.map(pnlColor) ?? Alena.textDim).lineLimit(1).minimumScaleFactor(0.6)
                .priceTickFlash(v)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.card))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    private func countdown(now: Date) -> some View {
        let c = HardCloseCountdown(at: now)
        let color = c.isUrgent ? Alena.amber : (c.phase == .closed ? Alena.textDim : Alena.cyan)
        return HStack(spacing: 8) {
            Image(systemName: "timer").foregroundStyle(color)
            Text(c.label).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).frame(minHeight: 40)
        .background(Capsule().fill(color.opacity(0.14)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.ambient.countdown")
    }
}
#endif
