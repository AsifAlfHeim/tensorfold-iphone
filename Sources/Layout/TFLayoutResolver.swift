import Foundation

// Pure Swift on purpose: no UIKit, SwiftUI or CoreGraphics, so `swift test` covers it on any machine.

/// The four TensorFold window layouts.
///
/// The layout comes from the live window, never from the device model: the same iPhone Duo moves between all four
/// as it is folded, opened, turned and stood on a table. The hinge only adds the one thing a window size cannot
/// show, that the phone is half open.
public enum TFLayoutKind: String, CaseIterable, Sendable {
    /// A small window. On the Duo: folded, on the outer display (466 x 678 pt).
    case compact
    /// A tall window. On the Duo: open and upright (669 x 951 pt). Also an ordinary iPhone held upright.
    case portrait
    /// A wide window: conversation on the left, a rail with model, voice and actions on the right. On the Duo: open
    /// and sideways, or half open as a book with the fold between the two (951 x 669 pt).
    case landscape
    /// Half open with the fold running left to right (on the Duo: a 669 x 951 pt window), standing on a table:
    /// conversation on the upright half, controls on the flat half.
    case tabletop
}

/// A size in points.
public struct TFWindowSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// The whole window: what the safe area leaves, plus the safe area. SwiftUI takes the keyboard out of the content
    /// size and adds it to the bottom inset, so this sum does not move when the keyboard opens. Choosing a layout
    /// from the content size alone would turn the folded Duo to landscape on the first tap in the composer.
    public init(content: TFWindowSize, insets: TFInsets) {
        self.init(width: content.width + insets.leading + insets.trailing,
                  height: content.height + insets.top + insets.bottom)
    }

    public var minSide: Double { min(width, height) }
    public var maxSide: Double { max(width, height) }
    public var isUsable: Bool { width > 0 && height > 0 && width.isFinite && height.isFinite }
}

/// Safe-area insets in points. `bottom` includes the keyboard while it is up.
public struct TFInsets: Equatable, Sendable {
    public var top: Double
    public var leading: Double
    public var bottom: Double
    public var trailing: Double

    public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    public static let zero = TFInsets()
}

/// How far the phone is open. No value at all means there is no hinge, or nothing is known about it.
public enum TFHingePosture: String, CaseIterable, Sendable {
    case closed, halfOpen, open

    var accessibilityCode: String {
        switch self {
        case .closed: return "1@0"
        case .halfOpen: return "2@1"
        case .open: return "3@3"
        }
    }
}

/// The thresholds that decide a layout, in one place for the code, the tests and the design note.
public enum TFLayoutRules {
    /// A window whose long side is shorter than this is compact: the Duo's outer display (678), an iPhone SE (667).
    /// An ordinary iPhone is at least 812 long and the Duo's inner display is 951, so both stay clear of it.
    public static let compactLongSide: Double = 740
    /// A column narrower than this is compact however tall it is: the narrowest iPad Split View pane (320).
    public static let compactWidth: Double = 344
    /// A closed phone shows a phone-sized window. Anything larger is still the inner display, or another screen.
    public static let closedShortSide: Double = 600
    /// How far past a size threshold the window has to go before the layout follows.
    public static let sizeSlack: Double = 24
    /// How far past square the window has to go before portrait and landscape swap.
    public static let squareSlack: Double = 0.06
}

/// Chooses one of the four layouts.
///
/// 1. a small window, or a phone-sized one on a closed phone: compact;
/// 2. taller than wide and half open: tabletop;
/// 3. otherwise the shape of the window: portrait or landscape.
///
/// The Duo's inner display is two cover-sized halves, so its fold crosses the long side of the window. A wide
/// half-open window (951 x 669) therefore has a vertical fold and uses the landscape arrangement as a book, one column
/// on each side of it. A tall one (669 x 951) has a horizontal fold and is tabletop.
public enum TFLayoutResolver {
    /// - Parameter previous: the layout on screen. It makes a window that hovers around a threshold, as one being
    ///   dragged or folded does, keep its layout instead of flickering. nil gives the plain thresholds.
    public static func resolve(window: TFWindowSize, posture: TFHingePosture? = nil,
                               previous: TFLayoutKind? = nil) -> TFLayoutKind {
        guard window.isUsable else { return previous ?? .portrait }
        if posture == .closed, window.minSide < TFLayoutRules.closedShortSide { return .compact }
        if isSmall(window, previous) { return .compact }
        let halfOpen = posture == .halfOpen
        if isWide(window, previous) { return .landscape }
        return halfOpen ? .tabletop : .portrait
    }

