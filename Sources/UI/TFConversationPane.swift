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
    @ObservedObject private var voice: VoiceChat
    @State private var hasMemoryWarning = TFUITesting.showsBanners
    /// Closing the heat banner hides it until the thermal state changes.
    @State private var heatDismissed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var thermalState: ProcessInfo.ThermalState = TFUITesting.showsBanners ? .serious
        : TFUITesting.isOn ? .nominal : ProcessInfo.processInfo.thermalState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tfUsesDenseCards) private var usesDenseCards

    init(model: AppModel, metrics: TFLayoutMetrics, isCompact: Bool, assistant: Bool) {
        self.model = model
        self.metrics = metrics
        self.isCompact = isCompact
        self.assistant = assistant
        _chat = ObservedObject(wrappedValue: model.chat)
        _voice = ObservedObject(wrappedValue: model.voice)
    }

    private var place: TFPlaceState { model.place }
    private var isHot: Bool { thermalState == .serious || thermalState == .critical }
    private var showsHeat: Bool { isHot && !heatDismissed }

    private let starterPrompts = [
        "Explain why the sky is blue in 3 simple sentences.",
        "Write a clean Swift function to check palindromes.",
        "Plan a 2-day weekend itinerary in Helsinki."
    ]

    var body: some View {
        // Banners are overlays: the transcript keeps its frame, and so its reading place, as they come and go.
        transcript
            .overlay {
                GeometryReader { room in
                    let cap = room.size.height / (voice.notices.isEmpty || !(showsHeat || hasMemoryWarning) ? 1 : 2)
                    ZStack {
                        banners(edge: .top, shown: showsHeat || hasMemoryWarning, cap: cap) { deviceNotices }
                        banners(edge: .bottom, shown: !voice.notices.isEmpty, cap: cap) { voiceNotices }
                    }
                    .frame(width: room.size.width, height: room.size.height)
                }
            }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            if !TFUITesting.isOn { hasMemoryWarning = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            if !TFUITesting.isOn { thermalState = ProcessInfo.processInfo.thermalState }
        }
        .onChange(of: thermalState) { _, _ in heatDismissed = false }
        .onChange(of: showsHeat) { _, shown in
            if shown { announce("Device is hot. Replies may slow while it cools.") }
        }
        .onChange(of: hasMemoryWarning) { _, shown in
            if shown { announce("Low memory. Try a smaller expert cache in More.") }
        }
        .onChange(of: voice.notices) { old, new in
            for notice in new where !old.contains(notice) { announce("\(notice.title). \(notice.message)") }
        }
        .onChange(of: chat.messages.isEmpty) { _, empty in
            if empty { voice.clearNotices() }
        }
        .onChange(of: scenePhase) { _, phase in
            if !TFUITesting.isOn, phase == .active { thermalState = ProcessInfo.processInfo.thermalState }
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

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    private func banners<Content: View>(edge: Edge, shown: Bool, cap: CGFloat,
                                        @ViewBuilder content: () -> Content) -> some View {
        let alignment: Alignment = edge == .top ? .top : .bottom
        let stack = content()
        return Color.clear
            .allowsHitTesting(false)
            .overlay(alignment: alignment) {
                if shown {
                    // Scrolls only when large text or a short pane leaves too little room.
                    ViewThatFits(in: .vertical) {
                        stack
                        ScrollView { stack }
                    }
                    .frame(maxHeight: cap, alignment: alignment)
                    .transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
                }
            }
            .clipped()
            .animation(.easeOut(duration: 0.22), value: shown)
    }

    private func bannerStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: TFSpace.x2, content: content)
            .frame(maxWidth: min(CGFloat(metrics.contentMaxWidth), 520))
            .padding(.horizontal, CGFloat(metrics.horizontalPadding))
            .padding(.vertical, TFSpace.x2)
    }

    private var deviceNotices: some View {
        bannerStack {
            if showsHeat {
                TFNotice(tone: thermalState == .critical ? .critical : .warning, symbol: "thermometer.high",
                         title: "Device is hot", message: "Replies may slow while it cools.",
                         onDismiss: { heatDismissed = true })
            }
            if hasMemoryWarning {
                TFNotice(tone: .warning, symbol: "memorychip", title: "Low memory",
                         message: "Try a smaller expert cache in More.",
                         onDismiss: { hasMemoryWarning = false })
            }
        }
    }

    private var voiceNotices: some View {
        bannerStack {
            ForEach(voice.notices) { notice in
                TFNotice(tone: .warning, symbol: notice.symbol, title: notice.title, message: notice.message,
                         onDismiss: { voice.dismissNotice(notice.id) })
            }
        }
    }

}
