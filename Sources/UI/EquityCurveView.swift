#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Robinhood-style equity curve: big balance, green/red total return, 1D/1W/1M/ALL, scrub, milestone rules.
struct EquityCurveView: View {
    @EnvironmentObject private var store: MissionControlStore
    var compact: Bool = false
    @State private var range: EquityRange = .all
    @State private var showMilestones = true
    @State private var scrubbed: PortfolioHistoryPoint?

    var body: some View {
        let h = store.portfolioHistory
        let point = scrubbed ?? h.points.last
        let start = h.points.first?.totalEquity ?? h.startEquity
        let ret = (point?.totalEquity ?? h.endEquity) - start
        let pct = start > 0 ? ret / start * 100 : 0
        let hasReturn = h.points.count > 1 && start > 0 && ret.isFinite
        let color = hasReturn ? pnlColor(ret) : Alena.textDim
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Equity curve", trailing: h.accountMask.map { "••••\($0.suffix(4))" })
            Text(PortfolioView.usdOrDash(point?.totalEquity)).font(.system(size: compact ? 26 : 32, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityIdentifier("alena.portfolio.equity.value")
            HStack(spacing: 6) {
                Text(hasReturn ? "\(Fmt.money(ret)) (\(Fmt.signedPct(pct)))" : AlenaFormatting.missing).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                    .foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.14)))
                Text(scrubbed.map { $0.recordedAt.formatted(date: .abbreviated, time: .shortened) } ?? range.label)
                    .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
            }
            chart(h, color)
            HStack(spacing: 6) {
                ForEach(EquityRange.allCases) { r in
                    Button { range = r; scrubbed = nil } label: {
                        Text(r.label).font(.subheadline.weight(.bold)).frame(minWidth: 44, minHeight: 32)
                            .foregroundStyle(range == r ? Color.black : Alena.textMuted)
                            .background(Capsule().fill(range == r ? color : Color.clear))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.portfolio.equity.range.\(r.rawValue)")
                }
                Spacer(minLength: 0)
                Button { showMilestones.toggle() } label: {
                    Label("Milestones", systemImage: showMilestones ? "flag.fill" : "flag").font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.amber).frame(minHeight: 32)
                }
                .buttonStyle(.plain).accessibilityIdentifier("alena.portfolio.equity.milestones")
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.equity")
        .task(id: "\(range.rawValue)|\(store.isDemo)") { await store.loadPortfolioHistory(range: range) }
    }

    @ViewBuilder private func chart(_ h: PortfolioHistoryResponse, _ color: Color) -> some View {
        if h.points.count < 2 {
            Text(h.points.isEmpty ? "No balance history yet." : "One snapshot so far; the curve fills in as the MCP posts updates.")
                .font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 80)
        } else {
            #if canImport(Charts)
            let eqs = h.points.map(\.totalEquity)
            let ms = showMilestones ? h.milestones : []
            let lo = (eqs + ms.map(\.value)).min() ?? 0, hi = (eqs + ms.map(\.value)).max() ?? 1
            let pad = max((hi - lo) * 0.06, 1)
            Chart {
                ForEach(h.points) { p in
                    AreaMark(x: .value("Time", p.recordedAt), yStart: .value("Base", lo - pad), yEnd: .value("Equity", p.totalEquity))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.25), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", p.recordedAt), y: .value("Equity", p.totalEquity))
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
                }
                ForEach(ms) { m in
                    RuleMark(y: .value("Milestone", m.value)).foregroundStyle(Alena.amber.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .leading) {
                            Text(AlenaUIFormat.humanize(m.label)).font(.caption2.weight(.semibold)).foregroundStyle(Alena.amber)
                        }
                }
                if let s = scrubbed {
                    RuleMark(x: .value("Scrub", s.recordedAt)).foregroundStyle(Alena.textMuted)
                    PointMark(x: .value("Scrub", s.recordedAt), y: .value("Equity", s.totalEquity)).foregroundStyle(color)
                }
            }
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if let frame = proxy.plotFrame {
                                    let x = v.location.x - geo[frame].origin.x
                                    if let d: Date = proxy.value(atX: x) {
                                        scrubbed = h.points.min { abs($0.recordedAt.timeIntervalSince(d)) < abs($1.recordedAt.timeIntervalSince(d)) }
                                    }
                                }
                            }
                            .onEnded { _ in scrubbed = nil })
                }
            }
            .frame(height: compact ? 140 : 190)
            .accessibilityIdentifier("alena.portfolio.equity.chart")
            #endif
        }
    }
}
#endif
