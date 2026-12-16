import SwiftUI

/// Shared by the iPad's portrait desk and landscape reading pane. This is a heading, never a layout picker.
struct TFWorkspaceHeading: View {
    let assistant: Bool

    var body: some View {
        HStack(alignment: .center, spacing: TFSpace.x3) {
            Image(systemName: assistant ? "sparkles" : "bubble.left.and.bubble.right")
                .font(.title2)
                .foregroundStyle(TFTheme.lavender)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: TFSpace.x1) {
                Text(assistant ? "Assistant" : "TensorFold")
                    .font(TFType.display)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text(assistant ? "A conversation with your saved context" : "Space to think. Entirely on device.")
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, TFSpace.x5)
        .padding(.vertical, TFSpace.x4)
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// A shallow, scrollable desk below portrait chat. Accessibility text stacks the cards without clipping them.
struct TFWorkspaceShelf: View {
    let model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { room in
            let columns = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: TFSpace.x4))
                : AnyLayout(HStackLayout(alignment: .top, spacing: TFSpace.x4))
            ScrollView {
                columns {
                    TFModelStatusCard(model: model)
                    TFMemorySummaryCard(model: model)
                }
                .padding(TFSpace.x4)
                .frame(maxWidth: 1040)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("tf.workspace.shelf")
            .tfAccessibilityHidden(when: room.size.height < TFSpace.touch)
            .allowsHitTesting(room.size.height >= TFSpace.touch)
        }
        .background(TFTheme.surface.opacity(0.45))
        .clipped()
    }
}

/// Makes the existing private Memory library discoverable from regular iPad chat.
struct TFMemorySummaryCard: View {
    let model: AppModel
    @ObservedObject private var memory: MemoryLibrary

    init(model: AppModel) {
        self.model = model
        _memory = ObservedObject(wrappedValue: model.memory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x3) {
            Label("Your memory", systemImage: "tray.full")
                .font(TFType.title)
                .foregroundStyle(TFTheme.lavender)
                .accessibilityAddTraits(.isHeader)
            Text("Keep facts, preferences, and notes close to the conversation.")
                .font(TFType.body)
                .foregroundStyle(TFTheme.textSoft)
                .fixedSize(horizontal: false, vertical: true)
            if memory.hasLoaded {
                Text(memory.items.isEmpty ? "Ready for your first note" : "\(memory.items.count) saved items")
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textMuted)
            }
            Button {
                model.openAssistant(.memory)
            } label: {
                Label("Open Memory", systemImage: "arrow.up.right")
            }
            .buttonStyle(TFButtonStyle(kind: .secondary))
            .accessibilityIdentifier("tf.workspace.memory")
        }
        .tfCard()
    }
}
