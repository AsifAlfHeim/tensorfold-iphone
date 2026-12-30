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
    @State private var mode: EquityDisplayMode = .rawEquity
    @State private var showCashflowSheet = false

    var body: some View {
        let h = store.portfolioHistory.range == range ? store.portfolioHistory : PortfolioHistoryResponse.empty
        let selected = scrubbed.flatMap { selected in h.points.first { $0.id == selected.id } }
        let point = selected ?? h.points.last
        let start = h.points.first?.totalEquity ?? h.startEquity
        let ret = (point?.totalEquity ?? h.endEquity) - start
        let pct = start > 0 ? ret / start * 100 : 0
        let hasReturn = h.points.count > 1 && start > 0 && ret.isFinite
        let color = hasReturn ? pnlColor(ret) : Alena.textDim
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Equity curve", trailing: h.accountMask.map { "••••\($0.suffix(4))" })
            if store.historyLoading || (store.portfolioHistory.range != range && store.historyError == nil) {
                ProgressView("Loading equity history…")
            } else if let message = store.historyError {
                Button("\(message) Retry") { Task { await store.loadPortfolioHistory(range: range) } }
            } else {
                Text(PortfolioView.usdOrDash(point?.totalEquity)).font(.system(size: compact ? 26 : 32, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("alena.portfolio.equity.value")
                HStack(spacing: 6) {
                    Text(hasReturn ? "\(Fmt.money(ret)) (\(Fmt.signedPct(pct)))" : AlenaFormatting.missing).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                        .foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(color.opacity(0.14)))
                    Text(selected.map { $0.recordedAt.formatted(date: .abbreviated, time: .shortened) } ?? range.label)
                        .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                }
                if h.staleFallback, let last = h.points.last {
                    Text("No samples in selected window · showing last recorded balance (\(last.recordedAt.formatted(date: .abbreviated, time: .shortened)))")
                        .font(.caption).foregroundStyle(Alena.amber).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("alena.portfolio.equity.staleFallback")
                }
                cashflowRow
                if mode == .tradingReturn && store.canAdjustHistory { tradingChart() } else { chart(h, color) }
            }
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
        .task(id: "\(range.rawValue)|\(store.isDemo)|\(store.portfolio.account?.accountMask ?? "")") {
            scrubbed = nil
            await store.loadPortfolioHistory(range: range)
        }
        .sheet(isPresented: $showCashflowSheet) { CashflowSheetView().environmentObject(store) }
    }

    /// Round 9: Raw Equity vs Trading Return % toggle, cashflow-adjusted trading P&L and the log-a-cashflow button.
    private var cashflowRow: some View {
        let adj = store.cashflowAdjusted
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Equity mode", selection: $mode) {
                    ForEach(EquityDisplayMode.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented)
                .disabled(!store.canAdjustHistory)
                .accessibilityIdentifier("alena.equity.modeToggle")
                Button { showCashflowSheet = true } label: {
                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Alena.cyan).frame(minWidth: 36, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log deposit or withdrawal")
                .accessibilityIdentifier("alena.equity.addCashflow")
            }
            if store.canAdjustHistory && store.portfolioHistory.points.count > 1 {
                Text("Trading \(alenaMoney(adj.tradingPnlUsd)) (\(Fmt.signedPct(adj.tradingReturnPct)) time-weighted) · net cash \(alenaMoney(adj.netCashflowUsd))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("alena.equity.tradingPnl")
            } else if !store.canAdjustHistory && !store.portfolioHistory.points.isEmpty {
                Button("Raw equity only · cashflow history incomplete. Retry") {
                    Task { await store.loadCashflows() }
                }.font(.caption)
            }
        }
    }

    @ViewBuilder private func tradingChart() -> some View {
        let series = store.tradingSeries
        if series.count < 2 {
            Text("Trading return needs at least two snapshots.").font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 80)
        } else {
            #if canImport(Charts)
            let c = pnlColor(series.last?.tradingReturnPct ?? 0)
            Chart {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Alena.hairline)
                ForEach(series) { p in
                    LineMark(x: .value("Time", p.at), y: .value("Trading %", p.tradingReturnPct))
                        .foregroundStyle(c).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
                }
                cashflowMarks(series.first?.at, series.last?.at)
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: compact ? 140 : 190)
            .accessibilityIdentifier("alena.portfolio.equity.tradingChart")
            #endif
        }
    }

    #if canImport(Charts)
    /// Deposit (green ↑) / withdrawal (amber ↓) separators on the curve.
    @ChartContentBuilder private func cashflowMarks(_ from: Date?, _ to: Date?) -> some ChartContent {
        ForEach(store.cashflows.cashflows.filter { f in (from.map { f.occurredAt >= $0 } ?? true) && (to.map { f.occurredAt <= $0 } ?? true) }) { f in
            RuleMark(x: .value("Cashflow", f.occurredAt))
                .foregroundStyle((f.flowType == .deposit ? Alena.green : Alena.amber).opacity(0.75))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, alignment: .center, spacing: 0) {
                    Text(f.flowType == .deposit ? "↑\(Fmt.currency(f.amount, signed: false, cents: false))" : "↓\(Fmt.currency(f.amount, signed: false, cents: false))")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(f.flowType == .deposit ? Alena.green : Alena.amber)
                }
        }
    }
    #endif

    /// Compact progress pills for milestones (off-scale ones never flatten the curve).
    private func milestoneStrip(current: Double, milestones: [PortfolioMilestone]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(milestones.filter { $0.value > current }.prefix(2)) { m in
                let p = EquityAxis.milestoneProgress(current: current, milestone: m.value)
                HStack(spacing: 8) {
                    Text(AlenaUIFormat.humanize(m.label)).font(.caption2.weight(.semibold)).foregroundStyle(Alena.amber).lineLimit(1)
                    Meter(value: p.fraction, color: Alena.amber)
                    Text(p.label).font(.caption2.monospacedDigit()).foregroundStyle(Alena.textMuted).lineLimit(1).fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.portfolio.equity.milestoneStrip")
    }

    @ViewBuilder private func chart(_ h: PortfolioHistoryResponse, _ color: Color) -> some View {
        if h.points.count < 2 {
            Text(h.points.isEmpty ? "No balance history yet." : "One snapshot so far; the curve fills in as the MCP posts updates.")
                .font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 80)
        } else {
            #if canImport(Charts)
            let eqs = h.points.map(\.totalEquity)
            // Round 10: auto-scale around observed equity (+12% padding). Only milestones that already fall inside
            // that window are drawn as rules; distant ones (e.g. $5,000) live in the progress strip below.
            let dom = EquityAxis.domain(values: eqs, padding: 0.12)
            let ms = showMilestones ? h.milestones.filter { dom.contains($0.value) } : []
            let lo = dom.lowerBound, pad = 0.0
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
                cashflowMarks(h.points.first?.recordedAt, h.points.last?.recordedAt)
                if let s = scrubbed {
                    RuleMark(x: .value("Scrub", s.recordedAt)).foregroundStyle(Alena.textMuted)
                    PointMark(x: .value("Scrub", s.recordedAt), y: .value("Equity", s.totalEquity)).foregroundStyle(color)
                }
            }
            .chartYScale(domain: dom)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .simultaneousGesture(DragGesture(minimumDistance: 10)
                            .onChanged { v in
                                guard abs(v.translation.width) >= abs(v.translation.height) else { return }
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
            if showMilestones { milestoneStrip(current: h.points.last?.totalEquity ?? 0, milestones: h.milestones) }
        }
    }
}

/// Log a deposit / withdrawal (POST /api/portfolio/cashflows) and review or delete recent ones.
struct CashflowSheetView: View {
    @EnvironmentObject private var store: MissionControlStore
    @Environment(\.dismiss) private var dismiss
    @State private var type: CashflowType = .deposit
    @State private var amountText = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $type) { ForEach(CashflowType.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented).accessibilityIdentifier("alena.cashflow.type")
                    TextField("Amount (USD)", text: $amountText).keyboardType(.decimalPad)
                        .accessibilityIdentifier("alena.cashflow.amount")
                    DatePicker("When", selection: $date).accessibilityIdentifier("alena.cashflow.date")
                    TextField("Note", text: $note).accessibilityIdentifier("alena.cashflow.note")
                    if let e = store.cashflowError { Text(e).font(.footnote).foregroundStyle(Alena.red) }
                }
                Section("Recent") {
                    if !store.cashflowsLoaded { Text("Cashflow refresh unavailable") }
                    else if store.cashflows.cashflows.isEmpty { Text("No cashflows logged").foregroundStyle(Alena.textDim) }
                    ForEach(store.cashflows.cashflows) { f in
                        HStack {
                            Text(f.flowType.label).foregroundStyle(f.flowType == .deposit ? Alena.green : Alena.amber)
                            Text(f.occurredAt.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Alena.textDim)
                            Spacer()
                            Text(alenaMoney(f.signedAmount)).monospacedDigit()
                        }
                        .accessibilityIdentifier("alena.cashflow.row.\(f.id)")
                    }
                    .onDelete { idx in
                        let ids = idx.map { store.cashflows.cashflows[$0].id }
                        Task { for id in ids { await store.deleteCashflow(id: id) } }
                    }
                }
            }
            .navigationTitle("Deposit / Withdrawal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("alena.cashflow.close") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            let ok = await store.addCashflow(amount: Double(amountText.replacingOccurrences(of: ",", with: "")) ?? 0,
                                                             type: type, occurredAt: date, note: note)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(saving || (Double(amountText) ?? 0) <= 0)
                    .accessibilityIdentifier("alena.cashflow.save")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
#endif
