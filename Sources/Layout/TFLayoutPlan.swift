import Foundation

/// A rectangle in the space the layouts fill: inside the safe area, under the navigation bar, above the keyboard.
public struct TFRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let zero = TFRect(x: 0, y: 0, width: 0, height: 0)
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }
}

/// The parts a layout places.
///
/// Conversation and composer exist in all four layouts and are the same two views in each: a layout change moves
/// them and never builds new ones. That is what keeps the keyboard, the caret and a text selection alive in a fold.
public enum TFRegion: String, CaseIterable, Sendable {
    case conversation
    case avatar
    case composer
    /// The one-line header in compact, the telemetry strip in portrait.
    case status
    /// The line beside the rail in landscape, the strip kept clear over the fold in tabletop.
    case divider
    /// The rail in landscape, the controls on the flat half in tabletop.
    case side
}

/// Where every part goes. A part that is not shown has an empty rectangle.
public struct TFLayoutPlan: Equatable, Sendable {
    public var avatar = TFRect.zero
    public var conversation = TFRect.zero
    public var composer = TFRect.zero
    public var status = TFRect.zero
    public var divider = TFRect.zero
    public var side = TFRect.zero

    public subscript(region: TFRegion) -> TFRect {
        switch region {
        case .avatar: return avatar
        case .conversation: return conversation
        case .composer: return composer
        case .status: return status
        case .divider: return divider
        case .side: return side
        }
    }

    /// Kept clear over a bent fold, where text is hard to read and touches are unreliable.
    public static let foldGap: Double = 24
    /// The conversation keeps at least this much before the status strip gives way to it.
    public static let leastConversation: Double = 96
    /// Less room than this under the composer is not worth showing controls in.
    public static let leastControls: Double = 96
    /// Enough room for a reading column and a companion workspace. The Duo's 669-point inner short side
    /// deliberately stays below this; an iPad can enter or leave it as its window is resized.
    public static let workspaceShortSide: Double = 760

    public struct Input: Equatable, Sendable {
        public var kind: TFLayoutKind
        /// The room inside the safe area. It shrinks while the keyboard is up.
        public var room: TFWindowSize
        public var insets: TFInsets
        /// The whole window. It does not change with the keyboard, so the fold stays where the hinge is.
        public var window: TFWindowSize
        public var posture: TFHingePosture?
        /// Accessibility text sizes get a wider rail.
        public var largeText: Bool

        public var isWorkspace: Bool {
            window.minSide >= TFLayoutPlan.workspaceShortSide && room.width >= TFLayoutPlan.workspaceShortSide
        }

        public var assistantUsesTabs: Bool {
            kind == .compact || (kind == .portrait && !isWorkspace)
        }

        public init(kind: TFLayoutKind, room: TFWindowSize, insets: TFInsets = .zero, window: TFWindowSize? = nil,
                    posture: TFHingePosture? = nil, largeText: Bool = false) {
            self.kind = kind
            self.room = room
            self.insets = insets
            self.window = window ?? TFWindowSize(content: room, insets: insets)
            self.posture = posture
            self.largeText = largeText
        }
    }

    /// - Parameter height: how tall a part wants to be at a given width. Asked for composer and status only.
    public static func make(_ input: Input, height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let room = TFWindowSize(width: max(0, input.room.width), height: max(0, input.room.height))
        switch input.kind {
        case .compact: return column(room, statusOnTop: true, height)
        case .portrait:
            return input.isWorkspace ? workspacePortrait(input, room, assistant: false, height)
                : column(room, statusOnTop: false, height)
        case .landscape: return landscape(input, room, height)
        case .tabletop: return tabletop(input, room, height)
        }
    }

    /// A narrow Assistant workspace keeps both panes alive under a tab switch. In landscape and tabletop,
    /// Memory occupies the rail or deck and the conversation stays in its usual region.
    public static func assistant(_ input: Input, height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let room = TFWindowSize(width: max(0, input.room.width), height: max(0, input.room.height))
        if input.kind == .portrait, input.isWorkspace {
            return workspacePortrait(input, room, assistant: true, height)
        }
        guard input.assistantUsesTabs else { return make(input, height: height) }
        let composer = min(height(.composer, room.width), room.height)
        let tabs = min(height(.status, room.width), room.height - composer)
        let compact = input.kind == .compact
        let paneTop = compact ? tabs : 0
        let paneHeight = room.height - tabs
        var plan = TFLayoutPlan()
        plan.status = TFRect(x: 0, y: compact ? 0 : paneHeight, width: room.width, height: tabs)
        plan.side = TFRect(x: 0, y: paneTop, width: room.width, height: paneHeight)
        plan.conversation = TFRect(x: 0, y: paneTop, width: room.width, height: paneHeight - composer)
        plan.composer = TFRect(x: 0, y: plan.conversation.maxY, width: room.width, height: composer)
        return plan
    }

    /// A stage shorter than this can't show the character and a 44-point button, so it takes no room at all.
    public static let leastAvatar: Double = 56
    /// The character stands beside the transcript on the upright half only if the half is at least this wide.
    public static let leastTabletopAvatarRoom: Double = 480

