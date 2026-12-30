#if canImport(SwiftUI)
import SwiftUI

/// TradeZella-style monthly P&L heatmap: month nav, summary stats, Sun–Sat grid, tap a day for its trades,
/// Thought-Process decisions and Post-Close Replay.
struct PortfolioCalendarView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var month: String = CalendarMonth.string(Date())
    @State private var selected: PortfolioCalendarDay?

    private var cal: PortfolioCalendarResponse { store.portfolioCalendar }
    private var compact: Bool { layout.posture == .compact }
    private var maxAbs: Double { max(1, cal.days.map { abs($0.realizedPnL) }.max() ?? 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let message = store.calendarError {
                Button("\(message) Retry") { Task { await store.fetchPortfolioCalendar(month: month) } }
            } else if cal.month == month {
                summary
                grid
            } else {
                ProgressView("Loading month…")
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio-calendar-heatmap")
        .task(id: "\(month)|\(store.isDemo)") { await store.fetchPortfolioCalendar(month: month) }
        .sheet(item: $selected) { d in
            NavigationStack { PortfolioCalendarDayDetail(day: d) }
                .presentationDetents([.medium, .large])
                .preferredColorScheme(.dark)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { month = CalendarMonth.shift(month, by: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).foregroundStyle(Alena.cyan).accessibilityIdentifier("portfolio-calendar-prev")
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text(CalendarMonth.title(month)).font(.headline).foregroundStyle(Alena.text)
                    .accessibilityIdentifier("portfolio-calendar-title")
                if cal.month == month, store.calendarError == nil {
                    Text(Fmt.money(cal.summary.netPnL)).font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit())
                        .foregroundStyle(pnlColor(cal.summary.netPnL))
                }
            }
            Spacer(minLength: 0)
            Button { month = CalendarMonth.shift(month, by: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).foregroundStyle(Alena.cyan).accessibilityIdentifier("portfolio-calendar-next")
        }
    }

    private var summary: some View {
        let s = cal.summary
        return HStack(spacing: 0) {
            stat("Win rate", s.totalTrades > 0 ? String(format: "%.0f%%", s.winRate) : AlenaFormatting.missing,
                 s.totalTrades == 0 ? Alena.textDim : (s.winRate >= 50 ? Alena.green : Alena.amber))
            stat("Days", "\(s.greenDays)G · \(s.redDays)R", Alena.text)
            stat("Trades", "\(s.totalTrades)", Alena.text)
            if !compact { stat("Net %", Fmt.signedPct(s.netPnLPct), pnlColor(s.netPnLPct)) }
        }
        .accessibilityIdentifier("portfolio-calendar-summary")
    }

    private var grid: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let cells = CalendarMonth.grid(month)
        return LazyVGrid(columns: cols, spacing: 4) {
            ForEach(["S", "M", "T", "W", "T", "F", "S"].indices, id: \.self) { i in
                Text(["S", "M", "T", "W", "T", "F", "S"][i]).font(.caption2.weight(.bold)).foregroundStyle(Alena.textDim)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, date in cell(date) }
        }
    }

    @ViewBuilder private func cell(_ date: String?) -> some View {
        let h: CGFloat = compact ? 40 : (layout.posture == .tabletop ? 38 : 52)
        if let date {
            let d = cal.day(date)
            let dom = Int(date.suffix(2)) ?? 0
            let pnl = d?.realizedPnL ?? 0
            let tint: Color = d == nil ? .clear : (pnl > 0 ? Alena.green : (pnl < 0 ? Alena.red : Alena.textDim))
            let alpha = d == nil ? 0 : 0.18 + 0.55 * min(1, abs(pnl) / maxAbs)
            Button { if let d { selected = d } } label: {
                VStack(spacing: 1) {
                    Text("\(dom)").font(.caption2.weight(.semibold)).foregroundStyle(Alena.textMuted)
                    if let d, d.tradeCount > 0 || d.realizedPnL != 0 {
                        Text(Self.short(pnl)).font(.system(size: compact ? 9 : 11, weight: .bold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: h)
                .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(alpha)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Alena.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(d == nil)
            .accessibilityIdentifier("portfolio-calendar-day-\(date)")
        } else {
            Color.clear.frame(minHeight: h)
        }
    }

    static func short(_ v: Double) -> String {
        abs(v) >= 1000 ? String(format: "%+.1fk", v / 1000) : String(format: "%+.0f", v)
    }

    private func stat(_ k: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1)
            Text(v).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Calendar fills can lack a time. Only dated fills belong on the chart.
private struct CalendarFill: Identifiable {
    let id: String
    let kind: TradeMarkerKind
    let timestamp: Date?
    let price: Double
    let pnl: Double?
    let label: String

    var marker: TradeReplayMarker? {
        guard let timestamp else { return nil }
        return TradeReplayMarker(id: id, kind: kind, timestamp: timestamp, price: price, pnl: pnl, label: label)
    }
}

/// Drawer for a single calendar day.
struct PortfolioCalendarDayDetail: View {
    let day: PortfolioCalendarDay
    @Environment(\.dismiss) private var dismiss
    @State private var showMarkers = true
    @State private var selectedMarker: TradeReplayMarker?

    private var fills: [CalendarFill] {
        var result: [CalendarFill] = []
        for trade in day.trades {
            if let price = trade.entry {
                result.append(CalendarFill(id: "\(trade.id)-entry", kind: .entry, timestamp: trade.openedAt,
                                           price: price, pnl: nil, label: "\(trade.symbol) Entry"))
            }
            if let price = trade.exit {
                result.append(CalendarFill(id: "\(trade.id)-exit", kind: .exit, timestamp: trade.closedAt,
                                           price: price, pnl: trade.pnl, label: "\(trade.symbol) Exit"))
            }
        }
        return result.sorted { ($0.timestamp ?? .distantFuture) < ($1.timestamp ?? .distantFuture) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(Fmt.money(day.realizedPnL)).font(.system(size: 28, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(pnlColor(day.realizedPnL))
                    Spacer()
                    Badge(text: "\(day.wins)W · \(day.losses)L", color: Alena.cyan)
                }
                SectionTitle(text: "Trades", trailing: "\(day.tradeCount)")
                if day.trades.isEmpty { Text("No trades.").font(.footnote).foregroundStyle(Alena.textDim) }
                ForEach(day.trades) { t in
                    HStack {
                        Text(t.symbol).font(.subheadline.weight(.semibold).monospaced()).foregroundStyle(Alena.text)
                        Text(AlenaUIFormat.humanize(t.strategy ?? "")).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1)
                        Spacer()
                        Text(Fmt.money(t.pnl)).font(.system(.subheadline, design: .monospaced).monospacedDigit())
                            .foregroundStyle(t.pnl.map(pnlColor) ?? Alena.textDim)
                    }
                    .alenaCard()
                }
                let rows = fills
                let markers = rows.compactMap(\.marker)
                if !rows.isEmpty {
                    SectionTitle(text: "5m Trade Replay", trailing: "\(rows.count) fills")
                    VStack(alignment: .leading, spacing: 8) {
                        if !markers.isEmpty {
                            TradeMarkerStrip(markers: markers, show: $showMarkers, selected: $selectedMarker)
                        }
                        if showMarkers {
                            ForEach(rows) { m in
                                HStack(spacing: 8) {
                                    Circle().fill(m.kind.color).frame(width: 8, height: 8)
                                    Text(m.timestamp.map(AlenaUIFormat.etTime) ?? "Time unrecorded").font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                                    Text(m.label).font(.caption.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                                    Spacer(minLength: 4)
                                    Text(Fmt.price(m.price)).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                                    if let p = m.pnl { Text(Fmt.money(p)).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(p)) }
                                }
                            }
                        }
                    }
                    .alenaCard()
                    .accessibilityIdentifier("portfolio-calendar-day-trade-replay")
                }
                SectionTitle(text: "Thought process", trailing: "\(day.decisionsCount)")
                ForEach(day.decisions) { d in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Badge(text: AlenaUIFormat.humanize(d.action ?? "note"), color: Alena.violet)
                            if let s = d.symbol { Text(s).font(.caption.monospaced()).foregroundStyle(Alena.textMuted) }
                        }
                        if let r = d.reasoning { Text(r).font(.footnote).foregroundStyle(Alena.text) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alenaCard()
                }
                if let b = day.postCloseBrief {
                    SectionTitle(text: "Post-Close Replay")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(b.summary).font(.footnote).foregroundStyle(Alena.text)
                        ForEach(b.bullets, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(Alena.textMuted) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alenaCard(tint: Alena.cyan)
                    .accessibilityIdentifier("portfolio-calendar-day-replay")
                }
            }
            .padding(16)
        }
        .monospacedDigit()
        .background(Alena.bg)
        .navigationTitle(day.date)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("portfolio-calendar-day-done") } }
        .accessibilityIdentifier("portfolio-calendar-day-detail")
    }
}
#endif
