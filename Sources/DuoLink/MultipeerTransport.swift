import Foundation
@preconcurrency import MultipeerConnectivity

/// One encrypted local session. Discovery and invitations are explicitly started by the pairing card.
@MainActor
final class MultipeerTransport: NSObject, Transport {
    static let serviceType = "tfduo"

    var onEvent: ((DuoLinkTransportEvent) -> Void)?
    private let identity: MCPeerID
    private var peers: [MCPeerID: DuoLinkPeer] = [:]
    private var session: MCSession?
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var invitedPeer: MCPeerID?
    private var invitations: [MCPeerID: (Bool, MCSession?) -> Void] = [:]

    enum Failure: Error { case notConnected }

    init(deviceName: String) {
        var name = ""
        for character in deviceName.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard name.utf8.count + String(character).utf8.count <= 63 else { break }
            name.append(character)
        }
        identity = MCPeerID(displayName: name.isEmpty ? "TF Duo" : name)
        super.init()
    }

    func start(role: DuoLinkRole) {
        guard session == nil else { return }
        let session = MCSession(peer: identity, securityIdentity: nil, encryptionPreference: .required)
        self.session = session
        session.delegate = self
        switch role {
        case .thinker:
            let browser = MCNearbyServiceBrowser(peer: identity, serviceType: Self.serviceType)
            self.browser = browser
            browser.delegate = self
            browser.startBrowsingForPeers()
        case .speaker:
            let advertiser = MCNearbyServiceAdvertiser(peer: identity, discoveryInfo: nil, serviceType: Self.serviceType)
            self.advertiser = advertiser
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
        }
    }

    func invite(_ peer: DuoLinkPeer) {
        guard let browser, let session, let id = id(for: peer), invitedPeer == nil else {
            onEvent?(.disconnected(peer))
            return
        }
        invitedPeer = id
        browser.invitePeer(id, to: session, withContext: nil, timeout: 20)
    }

    func respond(to peer: DuoLinkPeer, accept: Bool) {
        guard let id = id(for: peer), let reply = invitations.removeValue(forKey: id) else { return }
        guard accept, let session, invitedPeer == nil else {
            reply(false, nil)
            return
        }
        invitedPeer = id
        reply(true, session)
    }

    func send(_ data: Data, to peer: DuoLinkPeer) throws {
        guard let session, let invitedPeer, peers[invitedPeer] == peer,
              session.connectedPeers.contains(invitedPeer) else { throw Failure.notConnected }
        try session.send(data, toPeers: [invitedPeer], with: .reliable)
    }

    func stop() {
        browser?.stopBrowsingForPeers()
        browser = nil
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        for reply in invitations.values { reply(false, nil) }
        invitations.removeAll()
        invitedPeer = nil
        let old = session
        session = nil
        old?.disconnect()
    }

    private func peer(for id: MCPeerID) -> DuoLinkPeer {
        if let peer = peers[id] { return peer }
        let peer = DuoLinkPeer(name: id.displayName)
        peers[id] = peer
        return peer
    }

    private func id(for peer: DuoLinkPeer) -> MCPeerID? {
        peers.first { $0.value == peer }?.key
    }

    private func discoveryFailed(_ error: Error) {
        onEvent?(.failed("Local discovery couldn’t start. Check Local Network access in Settings. \(error.localizedDescription)"))
    }
}

extension MultipeerTransport: MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate, MCSessionDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard self.browser === browser else { return }
            self.onEvent?(.found(self.peer(for: peerID)))
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            guard self.browser === browser, let peer = self.peers[peerID] else { return }
            self.onEvent?(.lost(peer))
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            guard self.browser === browser else { return }
            self.discoveryFailed(error)
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard self.advertiser === advertiser, self.invitedPeer == nil, self.invitations.isEmpty else {
                invitationHandler(false, nil)
                return
            }
            self.invitations[peerID] = invitationHandler
            self.onEvent?(.invitation(self.peer(for: peerID)))
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async {
            guard self.advertiser === advertiser else { return }
            self.discoveryFailed(error)
        }
    }

    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            guard self.session === session, self.invitedPeer == peerID, let peer = self.peers[peerID] else { return }
            switch state {
            case .connected: self.onEvent?(.connected(peer))
            case .notConnected:
                self.invitedPeer = nil
                self.onEvent?(.disconnected(peer))
            case .connecting: break
            @unknown default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            guard self.session === session, self.invitedPeer == peerID, let peer = self.peers[peerID] else { return }
            self.onEvent?(.received(data, peer))
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String,
                             fromPeer peerID: MCPeerID) {
        stream.close()
    }

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {
        progress.cancel()
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
