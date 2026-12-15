import SwiftUI

/// Arranges the app as one of four layouts, chosen from the live window and the hinge.
///
/// | Layout    | On the Duo                | Arrangement                                                      |
/// |-----------|---------------------------|------------------------------------------------------------------|
/// | compact   | folded, outer display     | one-line status, conversation, composer                          |
/// | portrait  | open, upright             | conversation, telemetry strip, composer                          |
/// | landscape | open, on its side         | conversation and composer beside a rail                          |
/// | tabletop  | half open, on a table     | conversation above the fold; composer, status and voice below it |
///
/// Conversation and composer are always the first two children of the same `TFArrangement`, so a layout change moves
/// two living views and builds none. The scroll view, the keyboard, the caret and a text selection carry over. Four
/// separate view trees would throw all of them away on every fold.
struct TFLayoutHost: View {
    let model: AppModel
    @ObservedObject private var place: TFPlaceState
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: AppModel) {
        self.model = model
        _place = ObservedObject(wrappedValue: model.place)
    }

    var body: some View {
        GeometryReader { geo in
            let room = TFWindowSize(width: Double(geo.size.width), height: Double(geo.size.height))
            let insets = TFInsets(top: Double(geo.safeAreaInsets.top),
                                  leading: Double(geo.safeAreaInsets.leading),
                                  bottom: Double(geo.safeAreaInsets.bottom),
                                  trailing: Double(geo.safeAreaInsets.trailing))
            let choice = choose(TFWindowSize(content: room, insets: insets))
            let metrics = TFLayoutMetrics.forLayout(choice.kind)
            let input = TFLayoutPlan.Input(kind: choice.kind, room: room, insets: insets, window: choice.window,
                                           posture: place.posture, largeText: textSize.isAccessibilitySize)

            TFArrangement(input: input) {
                TFConversationPane(model: model, metrics: metrics, isCompact: choice.kind == .compact)
                    .accessibilitySortPriority(3)
                    .layoutValue(key: TFRegionKey.self, value: .conversation)
                TFComposerBar(model: model, isCompact: choice.kind == .compact,
                              showsMic: choice.kind != .tabletop)   // the flat half has a larger one
                    .accessibilitySortPriority(2)
                    .layoutValue(key: TFRegionKey.self, value: .composer)
                surroundings(choice.kind)
            }
            .accessibilityElement(children: .contain)
            .onChange(of: choice, initial: true) { _, new in place.layoutSettled(new) }
        }
        .background { TFBackdrop() }
        .background {
            TFHingeObserver { [place] reading in place.hingeMoved(to: reading) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func choose(_ window: TFWindowSize) -> TFLayoutTracker.Choice {
        var choice = place.layout.choose(window: window, posture: place.posture, isTyping: model.composer.isFocused)
        #if DEBUG
        if let forced = TFDebugLayout.kind { choice.kind = forced }
        #endif
        return choice
    }

    /// What each layout puts around the conversation and the composer.
    @ViewBuilder
    private func surroundings(_ kind: TFLayoutKind) -> some View {
        switch kind {
        case .compact:
            TFCompactHeader(chat: model.chat, downloads: model.downloads)
                .givesWay()
                .layoutValue(key: TFRegionKey.self, value: .status)
        case .portrait:
            TFTelemetryBar(chat: model.chat, downloads: model.downloads)
                .givesWay()
                .layoutValue(key: TFRegionKey.self, value: .status)
        case .landscape:
            TFRailDivider()
                .layoutValue(key: TFRegionKey.self, value: .divider)
            TFLandscapeRail(model: model)
                .layoutValue(key: TFRegionKey.self, value: .side)
        case .tabletop:
            TFFoldLine()
                .layoutValue(key: TFRegionKey.self, value: .divider)
            TFTabletopDeck(model: model)
                .layoutValue(key: TFRegionKey.self, value: .side)
        }
    }
}

private extension View {
    /// Lets the plan give a part less height than it wants, down to none, without it drawing over its neighbours.
    func givesWay() -> some View {
        frame(minHeight: 0, alignment: .top).clipped()
    }
}

// MARK: - Arrangement

struct TFRegionKey: LayoutValueKey {
    static let defaultValue = TFRegion.conversation
}

/// Puts each part where `TFLayoutPlan` says. All the geometry is in the plan, which is plain Swift with tests.
struct TFArrangement: Layout {
    var input: TFLayoutPlan.Input

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: input.room.width, height: input.room.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = TFLayoutPlan.make(input) { region, width in
            guard let part = subviews.first(where: { $0[TFRegionKey.self] == region }) else { return 0 }
            return Double(part.sizeThatFits(ProposedViewSize(width: CGFloat(width), height: nil)).height)
        }
        for part in subviews {
            let frame = plan[part[TFRegionKey.self]]
            part.place(at: CGPoint(x: bounds.minX + CGFloat(frame.x), y: bounds.minY + CGFloat(frame.y)),
                       anchor: .topLeading,
                       proposal: ProposedViewSize(width: CGFloat(frame.width), height: CGFloat(frame.height)))
        }
    }
}

// MARK: - Around the conversation

struct TFBackdrop: View {
    var body: some View {
        ZStack {
            TFTheme.bg
            RadialGradient(
                colors: [TFTheme.magenta.opacity(0.13), Color.clear],
                center: UnitPoint(x: 0.5, y: 0.02),
                startRadius: 10,
                endRadius: 340
            )
            RadialGradient(
                colors: [TFTheme.deepMagenta.opacity(0.09), Color.clear],
                center: UnitPoint(x: 0.88, y: 0.92),
                startRadius: 10,
                endRadius: 280
            )
        }
        .ignoresSafeArea()
    }
}

/// The line between conversation and rail. Held like a book it widens to keep the fold clear.
struct TFRailDivider: View {
    var body: some View {
        TFTheme.border
            .frame(width: 1)
            .frame(maxWidth: .infinity)
            .ignoresSafeArea(edges: .vertical)
            .accessibilityHidden(true)
    }
}

/// Model, voice and actions beside the conversation.
struct TFLandscapeRail: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TFModelStatusCard(model: model)
                TFVoiceCard(voice: model.voice, chat: model.chat)
                TFQuickActions(chat: model.chat, place: model.place)
            }
            .padding(14)
        }
        .background {
            TFTheme.surface.opacity(0.45).ignoresSafeArea(edges: [.trailing, .bottom])
        }
    }
}

/// Marks the fold between the upright and the flat half.
struct TFFoldLine: View {
    var body: some View {
        HStack(spacing: 6) {
            Rectangle().fill(TFTheme.border).frame(height: 1)
            Circle().fill(TFTheme.hotpink.opacity(0.55)).frame(width: 5, height: 5)
            Circle().fill(TFTheme.hotpink.opacity(0.25)).frame(width: 3, height: 3)
            Rectangle().fill(TFTheme.border).frame(height: 1)
        }
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// The controls on the flat half, under the composer. They scroll, so large text is never cut off.
struct TFTabletopDeck: View {
    let model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let cards = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        ScrollView {
            cards {
                TFVoiceCard(voice: model.voice, chat: model.chat, showsMic: true)
                TFModelStatusCard(model: model)
            }
            .padding(14)
        }
        .background {
            TFTheme.surface.opacity(0.55).ignoresSafeArea(edges: [.horizontal, .bottom])
        }
    }
}
