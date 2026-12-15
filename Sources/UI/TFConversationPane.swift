import SwiftUI
import UIKit

/// What the conversation can be scrolled to.
private enum TFScrollMark: Hashable {
    case start
    case message(UUID)
    case end

    static let space = "tf.conversation"
    static let placeholderID = UUID()
}

private struct TFScrollSampleKey: PreferenceKey {
    static let defaultValue = TFScrollSample()

    static func reduce(value: inout TFScrollSample, nextValue: () -> TFScrollSample) {
        value.merge(nextValue())
    }
}

/// The conversation, in every layout the same view.
///
/// `TFScrollKeeper` decides where it should be scrolled to; this reports what is on screen and does the scrolling.
struct TFConversationPane: View {
    let model: AppModel
    let metrics: TFLayoutMetrics
    let isCompact: Bool
    @ObservedObject private var chat: ChatSession
    @State private var hasMemoryWarning = false
    @State private var thermalState = ProcessInfo.processInfo.thermalState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: AppModel, metrics: TFLayoutMetrics, isCompact: Bool) {
        self.model = model
        self.metrics = metrics
        self.isCompact = isCompact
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
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    conversation
                        .frame(maxWidth: CGFloat(metrics.contentMaxWidth))
                        .frame(maxWidth: .infinity)
                        .background { contentProbe(viewport.size) }
                        .id(TFScrollMark.start)
                }
                .coordinateSpace(name: TFScrollMark.space)
                .accessibilityIdentifier("tf.conversation")
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TFScrollSampleKey.self) { sample in
                    MainActor.assumeIsolated { look(at: sample, proxy) }
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if place.scroll.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
                .onChange(of: chat.phase) { _, _ in
                    if place.scroll.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
                .onChange(of: chat.messages.count) { old, new in
                    if new == 0 {
                        proxy.scrollTo(TFScrollMark.start, anchor: .top)
                        return
                    }
                    // Whoever sends a message wants to see it, wherever they were reading before.
                    if new > old, chat.messages.suffix(new - old).contains(where: { $0.role == .user }) {
                        place.scroll.follow()
                    }
                    if place.scroll.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
            }
        }
    }

    /// A VStack and not a LazyVStack: a lazy stack only guesses the height of messages it has not shown, and a spot
    /// inside one of those cannot be found again after a fold. The context window keeps the conversation short.
    private var conversation: some View {
        VStack(spacing: 0) {
            if chat.messages.isEmpty {
                markedRow(TFScrollMark.placeholderID, length: 0) {
                    placeholder
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CGFloat(metrics.horizontalPadding))
                        .padding(.vertical, isCompact ? TFSpace.x3 : TFSpace.x6)
                }
            } else {
                ForEach(chat.messages) { message in
                    row(message)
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

    /// A message with the space above it, so that every scroll offset lies inside some row.
    private func row(_ message: ChatMessage) -> some View {
        markedRow(message.id, length: message.text.utf8.count) {
            Bubble(message: message,
                   modelName: chat.selectedModel.displayName,
                   isStreaming: chat.phase == .generating && message.id == chat.messages.last?.id)
                .padding(.top, CGFloat(metrics.bubbleSpacing))
                .padding(.horizontal, CGFloat(metrics.horizontalPadding))
        }
    }

    private func markedRow<Content: View>(_ id: UUID, length: Int, @ViewBuilder content: () -> Content) -> some View {
        // Read while the rows are laid out for the new window, so the mark is in place before anything scrolls to it.
        let anchor = place.scroll.anchor.flatMap { $0.messageID == id ? $0 : nil }
        return TFMarkedRow(share: anchor?.fraction(forLength: length) ?? 0) {
            content()
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
                .id(TFScrollMark.message(id))
        }
        .background { rowProbe(id, length: length) }
    }

    // MARK: Place

    private func rowProbe(_ id: UUID, length: Int) -> some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(TFScrollMark.space))
            Color.clear.preference(key: TFScrollSampleKey.self, value: TFScrollSample(
                row: .init(id: id, top: Double(frame.minY), height: Double(frame.height), length: length)))
        }
    }

    private func contentProbe(_ viewport: CGSize) -> some View {
        // Padding and column width decide the line breaks, not the width of the window alone.
        let flow = TFScrollSample.Flow(width: metrics.textWidth(in: Double(viewport.width)),
                                       textSize: DynamicTypeSize.allCases.firstIndex(of: textSize) ?? 0)
        return GeometryReader { geo in
            let frame = geo.frame(in: .named(TFScrollMark.space))
            Color.clear.preference(key: TFScrollSampleKey.self, value: TFScrollSample(
                content: .init(top: Double(frame.minY), bottom: Double(frame.maxY),
                               viewportHeight: Double(viewport.height), flow: flow)))
        }
    }

    private func look(at sample: TFScrollSample, _ proxy: ScrollViewProxy) {
        switch place.scroll.update(sample) {
        case .none: break
        case .follow: proxy.scrollTo(TFScrollMark.end, anchor: .bottom)
        case .restore: restore(proxy)
        }
    }

    /// The first correction goes out at once, to land in the same frame where it can. Text may still settle after
    /// that, so the keeper looks again a few times and corrects what moved.
    private func restore(_ proxy: ScrollViewProxy) {
        guard step(proxy) else { return }
        Task { @MainActor in
            repeat {
                try? await Task.sleep(for: .milliseconds(80))
            } while step(proxy)
        }
    }

    /// Returns false when the restore is over.
    private func step(_ proxy: ScrollViewProxy) -> Bool {
        switch place.scroll.nextRestoreStep() {
        case .done: return false
        case .look: break
        case .scroll(.start): proxy.scrollTo(TFScrollMark.start, anchor: .top)
        case .scroll(.end): proxy.scrollTo(TFScrollMark.end, anchor: .bottom)
        case .scroll(.message(let anchor)): proxy.scrollTo(TFScrollMark.message(anchor.messageID), anchor: .top)
        }
        return true
    }

    // MARK: Conversation states

    @ViewBuilder private var placeholder: some View {
        if chat.phase == .ready {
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
        if chat.isModelMissing {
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
                         title: "iPhone is hot", message: "iOS may slow replies until the phone cools.")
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

/// A message and an invisible mark at a share of its height, for `scrollTo` to find. `scrollTo` only knows whole
/// views, and a reply can be several screens long.
private struct TFMarkedRow: Layout {
    var share: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + bounds.height * CGFloat(share)),
                          anchor: .topLeading, proposal: ProposedViewSize(width: 1, height: 1))
    }
}
