import Foundation

enum DuoLinkRole: String, Codable {
    case thinker, speaker

    var counterpart: Self { self == .thinker ? .speaker : .thinker }
}

enum DuoLinkViseme: String, Codable {
    case rest, ai, e, o, u, fv, mbp, lth

    init(word: String) {
        switch word.lowercased().first(where: \.isLetter) {
        case "a", "i", "y": self = .ai
        case "e": self = .e
        case "o": self = .o
        case "u", "w": self = .u
        case "f", "v": self = .fv
        case "m", "b", "p": self = .mbp
        case "l", "t", "d": self = .lth
        default: self = .ai
        }
    }
}

struct DuoLinkEnvelope: Codable, Equatable {
    static let version = 1
    static let maxPacketBytes = 16_384
    static let maxChunkBytes = 2_048
    static let maxReplyBytes = 65_536

    enum Kind: String, Codable {
        case hello, bye, turn, state, verdict
        case tokenChunk = "token-chunk"
        case visemeCue = "viseme-cue"
    }

    enum State: String, Codable {
        case finished, cancelled, failed, played, ping, pong
    }

    enum Bye: String, Codable {
        case paused, disconnected
    }

    enum WireError: Error, Equatable {
        case unsupportedVersion(Int), packetTooLarge, invalidPayload, unexpectedSession, sequenceGap
    }

    let protocolVersion: Int
    let sessionId: UUID
    let seq: UInt64
    let kind: Kind
    var role: DuoLinkRole?
    var turnId: UUID?
    var text: String?
    var viseme: DuoLinkViseme?
    var state: State?
    var nonce: UUID?
    var bye: Bye?

    init(sessionId: UUID, seq: UInt64, kind: Kind, protocolVersion: Int = Self.version) {
        self.protocolVersion = protocolVersion
        self.sessionId = sessionId
        self.seq = seq
        self.kind = kind
    }

    func encode() throws -> Data {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxPacketBytes else { throw WireError.packetTooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        struct Header: Decodable { let protocolVersion: Int }
        guard data.count <= maxPacketBytes else { throw WireError.packetTooLarge }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).protocolVersion
        guard version == Self.version else { throw WireError.unsupportedVersion(version) }
        let envelope = try decoder.decode(Self.self, from: data)
        try envelope.validate()
        return envelope
    }

    private func validate() throws {
        guard protocolVersion == Self.version else { throw WireError.unsupportedVersion(protocolVersion) }
        if let text, text.isEmpty || text.utf8.count > Self.maxChunkBytes { throw WireError.invalidPayload }
        let valid: Bool
        switch kind {
        case .hello: valid = seq == 0 && role != nil
        case .bye: valid = bye != nil
        case .turn, .verdict: valid = turnId != nil
        case .tokenChunk: valid = turnId != nil && text != nil
        case .visemeCue: valid = turnId != nil && viseme != nil
        case .state:
            switch state {
            case .ping?, .pong?: valid = nonce != nil
            case .finished?, .cancelled?, .failed?, .played?: valid = turnId != nil
            case nil: valid = false
            }
        }
        guard valid else { throw WireError.invalidPayload }
    }

    /// Split on scalar boundaries so even a large composite grapheme can cross packets without losing bytes.
    static func chunks(_ text: String) -> [String] {
        guard text.utf8.count > maxChunkBytes else { return text.isEmpty ? [] : [text] }
        var chunks: [String] = []
        var scalars = String.UnicodeScalarView()
        var bytes = 0
        for scalar in text.unicodeScalars {
            let size = String(scalar).utf8.count
            if bytes + size > maxChunkBytes {
                chunks.append(String(scalars))
                scalars = String.UnicodeScalarView()
                bytes = 0
            }
            scalars.append(scalar)
            bytes += size
        }
        chunks.append(String(scalars))
        return chunks
    }
}

/// A reliable connection should arrive in order. Buffer a small number of future packets in case callbacks are
/// interleaved, drop retransmissions, and fail a gap beyond the window instead of growing an unbounded queue.
struct DuoLinkInbox {
    private(set) var next: UInt64 = 0
    private var pending: [UInt64: DuoLinkEnvelope] = [:]

    mutating func accept(_ envelope: DuoLinkEnvelope, session: UUID) throws -> [DuoLinkEnvelope] {
        guard envelope.sessionId == session else { throw DuoLinkEnvelope.WireError.unexpectedSession }
        guard envelope.seq >= next, pending[envelope.seq] == nil else { return [] }
        guard envelope.seq - next <= 32, envelope.seq != UInt64.max else { throw DuoLinkEnvelope.WireError.sequenceGap }
        pending[envelope.seq] = envelope
        var ready: [DuoLinkEnvelope] = []
        while let item = pending.removeValue(forKey: next) {
            ready.append(item)
            next += 1
        }
        return ready
    }
}

enum DuoLinkSpeechPolicy {
    enum Reason: Equatable {
        case muted, lowPower, thermal, background, unavailable, formatted
    }

    static func reason(muted: Bool, lowPower: Bool, hot: Bool, foreground: Bool,
                       voiceAvailable: Bool = true, formatted: Bool = false) -> Reason? {
        if !foreground { return .background }
        if hot { return .thermal }
        if lowPower { return .lowPower }
        if muted { return .muted }
        if !voiceAvailable { return .unavailable }
        if formatted { return .formatted }
        return nil
    }
}
