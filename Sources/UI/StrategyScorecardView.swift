#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Live Playbook vs. parked Shadow (SPY, QQQ) comparison curve with % / $ toggle, scrubbing and legend toggles.
struct LiveVsShadowChart: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    let curves: [LiveVsShadowCurve]
    @State private var showPct = false
    @State private var hidden: Set<String> = []
    @State private var scrubDate: Date?

    static func color(_ c: LiveVsShadowCurve) -> Color {
        c.kind == .live ? Alena.green : (c.symbol == "QQQ" ? Alena.violet : Alena.cyan)
    }

    var body: some View {
        let visible = curves.filter { !hidden.contains($0.id) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live vs. Shadow").font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim)
                Spacer(minLength: 6)
                Button { showPct.toggle() } label: {
                    Text(showPct ? "%" : "$").font(.subheadline.weight(.bold)).frame(minWidth: 44, minHeight: 32)
                        .foregroundStyle(Color.black).background(Capsule().fill(Alena.cyan))
                }
                .buttonStyle(.plain).accessibilityIdentifier("alena.scorecard.pct")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(curves) { c in
                        let on = !hidden.contains(c.id)
                        let v = scrubDate.flatMap { c.point(nearest: $0) } ?? c.last
                        Button { if on { hidden.insert(c.id) } else { hidden.remove(c.id) } } label: {
                            HStack(spacing: 4) {
                                Circle().fill(on ? Self.color(c) : Color.clear).overlay(Circle().stroke(Self.color(c), lineWidth: 1)).frame(width: 8, height: 8)
                                Text(AlenaUIFormat.humanize(c.label)).font(.caption.weight(.semibold)).foregroundStyle(on ? Alena.text : Alena.textDim)
                                Text(v.map { showPct ? Fmt.signedPct($0.pct) : Fmt.money($0.pnl) } ?? AlenaFormatting.missing)
                                    .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(v?.pnl ?? 0))
                            }
                            .padding(.horizontal, 8).frame(minHeight: 32).background(Capsule().fill(Alena.cardRaised))
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("alena.scorecard.legend.\(c.id)")
                    }
                }
            }
            if visible.allSatisfy({ $0.points.isEmpty }) {
                Text(visible.isEmpty && !curves.isEmpty ? "Select a curve to display." : "No closed trades yet.")
                    .font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                #if canImport(Charts)
                Chart {
                    RuleMark(y: .value("Zero", 0)).foregroundStyle(Alena.hairline)
                    ForEach(visible) { c in
                        ForEach(c.points) { p in
                            LineMark(x: .value("Time", p.ts), y: .value("P&L", showPct ? p.pct : p.pnl), series: .value("Curve", AlenaUIFormat.humanize(c.label)))
                                .foregroundStyle(Self.color(c)).interpolationMethod(.stepEnd)
                                .lineStyle(StrokeStyle(lineWidth: c.kind == .live ? 2.5 : 1.5, dash: c.kind == .live ? [] : [5, 3]))
                        }
                    }
                    if let d = scrubDate { RuleMark(x: .value("Scrub", d)).foregroundStyle(Alena.textMuted) }
                }
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(Alena.hairline); AxisValueLabel().foregroundStyle(Alena.textDim) } }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { v in
                                    if let f = proxy.plotFrame, let d: Date = proxy.value(atX: v.location.x - geo[f].origin.x) { scrubDate = d }
                                }
                                .onEnded { _ in scrubDate = nil })
                    }
                }
                .frame(height: layout.posture == .tabletop ? 140 : 180)
                .accessibilityIdentifier("alena.scorecard.chart")
                #endif
            }
        }
    }
}

/// Strategy scorecard: live playbook rows (always show live strategies' ratings & weights, real 0 / — when no trades)
/// and parked shadow rows, plus the comparison curve.
struct StrategyScorecardView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        let sc = store.strategyScorecard
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Strategy scorecard", trailing: sc.source == "server" ? nil : (sc.source == "demo" ? "demo" : "computed locally"))
            LiveVsShadowChart(curves: sc.curves)
            if sc.rows.isEmpty {
                Text("Strategies appear once the playbook or shadow runner reports.").font(.footnote).foregroundStyle(Alena.textDim)
            } else {
                if !sc.liveRows.isEmpty { group("Live playbook", sc.liveRows) }
                if !sc.shadowRows.isEmpty { group("Parked shadow · SPY & QQQ", sc.shadowRows) }
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.scorecard")
        .task(id: "\(store.isDemo)|\(store.lastSuccessAt?.timeIntervalSince1970 ?? 0)") { await store.loadStrategyScorecard() }
    }

    private func group(_ title: String, _ rows: [StrategyScorecardRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim)
            AdaptiveGrid(columns: min(layout.posture.columns, 2)) {
                ForEach(rows) { ScorecardRowCard(row: $0) }
            }
        }
    }
}

struct ScorecardRowCard: View {
    let row: StrategyScorecardRow

    var body: some View {
        let r = row
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Text(AlenaUIFormat.humanize(r.name)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        InfoPopoverButton(topicID: AlenaGuideCatalog.topicID(forStrategyName: "\(r.id) \(r.name)"))
                    }
                    HStack(spacing: 4) {
                        Badge(text: r.kind == .live ? "Live" : "Shadow", color: r.kind == .live ? Alena.green : Alena.cyan)
                        if let s = r.symbol { Badge(text: s, color: Alena.violet) }
                        if !r.active { Badge(text: "Paused", color: Alena.amber) }
                    }
                }
                Spacer(minLength: 6)
                Text(r.tradeCount > 0 ? Fmt.money(r.totalPnL) : AlenaFormatting.missing).font(.system(.headline, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(r.totalPnL))
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            }
            if r.kind == .live {
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { i in
                            Image(systemName: i <= (r.rating ?? 0) ? "star.fill" : "star").font(.caption2)
                                .foregroundStyle(i <= (r.rating ?? 0) ? Alena.amber : Alena.textDim)
                        }
                    }
                    .accessibilityLabel("Rating \(r.rating.map(String.init) ?? "—") of 5")
                    Meter(value: (r.weightPct ?? 0) / 100, color: Alena.cyan)
                    Text(r.weightPct.map { PortfolioView.pct($0) } ?? "—").font(.system(.caption, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Alena.textMuted).frame(minWidth: 36, alignment: .trailing)
                }
            }
            HStack(spacing: 10) {
                stat("Win", r.winRatePct.map { PortfolioView.pct($0.rounded()) } ?? "—")
                stat("PF", r.profitFactor.map { String(format: "%.2f", $0) } ?? "—")
                stat("Avg W/L", "\(r.avgWin.map { Fmt.money($0) } ?? "—") / \(r.avgLoss.map { Fmt.money($0) } ?? "—")")
                stat("Trades", "\(r.tradeCount)")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Alena.cardRaised))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.scorecard.row.\(r.id)")
    }

    private func stat(_ n: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(n).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(row.tradeCount > 0 ? v : AlenaFormatting.missing).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
