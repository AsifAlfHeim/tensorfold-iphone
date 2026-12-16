import Foundation

struct DuoLinkPeer: Identifiable, Hashable {
    let id: UUID
    let name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

enum DuoLinkTransportEvent {
    case found(DuoLinkPeer)
    case lost(DuoLinkPeer)
    case invitation(DuoLinkPeer)
    case connected(DuoLinkPeer)
    case disconnected(DuoLinkPeer)
    case received(Data, DuoLinkPeer)
    case failed(String)
}

@MainActor
protocol Transport: AnyObject {
    var onEvent: ((DuoLinkTransportEvent) -> Void)? { get set }
    func start(role: DuoLinkRole)
    func invite(_ peer: DuoLinkPeer)
    func respond(to peer: DuoLinkPeer, accept: Bool)
    func send(_ data: Data, to peer: DuoLinkPeer) throws
    func stop()
}

/// Two in-process endpoints with the same discovery, invitation and connection events as the local transport.
@MainActor
final class LoopbackTransport: Transport {
    enum Failure: Error { case notConnected }
    let identity: DuoLinkPeer
    var onEvent: ((DuoLinkTransportEvent) -> Void)?

    private weak var other: LoopbackTransport?
    private var role: DuoLinkRole?
    private var connected = false
    private var invited = false

    init(name: String) { identity = DuoLinkPeer(name: name) }

    static func pair(thinker: String = "Demo Duo", speaker: String = "Demo iPad") -> (LoopbackTransport, LoopbackTransport) {
        let a = LoopbackTransport(name: thinker)
        let b = LoopbackTransport(name: speaker)
        a.other = b
        b.other = a
        return (a, b)
    }

    func start(role: DuoLinkRole) {
        self.role = role
        guard let other else { return }
        if role == .thinker, other.role == .speaker {
            onEvent?(.found(other.identity))
        } else if role == .speaker, other.role == .thinker {
            other.onEvent?(.found(identity))
        }
    }

    func invite(_ peer: DuoLinkPeer) {
        guard role == .thinker, let other, other.role == .speaker, other.identity == peer else {
            onEvent?(.disconnected(peer))
            return
        }
        invited = true
        other.onEvent?(.invitation(identity))
    }

    func respond(to peer: DuoLinkPeer, accept: Bool) {
        guard role == .speaker, let other, other.identity == peer, other.invited else { return }
        other.invited = false
        guard accept else {
            other.onEvent?(.disconnected(identity))
            return
        }
        connected = true
        other.connected = true
        // The accepting side is listening before the inviting side sends hello.
        onEvent?(.connected(peer))
        if connected { other.onEvent?(.connected(identity)) }
    }

    func send(_ data: Data, to peer: DuoLinkPeer) throws {
        guard connected, let other, other.connected, other.identity == peer else { throw Failure.notConnected }
        other.onEvent?(.received(data, identity))
    }

    func stop() {
        let previousRole = role
        role = nil
        let wasLinked = connected || invited
        connected = false
        invited = false
        guard let other else { return }
        if wasLinked || other.invited {
            other.connected = false
            other.invited = false
            other.onEvent?(.disconnected(identity))
        } else if previousRole == .speaker, other.role == .thinker {
            other.onEvent?(.lost(identity))
        }
    }
}
