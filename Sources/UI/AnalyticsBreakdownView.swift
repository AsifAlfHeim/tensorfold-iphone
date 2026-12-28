#if canImport(SwiftUI)
import SwiftUI

/// Win-rate and net-P&L bars by time of day (ET) and day type.
struct AnalyticsBreakdownView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        let a = store.analyticsBreakdown
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Win/Loss analytics", trailing: "\(a.totalClosedTrades) closed")
            if a.totalClosedTrades == 0 && a.byTimeOfDay.isEmpty {
                Text("No closed trades yet.").font(.footnote).foregroundStyle(Alena.textDim)
            } else if layout.posture == .compact {
                group("Time of day (ET)", a.byTimeOfDay, "time")
                group("Day type", a.byDayType, "daytype")
            } else {
                HStack(alignment: .top, spacing: 14) {
                    group("Time of day (ET)", a.byTimeOfDay, "time")
                    group("Day type", a.byDayType, "daytype")
                }
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.analytics.breakdown")
        .task(id: store.isDemo) { await store.fetchAnalyticsBreakdown() }
    }

    private func group(_ title: String, _ buckets: [AnalyticsBucket], _ id: String) -> some View {
        let maxAbs = max(1, buckets.map { abs($0.netPnL) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textMuted)
            ForEach(buckets) { b in row(b, maxAbs) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.analytics.\(id)")
    }

    private func row(_ b: AnalyticsBucket, _ maxAbs: Double) -> some View {
        let wr = b.tradeCount > 0 ? b.winFraction : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(AlenaUIFormat.humanize(b.label)).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text("\(b.wins)W·\(b.losses)L").font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1).fixedSize()
            }
            HStack(spacing: 6) {
                Meter(value: wr ?? 0, color: (wr ?? 0) >= 0.5 ? Alena.green : Alena.amber)
                Text(wr.map { String(format: "%.0f%%", $0 * 100) } ?? "—").font(.system(.caption, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Alena.text).frame(width: 40, alignment: .trailing)
            }
            HStack(spacing: 6) {
                Meter(value: abs(b.netPnL) / maxAbs, color: pnlColor(b.netPnL))
                Text(b.tradeCount > 0 ? Fmt.money(b.netPnL) : AlenaFormatting.missing).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(pnlColor(b.netPnL))
                    .lineLimit(1).minimumScaleFactor(0.6).frame(width: 78, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.analytics.bucket.\(b.key)")
    }
}
#endif