    /// Avatar is an additional region; the transcript, composer, and Memory keep their view identities.
    /// It yields to the composer and reading room when a keyboard leaves little space.
    public static func avatar(_ input: Input, height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        var plan = assistant(input, height: height)
        switch input.kind {
        case .compact:
            let free = plan.conversation.height - leastConversation
            carveTop(min(84, free), from: &plan)
        case .portrait where input.isWorkspace:
            // The shelf has already taken its share of the height. The character shares the shelf with Memory,
            // so the transcript is exactly as tall as in text Assistant, on either side of the workspace threshold.
            guard plan.side.height >= leastAvatar else { break }
            let width = min(280, (plan.side.width * 0.32).rounded(.down))
            plan.avatar = TFRect(x: plan.side.x, y: plan.side.y, width: width, height: plan.side.height)
            plan.side.x += width
            plan.side.width -= width
        case .portrait:
            // A centred stage that scales with the window, so the transcript always keeps most of it.
            let free = plan.conversation.height - leastConversation
            carveTop(min(208, (plan.conversation.height * 0.30).rounded(.down), free), from: &plan)
        case .landscape:
            // The character shares the companion rail with Memory, leaving the reading width unchanged.
            let stage = min(320, plan.side.height * 0.45)
            guard stage >= leastAvatar else { break }
            plan.avatar = TFRect(x: plan.side.x, y: plan.side.y, width: plan.side.width, height: stage)
            plan.side.y += stage
            plan.side.height -= stage
        case .tabletop:
            // Character and transcript stay above the physical fold. Input and Memory stay on the deck.
            // The column is decided by the width and by the height without a keyboard. A keyboard must not change
            // the line breaks, and a window too short to ever show the character must not give up a column to it.
            guard plan.conversation.width >= leastTabletopAvatarRoom else { break }
            var unobstructed = input
            unobstructed.room.height = max(input.room.height, input.window.height - input.insets.top)
            guard assistant(unobstructed, height: height).conversation.height >= leastAvatar else { break }
            let stage = min(300, plan.conversation.width * 0.30)
            if plan.conversation.height >= leastAvatar {
                plan.avatar = TFRect(x: plan.conversation.x, y: plan.conversation.y,
                                     width: stage, height: plan.conversation.height)
            }
            plan.conversation.x += stage
            plan.conversation.width -= stage
        }
        return plan
    }

    private static func carveTop(_ stage: Double, from plan: inout TFLayoutPlan) {
        guard stage >= leastAvatar else { return }
        plan.avatar = TFRect(x: plan.conversation.x, y: plan.conversation.y,
                             width: plan.conversation.width, height: stage)
        plan.conversation.y += stage
        plan.conversation.height -= stage
    }

    /// A reading desk in portrait: a bounded transcript and composer above a companion shelf. Memory stays
    /// visible alongside Assistant even in portrait. The shelf yields to a tall draft or an onscreen keyboard.
    private static func workspacePortrait(_ input: Input, _ room: TFWindowSize, assistant: Bool,
                                          _ height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let composer = min(height(.composer, room.width), room.height)
        let available = max(0, room.height - composer - leastConversation)
        let preferred = assistant ? 320.0 : (input.largeText ? 280.0 : 240.0)
        let shelf = min(preferred, min(room.height * 0.30, available))
        let sideHeight = shelf >= leastControls ? shelf : 0
        let gap = sideHeight > 0 ? min(1, available - sideHeight) : 0
        let main = TFWindowSize(width: room.width, height: room.height - sideHeight - gap)
        var plan = column(main, statusOnTop: true, height)
        if sideHeight > 0 {
            plan.divider = TFRect(x: 0, y: main.height, width: room.width, height: gap)
            plan.side = TFRect(x: 0, y: main.height + gap, width: room.width, height: sideHeight)
        }
        return plan
    }

    /// Compact and portrait: one column. The composer always gets its room first, since the keyboard can leave
    /// very little; the status strip goes before the conversation gets too short to read.
    private static func column(_ room: TFWindowSize, statusOnTop: Bool,
                               _ height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let composer = min(height(.composer, room.width), room.height)
        let free = room.height - composer
        let wanted = height(.status, room.width)
        let status = free - wanted >= leastConversation ? wanted : 0

        var plan = TFLayoutPlan()
        plan.conversation = TFRect(x: 0, y: statusOnTop ? status : 0, width: room.width, height: free - status)
        plan.status = TFRect(x: 0, y: statusOnTop ? 0 : free - status, width: room.width, height: status)
        plan.composer = TFRect(x: 0, y: free, width: room.width, height: composer)
        return plan
    }

