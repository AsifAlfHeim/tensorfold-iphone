import SwiftUI

/// Sunday Night Scorecard: cashflow-adjusted weekly trading P&L, best/worst strategy, Live vs Shadow delta, win rate,
/// trade count and AI API spend, with a week selector and ImageRenderer + ShareLink export.
struct WeeklyScorecardView: View {
    @EnvironmentObject private var store: MissionControlStore

    var body: some View {
        let s = store.weeklyScorecard
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SectionTitle(text: "Sunday night scorecard")
                if !s.availableWeeks.isEmpty {
                    Menu {
                        ForEach(s.availableWeeks, id: \.self) { w in
                            Button(w) { Task { await store.loadWeeklyScorecard(week: w) } }
                        }
                    } label: {
                        Label(s.label.isEmpty ? s.weekStart : s.label, systemImage: "calendar").font(.caption.weight(.semibold))
                            .foregroundStyle(Alena.cyan).lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("alena.weeklyScorecard.weekPicker")
                }
            }
            if s.isEmpty {
                Text("The weekly scorecard is generated Sunday night once trades are logged.").font(.footnote)
                    .foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                WeeklyScorecardGraphic(card: s)
                HStack {
                    Button { Task { await store.generateWeeklyScorecard(week: s.weekStart) } } label: {
                        Label("Regenerate", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(Alena.textMuted).frame(minHeight: 36)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.weeklyScorecard.regenerate")
                    Spacer(minLength: 0)
                    if let img = AlenaSnapshot.image(WeeklyScorecardGraphic(card: s).padding(8).background(Color.black)) {
                        ShareLink(item: img, preview: SharePreview(s.label, image: img)) {
                            Label("Share", systemImage: "square.and.arrow.up").font(.caption.weight(.bold)).foregroundStyle(Alena.cyan).frame(minHeight: 36)
                        }
                        .accessibilityIdentifier("alena.weeklyScorecard.share")
                    }
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.weeklyScorecard.card")
        .task(id: store.isDemo) { if store.weeklyScorecard.isEmpty { await store.loadWeeklyScorecard() } }
    }
}

struct WeeklyScorecardGraphic: View {
    let card: WeeklyScorecard
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(card.weekStart) → \(card.weekEnd)").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(alenaMoney(card.tradingPnlUsd)).font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(pnlColor(card.tradingPnlUsd)).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("alena.weeklyScorecard.pnl")
                Text(String(format: "%+.2f%%", card.tradingReturnPct)).font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(pnlColor(card.tradingReturnPct))
            }
            Text("Trading P&L excludes \(alenaMoney(card.netCashflowUsd)) net deposits/withdrawals").font(.caption2).foregroundStyle(Alena.textDim)
                .lineLimit(2)
            MetricRow(label: "Win rate", value: String(format: "%.0f%% · %d trades (%dW/%dL)", card.winRatePct, card.tradeCount, card.winCount, card.lossCount))
            if let b = card.bestStrategy { MetricRow(label: "Best: \(b.name)", value: alenaMoney(b.pnlUsd), color: pnlColor(b.pnlUsd)) }
            if let w = card.worstStrategy { MetricRow(label: "Worst: \(w.name)", value: alenaMoney(w.pnlUsd), color: pnlColor(w.pnlUsd)) }
            MetricRow(label: "Live vs Shadow", value: alenaMoney(card.liveShadowDeltaUsd), color: pnlColor(card.liveShadowDeltaUsd))
                .accessibilityIdentifier("alena.weeklyScorecard.liveShadow")
            MetricRow(label: "AI API spend", value: Fmt.currency(card.aiSpendTotalUsd, signed: false), color: Alena.violet)
                .accessibilityIdentifier("alena.weeklyScorecard.aiSpend")
            if !card.summaryNote.isEmpty { Text(card.summaryNote).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(3) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Alena.cardRaised))
    }
}
