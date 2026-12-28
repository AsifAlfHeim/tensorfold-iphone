#if canImport(SwiftUI)
import SwiftUI

/// Reaction chips + one-line note composer + saved notes, inline on trade and decision cards.
struct FeedbackInlineView: View {
    @EnvironmentObject private var store: MissionControlStore
    let targetType: FeedbackTargetType
    let targetID: String
    var symbol: String? = nil
    @State private var reaction: FeedbackReaction?
    @State private var note = ""
    @State private var saving = false
    @State private var expanded = false

    private var saved: [TradeFeedbackItem] { store.feedback(for: targetType, id: targetID) }
    private var idBase: String { "alena.feedback.\(targetType.rawValue).\(targetID)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(saved) { f in
                HStack(alignment: .top, spacing: 6) {
                    if let r = f.reactionValue { Badge(text: r.emojiFreeLabel, color: Alena.violet) }
                    Text(f.note).font(.caption).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if f.unread { Circle().fill(Alena.cyan).frame(width: 6, height: 6).accessibilityLabel("Unread") }
                }
                .accessibilityIdentifier("\(idBase).saved")
            }
            if expanded { composer } else {
                Button { expanded = true } label: {
                    Label(saved.isEmpty ? "Add note" : "Add another note", systemImage: "square.and.pencil").font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.cyan).frame(minHeight: 30)
                }
                .buttonStyle(.plain).accessibilityIdentifier("\(idBase).open")
            }
        }
        .accessibilityElement(children: .contain)
        .monospacedDigit()
        .accessibilityIdentifier(idBase)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FeedbackReaction.allCases, id: \.self) { r in
                        let on = reaction == r
                        Button { reaction = on ? nil : r } label: {
                            Text(r.emojiFreeLabel).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                                .padding(.horizontal, 10).frame(minHeight: 30)
                                .foregroundStyle(on ? Color.black : Alena.textMuted)
                                .background(Capsule().fill(on ? Alena.violet : Alena.cardRaised))
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("\(idBase).reaction.\(r.rawValue)")
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("One-line note", text: $note).textFieldStyle(.roundedBorder).font(.footnote)
                    .submitLabel(.send).onSubmit(save).accessibilityIdentifier("\(idBase).note")
                Button(action: save) {
                    if saving { ProgressView().tint(Alena.cyan).frame(width: 44, height: 32) }
                    else { Text("Save").font(.subheadline.weight(.bold)).frame(minWidth: 52, minHeight: 32).foregroundStyle(Color.black)
                        .background(Capsule().fill(canSave ? Alena.green : Alena.cardRaised)) }
                }
                .buttonStyle(.plain).disabled(!canSave || saving).accessibilityIdentifier("\(idBase).save")
            }
            if let e = store.feedbackError { Text(e).font(.caption2).foregroundStyle(Alena.red).lineLimit(2) }
        }
    }

    private var canSave: Bool { reaction != nil || !note.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        guard canSave, !saving else { return }
        saving = true
        Task {
            if await store.submitFeedback(targetType: targetType, targetID: targetID, symbol: symbol, reaction: reaction, note: note) != nil {
                note = ""; reaction = nil; expanded = false
            }
            saving = false
        }
    }
}
#endif
