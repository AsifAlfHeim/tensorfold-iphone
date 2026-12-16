import Combine
import Foundation

/// Owns consent, discovery and the Mode A wire state. No view, audio or engine lifetime depends on this object's UI.
@MainActor
final class DuoLinkSession: ObservableObject {
    enum Status: Equatable {
        case idle, searching, found, connecting(DuoLinkPeer), connected(DuoLinkPeer), paused(DuoLinkPeer), error(String)

        var peer: DuoLinkPeer? {
            switch self {
            case .connecting(let peer), .connected(let peer), .paused(let peer): return peer
            default: return nil
            }
        }
    }

    enum SpeakerEvent {
        case start, piece(String), viseme(DuoLinkViseme), finish, cancel
    }

    let role: DuoLinkRole
    @Published private(set) var status: Status = .idle
    @Published private(set) var peers: [DuoLinkPeer] = []
    @Published private(set) var selection: DuoLinkPeer?
    @Published private(set) var invitation: DuoLinkPeer?
    @Published private(set) var latencyMilliseconds: Int?
    @Published private(set) var testingLink = false
    @Published private(set) var pingTimedOut = false
    @Published private(set) var usedLocalVoice = false
    var onSpeakerEvent: ((SpeakerEvent) -> Void)?
    var onFallback: ((String, Bool) -> Void)?
    var onThinkerBackground: (() -> Void)?
    var onConnected: (() -> Void)?

    private let transport: any Transport
    private var foreground = true
    private var wantsLink = false
    /// An accepted transport identity for this process. Display names never confer trust.
    private var approved: DuoLinkPeer?
    private var attempt: DuoLinkPeer?
    private var ready: DuoLinkPeer?
    private var sessionId: UUID?
    private var nextSeq: UInt64 = 0
    private var inbox = DuoLinkInbox()
    private var retry: Task<Void, Never>?
    private var handshakeTimeout: Task<Void, Never>?
    private var pingTimeout: Task<Void, Never>?
    private var ping: (nonce: UUID, sent: ContinuousClock.Instant)?
    private struct Outbound {
        let id = UUID()
        var text = ""
        var complete = false
        var local = false
    }
    private var outbound: Outbound?
    private var inbound: (id: UUID, bytes: Int, complete: Bool)?

    init(role: DuoLinkRole, transport: any Transport) {
        self.role = role
        self.transport = transport
        transport.onEvent = { [weak self] in self?.handle($0) }
    }

    var isPaired: Bool { ready != nil }

    func search() {
        guard foreground, !wantsLink else { return }
        wantsLink = true
        discover()
    }

    func select(_ peer: DuoLinkPeer) {
        guard role == .thinker, attempt == nil, ready == nil, peers.contains(peer) else { return }
        selection = peer
    }

    func accept() {
        guard foreground, wantsLink, attempt == nil, ready == nil else { return }
        switch role {
        case .thinker:
            guard let selection, peers.contains(selection) else { return }
            invite(selection)
        case .speaker:
            guard let invitation else { return }
            acceptInvitation(invitation)
        }
    }

    func decline() {
        guard let invitation else { return }
        self.invitation = nil
        status = .searching
        transport.respond(to: invitation, accept: false)
    }

    func disconnect() {
        if let ready { _ = try? emit(.bye, to: ready) { $0.bye = .disconnected } }
        wantsLink = false
        approved = nil
        resetConnection(status: .idle)
        fallBack()
    }

    func setForeground(_ foreground: Bool) {
        guard foreground != self.foreground else { return }
        self.foreground = foreground
        if foreground {
            if wantsLink { discover() }
        } else {
            if role == .thinker, outbound != nil {
                onThinkerBackground?()
                outbound = nil
            }
            if let ready { _ = try? emit(.bye, to: ready) { $0.bye = .paused } }
            resetConnection(status: approved.map(Status.paused) ?? (wantsLink ? .searching : .idle))
        }
    }

    func beginTurn() -> Bool {
        guard role == .thinker, let ready else { return false }
        usedLocalVoice = false
        let turn = Outbound()
        outbound = turn
        guard send(.turn, to: ready, { $0.turnId = turn.id }) else {
            outbound = nil
            return false
        }
        return true
    }

    func stream(_ text: String) {
        guard var turn = outbound, !turn.complete, !text.isEmpty else { return }
        guard turn.text.utf8.count + text.utf8.count <= DuoLinkEnvelope.maxReplyBytes else {
            finishTurn(.failed)
            return
        }
        turn.text += text
        outbound = turn
        if turn.local {
            onFallback?(text, false)
        } else if let ready {
            for chunk in DuoLinkEnvelope.chunks(text) {
                // A synchronous send failure falls back using all text, including this chunk.
                guard send(.tokenChunk, to: ready, { $0.turnId = turn.id; $0.text = chunk }) else { break }
            }
        }
    }

