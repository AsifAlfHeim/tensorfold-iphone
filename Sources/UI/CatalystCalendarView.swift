#if canImport(SwiftUI)
import SwiftUI

/// Upcoming macro + earnings catalysts with countdowns, a High-Volatility badge and tappable ticker chips.
struct CatalystCalendarView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var filter: CatalystFilter = .all
    @State private var route: TickerRoute?
    var limit: Int = 6

    var body: some View {
        let events = Array(store.catalystCalendar.filtered(filter).prefix(limit))
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Catalyst calendar", trailing: "next \(store.catalystCalendar.daysAhead)d")
            Picker("Filter", selection: $filter) {
                ForEach(CatalystFilter.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("catalyst-calendar-filter")
            if events.isEmpty {
                Text("No upcoming catalysts.").font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 44)
            }
            ForEach(events) { row($0) }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("catalyst-calendar-section")
        .task(id: store.isDemo) { await store.fetchCatalystCalendar(days: 30) }
        .tickerDetailSheet($route)
    }

    private func row(_ e: CatalystEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 2) {
                Text(AlenaUIFormat.humanize(e.countdownLabel)).font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(e.daysUntil <= 1 ? Color.black : Alena.cyan)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(e.daysUntil <= 1 ? Alena.amber : Alena.cyan.opacity(0.16)))
                Text(e.timeET.map { "\($0) ET" } ?? AlenaFormatting.missing).font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
            }
            .frame(width: 74)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(AlenaUIFormat.humanize(e.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(2)
                    Badge(text: AlenaFormatting.humanizeLabel(e.category.rawValue), color: e.category == .macro ? Alena.violet : Alena.cyan)
                }
                if e.highVolatilityExpected {
                    Badge(text: "High-Volatility / Trend Day Expected", color: Alena.red)
                        .accessibilityIdentifier("catalyst-high-vol-\(e.id)")
                }
                if let d = e.description { Text(d).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if let s = e.symbol { TickerChip(symbol: s) { route = TickerRoute(s) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("catalyst-event-\(e.id)")
    }
}
#endif
