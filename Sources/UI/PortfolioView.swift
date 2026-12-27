import SwiftUI

/// Robinhood MCP (••••0642) portfolio & trade hub. Read-only: nothing here places or changes an order.
/// Until the MCP pushes an account snapshot, the screen shows a single "awaiting sync" card and no numbers.
struct PortfolioView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        let hub = store.portfolio
        TabScroll(tab: .portfolio) {
            if hub.isLive, let account = hub.account {
                AdaptiveGrid(columns: min(layout.posture.columns, 2)) {
                    accountCard(account)
                    if let risk = hub.risk { riskCard(risk) }
                }.id("overview")
                tradeLog(hub.trades).id("trades")
                AdaptiveGrid(columns: min(layout.posture.columns, 2)) {
                    strategyCatalog(hub.strategies)
                    if let rvs = hub.realVsShadow { realVsShadowCard(rvs) }
                }.id("strategies")
                scorecard(hub.predictionScorecard).id("scorecard")
            } else {
                awaitingSync.id("awaiting")
            }
        }
    }

    // MARK: Unsynced

    private var awaitingSync: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Robinhood MCP", trailing: "••••0642")
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.title2).foregroundStyle(Alena.amber)
                Text("Awaiting live Robinhood MCP sync").font(.headline).foregroundStyle(Alena.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Account, risk meters, trade log and scorecard appear once the MCP posts its first snapshot to Mission Control.")
                .font(.footnote).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
        }
        .alenaCard(tint: Alena.amber)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.portfolio.awaiting")
    }

    // MARK: Account

    private func accountCard(_ a: PortfolioAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Account \(a.maskedDisplay)", trailing: a.updatedAt?.shortClock)
            Text(Self.usd(a.totalEquity)).font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.6)
            MetricRow(label: "Cash", value: Self.usd(a.cash))
            MetricRow(label: "Buying power", value: Self.usd(a.buyingPower))
            MetricRow(label: "Today realized", value: Fmt.money(a.dayRealizedPnL), color: pnlColor(a.dayRealizedPnL))
            MetricRow(label: "Today unrealized", value: Fmt.money(a.dayUnrealizedPnL), color: pnlColor(a.dayUnrealizedPnL))
            MetricRow(label: "Open positions", value: "\(a.openPositionsCount)")
        }
        .alenaCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Risk & preservation

    private func riskCard(_ r: PortfolioRiskMeters) -> some View {
        let l = r.preservationLadder
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Risk & preservation")
            MetricRow(label: "Max risk / trade", value: "\(Self.pct(r.maxRiskPerTradePct)) · \(Self.usd(r.maxRiskPerTradeUSD))")
            meter("Daily loss cap \(Self.pct(r.dailyLossCapPct))",
                  "\(Self.usd(r.dailyDrawdownUSD)) / \(Self.usd(r.dailyLossCapUSD))", r.dailyLossUsedPct / 100,
                  r.lossCapBreached ? Alena.red : (r.dailyLossUsedPct >= 75 ? Alena.amber : Alena.green))
            meter("Daily trades", "\(r.dailyTradesCount)/\(r.dailyTradesLimit)",
                  r.dailyTradesLimit > 0 ? Double(r.dailyTradesCount) / Double(r.dailyTradesLimit) : 1,
                  r.tradesExhausted ? Alena.red : Alena.cyan)
            Rectangle().fill(Alena.hairline).frame(height: 1)
            HStack {
                Text("Preservation ladder").font(.caption).foregroundStyle(Alena.textMuted)
                Spacer(minLength: 8)
                Badge(text: l.tierName, color: l.tier == 0 ? Alena.amber : Alena.green)
            }
            Text("\(Self.usd(l.currentEquity)) → $1,000 [10% risk] → $5,000 [2-5% preservation]")
                .font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                .fixedSize(horizontal: false, vertical: true)
            meter("To $1,000", Self.pct(l.progressTo1000Pct), l.progressTo1000Pct / 100, Alena.cyan)
            meter("To $5,000", Self.pct(l.progressTo5000Pct), l.progressTo5000Pct / 100, Alena.violet)
        }
        .alenaCard(tint: r.lossCapBreached ? Alena.red : nil)
    }

    // MARK: Trade log

    private func tradeLog(_ trades: [PortfolioTrade]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Trade log", trailing: "\(trades.count)")
            if trades.isEmpty {
                Text("No trades recorded").font(.footnote).foregroundStyle(Alena.textDim)
            }
            ForEach(trades) { t in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(t.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        if let side = t.side { Badge(text: side, color: side == "short" ? Alena.red : Alena.green) }
                        if let o = t.outcome { Badge(text: o, color: outcomeColor(o)) }
                        Spacer(minLength: 8)
                        if let p = t.pnl {
                            Text(Fmt.money(p)).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                                .foregroundStyle(pnlColor(p)).lineLimit(1)
                        } else {
                            Text("—").font(.subheadline).foregroundStyle(Alena.textDim)
                        }
                    }
                    Text(tradeDetail(t)).font(.system(.caption, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Alena.textMuted).lineLimit(2).minimumScaleFactor(0.8)
                    if let n = t.notes, !n.isEmpty {
                        Text(n).font(.caption).foregroundStyle(Alena.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
        .alenaCard()
    }

    private func tradeDetail(_ t: PortfolioTrade) -> String {
        var parts: [String] = []
        if let q = t.qty { parts.append("\(q == q.rounded() ? String(Int(q)) : String(format: "%.2f", q)) sh") }
        if let e = t.entryPrice { parts.append(Fmt.price(e) + (t.exitPrice.map { " → \(Fmt.price($0))" } ?? " → open")) }
        if let s = t.strategy { parts.append(s) }
        if let d = t.dayType { parts.append(d) }
        if let c = t.closedAt ?? t.openedAt { parts.append(c.shortClock) }
        return parts.joined(separator: " · ")
    }

    private func outcomeColor(_ o: String) -> Color {
        switch o { case "win": return Alena.green; case "loss": return Alena.red; case "open": return Alena.cyan; default: return Alena.textMuted }
    }

    // MARK: Strategies

    private func strategyCatalog(_ list: [PortfolioStrategy]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Strategy catalog")
            if list.isEmpty { Text("No strategies registered").font(.footnote).foregroundStyle(Alena.textDim) }
            ForEach(list) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(s.active ? Alena.text : Alena.textDim)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        if !s.active { Badge(text: "inactive", color: Alena.textDim) }
                        Spacer(minLength: 8)
                        Text(s.weightPct.map { Self.pct($0) } ?? "—")
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                    }
                    HStack(spacing: 2) {
                        if let r = s.rating {
                            ForEach(1...5, id: \.self) { i in
                                Image(systemName: i <= r ? "star.fill" : "star").font(.caption2)
                                    .foregroundStyle(i <= r ? Alena.amber : Alena.textDim)
                            }
                        } else {
                            Text("Unrated").font(.caption2).foregroundStyle(Alena.textDim)
                        }
                    }
                    .accessibilityLabel(s.rating.map { "\($0) of 5 stars" } ?? "Unrated")
                    if let w = s.weightPct { Meter(value: w / 100, color: s.active ? Alena.cyan : Alena.textDim) }
                }
            }
        }
        .alenaCard()
    }

    // MARK: Real vs shadow

    private func realVsShadowCard(_ c: RealVsShadowComparison) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Real vs. shadow P&L")
            HStack(alignment: .top, spacing: 12) {
                column("Real", Fmt.money(c.real.closedPnL), c.real.closedPnL,
                       ["\(c.real.closedTrades) closed", c.real.winRatePct.map { "\(Self.pct($0)) win" } ?? "win rate —"])
                Rectangle().fill(Alena.hairline).frame(width: 1)
                column("Shadow", Fmt.money(c.shadow.totalPnL), c.shadow.totalPnL,
                       ["\(c.shadow.closedTrades) closed", "\(c.shadow.strategies) strategies"])
            }
            MetricRow(label: "Real − shadow", value: Fmt.money(c.deltaPnL), color: pnlColor(c.deltaPnL))
        }
        .alenaCard()
    }

    private func column(_ title: String, _ value: String, _ v: Double, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(value).font(.system(.title3, design: .monospaced).weight(.bold).monospacedDigit()).foregroundStyle(pnlColor(v))
                .lineLimit(1).minimumScaleFactor(0.6)
            ForEach(lines, id: \.self) { Text($0).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Prediction scorecard

    private func scorecard(_ rows: [PredictionScoreItem]) -> some View {
        let graded = rows.filter { !$0.isPending }
        let hits = graded.filter { $0.directionHit == true }.count
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Prediction scorecard",
                         trailing: graded.isEmpty ? nil : "\(hits)/\(graded.count) hit")
            if rows.isEmpty { Text("No scored catalysts yet").font(.footnote).foregroundStyle(Alena.textDim) }
            ForEach(rows) { r in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.headline).font(.subheadline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
                        Text(scoreDetail(r)).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 8)
                    Badge(text: r.label, color: r.isPending ? Alena.textMuted : (r.directionHit == true ? Alena.green : Alena.red))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .alenaCard()
    }

    private func scoreDetail(_ r: PredictionScoreItem) -> String {
        var parts: [String] = []
        if let s = r.symbol { parts.append(s) }
        if let p = r.predictedMovePct { parts.append(String(format: "pred %+.2f%%", p)) }
        if let a = r.actualMovePct, !r.isPending { parts.append(String(format: "actual %+.2f%%", a)) }
        if let b = r.scoredBy { parts.append(b) }
        return parts.joined(separator: " · ")
    }

    // MARK: Helpers

    private func meter(_ name: String, _ text: String, _ v: Double, _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(1); Spacer(minLength: 8)
                Text(text).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.7) }
            Meter(value: v, color: c)
        }
    }

    static func usd(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal; f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US")
        return (v < 0 ? "-$" : "$") + (f.string(from: NSNumber(value: abs(v))) ?? String(format: "%.2f", abs(v)))
    }

    static func pct(_ v: Double) -> String {
        v == v.rounded() ? "\(Int(v))%" : String(format: "%.1f%%", v)
    }
}
