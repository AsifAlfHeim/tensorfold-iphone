import SwiftUI

@MainActor
final class TFReadingPosition {
    var keeper = TFScrollKeeper(startsAtTop: true)
    private var viewport: Namespace.ID?
    private var restoreTask: Task<Void, Never>?
    /// Told where the reader has got to. The illustrated reader follows it; the conversation does not need it.
    var onPlace: (@MainActor (TFScrollPlace) -> Void)?
    private var reported: TFScrollPlace?

    func resetToEnd() {
        restoreTask?.cancel()
        keeper.reset()
        viewport = nil
    }

    func record(_ sample: TFScrollSample, viewport: Namespace.ID, proxy: ScrollViewProxy) {
        guard let content = sample.content else { return }
        guard content.viewportHeight > 0, content.flow.width > 0 else {
            // A pane can disappear behind the keyboard, then come back with the same dimensions.
            // Its scroll view may have clamped to a new offset while it had no visible room.
            if self.viewport == viewport {
                restoreTask?.cancel()
                self.viewport = nil
            }
            return
        }
        let replacingViewport = self.viewport != viewport
        if replacingViewport {
            restoreTask?.cancel()
            self.viewport = viewport
        }
        let action = keeper.update(sample, replacingViewport: replacingViewport)
        if let onPlace, reported != keeper.place {
            reported = keeper.place
            onPlace(keeper.place)
        }
        switch action {
        case .none: break
        case .follow: proxy.scrollTo(TFScrollMark.end, anchor: .bottom)
        case .restore:
            restoreTask?.cancel()
            guard restoreStep(proxy) else { return }
            restoreTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, self?.restoreStep(proxy) == true else { return }
                }
            }
        }
    }

    /// SwiftUI can settle text over several layout passes after a display handoff.
    private func restoreStep(_ proxy: ScrollViewProxy) -> Bool {
        switch keeper.nextRestoreStep() {
        case .done: return false
        case .look: break
        case .scroll(.start): proxy.scrollTo(TFScrollMark.start, anchor: .top)
        case .scroll(.end): proxy.scrollTo(TFScrollMark.end, anchor: .bottom)
        case .scroll(.message(let anchor)): proxy.scrollTo(TFScrollMark.row(anchor.messageID), anchor: .top)
        }
        return true
    }
}

enum TFScrollMark: Hashable {
    case start
    case row(UUID)
    case end
}

private struct TFScrollSampleKey: PreferenceKey {
    static let defaultValue = TFScrollSample()

    static func reduce(value: inout TFScrollSample, nextValue: () -> TFScrollSample) {
        value.merge(nextValue())
    }
}

struct TFScrollRows {
    let space: Namespace.ID
    let keeper: TFScrollKeeper

    func row<Content: View>(_ id: UUID, length: Int, @ViewBuilder content: () -> Content) -> some View {
        let anchor = keeper.anchor.flatMap { $0.messageID == id ? $0 : nil }
        return TFMarkedRow(share: anchor?.fraction(forLength: length) ?? 0) {
            content()
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
                .id(TFScrollMark.row(id))
        }
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .named(space))
                Color.clear.preference(key: TFScrollSampleKey.self, value: TFScrollSample(
                    row: .init(id: id, top: Double(frame.minY), height: Double(frame.height), length: length)))
            }
        }
    }
}

/// Keeps the same row and position within it as text reflows to another width.
struct TFAnchoredScrollView<Content: View>: View {
    let identifier: String
    let position: TFReadingPosition
    let maxWidth: CGFloat
    let horizontalPadding: CGFloat
    @ViewBuilder let content: (TFScrollRows, ScrollViewProxy) -> Content
    @Environment(\.dynamicTypeSize) private var textSize
    @Namespace private var space

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    content(TFScrollRows(space: space, keeper: position.keeper), proxy)
                        .frame(maxWidth: maxWidth)
                        .frame(maxWidth: .infinity)
                        .background { contentProbe(viewport.size) }
                        .id(TFScrollMark.start)
                }
                .coordinateSpace(name: space)
                .accessibilityIdentifier(identifier)
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TFScrollSampleKey.self) { sample in
                    MainActor.assumeIsolated { position.record(sample, viewport: space, proxy: proxy) }
                }
            }
        }
    }

    private func contentProbe(_ viewport: CGSize) -> some View {
        let flow = TFScrollSample.Flow(width: Double(min(viewport.width, maxWidth) - 2 * horizontalPadding),
                                       textSize: DynamicTypeSize.allCases.firstIndex(of: textSize) ?? 0)
        return GeometryReader { geo in
            let frame = geo.frame(in: .named(space))
            Color.clear.preference(key: TFScrollSampleKey.self, value: TFScrollSample(
                content: .init(top: Double(frame.minY), bottom: Double(frame.maxY),
                               viewportHeight: Double(viewport.height), flow: flow)))
        }
    }
}

/// The second child is an invisible scroll target within the row.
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
