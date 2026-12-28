#if canImport(SwiftUI)
import SwiftUI

/// A quick level the user can tap to arm an alert.
struct AlertLevel: Identifiable, Hashable {
    let label: String
    let price: Double?
    var id: String { label }
}

/// Tap-to-alert pills + active/triggered alert list for one symbol. Lives under MarketChartView.
struct PriceAlertsSection: View {
    @EnvironmentObject private var store: MissionControlStore
    let symbol: String
    let levels: [AlertLevel]
    let current: Double?
    @State private var showCustom = false

    private var alerts: [PriceAlert] { store.priceAlerts(for: symbol) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "bell.badge").foregroundStyle(Alena.amber)
                Text("Price alerts").font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Alena.textMuted)
                Spacer()
                Text("\(alerts.filter(\.active).count) active").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(levels) { l in
                        Button {
                            guard let p = l.price else { return }
                            Task { await store.createPriceAlert(symbol: symbol, targetPrice: p,
                                                                direction: PriceAlert.direction(target: p, current: current).rawValue, label: l.label) }
                        } label: { pill("\(l.label) \(Fmt.price(l.price))", enabled: l.price != nil) }
                        .buttonStyle(.plain).disabled(l.price == nil)
                        .accessibilityIdentifier("price-alert-level-\(l.label.replacingOccurrences(of: " ", with: ""))")
                    }
                    Button { showCustom = true } label: { pill("Custom Price", enabled: true) }
                        .buttonStyle(.plain).accessibilityIdentifier("price-alert-level-Custom")
                }
            }
            ForEach(alerts) { a in
                HStack(spacing: 8) {
                    Image(systemName: a.direction == .above ? "arrow.up.right" : "arrow.down.right")
                        .foregroundStyle(a.isTriggered ? Alena.textDim : Alena.amber)
                    Text(AlenaUIFormat.humanize(a.label ?? a.direction.rawValue.capitalized)).font(.caption.weight(.semibold)).foregroundStyle(Alena.text)
                    Text(Fmt.price(a.targetPrice)).font(.system(.caption, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.amber)
                    if a.isTriggered { Badge(text: "Triggered \(Fmt.price(a.triggeredPrice))", color: Alena.green) }
                    Spacer()
                    Button { Task { await store.deletePriceAlert(id: a.id) } } label: {
                        Image(systemName: "trash").frame(width: 36, height: 36).foregroundStyle(Alena.red)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Delete alert").accessibilityIdentifier("price-alert-delete-\(a.id)")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("price-alert-row-\(a.id)")
            }
            if let e = store.priceAlertError { Text(e).font(.caption2).foregroundStyle(Alena.red) }
        }
        .accessibilityElement(children: .contain)
        .monospacedDigit()
        .accessibilityIdentifier("price-alerts-section")
        .task(id: "\(symbol)|\(store.isDemo)") { await store.fetchPriceAlerts(symbol: symbol) }
        .sheet(isPresented: $showCustom) {
            PriceAlertSheetView(symbol: symbol, current: current).id(symbol).presentationDetents([.medium]).preferredColorScheme(.dark)
        }
    }

    private func pill(_ s: String, enabled: Bool) -> some View {
        Text(s).font(.caption.weight(.semibold).monospacedDigit()).lineLimit(1)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .foregroundStyle(enabled ? Alena.amber : Alena.textDim)
            .background(Capsule().fill(Alena.amber.opacity(enabled ? 0.14 : 0.04)))
            .overlay(Capsule().stroke(Alena.amber.opacity(enabled ? 0.5 : 0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}

/// Custom-price alert sheet.
struct PriceAlertSheetView: View {
    @EnvironmentObject private var store: MissionControlStore
    @Environment(\.dismiss) private var dismiss
    let symbol: String
    let current: Double?
    @State private var text = ""
    @State private var note = ""
    @State private var direction: PriceAlertDirection = .above

    private var price: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Level") {
                    TextField(current.map { Fmt.price($0) } ?? "Price", text: $text)
                        .keyboardType(.decimalPad).accessibilityIdentifier("price-alert-custom-field")
                        .onChange(of: text) { _, _ in if let p = price { direction = PriceAlert.direction(target: p, current: current) } }
                    Picker("Direction", selection: $direction) {
                        ForEach(PriceAlertDirection.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Note") { TextField("Optional", text: $note) }
            }
            .monospacedDigit()
            .onChange(of: symbol) { _, _ in
                text = ""
                note = ""
                direction = .above
            }
            .navigationTitle("\(symbol) alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set Alert") {
                        guard let p = price else { return }
                        Task { [symbol, direction, note] in
                            await store.createPriceAlert(symbol: symbol, targetPrice: p, direction: direction.rawValue, label: "Custom",
                                                         note: note.isEmpty ? nil : note)
                            dismiss()
                        }
                    }
                    .disabled(price == nil)
                    .accessibilityIdentifier("price-alert-custom-save")
                }
            }
        }
    }
}
#endif
