import Foundation

// Pure Swift on purpose: no AVFoundation or UIKit, so `swift test` covers it on any machine.

/// What the avatar's voice is doing, and which utterance it is doing it with.
///
/// A notice exists only as the outcome of a failed read. Every other transition, including `stop`, drops it, so it
/// can't outlive the reply it was about or cover "Thinking with you" on the next one.
public struct TFSpeechStatus: Equatable, Sendable {
    private enum Phase: Equatable, Sendable {
        case idle
        case pending(ObjectIdentifier)
        case speaking(ObjectIdentifier)
        case failed(String)
    }

    private var phase = Phase.idle

    public init() {}

    public var isSpeaking: Bool {
        if case .speaking = phase { return true }
        return false
    }

    public var isPending: Bool {
        if case .pending = phase { return true }
        return false
    }

    public var notice: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    /// The utterance being prepared or spoken.
    public var current: ObjectIdentifier? {
        switch phase {
        case .pending(let id), .speaking(let id): return id
        case .idle, .failed: return nil
        }
    }

    public mutating func queued(_ id: ObjectIdentifier) {
        phase = .pending(id)
    }

    /// False for a late callback from an utterance that was stopped or replaced.
    @discardableResult
    public mutating func started(_ id: ObjectIdentifier) -> Bool {
        guard current == id else { return false }
        phase = .speaking(id)
        return true
    }

    public mutating func stop() {
        phase = .idle
    }

    public mutating func fail(_ message: String) {
        phase = .failed(message)
    }
}

/// One activation of the shared audio session.
///
/// Deactivating right after `stopSpeaking` can fail because audio is still winding down. The lease stays held until
/// a deactivation succeeds, so the caller knows to try again instead of leaving other apps ducked.
public struct TFAudioSessionLease: Equatable, Sendable {
    public enum Release: Equatable, Sendable {
        /// Nothing left to give back.
        case done
        /// Still held: try again in a moment.
        case retry
    }

    public private(set) var isHeld = false

    public init() {}

    /// Held only if `activate` succeeds. A failed attempt leaves an earlier, unreleased activation held.
    public mutating func acquire(_ activate: () throws -> Void) rethrows {
        try activate()
        isHeld = true
    }

    /// - Parameter stillOurs: false once somebody else has configured the session, such as voice chat. It is theirs
    ///   to deactivate then, and doing it from here would cut them off.
    public mutating func release(stillOurs: Bool, deactivate: () throws -> Void) -> Release {
        guard isHeld else { return .done }
        guard stillOurs else {
            isHeld = false
            return .done
        }
        do {
            try deactivate()
        } catch {
            return .retry
        }
        isHeld = false
        return .done
    }
}
