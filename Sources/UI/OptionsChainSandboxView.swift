#if canImport(SwiftUI)
import SwiftUI

/// Button that opens the options chain sandbox as a sheet.
struct OptionsChainLauncher: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    let symbol: String
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label("\(symbol.uppercased()) options chain", systemImage: "tablecells").font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .foregroundStyle(Alena.cyan).background(Capsule().fill(Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.optionsChain.open.\(symbol.uppercased())")
        .sheet(isPresented: $open) {
            NavigationStack { OptionsChainSandboxView(symbol: symbol) }
                .environmentObject(store).environmentObject(layout)
                .presentationDetents([.large])
        }
    }
}

/// Live chain: expiry pills, Calls/Puts strike table (Delta, IV, Bid/Ask, spread), pick 1–2 legs, preview payoff.
struct OptionsChainSandboxView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @Environment(\.dismiss) private var dismiss
    let symbol: String
    @State private var expiry: String?
    @State private var showCalls = true
    @State private var picked: [PickedLeg] = []
    @State private var preview = false

    struct PickedLeg: Equatable, Identifiable { var contract: OptionChainContract; var side: String; var id: String { contract.id } }

    private var chain: OptionsChainResponse? { store.optionsChain(symbol) }
    private var rows: [OptionChainContract] { (showCalls ? chain?.calls : chain?.puts) ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                expiryPills
                kindPicker
                table
                legsTray
            }
            .padding(16)
        }
        .background(Alena.bg)
        .navigationTitle("\(symbol.uppercased()) chain")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("alena.optionsChain.done") } }
        .navigationDestination(isPresented: $preview) {
            ScrollView {
                OptionsPayoffView(positions: [OptionStrategyView.sandbox(underlying: symbol, legs: picked.map { $0.contract.leg(side: $0.side) })])
                    .padding(16)
                GreeksMeterView(title: "Sandbox", underlying: symbol.uppercased(), legs: picked.map { $0.contract.leg(side: $0.side) }).padding(.horizontal, 16)
            }
            .background(Alena.bg).navigationTitle("OptionStrat preview")
        }
        .task(id: "\(symbol)|\(expiry ?? "")|\(store.isDemo)") {
            await store.fetchOptionsChain(symbol: symbol, expiry: expiry)
            if expiry == nil { expiry = chain?.expiry }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.optionsChain")
    }

    private var hasValidPrices: Bool {
        !picked.isEmpty && picked.allSatisfy { ($0.contract.midOrDerived ?? 0) > 0 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.price(chain?.underlyingPrice)).font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(Alena.text)
                Spacer()
                if let s = chain?.source, !s.isEmpty { Badge(text: AlenaUIFormat.humanize(s), color: s.lowercased().contains("synthetic") ? Alena.amber : Alena.textMuted) }
            }
            if let s = chain?.source, s.lowercased().contains("synthetic") {
                Label("Model prices, not live quotes", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Alena.amber)
            }
        }
    }

    private var expiryPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chain?.expirations ?? [], id: \.self) { e in
                    let on = (expiry ?? chain?.expiry) == e
                    Button { expiry = e; picked = [] } label: {
                        Text(String(e.dropFirst(5))).font(.caption.weight(.bold).monospacedDigit()).lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).frame(minHeight: 32)
                            .foregroundStyle(on ? Color.black : Alena.textMuted)
                            .background(Capsule().fill(on ? Alena.cyan : Alena.cardRaised))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.optionsChain.expiry.\(e)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.optionsChain.expiries")
    }

    private var kindPicker: some View {
        Picker("Side", selection: $showCalls) { Text("Calls").tag(true); Text("Puts").tag(false) }
            .pickerStyle(.segmented).accessibilityIdentifier("alena.optionsChain.kind")
    }

    private var table: some View {
        let wide = layout.posture != .compact
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                hdr("Strike", .leading); hdr("Bid/Ask"); if wide { hdr("Spread") }; hdr("Delta"); hdr("IV")
            }
            .padding(.vertical, 6)
            ForEach(rows) { r in
                let sel = picked.contains { $0.id == r.id }
                Button { toggle(r) } label: {
                    HStack(spacing: 4) {
                        cell(Fmt.price(r.strike), .leading, r.inTheMoney ? Alena.text : Alena.textMuted, bold: true)
                        cell("\(Fmt.price(r.bid))/\(Fmt.price(r.ask))")
                        if wide { cell(r.spreadPct.map { String(format: "%.1f%%", $0) } ?? "—", .trailing, (r.spreadPct ?? 0) > 10 ? Alena.amber : Alena.textMuted) }
                        cell(r.delta.map { String(format: "%.2f", $0) } ?? "—")
                        cell(r.iv.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
                    }
                    .padding(.vertical, 8).padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Alena.cyan.opacity(0.18) : (r.inTheMoney ? Alena.cardRaised : Color.clear)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.optionsChain.row.\(r.kind).\(Fmt.price(r.strike))")
                .accessibilityAddTraits(sel ? .isSelected : [])
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.optionsChain.table")
    }

    private func hdr(_ t: String, _ a: Alignment = .trailing) -> some View {
        Text(t).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: a)
    }
    private func cell(_ t: String, _ a: Alignment = .trailing, _ c: Color = Alena.text, bold: Bool = false) -> some View {
        Text(t).font(.system(.caption, design: .monospaced).weight(bold ? .bold : .regular).monospacedDigit()).foregroundStyle(c)
            .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, alignment: a)
    }

    private func toggle(_ r: OptionChainContract) {
        if let i = picked.firstIndex(where: { $0.id == r.id }) { picked.remove(at: i); return }
        // Remove the oldest leg FIRST so a 3rd strike always pairs opposite the remaining leg (1 BUY + 1 SELL vertical).
        if picked.count >= 2 { picked.removeFirst() }
        let side = picked.isEmpty ? "buy" : (picked[0].side == "buy" ? "sell" : "buy")
        picked.append(PickedLeg(contract: r, side: side))
    }

    @ViewBuilder private var legsTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Spread sandbox", trailing: "\(picked.count)/2 legs")
            if picked.isEmpty {
                Text("Tap 1 or 2 strikes to build a single option or vertical spread.").font(.footnote).foregroundStyle(Alena.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach($picked) { $p in
                HStack(spacing: 8) {
                    Button { p.side = p.side == "buy" ? "sell" : "buy" } label: {
                        Text(p.side.uppercased()).font(.caption.weight(.heavy)).frame(minWidth: 52, minHeight: 32).foregroundStyle(Color.black)
                            .background(Capsule().fill(p.side == "buy" ? Alena.green : Alena.red))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("alena.optionsChain.leg.side")
                    Text(p.contract.leg(side: p.side).summary).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(Fmt.price(p.contract.midOrDerived)).font(.system(.caption, design: .monospaced).monospacedDigit())
                        .foregroundStyle((p.contract.midOrDerived ?? 0) > 0 ? Alena.textMuted : Alena.red)
                }
            }
            if !picked.isEmpty && !hasValidPrices {
                Text("Missing valid mid/mark quote on a selected leg.").font(.caption).foregroundStyle(Alena.amber)
            }
            Button { preview = true } label: {
                Label("Preview in OptionStrat", systemImage: "chart.line.uptrend.xyaxis").font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(hasValidPrices ? Color.black : Alena.textDim)
                    .background(Capsule().fill(hasValidPrices ? Alena.green : Alena.cardRaised))
            }
            .buttonStyle(.plain).disabled(!hasValidPrices)
            .accessibilityIdentifier("alena.optionsChain.preview")
        }
        .alenaCard()
    }
}
#endif
