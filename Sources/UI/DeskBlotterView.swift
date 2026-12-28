import SwiftUI

/// Live desk blotter: one chronological tape of trades, signals, alerts and system events (/api/blotter, demo fallback).
struct DeskBlotterView: View {
    @EnvironmentObject private var store: MissionControlStore
    var limit: Int = 12

    var body: some View {
        let b = store.blotter
        let events = Array(b.filtered(store.blotterCategory).prefix(limit))
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Desk blotter", trailing: b.generatedAt.map { "as of \($0.shortClock)" })
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BlotterCategory.allCases) { c in
                        let on = store.blotterCategory == c
                        Button { Task { await store.loadBlotter(category: c) } } label: {
                            Text("\(c.label) \(b.count(for: c))").font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(on ? Color.black : Alena.textMuted)
                                .padding(.horizontal, 10).frame(minHeight: 32)
                                .background(Capsule().fill(on ? Alena.cyan : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.blotter.filter.\(c.rawValue)")
                    }
                }
            }
            if events.isEmpty {
                Text("No \(store.blotterCategory == .all ? "" : store.blotterCategory.label.lowercased() + " ")events yet.")
                    .font(.footnote).foregroundStyle(Alena.textDim).frame(maxWidth: .infinity, minHeight: 44)
            } else {
                VStack(spacing: 0) {
                    ForEach(events) { e in row(e); if e.id != events.last?.id { Divider().overlay(Alena.hairline) } }
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.blotter.view")
    }

    private func row(_ e: BlotterEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(color(e.severity)).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let s = e.symbol { Text(s).font(.caption.weight(.heavy)).foregroundStyle(Alena.cyan) }
                    Text(e.title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if let p = e.pnlUsd { Text(alenaMoney(p)).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(pnlColor(p)) }
                }
                if !e.detail.isEmpty { Text(e.detail).font(.caption).foregroundStyle(Alena.textMuted).lineLimit(2) }
                Text("\(e.timestamp.formatted(date: .omitted, time: .shortened)) · \(e.category.label)\(e.source.isEmpty ? "" : " · \(e.source)")")
                    .font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.blotter.event.\(e.id)")
    }

    private func color(_ s: BlotterSeverity) -> Color {
        switch s { case .info: return Alena.cyan; case .success: return Alena.green; case .warn: return Alena.amber; case .critical: return Alena.red }
    }
}
