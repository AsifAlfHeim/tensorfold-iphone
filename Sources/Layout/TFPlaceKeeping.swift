import Foundation

// MARK: - Scroll

/// A spot inside one message.
///
/// A message id alone is not a place: a reply is often several screens long. The spot is kept as a share of the
/// message, because a new width changes every height, together with the length of the text at that moment, because
/// a reply that is still streaming grows at the end and the same share would slide down with it.
public struct TFScrollAnchor: Equatable, Sendable {
    public var messageID: UUID
    /// 0 is the top of the message, 1 its bottom.
    public var fraction: Double
    public var length: Int

    public init(messageID: UUID, fraction: Double, length: Int) {
        self.messageID = messageID
        self.fraction = fraction
        self.length = length
    }

    /// The same spot now that the text is `current` long.
    public func fraction(forLength current: Int) -> Double {
        guard current > length, length > 0 else { return fraction }
        return fraction * Double(length) / Double(current)
    }
}

/// Where the reader is in the conversation.
public enum TFScrollPlace: Equatable, Sendable {
    case start
    case message(TFScrollAnchor)
    /// At the newest text, and staying there as more arrives.
    case end
}

/// What the conversation looks like at one moment, in the scroll view's own coordinates (0 is its top edge).
public struct TFScrollSample: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var id: UUID
        public var top: Double
        public var height: Double
        public var length: Int

        public init(id: UUID, top: Double, height: Double, length: Int) {
            self.id = id
            self.top = top
            self.height = height
            self.length = length
        }
    }

    /// Everything that decides where lines break. When it changes, every message changes height.
    public struct Flow: Equatable, Sendable {
        public var width: Double
        public var textSize: Int

        public init(width: Double, textSize: Int) {
            self.width = width
            self.textSize = textSize
        }
    }

    public struct Content: Equatable, Sendable {
        public var top: Double
        public var bottom: Double
        public var viewportHeight: Double
        public var flow: Flow

        public init(top: Double, bottom: Double, viewportHeight: Double, flow: Flow) {
            self.top = top
            self.bottom = bottom
            self.viewportHeight = viewportHeight
            self.flow = flow
        }
    }

    /// The message across the top edge of the viewport.
    public var row: Row?
    public var content: Content?

    public init(row: Row? = nil, content: Content? = nil) {
        // A message that ended above the top edge is not what the reader is looking at. Without this the first
        // message of the conversation would always win, and every fold would jump to the beginning.
        if let row, row.top + row.height > 0.5 { self.row = row }
        self.content = content
    }

    /// Joins what the single messages report. The topmost one still on screen wins.
    public mutating func merge(_ other: TFScrollSample) {
        if let new = other.row, new.top < (row?.top ?? .infinity) { row = new }
        if let new = other.content { content = new }
    }
}

