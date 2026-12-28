#if canImport(SwiftUI)
import SwiftUI

/// Expandable "why" drawer for a trade or decision.
struct ThoughtProcessCard: View {
    let thought: TradeThoughtProcess
    var idSuffix: String = ""
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile").foregroundStyle(Alena.violet)
                    Text("Thought Process").font(.caption.weight(.semibold)).foregroundStyle(Alena.text)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(Alena.textMuted)
                }
                .frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.thought.toggle\(idSuffix)")
            if expanded { details.accessibilityIdentifier("alena.thought.details\(idSuffix)") }
        }
        .monospacedDigit()
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
    }

    private var details: some View {
        let t = thought, r = t.riskMath
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let d = t.dayType { Badge(text: AlenaFormatting.humanizeLabel(d), color: Alena.cyan) }
                if let s = t.strategy { Badge(text: AlenaUIFormat.humanize(s), color: Alena.violet) }
            }
            if let c = t.catalystSummary { line("Catalyst", c) }
            if !t.technicalTriggers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(t.technicalTriggers, id: \.self) { trig in
                            Text(AlenaUIFormat.humanize(trig)).font(.caption2.weight(.semibold)).foregroundStyle(Alena.text)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().stroke(Alena.cyan.opacity(0.5), lineWidth: 1))
                        }
                    }
                }
            }
            if !r.isEmpty {
                Text([r.riskPct.map { "Risk \(Fmt.number($0))%" }, r.riskUSD.map { "Max loss \(Fmt.money($0))" },
                      r.entry.map { "Entry \(Fmt.price($0))" }, r.stop.map { "Stop \(Fmt.price($0))" },
                      r.target.map { "Target \(Fmt.price($0))" }, r.rewardRisk.map { String(format: "R:R %.2f", $0) },
                      r.positionSize.map { "Size \(Fmt.number($0, digits: 0))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(.caption2, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let why = t.rationale, !why.isEmpty { line("Why", why) }
            if let l = t.postTradeLesson, !l.isEmpty { line("Lesson", l) }
        }
    }

    private func line(_ k: String, _ v: String) -> some View {
        (Text(k + ": ").font(.caption.weight(.semibold)).foregroundColor(Alena.textMuted) + Text(v).font(.caption).foregroundColor(Alena.text))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Live decisions feed with All / Entered / Skipped / Trimmed / Exited pills.
struct DecisionLogView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var filter: DecisionAction?
    private static let order: [DecisionAction?] = [nil, .enter, .skip, .trim, .exit]

    var body: some View {
        let resp = store.decisions
        let rows = resp.filtered(filter)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Decisions", trailing: "\(resp.counts.all)")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.order, id: \.self) { a in
                        let sel = filter == a
                        Button { filter = a } label: {
                            Text("\(a?.label ?? "All") \(resp.counts.count(a))").font(.caption.weight(.semibold)).lineLimit(1)
                                .foregroundStyle(sel ? Color.black : Alena.text)
                                .padding(.horizontal, 12).frame(minHeight: 36)
                                .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.decisions.filter.\(a?.rawValue ?? "all")")
                    }
                }
            }
            if rows.isEmpty {
                Text("No decisions logged yet").font(.footnote).foregroundStyle(Alena.textDim)
            }
            ForEach(rows) { d in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(d.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                        Badge(text: d.action.label, color: color(d.action))
                        Spacer(minLength: 8)
                        Text(d.timestamp.shortClock).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                    }
                    if !d.rationale.isEmpty {
                        Text(d.rationale).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(3)
                    }
                    ThoughtProcessCard(thought: d.thought, idSuffix: ".\(d.id)")
                    FeedbackInlineView(targetType: .decision, targetID: d.id, symbol: d.symbol)
                }
                .padding(.vertical, 2)
                .accessibilityIdentifier("alena.decisions.row.\(d.id)")
            }
        }
        .monospacedDigit()
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.portfolio.decisions")
        .task(id: store.isDemo) { await store.loadDecisions() }
    }

    private func color(_ a: DecisionAction) -> Color {
        switch a { case .enter: return Alena.green; case .exit: return Alena.cyan; case .trim: return Alena.amber; case .skip: return Alena.textMuted }
    }
}
#endif
