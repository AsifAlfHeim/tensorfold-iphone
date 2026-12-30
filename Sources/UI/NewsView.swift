import SwiftUI
import UIKit

struct NewsView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    private var direction: PredictedDirection? { ui.newsDirection }

    private var headlines: [NewsHeadline] {
        store.snapshot.headlines
            .filter { direction == nil || $0.prediction?.direction == direction }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    var body: some View {
        TabScroll(tab: .news) {
            NewsAccuracyPill(summary: store.newsAccuracy.summary).scrollPlace("newsAccuracy")
            filterBar.scrollPlace("filter")
            SectionTitle(text: "Live headlines", trailing: "\(headlines.count)").scrollPlace("headlines-title")
            if headlines.isEmpty {
                EmptyState(icon: "newspaper", title: direction.map { "No \(AlenaUIFormat.humanize($0.rawValue)) headlines" } ?? "No headlines yet",
                           detail: direction == nil ? "Pull to refresh or tap Refresh." : "Try another filter.").scrollPlace("headlines-empty")
            } else {
                AdaptiveGrid {
                    ForEach(headlines) { HeadlineCard(headline: $0).scrollPlace("news-\($0.id)") }
                }.scrollPlace("headlines")
            }
            SectionTitle(text: "Event packets", trailing: "tap to copy").scrollPlace("packets-title")
            if store.snapshot.packets.isEmpty {
                EmptyState(icon: "shippingbox", title: "No event packets yet").scrollPlace("packets-empty")
            }
            AdaptiveGrid {
                ForEach(store.snapshot.packets.sorted { $0.createdAt > $1.createdAt }) { pkt in
                    PacketCard(packet: pkt) { kind, text in
                        UIPasteboard.general.string = text
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        ui.toast("\(kind) copied · \(pkt.symbol)")
                    }.scrollPlace("packet-\(pkt.id)")
                }
            }.scrollPlace("packets")
        }
        .monospacedDigit()
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(PredictedDirection.allCases, id: \.self) { chip(AlenaFormatting.humanizeLabel($0.rawValue), $0) }
            }
        }
    }

    private func chip(_ title: String, _ value: PredictedDirection?) -> some View {
        Button { ui.newsDirection = value } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 16).frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(direction == value ? Color.black : Alena.text)
                .background(Capsule().fill(direction == value ? Alena.cyan : Alena.cardRaised))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(direction == value ? .isSelected : [])
        .accessibilityIdentifier("alena.news.filter.\(value?.rawValue ?? "all")")
    }
}

func directionColor(_ d: PredictedDirection) -> Color {
    switch d { case .bullish: return Alena.green; case .bearish: return Alena.red; case .neutral: return Alena.textMuted }
}
func impactColor(_ i: PredictedImpact) -> Color {
    switch i { case .high: return Alena.amber; case .medium: return Alena.cyan; case .low: return Alena.textMuted }
}

struct HeadlineCard: View {
    @EnvironmentObject private var store: MissionControlStore
    let headline: NewsHeadline
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let p = headline.prediction {
                    Badge(text: AlenaFormatting.humanizeLabel(p.direction.rawValue), color: directionColor(p.direction), filled: true)
                    Badge(text: "\(AlenaFormatting.humanizeLabel(p.impact.rawValue)) impact", color: impactColor(p.impact))
                    Text(p.confidence > 0 ? Fmt.percent(p.confidence) : AlenaFormatting.missing).font(.caption.monospaced().monospacedDigit()).lineLimit(1).foregroundStyle(Alena.textMuted)
                } else {
                    Badge(text: "awaiting prediction", color: Alena.textDim)
                }
            }
            if let rec = store.newsAccuracy.record(for: headline.id) { NewsOutcomeBadges(record: rec, headlineID: headline.id) }
            if let r = headline.prediction?.rationale {
                Text(r).font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(headline.symbols.joined(separator: " · ")).font(.caption.weight(.semibold)).foregroundStyle(Alena.cyan)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(AlenaUIFormat.humanize(headline.source)) · \(headline.publishedAt.formatted(.relative(presentation: .numeric)))")
                    .font(.caption).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .alenaCard()
    }
}