/// Keeps the reader's place while the conversation is laid out again.
///
/// Feed it every sample. It records the place while the reader scrolls, and when the text reflows it holds the old
/// place and asks for it back. Only the reader's own scrolling moves the place: text growing below, the keyboard,
/// and the scrolling this type asks for do not. So fold, unfold, fold ends exactly where it began, however often it
/// is repeated.
public struct TFScrollKeeper: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// New text or the keyboard pushed the end out of view: scroll to it.
        case follow
        /// The text reflowed: call `nextRestoreStep` until it says `done`.
        case restore
    }

    public enum RestoreStep: Equatable, Sendable {
        case scroll(TFScrollPlace)
        /// The place is right for now. Look again in a moment, text settles over a few layout passes.
        case look
        case done
    }

    /// Scrolling down to within this distance of the end counts as going back to it.
    public static let endSlack: Double = 24
    /// How often a restore looks at the result before it ends.
    public static let restorePasses = 4

    public private(set) var place: TFScrollPlace
    private var last: TFScrollSample.Content?
    private var lastRow: TFScrollSample.Row?
    private var passesLeft = 0

    public init(startsAtTop: Bool = false) {
        place = startsAtTop ? .start : .end
    }

    public var isFollowing: Bool { place == .end }

    /// The spot to mark in the conversation, for scrolling back to it. nil at either end.
    public var anchor: TFScrollAnchor? {
        if case .message(let anchor) = place { return anchor }
        return nil
    }

    public var isRestoring: Bool { passesLeft > 0 }

    /// A replacement viewport has its own scroll offset, even when its geometry matches the previous one.
    public mutating func update(_ sample: TFScrollSample, replacingViewport: Bool = false) -> Action {
        guard let now = sample.content else { return .none }
        let before = last ?? now
        last = now
        lastRow = sample.row

        if replacingViewport {
            passesLeft = isAtPlace ? 0 : Self.restorePasses
            return isRestoring ? .restore : .none
        }
        if isRestoring {
            // A new height is picked up by the remaining passes, without extending the restore while resizing
            // continues. New line breaks move every message and may arrive after the last pass that scrolls, as when
            // the hinge settles into tabletop, so they start the restore over.
            if before.flow != now.flow { passesLeft = Self.restorePasses }
            return .none
        }
        if before.flow != now.flow || before.viewportHeight != now.viewportHeight {
            // What is at the top now is an accident of the new line breaks, not a place anybody chose.
            // A taller iPad window can clamp a reading offset near the end, even at identical text width.
            // Restore on height changes too, so shrinking it again returns to the original place.
            passesLeft = Self.restorePasses
            return .restore
        }

        // Above zero: the content moves down the screen, the reader goes back to older messages.
        let moved = now.top - before.top
        if abs(moved) > 0.5 {
            record(now, sample.row, backwards: moved > 0)
        }
        return isFollowing && moved <= 0.5 && !isAtEnd(now, slack: 1) ? .follow : .none
    }

    private mutating func record(_ now: TFScrollSample.Content, _ row: TFScrollSample.Row?, backwards: Bool) {
        if backwards {
            // Any step back lets go of the end, or a slow drag could never leave it while a reply streams in.
            // With the end still in view it is only the list bouncing off its edge.
            if isFollowing, isAtEnd(now, slack: 1) { return }
            place = spot(now, row)
        } else if isAtEnd(now, slack: Self.endSlack) {
            place = .end
        } else if !isFollowing {
            place = spot(now, row)
        }
    }

    public mutating func nextRestoreStep() -> RestoreStep {
        guard passesLeft > 0 else { return .done }
        passesLeft -= 1
        // The last pass never scrolls. Its movement would arrive after the restore and look like the reader's.
        guard passesLeft > 0 else { return .done }
        return isAtPlace ? .look : .scroll(place)
    }

    /// The reader asked for the newest text, by sending a message.
    public mutating func follow() {
        place = .end
    }

    /// The conversation was cleared: nothing recorded about it means anything any more.
    public mutating func reset(startsAtTop: Bool = false) {
        self = TFScrollKeeper(startsAtTop: startsAtTop)
    }

    private func isAtEnd(_ content: TFScrollSample.Content, slack: Double) -> Bool {
        content.bottom <= content.viewportHeight + slack
    }

    private func spot(_ content: TFScrollSample.Content, _ row: TFScrollSample.Row?) -> TFScrollPlace {
        guard content.top < -0.5, let row else { return .start }
        let fraction = row.height > 0 ? min(max(0, -row.top / row.height), 1) : 0
        return .message(TFScrollAnchor(messageID: row.id, fraction: fraction, length: row.length))
    }

    private var isAtPlace: Bool {
        guard let last else { return true }
        switch place {
        case .start: return last.top >= -1
        case .end: return isAtEnd(last, slack: 1)
        case .message(let anchor):
            guard let lastRow, lastRow.id == anchor.messageID else { return false }
            let distance = lastRow.top + anchor.fraction(forLength: lastRow.length) * lastRow.height
            // Too low with nothing left to scroll: the rest of the conversation is too short to bring it higher.
            return abs(distance) <= 1.5 || (distance > 0 && isAtEnd(last, slack: 1))
        }
    }
}

// MARK: - Composer

/// What the composer shows, with typed and heard words kept apart.
///
/// The microphone shows its live words in the composer. They used to replace whatever was typed there, and the end of
/// listening then cleared both. Typed text now comes back once the spoken question is gone.
public struct TFComposerDraft: Equatable, Sendable {
    public private(set) var typed = ""
    /// nil while the microphone is off.
    private var heard: String?

    public init() {}

    public var text: String {
        if let heard, !heard.isEmpty { return heard }
        return typed
    }

    public mutating func edit(_ text: String) {
        if let heard, !heard.isEmpty { self.heard = text } else { typed = text }
    }

    public mutating func listeningBegan() {
        heard = ""
    }

    public mutating func hear(_ words: String) {
        guard heard != nil else { return }
        heard = words
    }

    public mutating func listeningEnded() {
        heard = nil
    }

    /// Words that were heard but not sent, because a call or another app cut in. They stay in the composer.
    public mutating func keepUnsent(_ words: String) {
        typed = typed.isEmpty ? words : typed + " " + words
    }

    public mutating func clear() {
        typed = ""
    }
}

// MARK: - Status

/// Short forms of the chat's status line for places that only have one row.
public enum TFStatusText {
    /// "prefill 23 tok 31.2 tok/s · decode 120 tok 11.0 tok/s · ctx 143 · peak 4.3 GB" becomes
    /// "11.0 tok/s · ctx 143". Any other line keeps its first part.
    public static func short(_ status: String) -> String {
        let parts = status.components(separatedBy: " · ")
        guard let decode = parts.first(where: { $0.hasPrefix("decode ") }) else { return parts.first ?? "" }
        let words = decode.split(separator: " ")
        guard words.count >= 2 else { return decode }
        let speed = words.suffix(2).joined(separator: " ")
        guard let context = parts.first(where: { $0.hasPrefix("ctx ") }) else { return speed }
        return speed + " · " + context
    }
}
