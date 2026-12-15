#if DEBUG
import SwiftUI

private struct TFDuoPreview: View {
    let posture: TFHingePosture
    @State private var model: AppModel

    init(_ posture: TFHingePosture, showConversation: Bool = false) {
        self.posture = posture
        let model = AppModel()
        if showConversation {
            model.chat.phase = .ready
            model.chat.messages = [
                ChatMessage(role: .user, text: "How can I get started sketching from life?"),
                ChatMessage(role: .assistant, text: "Pick one small object and give yourself five minutes. "
                            + "Mark how wide and tall it is first, then sketch its outline. "
                            + "Squint to see the largest shadow and fill it in with one tone.")
            ]
            model.composer.text = "What should I practice next?"
        } else {
            model.chat.availableModels = []
        }
        _model = State(initialValue: model)
    }

    var body: some View {
        ContentView(model: model, previewPosture: posture)
            .preferredColorScheme(.dark)
    }
}

#if targetEnvironment(simulator)
#Preview("Folded portrait · 466 × 678", traits: .fixedLayout(width: 466, height: 678)) {
    TFDuoPreview(.closed)
}

#Preview("Folded portrait AX1 · 466 × 678", traits: .fixedLayout(width: 466, height: 678)) {
    TFDuoPreview(.closed, showConversation: true)
        .dynamicTypeSize(.accessibility1)
}

#Preview("Unfolded landscape · 951 × 669", traits: .fixedLayout(width: 951, height: 669)) {
    TFDuoPreview(.open, showConversation: true)
}

#Preview("Unfolded portrait · 669 × 951", traits: .fixedLayout(width: 669, height: 951)) {
    TFDuoPreview(.open, showConversation: true)
}

#Preview("Tabletop · 951 × 669", traits: .fixedLayout(width: 951, height: 669)) {
    TFDuoPreview(.halfOpen, showConversation: true)
}

#Preview("Book · 669 × 951", traits: .fixedLayout(width: 669, height: 951)) {
    TFDuoPreview(.halfOpen, showConversation: true)
}
#endif
#endif
