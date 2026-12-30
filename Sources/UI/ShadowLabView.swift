import SwiftUI

struct ShadowLabView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        // SPY/QQQ only: VIX strategies and trades never reach this screen.
        let ranked = store.shadowStrategies
        TabScroll(tab: .shadow) {
            Text("What-if paper strategies (ORB, EMA 9/20 Trend, VWAP Reclaim) on SPY and QQQ only. Nothing here places an order.")
                .font(.footnote).foregroundStyle(Alena.textMuted).frame(maxWidth: .infinity, alignment: .leading).scrollPlace("intro")
            if ranked.isEmpty {
                EmptyState(icon: "waveform.path.ecg", title: "No shadow strategies reporting",
                           detail: "Strategies appear here once the shadow runner posts results.").scrollPlace("empty")
            } else {
                AdaptiveGrid(columns: min(layout.posture.columns, 2, max(1, ranked.count))) {
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, s in
                        StrategyCard(rank: idx + 1, strategy: s, expanded: ui.expandedStrategies.contains(s.id)) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if ui.expandedStrategies.contains(s.id) { ui.expandedStrategies.remove(s.id) } else { ui.expandedStrategies.insert(s.id) }
                            }
                        }.scrollPlace("strategy-\(s.id)")
                    }
                }.scrollPlace("leaderboard")
            }
            // Round 2: live playbook vs. parked shadow comparison (same feed as the Portfolio scorecard).
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "Live playbook vs. shadow")
                LiveVsShadowChart(curves: store.strategyScorecard.curves)
            }
            .alenaCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("alena.shadow.livevsshadow")
            .task(id: "\(store.isDemo)|\(store.lastSuccessAt?.timeIntervalSince1970 ?? 0)") { await store.loadStrategyScorecard() }
            .scrollPlace("liveVsShadow")
        }
    }
}

struct StrategyCard: View {
    let rank: Int
    let strategy: ShadowStrategy
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        let s = strategy
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text("#\(rank)").font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit()).foregroundStyle(rank == 1 ? Alena.amber : Alena.textMuted)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(AlenaUIFormat.humanize(s.name)).font(.headline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
                        InfoPopoverButton(topicID: AlenaGuideCatalog.topicID(forStrategyName: s.name))
                    }
                    Text(s.summary).font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(Fmt.money(s.virtualPnL)).font(.system(.headline, design: .monospaced).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1).foregroundStyle(pnlColor(s.virtualPnL))
            }
            HStack(spacing: 14) {
                stat("Win rate", Fmt.percent(s.winRate), s.winRate >= 0.5 ? Alena.green : Alena.amber)
                stat("Max DD", "-$\(Int(s.maxDrawdown))", Alena.red)
                stat("Trades", "\(s.tradeCount)", Alena.text)
            }
            Button(action: toggle) {
                HStack {
                    Text(expanded ? "Hide trade log" : "Show trade log").font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .foregroundStyle(Alena.cyan)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.shadow.toggle.\(s.id)")
            if expanded {
                VStack(spacing: 8) {
                    if s.trades.isEmpty {
                        Text("No closed trades yet").font(.caption).foregroundStyle(Alena.textDim)
                    }
                    ForEach(s.trades) { t in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(t.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                                Badge(text: t.side.rawValue, color: t.side == .long ? Alena.green : Alena.red)
                                Spacer(minLength: 6)
                                Text(Fmt.money(t.pnl)).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).lineLimit(1).foregroundStyle(pnlColor(t.pnl))
                                    .frame(minWidth: 62, alignment: .trailing)
                            }
                            Text("\(Fmt.price(t.entry)) → \(Fmt.price(t.exit))")
                                .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted)
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .alenaCard()
    }

    private func stat(_ name: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
