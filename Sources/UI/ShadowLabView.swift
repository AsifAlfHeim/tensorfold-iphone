import SwiftUI

struct ShadowLabView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var expanded: Set<String> = []

    var body: some View {
        let ranked = ShadowLeaderboard.ranked(store.snapshot.shadow)
        TabScroll(tab: .shadow) {
            Text("What-if paper strategies running beside the live system. Nothing here places an order.")
                .font(.footnote).foregroundStyle(Alena.textMuted).frame(maxWidth: .infinity, alignment: .leading).id("intro")
            AdaptiveGrid(columns: min(2, max(1, ranked.count))) {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, s in
                    StrategyCard(rank: idx + 1, strategy: s, expanded: expanded.contains(s.id)) {
                        if expanded.contains(s.id) { expanded.remove(s.id) } else { expanded.insert(s.id) }
                    }
                }
            }.id("leaderboard")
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
                Text("#\(rank)").font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(rank == 1 ? Alena.amber : Alena.textMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(.headline).foregroundStyle(Alena.text)
                    Text(s.summary).font(.caption).foregroundStyle(Alena.textMuted)
                }
                Spacer(minLength: 8)
                Text(Fmt.money(s.virtualPnL)).font(.system(.headline, design: .monospaced)).foregroundStyle(pnlColor(s.virtualPnL))
            }
            HStack(spacing: 14) {
                stat("Win rate", Fmt.percent(s.winRate), s.winRate >= 0.5 ? Alena.green : Alena.amber)
                stat("Max DD", "-$\(Int(s.maxDrawdown))", Alena.red)
                stat("Trades", "\(s.trades.count)", Alena.text)
            }
            Button(action: toggle) {
                HStack {
                    Text(expanded ? "Hide trade log" : "Show trade log").font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }.foregroundStyle(Alena.cyan)
            }.buttonStyle(.plain)
            if expanded {
                VStack(spacing: 8) {
                    ForEach(s.trades) { t in
                        HStack {
                            Text(t.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                            Badge(text: t.side.rawValue, color: t.side == .long ? Alena.green : Alena.red)
                            Spacer()
                            Text("\(Fmt.price(t.entry)) → \(Fmt.price(t.exit))").font(.system(.caption, design: .monospaced)).foregroundStyle(Alena.textMuted)
                            Text(Fmt.money(t.pnl)).font(.system(.caption, design: .monospaced).weight(.semibold)).foregroundStyle(pnlColor(t.pnl))
                                .frame(minWidth: 62, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .alenaCard()
    }

    private func stat(_ name: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(color)
        }
    }
}
