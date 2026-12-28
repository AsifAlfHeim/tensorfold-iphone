import SwiftUI

/// Pre-Market Game Plan (9:00 AM ET) + Post-Close Replay (3:25 PM ET), with a history date switcher.
/// Live mode shows only server briefs; nil briefs render explicit "Waiting for ..." states.
struct DailyBriefsView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var date: String?
    @State private var route: TickerRoute?

    private var briefs: BriefsResponse { store.briefs }
    private var wide: Bool { layout.posture == .landscape || layout.posture == .tabletop }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Daily briefs", trailing: date ?? briefs.latestPreMarket?.date ?? briefs.latestPostClose?.date)
            if briefs.dates.count > 1 { dateSwitcher }
            if wide {
                HStack(alignment: .top, spacing: 12) { preCard; postCard }
            } else {
                preCard; postCard
            }
        }
        .monospacedDigit()
        .tickerDetailSheet($route)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("daily.briefs.card")
    }

    private var dateSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                dateChip(nil, "Latest")
                ForEach(briefs.dates, id: \.self) { d in dateChip(d, String(d.suffix(5))) }
            }
        }
        .accessibilityIdentifier("daily.briefs.dates")
    }

    private func dateChip(_ d: String?, _ label: String) -> some View {
        let sel = date == d
        return Button { date = d } label: {
            Text(label).font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(sel ? Color.black : Alena.text)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("daily.briefs.date.\(d ?? "latest")")
    }

    // MARK: Pre-market

    @ViewBuilder private var preCard: some View {
        if let b = briefs.brief(.preMarket, on: date) {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader(b, icon: "sunrise.fill", window: "9:00-9:30 AM ET", color: Alena.amber)
                HStack(spacing: 6) {
                    let vix = b.metric("vix", "VIX")?.doubleValue
                    Badge(text: "VIX \(AlenaFormatting.cleanMetric(vix))", color: (vix ?? 0) <= 0 ? Alena.textDim : ((vix ?? 0) >= 20 ? Alena.red : Alena.green), filled: true)
                    if let r = b.regime, !r.isEmpty { Badge(text: AlenaFormatting.humanizeLabel(r), color: Alena.violet) }
                    if let bias = b.metric("bias")?.display { Badge(text: AlenaUIFormat.humanize(bias), color: Alena.cyan) }
                }
                summary(b)
                bullets(b.bullets, icon: "bolt.fill", color: Alena.amber)
                if !b.focusSymbols.isEmpty {
                    Text("Focus tickers").font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(b.focusSymbols, id: \.self) { s in TickerChip(symbol: s) { route = TickerRoute(s) } } }
                    }
                }
            }
            .alenaCard(tint: Alena.amber)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("daily.briefs.premarket")
        } else {
            EmptyState(icon: "sunrise", title: BriefType.preMarket.waitingText,
                       detail: "The game plan posts automatically before the opening bell.")
                .accessibilityIdentifier("daily.briefs.premarket.empty")
        }
    }

    // MARK: Post-close

    @ViewBuilder private var postCard: some View {
        if let b = briefs.brief(.postClose, on: date) {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader(b, icon: "moon.haze.fill", window: "3:25 PM ET", color: Alena.violet)
                metricsStrip(b)
                summary(b)
                if !b.bullets.isEmpty {
                    Text("What worked / failed").font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                    bullets(b.bullets, icon: nil, color: Alena.text)
                }
                if !b.lessons.isEmpty {
                    Text("Lessons").font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                    bullets(b.lessons, icon: "lightbulb.fill", color: Alena.cyan)
                }
                if !b.focusSymbols.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(b.focusSymbols, id: \.self) { s in TickerChip(symbol: s) { route = TickerRoute(s) } } }
                    }
                }
            }
            .alenaCard(tint: Alena.violet)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("daily.briefs.postclose")
        } else {
            EmptyState(icon: "moon.haze", title: BriefType.postClose.waitingText,
                       detail: "The replay posts after positions are flat at 3:20 PM ET.")
                .accessibilityIdentifier("daily.briefs.postclose.empty")
        }
    }

    // MARK: Pieces

    private func cardHeader(_ b: DailyBrief, icon: String, window: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title.isEmpty ? b.type.title : AlenaUIFormat.humanize(b.title)).font(.headline).foregroundStyle(Alena.text).lineLimit(2)
                Text("\(b.date) · \(window)").font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func summary(_ b: DailyBrief) -> some View {
        if !b.summary.isEmpty {
            Text(b.summary).font(.subheadline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bullets(_ items: [String], icon: String?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let icon { Image(systemName: icon).font(.caption).foregroundStyle(color) }
                    else { Circle().fill(t.lowercased().hasPrefix("failed") ? Alena.red : Alena.green).frame(width: 6, height: 6) }
                    Text(t).font(.subheadline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func metricsStrip(_ b: DailyBrief) -> some View {
        let m = b.sortedMetrics
        if !m.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(m, id: \.key) { kv in
                        let isPnL = kv.key.lowercased().contains("pnl")
                        let v = kv.value.doubleValue
                        let absent = v.map { !$0.isFinite || $0 == 0 } ?? (kv.value == .null || kv.value.display.isEmpty)
                        let display = isPnL ? Fmt.money(v) : AlenaUIFormat.humanize(kv.value.display)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(AlenaUIFormat.humanize(kv.key)).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                            Text(absent ? AlenaFormatting.missing : display)
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                                .foregroundStyle(isPnL && !absent ? pnlColor(v ?? 0) : Alena.text).lineLimit(1)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
                    }
                }
            }
            .accessibilityIdentifier("daily.briefs.metrics")
        }
    }
}
