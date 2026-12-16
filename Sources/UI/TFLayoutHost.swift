import SwiftUI

/// Arranges the app as one of four layouts, chosen from the live window and the hinge.
///
/// | Layout    | On the Duo                | Arrangement                                                      |
/// |-----------|---------------------------|------------------------------------------------------------------|
/// | compact   | folded, outer display     | one-line status, conversation, composer                          |
/// | portrait  | open, upright             | conversation, telemetry strip, composer                          |
/// | landscape | open sideways or book    | conversation and composer beside a rail                          |
/// | tabletop  | half open, on a table     | conversation above the fold; composer, status and voice below it |
///
/// Conversation and composer are always the first two children of the same `TFArrangement`, so a layout change moves
/// two living views and builds none. The scroll view, the keyboard, the caret and a text selection carry over. Four
/// separate view trees would throw all of them away on every fold.
struct TFLayoutHost: View {
    let model: AppModel
    let windowBounds: CGRect
    let postureOverride: TFHingePosture?
    @ObservedObject private var place: TFPlaceState
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, windowBounds: CGRect, postureOverride: TFHingePosture? = nil) {
        self.model = model
        self.windowBounds = windowBounds
        self.postureOverride = postureOverride
        _place = ObservedObject(wrappedValue: model.place)
    }

    var body: some View {
        GeometryReader { geo in
            let room = TFWindowSize(width: Double(geo.size.width), height: Double(geo.size.height))
            let frame = geo.frame(in: .global)
            let insets = TFInsets(top: Double(frame.minY - windowBounds.minY),
                                  leading: Double(frame.minX - windowBounds.minX),
                                  bottom: Double(windowBounds.maxY - frame.maxY),
                                  trailing: Double(windowBounds.maxX - frame.maxX))
            let posture = postureOverride ?? place.posture
            let choice = choose(TFWindowSize(width: Double(windowBounds.width), height: Double(windowBounds.height)),
                                posture: posture)
            let input = TFLayoutPlan.Input(kind: choice.kind, room: room, insets: insets, window: choice.window,
                                           posture: posture, largeText: textSize.isAccessibilitySize)
            let metrics = TFLayoutMetrics.forLayout(choice.kind, workspace: input.isWorkspace)
            let assistant = place.showAssistant
            let avatar = assistant && place.avatarEnabled
            let isTabbed = input.assistantUsesTabs
            let showsChat = !assistant || !isTabbed || place.assistantPane == .chat
            let showsMemory = !isTabbed || place.assistantPane == .memory

            TFArrangement(input: input, assistant: assistant, avatar: avatar) {
                TFConversationPane(model: model, metrics: metrics, isCompact: choice.kind == .compact, assistant: assistant)
                    .paneVisible(showsChat)
                    .accessibilitySortPriority(3)
                    .layoutValue(key: TFRegionKey.self, value: .conversation)
                TFComposerBar(model: model, isCompact: choice.kind == .compact,
                              showsMic: choice.kind != .tabletop && !assistant,
                              assistant: assistant, isVisible: showsChat,
                              contentMaxWidth: input.isWorkspace ? CGFloat(metrics.contentMaxWidth) : .infinity)
                    .paneVisible(showsChat)
                    .accessibilitySortPriority(2)
                    .layoutValue(key: TFRegionKey.self, value: .composer)
                TFAvatarStage(model: model, kind: choice.kind, workspace: input.isWorkspace,
                              active: avatar && showsChat)
                    .paneVisible(avatar && showsChat)
                    .layoutValue(key: TFRegionKey.self, value: .avatar)
                if assistant {
                    if isTabbed {
                        TFAssistantTabs(selection: $place.assistantPane)
                            .givesWay()
                            .accessibilitySortPriority(4)
                            .layoutValue(key: TFRegionKey.self, value: .status)
                    } else if input.isWorkspace, choice.kind != .tabletop {
                        TFWorkspaceHeading(assistant: true)
                            .givesWay()
                            .layoutValue(key: TFRegionKey.self, value: .status)
                    }
                    // Kept in the same builder position through every posture so the scroll view stays mounted.
                    TFMemoryScreen(memory: model.memory, place: place)
                        .paneVisible(showsMemory)
                        .layoutValue(key: TFRegionKey.self, value: .side)
                    if choice.kind == .landscape {
                        TFRailDivider().layoutValue(key: TFRegionKey.self, value: .divider)
                    } else if choice.kind == .tabletop || input.isWorkspace {
                        TFFoldLine().layoutValue(key: TFRegionKey.self, value: .divider)
                    }
                } else {
                    surroundings(choice.kind, workspace: input.isWorkspace)
                }
            }
            .accessibilityElement(children: .contain)
            .overlay(alignment: .topLeading) {
                TFUITestReadouts(layout: choice.kind, posture: posture, workspace: input.isWorkspace)
            }
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
            .onChange(of: choice, initial: true) { _, new in place.layoutSettled(new) }
        }
        .background { TFBackdrop() }
        .background {
            TFHingeObserver { [place] reading in place.hingeMoved(to: reading) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func choose(_ window: TFWindowSize, posture: TFHingePosture?) -> TFLayoutTracker.Choice {
        var choice = place.layout.choose(window: window, posture: posture, isTyping: model.composer.isFocused,
                                         windowIsAuthoritative: true)
        #if DEBUG
        if let forced = TFDebugLayout.kind { choice.kind = forced }
        #endif
        return choice
    }

    /// What each layout puts around the conversation and the composer.
    @ViewBuilder
    private func surroundings(_ kind: TFLayoutKind, workspace: Bool) -> some View {
        switch kind {
        case .compact:
            TFCompactHeader(chat: model.chat, downloads: model.downloads)
                .givesWay()
                .layoutValue(key: TFRegionKey.self, value: .status)
        case .portrait:
            if workspace {
                TFWorkspaceHeading(assistant: false)
                    .givesWay()
                    .layoutValue(key: TFRegionKey.self, value: .status)
                TFFoldLine().layoutValue(key: TFRegionKey.self, value: .divider)
                TFWorkspaceShelf(model: model)
                    .layoutValue(key: TFRegionKey.self, value: .side)
            } else {
                TFTelemetryBar(chat: model.chat, downloads: model.downloads)
                    .givesWay()
                    .layoutValue(key: TFRegionKey.self, value: .status)
            }
        case .landscape:
            if workspace {
                TFWorkspaceHeading(assistant: false)
                    .givesWay()
                    .layoutValue(key: TFRegionKey.self, value: .status)
            }
            TFRailDivider().layoutValue(key: TFRegionKey.self, value: .divider)
            TFLandscapeRail(model: model, workspace: workspace).layoutValue(key: TFRegionKey.self, value: .side)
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

    /// Keep the inactive scroll view laid out, so switching panes doesn't change its reading position.
    func paneVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}

// MARK: - Arrangement

struct TFRegionKey: LayoutValueKey {
    static let defaultValue = TFRegion.conversation
}

/// Puts each part where `TFLayoutPlan` says. All the geometry is in the plan, which is plain Swift with tests.
struct TFArrangement: Layout {
    var input: TFLayoutPlan.Input
    var assistant = false
    var avatar = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: input.room.width, height: input.room.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let measure: (TFRegion, Double) -> Double = { region, width in
            guard let part = subviews.first(where: { $0[TFRegionKey.self] == region }) else { return 0 }
            return Double(part.sizeThatFits(ProposedViewSize(width: CGFloat(width), height: nil)).height)
        }
        let plan = avatar ? TFLayoutPlan.avatar(input, height: measure)
            : assistant ? TFLayoutPlan.assistant(input, height: measure) : TFLayoutPlan.make(input, height: measure)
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
    var workspace = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TFSpace.x3) {
                if workspace { TFMemorySummaryCard(model: model) }
                TFModelStatusCard(model: model)
                TFVoiceCard(voice: model.voice, chat: model.chat)
                TFQuickActions(chat: model.chat, place: model.place)
            }
            .padding(TFSpace.x4)
        }
        .background {
            TFTheme.surface.opacity(0.45).ignoresSafeArea(edges: [.trailing, .bottom])
        }
    }
}

/// Marks the fold between the upright and the flat half.
struct TFFoldLine: View {
    var body: some View {
        TFTheme.border
            .frame(height: 1)
            .padding(.horizontal, TFSpace.x4)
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
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TFSpace.x3))
            : AnyLayout(HStackLayout(alignment: .top, spacing: TFSpace.x3))
        ScrollView {
            cards {
                TFVoiceCard(voice: model.voice, chat: model.chat, showsMic: true)
                TFModelStatusCard(model: model)
            }
            .padding(TFSpace.x4)
        }
        .background {
            TFTheme.surface.opacity(0.55).ignoresSafeArea(edges: [.horizontal, .bottom])
        }
    }
}
