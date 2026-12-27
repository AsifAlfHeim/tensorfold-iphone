#if canImport(SwiftUI)
import SwiftUI

extension TradeMarkerKind {
    var color: Color { switch self { case .entry: return Alena.green; case .trim: return Alena.cyan; case .exit: return Alena.amber } }
}

/// "Trade Markers" pill + tappable Entry / Trim / Exit chips. Tapping a chip highlights the marker on the chart and opens
/// a popover with fill price and P&L.
struct TradeMarkerStrip: View {
    let markers: [TradeReplayMarker]
    @Binding var show: Bool
    @Binding var selected: TradeReplayMarker?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { toggle; chips }
                VStack(alignment: .leading, spacing: 6) { toggle; ScrollView(.horizontal, showsIndicators: false) { chips } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("alena.market.tradeMarkers")
            if show, let selected {
                TradeMarkerDetail(marker: selected)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Alena.cardRaised))
            }
        }
    }

    private var toggle: some View {
        Button { show.toggle(); if !show { selected = nil } } label: {
            HStack(spacing: 4) {
                Image(systemName: show ? "mappin.circle.fill" : "mappin.slash.circle").font(.caption)
                Text("Trade Markers").font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).frame(minHeight: 30)
            .foregroundStyle(show ? Color.black : Alena.textMuted)
            .background(Capsule().fill(show ? Alena.green : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.market.tradeMarkers.toggle")
        .accessibilityValue(show ? "On" : "Off")
    }

    @ViewBuilder private var chips: some View {
        if show {
            if markers.isEmpty {
                Text("No trades on this tape").font(.caption).foregroundStyle(Alena.textDim).lineLimit(1).fixedSize()
            } else {
                HStack(spacing: 6) {
                    ForEach(markers) { m in TradeMarkerChip(marker: m, selected: $selected) }
                }
            }
        }
    }
}

struct TradeMarkerChip: View {
    let marker: TradeReplayMarker
    @Binding var selected: TradeReplayMarker?
    private var isOn: Bool { selected?.id == marker.id }

    var body: some View {
        Button { selected = isOn ? nil : marker } label: {
            HStack(spacing: 4) {
                Circle().fill(marker.kind.color).frame(width: 7, height: 7)
                Text(marker.label).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 9).frame(minHeight: 30)
            .foregroundStyle(isOn ? Alena.text : Alena.textMuted)
            .background(Capsule().fill(isOn ? Alena.cardRaised : Color.clear))
            .overlay(Capsule().stroke(marker.kind.color.opacity(isOn ? 0.8 : 0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.market.tradeMarker.\(marker.kind.rawValue)")
        .popover(isPresented: Binding(get: { isOn }, set: { if !$0 && isOn { selected = nil } })) {
            TradeMarkerDetail(marker: marker).presentationCompactAdaptation(.popover)
        }
    }
}

struct TradeMarkerDetail: View {
    let marker: TradeReplayMarker
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { Circle().fill(marker.kind.color).frame(width: 8, height: 8); Text(marker.label).font(.headline) }
            MetricRow(label: "Price", value: Fmt.price(marker.price))
            MetricRow(label: "P&L", value: marker.pnl.map { Fmt.money($0) } ?? "—", color: marker.pnl.map(pnlColor) ?? Alena.textMuted)
            Text(marker.timestamp.formatted(date: .omitted, time: .shortened) + " ET").font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
        }
        .padding(14).frame(minWidth: 200)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.market.tradeMarker.detail")
    }
}
#endif