    private static func landscape(_ input: Input, _ room: TFWindowSize,
                                  _ height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let share = input.largeText ? 0.42 : 0.34
        let widest = input.largeText ? 480.0 : 400.0
        let preferredRail = (min(max(room.width * share, 264), widest) / 4).rounded() * 4
        let dividerWidth = min(1, room.width)
        // Keep the portrait transcript width through rotation while leaving a usable rail in resized windows.
        let workspaceRailLimit = max(240, room.width - dividerWidth - TFLayoutMetrics.workspaceContentMaxWidth)
        let rail = min(preferredRail, (room.width * 0.45 / 4).rounded(.down) * 4,
                       input.isWorkspace ? workspaceRailLimit : room.width)
        var divider = TFRect(x: room.width - rail - dividerWidth, y: 0, width: dividerWidth, height: room.height)

        // Held like a book the fold runs top to bottom through the middle of the window: one page each side of it.
        let fold = input.window.width / 2 - input.insets.leading
        if input.posture == .halfOpen, fold - foldGap / 2 > 0, fold + foldGap / 2 < room.width {
            divider = TFRect(x: fold - foldGap / 2, y: 0, width: foldGap, height: room.height)
        }

        let composer = min(height(.composer, divider.x), room.height)
        let wantedStatus = input.isWorkspace ? height(.status, divider.x) : 0
        let status = room.height - composer - wantedStatus >= leastConversation ? wantedStatus : 0
        var plan = TFLayoutPlan()
        plan.status = TFRect(x: 0, y: 0, width: divider.x, height: status)
        plan.conversation = TFRect(x: 0, y: status, width: divider.x, height: room.height - composer - status)
        plan.composer = TFRect(x: 0, y: room.height - composer, width: divider.x, height: composer)
        plan.divider = divider
        plan.side = TFRect(x: divider.maxX, y: 0, width: room.width - divider.maxX, height: room.height)
        return plan
    }

    /// The composer sits right under the fold and the keyboard opens below it, over the controls, so nothing the
    /// user is looking at moves while typing. If the keyboard leaves too little room under the fold, the composer
    /// moves up just enough to stay in view.
    private static func tabletop(_ input: Input, _ room: TFWindowSize,
                                 _ height: (TFRegion, Double) -> Double) -> TFLayoutPlan {
        let fold = input.window.height / 2 - input.insets.top
        let stageEnd = min(max(0, fold - foldGap / 2), room.height)
        let deckTop = min(max(0, fold + foldGap / 2), room.height)
        let composer = min(height(.composer, room.width), room.height)
        let composerTop = min(deckTop, room.height - composer)

        var plan = TFLayoutPlan()
        plan.conversation = TFRect(x: 0, y: 0, width: room.width, height: min(stageEnd, composerTop))
        plan.composer = TFRect(x: 0, y: composerTop, width: room.width, height: composer)
        if composerTop >= deckTop {
            plan.divider = TFRect(x: 0, y: stageEnd, width: room.width, height: deckTop - stageEnd)
        }
        let left = room.height - plan.composer.maxY
        if left >= leastControls {
            plan.side = TFRect(x: 0, y: plan.composer.maxY, width: room.width, height: left)
        }
        return plan
    }
}

/// The rhythm of the conversation in each layout.
public struct TFLayoutMetrics: Equatable, Sendable {
    static let workspaceContentMaxWidth: Double = 720

    /// Keeps lines readable in a wide window.
    public var contentMaxWidth: Double
    public var horizontalPadding: Double
    public var bubbleSpacing: Double

    /// Room for text inside a conversation of this width. Equal values mean equal line breaks.
    public func textWidth(in width: Double) -> Double {
        min(width, contentMaxWidth) - 2 * horizontalPadding
    }

    public static func forLayout(_ kind: TFLayoutKind, workspace: Bool = false) -> TFLayoutMetrics {
        if workspace {
            return TFLayoutMetrics(contentMaxWidth: workspaceContentMaxWidth, horizontalPadding: 20, bubbleSpacing: 12)
        }
        switch kind {
        case .compact: return TFLayoutMetrics(contentMaxWidth: 560, horizontalPadding: 12, bubbleSpacing: 8)
        case .portrait, .tabletop:
            return TFLayoutMetrics(contentMaxWidth: 700, horizontalPadding: 16, bubbleSpacing: 12)
        case .landscape: return TFLayoutMetrics(contentMaxWidth: 760, horizontalPadding: 16, bubbleSpacing: 12)
        }
    }
}

/// How the avatar presents itself in the room its layout gave it.
public enum TFAvatarPresentation: String, CaseIterable, Sendable {
    /// One row: small character, state, icon button. Compact, and any layout that has become short.
    case strip
    /// Centred and open above the transcript. Portrait.
    case stage
    /// Framed, at the head of the companion space it shares with Memory. Landscape, and the portrait workspace.
    case card
    /// A tall figure standing on the fold, beside the transcript. Tabletop.
    case standing

    /// Less height than this can't stack a character, its state and a button.
    public static let leastUprightHeight: Double = 188

    public static func choose(kind: TFLayoutKind, workspace: Bool, height: Double) -> TFAvatarPresentation {
        guard kind != .compact, height >= leastUprightHeight else { return .strip }
        switch kind {
        case .compact: return .strip
        case .portrait: return workspace ? .card : .stage
        case .landscape: return .card
        case .tabletop: return .standing
        }
    }
}
