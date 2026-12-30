import SwiftUI

/// Daily control panel: pause new entries, risk dial, note, and reroll today's plan (POST /api/control).
struct DailyControlPanelView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var noteDraft: String = ""
    @State private var noteEdited = false

    private var c: DailyControlState { store.dailyControl }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Alena.cyan)
                Text("Daily control").font(.headline).foregroundStyle(Alena.text)
                Spacer(minLength: 6)
                if store.isUpdatingControl { ProgressView().controlSize(.small) }
                Text(c.tradingDate).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
            }
            if layout.posture == .landscape || layout.posture == .tabletop {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) { pauseToggle; riskPicker }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 12) { noteRow; rerollRow }.frame(maxWidth: .infinity)
                }
            } else {
                pauseToggle; riskPicker; noteRow; rerollRow
            }
            if let e = store.controlError {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Alena.red)
            }
            if let u = c.updatedAt {
                Text("Last change \(c.updatedBy.map { "by \(AlenaUIFormat.humanize($0)) " } ?? "")· \(formatted(u))").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
            }
        }
        .monospacedDigit()
        .alenaCard(tint: c.pausedNewEntries ? Alena.amber : nil)
        .onAppear { if !noteEdited { noteDraft = c.note ?? "" } }
        .onChange(of: c.note) { _, n in if !noteEdited { noteDraft = n ?? "" } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("daily.control.card")
    }

    private var pauseToggle: some View {
        Toggle(isOn: Binding(get: { c.pausedNewEntries }, set: { v in Task { await store.setPausedNewEntries(v) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pause New Entries Today").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                Text("0DTE positions must be flat by \(ExchangeSession.currentOrNext(at: Date()).cutoff). Other swings may hold past close.").font(.caption).foregroundStyle(Alena.textDim)
            }
        }
        .tint(Alena.amber)
        .frame(minHeight: 44)
        .accessibilityIdentifier("control.pause.toggle")
    }

    private func riskColor(_ r: RiskPreference) -> Color {
        switch r { case .conservative: return Alena.cyan; case .standard: return Alena.green; case .aggressive: return Alena.red }
    }

    private var riskPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Daily Risk Preference").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                Spacer()
                Badge(text: c.riskPreference.label, color: riskColor(c.riskPreference), filled: true)
            }
            Picker("Daily Risk Preference", selection: Binding(get: { c.riskPreference }, set: { v in Task { await store.setRiskPreference(v) } })) {
                ForEach(RiskPreference.allCases) { r in
                    Text(r.label).tag(r).accessibilityIdentifier("control.risk.\(r.rawValue)")
                }
            }
            .pickerStyle(.segmented)
            .tint(riskColor(c.riskPreference))
            .frame(minHeight: 36)
            .accessibilityIdentifier("control.risk.picker")
            Text(DailyRiskDisplay.preferenceHelper)
                .font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("control.risk.helper")
        }
    }

    private var noteRow: some View {
        HStack(spacing: 8) {
            TextField("Daily note (optional)", text: Binding(get: { noteDraft }, set: { noteDraft = $0; noteEdited = true }))
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit(saveNote)
                .frame(minHeight: 44)
                .accessibilityIdentifier("control.note.field")
            Button("Save", action: saveNote)
                .buttonStyle(.borderedProminent).tint(Alena.cyan)
                .disabled(store.isUpdatingControl || noteDraft.trimmingCharacters(in: .whitespacesAndNewlines) == (c.note ?? ""))
                .frame(minHeight: 44)
                .accessibilityIdentifier("control.note.save")
        }
    }

    private func saveNote() {
        let n = noteDraft
        Task { await store.saveDailyNote(n); noteEdited = false }
    }

    private var rerollRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { Task { await store.requestRerollPlan() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Reroll Today's Plan").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    if c.rerollPending { Badge(text: "Pending", color: Alena.amber, filled: true) }
                }
                .foregroundStyle(Alena.text)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
            }
            .buttonStyle(.plain)
            .disabled(store.isUpdatingControl)
            .accessibilityIdentifier("control.reroll.button")
            if let r = c.rerollRequestedAt {
                Text("Requested \(formatted(r))" + (c.rerollAcknowledgedAt.map { " · Confirmed \(formatted($0))" } ?? ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(c.rerollPending ? Alena.amber : Alena.green)
                    .accessibilityIdentifier("control.reroll.status")
            }
        }
    }

    private func formatted(_ s: String) -> String {
        guard let d = FlexDateUI.parse(s) else { return s }
        return d.formatted(date: .omitted, time: .shortened)
    }
}

/// ISO-8601 parsing for control timestamps (with or without fractional seconds).
enum FlexDateUI {
    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
