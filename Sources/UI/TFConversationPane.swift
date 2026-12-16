import SwiftUI
import UIKit

/// The conversation, in every layout the same view.
///
/// `TFScrollKeeper` decides where it should be scrolled to; this reports what is on screen and does the scrolling.
struct TFConversationPane: View {
    let model: AppModel
    let metrics: TFLayoutMetrics
    let isCompact: Bool
    let assistant: Bool

    private static let placeholderID = UUID()
    @ObservedObject private var chat: ChatSession
    @State private var hasMemoryWarning = false
    @State private var thermalState = ProcessInfo.processInfo.thermalState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tfUsesDenseCards) private var usesDenseCards

    init(model: AppModel, metrics: TFLayoutMetrics, isCompact: Bool, assistant: Bool) {
        self.model = model
        self.metrics = metrics
        self.isCompact = isCompact
        self.assistant = assistant
        _chat = ObservedObject(wrappedValue: model.chat)
    }

    private var place: TFPlaceState { model.place }
    private var isHot: Bool { thermalState == .serious || thermalState == .critical }

    private let starterPrompts = [
        "Explain why the sky is blue in 3 simple sentences.",
        "Write a clean Swift function to check palindromes.",
        "Plan a 2-day weekend itinerary in Helsinki."
    ]

    var body: some View {
        GeometryReader { room in
            VStack(spacing: 0) {
                if hasMemoryWarning || isHot {
                    ViewThatFits(in: .vertical) {
                        deviceNotices
                        ScrollView { deviceNotices }
                    }
                    .frame(maxHeight: max(room.size.height - CGFloat(TFLayoutPlan.leastConversation), room.size.height / 2))
                }
                transcript
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            hasMemoryWarning = true
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            thermalState = ProcessInfo.processInfo.thermalState
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { thermalState = ProcessInfo.processInfo.thermalState }
        }
        .onChange(of: chat.phase) { _, phase in
            if phase == .loading { hasMemoryWarning = false }
        }
    }

    private var transcript: some View {
        TFAnchoredScrollView(identifier: "tf.conversation", position: place.readingPosition,
                             maxWidth: CGFloat(metrics.contentMaxWidth),
                             horizontalPadding: CGFloat(metrics.horizontalPadding)) { rows, proxy in
            conversation(rows)
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if place.readingPosition.keeper.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
                .onChange(of: chat.phase) { _, _ in
                    if place.readingPosition.keeper.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
                .onChange(of: chat.messages.count) { old, new in
                    if new == 0 {
                        proxy.scrollTo(TFScrollMark.start, anchor: .top)
                        return
                    }
                    if new > old, chat.messages.suffix(new - old).contains(where: { $0.role == .user }) {
                        place.readingPosition.keeper.follow()
                    }
                    if place.readingPosition.keeper.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
        }
    }

    private func conversation(_ rows: TFScrollRows) -> some View {
        VStack(spacing: 0) {
            if chat.messages.isEmpty {
                rows.row(Self.placeholderID, length: 0) {
                    placeholder
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CGFloat(metrics.horizontalPadding))
                        .padding(.vertical, isCompact || usesDenseCards ? TFSpace.x3 : TFSpace.x6)
                }
            } else {
                ForEach(chat.messages) { message in
                    row(message, rows: rows)
                }
                modelState
                    .padding(.horizontal, CGFloat(metrics.horizontalPadding))
                    .padding(.top, TFSpace.x3)
            }
            Color.clear.frame(height: chat.messages.isEmpty ? 1 : TFSpace.x3)
                .accessibilityHidden(true)
                .id(TFScrollMark.end)
        }
    }

    private func row(_ message: ChatMessage, rows: TFScrollRows) -> some View {
        let streaming = chat.phase == .generating && message.id == chat.messages.last?.id
        return rows.row(message.id, length: message.text.utf8.count) {
            Bubble(message: message, modelName: chat.selectedModel.displayName, isStreaming: streaming,
                   saveResult: streaming ? nil : { model.saveResult(message.text) })
                .padding(.top, CGFloat(metrics.bubbleSpacing))
                .padding(.horizontal, CGFloat(metrics.horizontalPadding))
        }
    }

    // MARK: Conversation states

    @ViewBuilder private var placeholder: some View {
        if assistant, chat.phase == .ready {
            TFStateCard(tone: .neutral, symbol: "sparkles", title: "Ask Assistant",
                        message: "Assistant uses relevant saved memories when you send a message.")
        } else if chat.phase == .ready {
            VStack(alignment: .leading, spacing: TFSpace.x4) {
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    Text("Start a conversation")
                        .font(TFType.display)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    Text("Type a message, use the microphone, or try a prompt below.")
                        .font(TFType.body)
                        .foregroundStyle(TFTheme.textSoft)
                }
                VStack(spacing: TFSpace.x2) {
                    ForEach(starterPrompts, id: \.self) { prompt in
                        Button {
                            chat.send(prompt)
                        } label: {
                            HStack(spacing: TFSpace.x3) {
                                Text(prompt)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.up.right")
                                    .font(TFType.label)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(TFButtonStyle(kind: .secondary))
                        .accessibilityHint("Sends this message")
                    }
                }
            }
            .tfCard()
        } else {
            modelState
        }
    }

    @ViewBuilder private var modelState: some View {
        if assistant, chat.isModelMissing {
            TFStateCard(tone: .neutral, symbol: "cpu", title: "No local model installed",
                        message: "Assistant needs an installed model to reply. You can still view and edit Memory.")
        } else if chat.isModelMissing {
            TFFirstRunCard(model: model)
        } else {
            switch chat.phase {
            case .idle, .loading:
                TFModelLoadingCard(family: chat.selectedModel, activity: chat.loadActivity, fastMode: chat.fastMode)
            case .failed(let reason):
                TFStateCard(tone: .critical, title: "Model unavailable", message: reason) {
                    VStack(alignment: .leading, spacing: TFSpace.x2) {
                        if chat.selectedModel.cacheChoicesMB.contains(where: { $0 < chat.cacheMB }) {
                            Text("If memory is low, try a smaller expert cache in the More menu.")
                                .font(TFType.note)
                                .foregroundStyle(TFTheme.textSoft)
                        }
                        Button {
                            chat.reload()
                        } label: {
                            Label("Try loading again", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(TFButtonStyle())
                    }
                }
            case .ready, .generating:
                EmptyView()
            }
        }
    }

    private var deviceNotices: some View {
        VStack(spacing: TFSpace.x2) {
            if isHot {
                TFNotice(tone: thermalState == .critical ? .critical : .warning, symbol: "thermometer.high",
                         title: "Device is hot", message: "Replies may slow until your device cools.")
            }
            if hasMemoryWarning {
                TFNotice(tone: .warning, symbol: "memorychip", title: "Low memory",
                         message: "If loading or replies fail, try a smaller expert cache in the More menu.",
                         onDismiss: { hasMemoryWarning = false })
            }
        }
        .frame(maxWidth: CGFloat(metrics.contentMaxWidth))
        .padding(.horizontal, CGFloat(metrics.horizontalPadding))
        .padding(.vertical, TFSpace.x2)
    }

}