    private static func isSmall(_ window: TFWindowSize, _ previous: TFLayoutKind?) -> Bool {
        let slack: Double
        switch previous {
        case nil: slack = 0
        case .compact?: slack = TFLayoutRules.sizeSlack
        default: slack = -TFLayoutRules.sizeSlack
        }
        return window.maxSide < TFLayoutRules.compactLongSide + slack
            || window.width <= TFLayoutRules.compactWidth + slack
    }

    /// Tabletop is the tall half-open layout, so it holds on like portrait does.
    private static func isWide(_ window: TFWindowSize, _ previous: TFLayoutKind?) -> Bool {
        let bias: Double
        switch previous {
        case .landscape?: bias = 1 - TFLayoutRules.squareSlack
        case .portrait?, .tabletop?: bias = 1 + TFLayoutRules.squareSlack
        default: bias = 1
        }
        return window.width > window.height * bias
    }
}

/// Remembers the layout on screen while the window changes.
public struct TFLayoutTracker: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        public var kind: TFLayoutKind
        /// The window the layout was chosen for, with whatever the keyboard covers still counted in.
        public var window: TFWindowSize

        public init(kind: TFLayoutKind, window: TFWindowSize) {
            self.kind = kind
            self.window = window
        }
    }

    public private(set) var current: Choice?

    public init() {}

    /// The layout for this window. Changes nothing, so a view body can call it; `settle` stores the answer.
    ///
    /// Set `windowIsAuthoritative` when the caller supplies the whole live window (including the keyboard).
    /// It must follow height-only window resizing even while typing. Callers with content-only geometry retain
    /// the keyboard fallback: a window that only got shorter while typing keeps its previous height.
    public func choose(window: TFWindowSize, posture: TFHingePosture?, isTyping: Bool,
                       windowIsAuthoritative: Bool = false) -> Choice {
        var window = window
        if !windowIsAuthoritative, isTyping, let current, abs(current.window.width - window.width) < 1,
           window.height < current.window.height {
            window = current.window
        }
        let kind = TFLayoutResolver.resolve(window: window, posture: posture, previous: current?.kind)
        return Choice(kind: kind, window: window)
    }

    public mutating func settle(_ choice: Choice) {
        current = choice
    }
}

/// Turns hinge readings into the posture the layout uses.
///
/// Opening the phone passes through half open on the way to flat, and tabletop must not flash by each time. So half
/// open only counts once it has lasted; closed and open count at once.
public struct TFPostureSettler: Equatable, Sendable {
    public static let holdSeconds: Double = 0.6

    /// What the layout should use.
    public private(set) var posture: TFHingePosture?
    private var halfOpenSince: Double?

    public init() {}

    /// Takes a reading. Returns how long to wait before calling `settle`, or nil when there is nothing to wait for.
    public mutating func read(_ reading: TFHingePosture?, at now: Double) -> Double? {
        guard reading == .halfOpen else {
            halfOpenSince = nil
            posture = reading
            return nil
        }
        guard posture != .halfOpen else { return nil }
        // Readings keep coming while the hinge moves. The first one starts the clock and the rest leave it alone:
        // a phone resting on a table still trembles, and restarting here would never let it settle.
        let since = halfOpenSince ?? now
        halfOpenSince = since
        return max(0, since + Self.holdSeconds - now)
    }

    public mutating func settle(at now: Double) {
        guard let since = halfOpenSince, now - since >= Self.holdSeconds - 0.01 else { return }
        halfOpenSince = nil
        posture = .halfOpen
    }
}
