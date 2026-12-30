import SwiftUI

/// Round 10: 2-column grid that renders a lone trailing card full width instead of half-width beside empty space.
struct AdaptivePairGrid<Item, Cell: View>: View {
    let items: [Item]
    var columns: Int = 2
    var spacing: CGFloat = 12
    @ViewBuilder var cell: (Item) -> Cell

    var body: some View {
        let n = max(1, columns)
        VStack(spacing: spacing) {
            ForEach(Array(PairGridLayout.rows(count: items.count, columns: n).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(row, id: \.self) { i in
                        cell(items[i]).frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    // Only partial rows that are not lone cards get filler; a single item spans the full width.
                    if row.count < n && !PairGridLayout.spansFullWidth(row: row, columns: n) {
                        ForEach(0..<(n - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
        }
    }
}

/// Show the age of the price beside it, even when the transport is polling normally.
struct QuoteAgeLabel: View {
    let time: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            let valid = time.map { $0 > .distantPast && $0 <= tick.date } == true
            let stale = HeaderIdentity.isStale(lastUpdate: time, now: tick.date)
            Text(valid ? HeaderIdentity.freshness(lastUpdate: time, now: tick.date) : "Quote time unknown")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(stale ? Alena.amber : Alena.textDim)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Round 10: persistent identity pill, separate from freshness. Demo is always amber `DEMO`, never green `LIVE`.
struct DataIdentityPill: View {
    let isDemo: Bool
    @EnvironmentObject private var store: MissionControlStore
    var lastUpdate: Date? = nil
    var compact = false
    /// Phone widths drop the "Updated " prefix so the tab title keeps its full width.
    var concise = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let id = HeaderIdentity.identity(isDemo: isDemo)
            let identity = !isDemo && store.lastSuccessAt == nil ? (store.lastError == nil ? "CONNECTING" : "UNAVAILABLE") : id.label
            let stale = HeaderIdentity.isStale(lastUpdate: lastUpdate, now: ctx.date)
            let c: Color = isDemo ? Alena.amber : (stale ? Alena.amber : Alena.green)
            let freshness = HeaderIdentity.freshness(lastUpdate: lastUpdate, now: ctx.date)
            let shownFreshness = concise && freshness.hasPrefix("Updated ") ? String(freshness.dropFirst("Updated ".count)) : freshness
            HStack(spacing: 5) {
                Text(identity).font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(0.6)
                    .foregroundStyle(isDemo ? Color.black : c)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(isDemo ? Alena.amber : c.opacity(0.18)))
                if !compact {
                    Text(shownFreshness)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(stale ? Alena.amber : Alena.textMuted).lineLimit(1)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityLabel(identity + " · " + freshness)
            .accessibilityIdentifier("alena.header.identity")
        }
    }
}

/// Subtle `DEMO` tag for secondary surfaces (Quick Search, Market, Account).
struct DemoTag: View {
    let isDemo: Bool
    var body: some View {
        if isDemo {
            Text("DEMO").font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(0.6)
                .foregroundStyle(Alena.amber)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(Capsule().strokeBorder(Alena.amber.opacity(0.7), lineWidth: 1))
                .accessibilityLabel("Demo data")
                .accessibilityIdentifier("alena.demoTag")
        }
    }
}

/// Round 10: ONE authoritative daily risk display. 25% daily equity-loss floor vs day-start equity, separated from
/// open-position stress loss, plus the 0DTE-only 3:20 PM ET closeout driven by a single clock.
struct AuthoritativeRiskView: View {
    let account: PortfolioAccount
    let meters: PortfolioRiskMeters?
    let exposure: PortfolioExposure
    @State private var showAssumptions = false

    var body: some View {
        let net = account.dayRealizedPnL + account.dayUnrealizedPnL
        let r = DailyRiskDisplay(dayStartEquity: account.totalEquity - net, netPnLUSD: net, stressLossUSD: exposure.stressLoss, meters: meters)
        let zeroDTE = exposure.zeroDTECount
        let color: Color = r.breached ? Alena.red : (r.usedFraction >= 0.75 ? Alena.amber : Alena.green)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Daily risk", trailing: meters.map { PortfolioView.pct($0.dailyLossCapPct) + " equity-loss limit" })
                InfoPopoverButton(topicID: "risk_daily_loss_cap")
            }
            if meters != nil {
                row("Day-start equity", DailyRiskDisplay.usd(r.dayStartEquity))
                row("Daily loss limit", DailyRiskDisplay.usd(r.dailyLossLimitUSD))
                row("Hard equity floor", DailyRiskDisplay.usd(r.hardFloorUSD))
                row("Today's net P&L", Fmt.money(r.netPnLUSD), pnlColor(r.netPnLUSD))
                HStack {
                    Text("Distance to floor").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                    Spacer(minLength: 8)
                    Text(DailyRiskDisplay.usd(r.distanceToFloorUSD))
                        .font(.system(.headline, design: .monospaced).monospacedDigit()).foregroundStyle(color).lineLimit(1)
                }
                Meter(value: 1 - r.usedFraction, color: color)
                    .accessibilityLabel("Daily loss buffer \(Int(((1 - r.usedFraction) * 100).rounded())) percent remaining")
            } else {
                Text("Risk unavailable").foregroundStyle(Alena.amber)
            }
            if !exposure.positions.isEmpty && exposure.stressLoss == nil {
                Text("Stress loss unknown or unlimited").font(.caption).foregroundStyle(Alena.amber)
            }
            if let label = r.stressLabel, meters != nil {
                Rectangle().fill(Alena.hairline).frame(height: 1)
                Button { showAssumptions.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(label).font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: showAssumptions ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(Alena.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.risk.stress")
                if showAssumptions {
                    Text("This scenario assumes each share position hits its stop and each option strategy reaches maximum loss. Daily loss includes realized and unrealized P&L.")
                        .font(.caption2).foregroundStyle(Alena.textDim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Rectangle().fill(Alena.hairline).frame(height: 1)
            if !exposure.expiryCoverageKnown {
                Text("Expiry coverage incomplete").font(.caption).foregroundStyle(Alena.amber)
            }
            if zeroDTE > 0 || exposure.expiryCoverageKnown {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let st = ZeroDTECloseout.state(at: ctx.date, zeroDTECount: zeroDTE)
                    let c: Color = {
                        switch st {
                        case .due(let rem, _): return rem < 15 * 60 ? Alena.red : Alena.cyan
                        case .pastDeadline: return Alena.red
                        case .noneDue: return Alena.green
                        case .marketClosed: return Alena.textMuted
                        }
                    }()
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "clock").foregroundStyle(c)
                            Text(ZeroDTECloseout.title(at: ctx.date, zeroDTECount: zeroDTE))
                                .font(.system(.footnote, design: .monospaced).weight(.semibold).monospacedDigit())
                                .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        if let d = ZeroDTECloseout.detail(at: ctx.date, zeroDTECount: zeroDTE) {
                            Text(d).font(.caption).foregroundStyle(c)
                        }
                        Text("Non-0DTE swings: \(ZeroDTECloseout.overnightEligible.lowercased())").font(.caption2).foregroundStyle(Alena.textDim)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("alena.portfolio.closeout")
                }
            }
        }
        .alenaCard(tint: meters != nil && r.breached ? Alena.red : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.dailyRisk")
    }

    private func row(_ k: String, _ v: String, _ c: Color = Alena.text) -> some View {
        HStack {
            Text(k).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
            Spacer(minLength: 8)
            Text(v).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c).lineLimit(1)
        }
    }
}
