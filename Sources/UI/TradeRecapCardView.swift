import SwiftUI

/// One-tap trade recap: a clean dark card exported with ImageRenderer + ShareLink. The mask toggle replaces raw dollars
/// with bullets while keeping % return, R-multiple, strategy, date and win/loss, so balances are never exposed.
struct TradeRecapCardView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var masked = true
    @State private var index = 0

    private var recaps: [TradeRecap] {
        let live = store.portfolio.trades.compactMap(TradeRecap.from).sorted { $0.date > $1.date }
        if !live.isEmpty { return live }
        return store.shadowStrategies.flatMap { s in s.trades.map { TradeRecap.from($0, strategy: s.name) } }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let list = recaps
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Trade recap", trailing: list.isEmpty ? nil : "\(min(index, list.count - 1) + 1)/\(list.count)")
            if list.isEmpty {
                Text("Closed trades appear here as shareable recap cards.").font(.footnote).foregroundStyle(Alena.textDim)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                let r = list[min(index, list.count - 1)]
                RecapGraphic(recap: r, masked: masked)
                HStack(spacing: 8) {
                    Button { index = (index + list.count - 1) % list.count } label: { Image(systemName: "chevron.left").frame(minWidth: 36, minHeight: 36) }
                        .buttonStyle(.plain).foregroundStyle(Alena.textMuted).accessibilityIdentifier("alena.recap.prev")
                    Button { index = (index + 1) % list.count } label: { Image(systemName: "chevron.right").frame(minWidth: 36, minHeight: 36) }
                        .buttonStyle(.plain).foregroundStyle(Alena.textMuted).accessibilityIdentifier("alena.recap.next")
                    Toggle(isOn: $masked) { Text("Mask $").font(.caption.weight(.semibold)).foregroundStyle(Alena.textMuted) }
                        .toggleStyle(.switch).fixedSize().accessibilityIdentifier("alena.recap.maskToggle")
                    Spacer(minLength: 0)
                    RecapShareButton(recap: r, masked: masked)
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.recap.card")
    }
}

/// The exported graphic (fixed dark palette so the PNG looks the same in every theme).
struct RecapGraphic: View {
    let recap: TradeRecap
    let masked: Bool
    var body: some View {
        let c = recap.isWin ? Alena.green : recap.pnlUsd < 0 ? Alena.red : Alena.textMuted
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(recap.symbol).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Spacer(minLength: 4)
                Text(recap.outcomeLabel).font(.caption.weight(.heavy)).foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(c))
            }
            Text(recap.returnLabel).font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.6).accessibilityIdentifier("alena.recap.return")
            HStack(spacing: 12) {
                cell("P&L", recap.amountLabel(masked: masked)).accessibilityIdentifier("alena.recap.amount")
                cell("R", recap.rLabel)
                cell("Date", recap.date.formatted(date: .abbreviated, time: .omitted))
            }
            Text(recap.strategy).font(.caption.weight(.semibold)).foregroundStyle(Color(white: 0.7)).lineLimit(1)
            Text("ALENA · TRADE COMPANION").font(.system(size: 9, weight: .heavy)).tracking(1.4).foregroundStyle(Color(white: 0.45))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.04, green: 0.045, blue: 0.055)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.opacity(0.5), lineWidth: 1))
    }
    private func cell(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption2).foregroundStyle(Color(white: 0.5)).textCase(.uppercase)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

/// Renders any view to a PNG-backed `Image` for ShareLink.
@MainActor
enum AlenaSnapshot {
    static func image<V: View>(_ view: V, width: CGFloat = 360) -> Image? {
        let r = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .dark))
        r.scale = 3
        #if canImport(UIKit)
        return r.uiImage.map { Image(uiImage: $0) }
        #else
        return r.nsImage.map { Image(nsImage: $0) }
        #endif
    }
}

struct RecapShareButton: View {
    let recap: TradeRecap
    let masked: Bool
    var body: some View {
        if let img = AlenaSnapshot.image(RecapGraphic(recap: recap, masked: masked).padding(8).background(Color.black)) {
            ShareLink(item: img, preview: SharePreview("\(recap.symbol) recap", image: img)) {
                Label("Share", systemImage: "square.and.arrow.up").font(.caption.weight(.bold)).foregroundStyle(Alena.cyan).frame(minHeight: 36)
            }
            .accessibilityIdentifier("alena.recap.share")
        }
    }
}
