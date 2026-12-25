import SwiftUI
import UIKit

struct NewsView: View {
    @EnvironmentObject private var store: MissionControlStore
    @State private var direction: PredictedDirection?
    @State private var toast: String?

    private var headlines: [NewsHeadline] {
        store.snapshot.headlines
            .filter { direction == nil || $0.prediction?.direction == direction }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    var body: some View {
        TabScroll(tab: .news) {
            filterBar.id("filter")
            SectionTitle(text: "Live headlines", trailing: "\(headlines.count)").id("headlines-title")
            AdaptiveGrid {
                ForEach(headlines) { HeadlineCard(headline: $0) }
            }.id("headlines")
            SectionTitle(text: "Event packets", trailing: "tap to copy").id("packets-title")
            AdaptiveGrid {
                ForEach(store.snapshot.packets.sorted { $0.createdAt > $1.createdAt }) { pkt in
                    PacketCard(packet: pkt) { kind, text in
                        UIPasteboard.general.string = text
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        toast = "\(kind) copied · \(pkt.symbol)"
                    }
                }
            }.id("packets")
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.footnote.weight(.semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Alena.green)).padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast) { try? await Task.sleep(nanoseconds: 1_800_000_000); withAnimation { self.toast = nil } }
            }
        }
        .animation(.easeOut(duration: 0.2), value: toast)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(PredictedDirection.allCases, id: \.self) { chip($0.rawValue.capitalized, $0) }
            }
        }
    }

    private func chip(_ title: String, _ value: PredictedDirection?) -> some View {
        Button { direction = value } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(direction == value ? Color.black : Alena.text)
                .background(Capsule().fill(direction == value ? Alena.cyan : Alena.cardRaised))
        }.buttonStyle(.plain)
    }
}

func directionColor(_ d: PredictedDirection) -> Color {
    switch d { case .bullish: return Alena.green; case .bearish: return Alena.red; case .neutral: return Alena.textMuted }
}
func impactColor(_ i: PredictedImpact) -> Color {
    switch i { case .high: return Alena.amber; case .medium: return Alena.cyan; case .low: return Alena.textMuted }
}

struct HeadlineCard: View {
    let headline: NewsHeadline
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let p = headline.prediction {
                    Badge(text: p.direction.rawValue, color: directionColor(p.direction), filled: true)
                    Badge(text: "\(p.impact.rawValue) impact", color: impactColor(p.impact))
                    Text(Fmt.percent(p.confidence)).font(.caption.monospaced()).foregroundStyle(Alena.textMuted)
                } else {
                    Badge(text: "awaiting prediction", color: Alena.textDim)
                }
            }
            if let r = headline.prediction?.rationale {
                Text(r).font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(headline.symbols.joined(separator: " · ")).font(.caption.weight(.semibold)).foregroundStyle(Alena.cyan)
                Spacer()
                Text("\(headline.source) · \(headline.publishedAt.formatted(.relative(presentation: .numeric)))")
                    .font(.caption).foregroundStyle(Alena.textDim)
            }
        }
        .alenaCard()
    }
}

struct PacketCard: View {
    let packet: EventPacket
    let copy: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(packet.symbol).font(.headline).foregroundStyle(Alena.text)
                Badge(text: packet.prediction.direction.rawValue, color: directionColor(packet.prediction.direction))
                Spacer()
                Text(packet.createdAt.shortClock).font(.caption).foregroundStyle(Alena.textDim)
            }
            Text(packet.headline).font(.footnote).foregroundStyle(Alena.textMuted).lineLimit(3)
            HStack(spacing: 10) {
                copyButton("Copy Markdown", "doc.plaintext") { copy("Markdown", packet.markdown()) }
                copyButton("Copy JSON", "curlybraces") { copy("JSON", packet.jsonString()) }
            }
        }
        .alenaCard()
    }

    private func copyButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .foregroundStyle(Alena.cyan)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cyan.opacity(0.14)))
        }.buttonStyle(.plain)
    }
}
