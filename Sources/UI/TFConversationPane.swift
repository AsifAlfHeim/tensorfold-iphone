import SwiftUI

/// What the conversation can be scrolled to.
private enum TFScrollMark: Hashable {
    case start
    case message(UUID)
    case end

    static let space = "tf.conversation"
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
    @ObservedObject private var downloads: ModelDownloadCenter
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: AppModel, metrics: TFLayoutMetrics, isCompact: Bool) {
        self.model = model
        self.metrics = metrics
        self.isCompact = isCompact
        _chat = ObservedObject(wrappedValue: model.chat)
        _downloads = ObservedObject(wrappedValue: model.downloads)
    }

    private var place: TFPlaceState { model.place }

    private let starterPrompts = [
        "Explain why the sky is blue in 3 simple sentences.",
        "Write a clean Swift function to check palindromes.",
        "Plan a 2-day weekend itinerary in Helsinki."
    ]

    var body: some View {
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
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TFScrollSampleKey.self) { sample in
                    MainActor.assumeIsolated { look(at: sample, proxy) }
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if place.scroll.isFollowing { proxy.scrollTo(TFScrollMark.end, anchor: .bottom) }
                }
                .onChange(of: chat.messages.count) { old, new in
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
                placeholder
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, isCompact ? 14 : 24)
                    .padding(.bottom, 16)
            } else {
                ForEach(chat.messages) { message in
                    row(message)
                }
                Color.clear.frame(height: 18).id(TFScrollMark.end)
            }
        }
    }

    /// A message with the space above it, so that every scroll offset lies inside some row.
    private func row(_ message: ChatMessage) -> some View {
        let length = message.text.utf8.count
        // Read while the rows are laid out for the new window, so the mark is in place before anything scrolls to it.
        let anchor = place.scroll.anchor.flatMap { $0.messageID == message.id ? $0 : nil }
        return TFMarkedRow(share: anchor?.fraction(forLength: length) ?? 0) {
            Bubble(message: message,
                   modelName: chat.selectedModel.displayName,
                   isStreaming: chat.phase == .generating && message.id == chat.messages.last?.id)
                .padding(.top, CGFloat(metrics.bubbleSpacing))
                .padding(.horizontal, CGFloat(metrics.horizontalPadding))
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
                .id(TFScrollMark.message(message.id))
        }
        .background { rowProbe(message.id, length: length) }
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
                content: chat.messages.isEmpty ? nil : .init(top: Double(frame.minY), bottom: Double(frame.maxY),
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

    // MARK: Empty conversation

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: isCompact ? 12 : 16) {
            ZStack {
                Circle()
                    .fill(TFTheme.magenta.opacity(0.14))
                    .frame(width: isCompact ? 60 : 78, height: isCompact ? 60 : 78)
                    .blur(radius: 10)
                Circle()
                    .fill(TFTheme.surface)
                    .frame(width: isCompact ? 50 : 64, height: isCompact ? 50 : 64)
                    .overlay(Circle().stroke(TFTheme.hotpink.opacity(0.35), lineWidth: 1))
                TensorFoldLogoIcon(size: isCompact ? 36 : 46)
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(chat.selectedModel.displayName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    TensorFoldLogoIcon(size: 15)
                    Text("Powered by TensorFold, iPhone edition")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TFTheme.lavender)
                    ThinkOffHeartIcon(size: 12)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(TFTheme.surfaceRaised, in: Capsule())
                .overlay(Capsule().stroke(TFTheme.hotpink.opacity(0.32), lineWidth: 1))

                Text("\(chat.selectedModel.specSubtitle) · Cache \(EngineMemory.formatMB(chat.cacheMB))")
                    .font(.caption)
                    .foregroundStyle(TFTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }

            // Quick model switcher pills
            HStack(spacing: 8) {
                ForEach(ModelFamily.offered) { family in
                    let selected = family == chat.selectedModel
                    Button {
                        chat.switchModel(to: family)
                    } label: {
                        Text(family.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(selected ? .white : TFTheme.textMuted)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background {
                                if selected {
                                    Capsule().fill(TFTheme.userBubbleGradient)
                                } else {
                                    Capsule().fill(TFTheme.surface)
                                }
                            }
                            .overlay(Capsule().stroke(selected ? Color.white.opacity(0.2) : TFTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(chat.phase == .loading || chat.phase == .generating)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            switch chat.phase {
            case .idle, .loading:
                HStack(spacing: 10) {
                    ProgressView().tint(TFTheme.hotpink)
                    Text("Loading \(chat.selectedModel.shortName) weights...")
                        .font(.subheadline)
                        .foregroundStyle(TFTheme.textSoft)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(TFTheme.border, lineWidth: 1))
                .accessibilityElement(children: .combine)

            case .failed(let why):
                VStack(spacing: 12) {
                    Text(why)
                        .font(.footnote)
                        .foregroundStyle(TFTheme.textSoft)
                        .multilineTextAlignment(.center)
                    Button {
                        chat.load()
                    } label: {
                        Text("Retry")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22).padding(.vertical, 9)
                            .background(TFTheme.userBubbleGradient, in: Capsule())
                    }
                    if model.offersDownload(chat.selectedModel) {
                        Button {
                            place.downloadFamily = chat.selectedModel
                        } label: {
                            Text(downloads.snapshot(chat.selectedModel).phase == .idle
                                 ? "Download \(chat.selectedModel.shortName)"
                                 : "\(chat.selectedModel.shortName): \(downloads.pickerNote(chat.selectedModel))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(TFTheme.lavender)
                        }
                    }
                }
                .padding(16)
                .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.red.opacity(0.35), lineWidth: 1))

            case .ready:
                VStack(spacing: 8) {
                    ForEach(starterPrompts, id: \.self) { prompt in
                        Button {
                            chat.send(prompt)
                        } label: {
                            HStack(spacing: 10) {
                                Text(prompt)
                                    .font(.subheadline)
                                    .foregroundStyle(TFTheme.textSoft)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(TFTheme.hotpink.opacity(0.85))
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(TFTheme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Sends this question")
                    }
                }
                .padding(.top, 2)

            case .generating:
                EmptyView()
            }
        }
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
