#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Uses only in-memory fixtures. No engine, model download, permission request, or saved-memory access.
private struct TFIPadPreview: View {
    @State private var model: AppModel
    let posture: TFHingePosture

    init(assistant: Bool = false, avatar: Bool = false, posture: TFHingePosture = .open, empty: Bool = false) {
        let model = AppModel(memoryStore: InMemoryStore(items: [
            MemoryItem(text: "Leave the first hour of the morning free for focused work.", kind: .preference, pinned: true),
            MemoryItem(text: "Project notes: review the draft, pick one next step, then share the outline.", kind: .note)
        ]))
        model.memory.loadIfNeeded()
        model.chat.phase = .ready
        model.chat.messages = empty ? [] : [
            ChatMessage(role: .user, text: "Help me turn my notes into a plan for tomorrow."),
            ChatMessage(role: .assistant, text: "Start with one thing you want to finish. Give it an uninterrupted hour, "
                        + "then leave a little room to review what you learned.\n\n"
                        + "Keep the next step small enough to begin without more preparation. Your saved notes "
                        + "can hold the details while the conversation helps you decide what to do next.")
        ]
        model.composer.text = "Let’s work through the first step."
        model.place.showAssistant = assistant || avatar
        model.place.avatarEnabled = avatar
        self.posture = posture
        _model = State(initialValue: model)
    }

    var body: some View {
        ContentView(model: model, previewPosture: posture)
    }
}

#Preview("iPad 13-inch · portrait", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview()
}

#Preview("iPad 13-inch · landscape", traits: .fixedLayout(width: 1376, height: 1032)) {
    TFIPadPreview()
}

#Preview("iPad Assistant · portrait", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview(assistant: true)
}

#Preview("iPad Assistant · landscape", traits: .fixedLayout(width: 1376, height: 1032)) {
    TFIPadPreview(assistant: true)
}

#Preview("iPad narrow window · compact", traits: .fixedLayout(width: 320, height: 1000)) {
    TFIPadPreview(assistant: true)
}

#Preview("iPad half window · portrait", traits: .fixedLayout(width: 507, height: 1032)) {
    TFIPadPreview()
}

#Preview("iPad 13-inch · AX3", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview().dynamicTypeSize(.accessibility3)
}

#Preview("iPad 13-inch landscape · XXL", traits: .fixedLayout(width: 1376, height: 1032)) {
    TFIPadPreview().dynamicTypeSize(.xxLarge)
}

// Tabletop is the tall half-open layout and needs a hinge in the app. This fixture exercises its geometry on a larger canvas;
// a flat iPad always uses the live window's portrait or landscape layout, with no manual posture menu.
#Preview("Large tabletop · hinge fixture", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview(posture: .halfOpen)
}
#Preview("Avatar · compact", traits: .fixedLayout(width: 320, height: 1000)) {
    TFIPadPreview(avatar: true)
}

#Preview("Avatar · portrait", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview(avatar: true)
}

#Preview("Avatar · landscape", traits: .fixedLayout(width: 1376, height: 1032)) {
    TFIPadPreview(avatar: true)
}

#Preview("Avatar · tabletop", traits: .fixedLayout(width: 669, height: 951)) {
    TFIPadPreview(avatar: true, posture: .halfOpen)
}

#Preview("Avatar · AX3", traits: .fixedLayout(width: 1032, height: 1376)) {
    TFIPadPreview(avatar: true).dynamicTypeSize(.accessibility3)
}
#endif