    func finishTurn(_ state: DuoLinkEnvelope.State) {
        guard state == .finished || state == .cancelled || state == .failed,
              var turn = outbound, !turn.complete else { return }
        turn.complete = true
        outbound = turn
        if turn.local {
            onFallback?("", true)
            outbound = nil
        } else if let ready {
            _ = send(.state, to: ready) { $0.turnId = turn.id; $0.state = state }
        }
    }

    func speakerFinished() {
        guard role == .speaker, let turn = inbound, turn.complete, let ready else { return }
        inbound = nil
        _ = send(.state, to: ready) { $0.turnId = turn.id; $0.state = .played }
    }

    func testLink() {
        guard let ready, ping == nil else { return }
        let nonce = UUID()
        ping = (nonce, ContinuousClock.now)
        latencyMilliseconds = nil
        testingLink = true
        pingTimedOut = false
        guard send(.state, to: ready, { $0.state = .ping; $0.nonce = nonce }), ping != nil else { return }
        pingTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.ping?.nonce == nonce else { return }
            self.ping = nil
            self.testingLink = false
            self.pingTimedOut = true
        }
    }

    private func discover() {
        guard foreground, wantsLink, ready == nil, attempt == nil else { return }
        status = approved.map(Status.paused) ?? .searching
        transport.start(role: role)
    }

    private func invite(_ peer: DuoLinkPeer) {
        attempt = peer
        sessionId = UUID()
        status = .connecting(peer)
        armHandshakeTimeout(peer)
        transport.invite(peer)
    }

    private func acceptInvitation(_ peer: DuoLinkPeer) {
        invitation = nil
        attempt = peer
        status = .connecting(peer)
        armHandshakeTimeout(peer)
        transport.respond(to: peer, accept: true)
    }

    private func armHandshakeTimeout(_ peer: DuoLinkPeer) {
        handshakeTimeout?.cancel()
        handshakeTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(22))
            guard !Task.isCancelled, let self, self.attempt == peer, self.ready == nil else { return }
            self.connectionLost(peer)
        }
    }

    private func handle(_ event: DuoLinkTransportEvent) {
        guard foreground, wantsLink else { return }
        switch event {
        case .found(let peer):
            guard role == .thinker, ready == nil, attempt == nil else { return }
            if let approved {
                if approved == peer { invite(peer) }
            } else {
                if !peers.contains(peer) { peers.append(peer) }
                status = .found
            }
        case .lost(let peer):
            peers.removeAll { $0 == peer }
            if selection == peer, attempt == nil, ready == nil { selection = nil }
            if status == .found, peers.isEmpty, invitation == nil { status = .searching }
        case .invitation(let peer):
            guard role == .speaker, ready == nil, attempt == nil, invitation == nil,
                  approved == nil || approved == peer else {
                transport.respond(to: peer, accept: false)
                return
            }
            if approved == peer {
                acceptInvitation(peer)
            } else {
                invitation = peer
                status = .found
                // The advertiser can receive another invitation after this one expires.
                handshakeTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    guard !Task.isCancelled, self?.invitation == peer else { return }
                    self?.decline()
                }
            }
        case .connected(let peer):
            guard attempt == peer, role == .thinker else { return }
            _ = send(.hello, to: peer) { $0.role = .thinker }
        case .disconnected(let peer):
            if peer == invitation {
                invitation = nil
                status = .searching
            } else if peer == attempt || peer == ready {
                connectionLost(peer)
            }
        case let .received(data, peer):
            guard peer == attempt || peer == ready else { return }
            receive(data, from: peer)
        case .failed(let why):
            fail(why)
        }
    }

    private func receive(_ data: Data, from peer: DuoLinkPeer) {
        do {
            let envelope = try DuoLinkEnvelope.decode(data)
            if ready == nil {
                guard envelope.kind == .hello, envelope.seq == 0, envelope.role == role.counterpart else {
                    throw DuoLinkEnvelope.WireError.invalidPayload
                }
                if role == .speaker { sessionId = envelope.sessionId }
            }
            guard let sessionId else { throw DuoLinkEnvelope.WireError.unexpectedSession }
            for item in try inbox.accept(envelope, session: sessionId) {
                guard self.sessionId == sessionId else { break }
                try process(item, from: peer)
            }
        } catch DuoLinkEnvelope.WireError.unsupportedVersion {
            fail("This device uses a different link version. Update TF Duo on both devices.")
        } catch {
            fail("The link received invalid data. Pair the devices again.")
        }
    }

    private func process(_ item: DuoLinkEnvelope, from peer: DuoLinkPeer) throws {
        switch item.kind {
        case .hello:
            guard ready == nil else { throw DuoLinkEnvelope.WireError.invalidPayload }
            ready = peer
            approved = peer
            attempt = nil
            handshakeTimeout?.cancel()
            if role == .speaker, !send(.hello, to: peer, { $0.role = .speaker }) { return }
            guard ready == peer else { return }
            status = .connected(peer)
            onConnected?()
        case .bye:
            if item.bye == .paused {
                connectionLost(peer)
            } else {
                wantsLink = false
                approved = nil
                resetConnection(status: .idle)
                fallBack()
            }
        case .turn:
            guard role == .speaker, inbound?.complete != false, let id = item.turnId else {
                throw DuoLinkEnvelope.WireError.invalidPayload
            }
            inbound = (id, 0, false)
            onSpeakerEvent?(.start)
        case .tokenChunk:
            guard role == .speaker, var turn = inbound, item.turnId == turn.id, !turn.complete,
                  let text = item.text else { throw DuoLinkEnvelope.WireError.invalidPayload }
            turn.bytes += text.utf8.count
            guard turn.bytes <= DuoLinkEnvelope.maxReplyBytes else { throw DuoLinkEnvelope.WireError.invalidPayload }
            inbound = turn
            onSpeakerEvent?(.piece(text))
        case .visemeCue:
            guard role == .speaker, let turn = inbound, item.turnId == turn.id,
                  let viseme = item.viseme else { return }
            onSpeakerEvent?(.viseme(viseme))
        case .state:
            try processState(item, from: peer)
        case .verdict:
            // Reserved for reply-level draft/verify. Mode A never applies a verdict to captions or playback.
            return
        }
    }

    private func processState(_ item: DuoLinkEnvelope, from peer: DuoLinkPeer) throws {
        switch item.state {
        case .ping:
            _ = send(.state, to: peer) { $0.state = .pong; $0.nonce = item.nonce }
        case .pong:
            guard let pending = ping, pending.nonce == item.nonce else { return }
            let duration = pending.sent.duration(to: .now).components
            latencyMilliseconds = Int(duration.seconds) * 1_000 + Int(duration.attoseconds / 1_000_000_000_000_000)
            ping = nil
            pingTimeout?.cancel()
            testingLink = false
        case .played:
            guard role == .thinker, let turn = outbound, turn.complete, item.turnId == turn.id else { return }
            outbound = nil
        case .finished, .cancelled, .failed:
            guard role == .speaker, var turn = inbound, !turn.complete, item.turnId == turn.id else {
                throw DuoLinkEnvelope.WireError.invalidPayload
            }
            turn.complete = true
            inbound = turn
            onSpeakerEvent?(item.state == .finished ? .finish : .cancel)
        case nil:
            throw DuoLinkEnvelope.WireError.invalidPayload
        }
    }

    private func emit(_ kind: DuoLinkEnvelope.Kind, to peer: DuoLinkPeer,
                      _ payload: (inout DuoLinkEnvelope) -> Void) throws {
        guard let sessionId else { throw DuoLinkEnvelope.WireError.unexpectedSession }
        var item = DuoLinkEnvelope(sessionId: sessionId, seq: nextSeq, kind: kind)
        payload(&item)
        let data = try item.encode()
        nextSeq += 1
        try transport.send(data, to: peer)
    }

    @discardableResult
    private func send(_ kind: DuoLinkEnvelope.Kind, to peer: DuoLinkPeer,
                      _ payload: (inout DuoLinkEnvelope) -> Void) -> Bool {
        do {
            try emit(kind, to: peer, payload)
            return true
        } catch {
            connectionLost(peer)
            return false
        }
    }

    private func connectionLost(_ peer: DuoLinkPeer) {
        let reconnect = approved == peer
        if !reconnect { wantsLink = false }
        resetConnection(status: reconnect ? .paused(peer) : .error("Couldn’t connect to \(peer.name). Try again nearby."))
        fallBack()
        guard reconnect, foreground, wantsLink else { return }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.discover()
        }
    }

    private func fail(_ why: String) {
        wantsLink = false
        approved = nil
        resetConnection(status: .error(why))
        fallBack()
    }

    private func resetConnection(status: Status) {
        retry?.cancel()
        handshakeTimeout?.cancel()
        pingTimeout?.cancel()
        attempt = nil
        ready = nil
        sessionId = nil
        nextSeq = 0
        inbox = DuoLinkInbox()
        ping = nil
        testingLink = false
        pingTimedOut = false
        latencyMilliseconds = nil
        invitation = nil
        selection = nil
        peers = []
        self.status = status
        if inbound != nil {
            inbound = nil
            onSpeakerEvent?(.cancel)
        }
        transport.stop()
    }

    private func fallBack() {
        guard foreground, var turn = outbound, !turn.local else { return }
        turn.local = true
        outbound = turn.complete ? nil : turn
        usedLocalVoice = true
        onFallback?(turn.text, turn.complete)
    }
}