struct PacketCard: View {
    let packet: EventPacket
    let copy: (String, String) -> Void
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(packet.symbol).font(.headline).foregroundStyle(Alena.text)
                Badge(text: AlenaFormatting.humanizeLabel(packet.prediction.direction.rawValue), color: directionColor(packet.prediction.direction))
                Spacer()
                Text(packet.createdAt.shortClock).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1)
            }
            Text(packet.headline).font(.footnote).foregroundStyle(Alena.textMuted).lineLimit(3)
            HStack(spacing: 10) {
                copyButton("Markdown", "Copy Markdown", "doc.plaintext", id: "md") { copy("Markdown", packet.markdown()) }
                copyButton("JSON", "Copy JSON", "curlybraces", id: "json") { copy("JSON", packet.jsonString()) }
            }
        }
        .alenaCard()
    }

    private func copyButton(_ kind: String, _ title: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        let done = copied == kind
        return Button {
            action()
            withAnimation(.easeOut(duration: 0.15)) { copied = kind }
            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); withAnimation { if copied == kind { copied = nil } } }
        } label: {
            Label(done ? "Copied" : title, systemImage: done ? "checkmark" : icon)
                .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(done ? Alena.green : Alena.cyan)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill((done ? Alena.green : Alena.cyan).opacity(0.14)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("alena.action.copy.\(packet.id).\(id)")
    }
}

/// "DeepSeek News Edge" — 15m and 60m direction hit rates.
struct NewsAccuracyPill: View {
    let summary: NewsAccuracySummary
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { title; Spacer(minLength: 4); rate("15m", summary.label15m, summary.evaluated15m); rate("60m", summary.label60m, summary.evaluated60m) }
            VStack(alignment: .leading, spacing: 6) { title; HStack(spacing: 8) { rate("15m", summary.label15m, summary.evaluated15m); rate("60m", summary.label60m, summary.evaluated60m) } }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 18).fill(Alena.card))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Alena.violet.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.news.accuracy")
    }
    private var title: some View {
        HStack(spacing: 6) {
            Image(systemName: "target").foregroundStyle(Alena.violet)
            Text("DeepSeek News Edge").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).fixedSize()
        }
    }
    private func rate(_ w: String, _ v: String, _ n: Int) -> some View {
        HStack(spacing: 3) {
            Text(w).font(.caption2.weight(.bold)).foregroundStyle(Alena.textDim)
            Text(n > 0 ? v : AlenaFormatting.missing).font(.system(.subheadline, design: .monospaced).weight(.bold).monospacedDigit()).foregroundStyle(n > 0 ? Alena.green : Alena.textDim)
            Text("hit · n=\(n)").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textMuted)
        }
        .lineLimit(1).fixedSize()
    }
}

/// Per-headline hit / miss / pending + % move at 15m and 60m.
struct NewsOutcomeBadges: View {
    let record: NewsAccuracyRecord
    let headlineID: String
    var body: some View {
        HStack(spacing: 6) {
            badge("15m", record.outcome15m, record.move15mPct)
            badge("60m", record.outcome60m, record.move60mPct)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.news.outcome.\(headlineID)")
    }
    private func badge(_ w: String, _ o: NewsOutcome?, _ move: Double?) -> some View {
        let o = o ?? .pending
        let c: Color = o == .hit ? Alena.green : (o == .miss ? Alena.red : Alena.textMuted)
        // Round 10: label the % convention explicitly — it is the underlying's move over the window.
        return Badge(text: "\(AlenaFormatting.humanizeLabel(o.rawValue)) · \(NewsHitCopy.text(windowMinutes: w == "15m" ? 15 : 60, movePct: move, samples: nil))", color: c)
    }
}
