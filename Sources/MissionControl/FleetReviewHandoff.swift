import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(Network) && os(iOS)
import CryptoKit
import Network
#endif

// MARK: - Deep links

/// `alena://fleet`, `alena://fleet/<section>`, `alena://fleet/lanes?id=...`, `alena://fleet/review?id=...`, `alena://fleet/desk`.
public enum FleetDeepLink: Equatable, Sendable {
    case section(FleetSection)
    case lane(id: String)
    case review(id: String)
    case desk

    public init?(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme?.lowercased() == "alena",
              c.host?.lowercased() == "fleet" else { return nil }
        let parts = c.path.split(separator: "/").map(String.init)
        guard parts.count <= 2 else { return nil }
        let id = c.queryItems?.first { $0.name == "id" }?.value ?? (parts.count == 2 ? parts[1] : nil)
        if let id, !Self.isValidID(id) { return nil }
        guard let first = parts.first else { self = .section(.overview); return }
        let name = first.lowercased().filter { $0 != "-" && $0 != "_" }
        switch (name, id) {
        case ("lane", let id?), ("lanes", let id?): self = .lane(id: id)
        case ("review", let id?), ("reviews", let id?): self = .review(id: id)
        case ("reviews", nil): self = .section(.review)
        case ("desk", nil): self = .desk
        default:
            guard parts.count == 1, let s = FleetSection.allCases.first(where: { $0.rawValue.lowercased() == name }) else { return nil }
            self = .section(s)
        }
    }

    public var url: URL? {
        var c = URLComponents()
        c.scheme = "alena"; c.host = "fleet"
        switch self {
        case .section(let s): c.path = "/" + s.rawValue
        case .lane(let id): c.path = "/lanes"; c.queryItems = [URLQueryItem(name: "id", value: id)]
        case .review(let id): c.path = "/review"; c.queryItems = [URLQueryItem(name: "id", value: id)]
        case .desk: c.path = "/desk"
        }
        return c.url
    }

    /// Links and files come from outside the app, so IDs are bounded and free of control characters.
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 200 && !id.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

// MARK: - Handoff

/// A one-time Bonjour offer. The name is public on the local network; the key travels only inside the encrypted
/// Handoff activity, so being on the same Wi-Fi is not enough to read a review.
public struct ReviewPeerOffer: Sendable, Equatable {
    public static let serviceType = "_pf-review._tcp"
    public let id: String
    public let key: Data
    public init() {
        id = UUID().uuidString
        var rng = SystemRandomNumberGenerator()
        key = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
    }
    public init?(id: String?, key: Data?) {
        guard let id, UUID(uuidString: id) != nil, let key, key.count == 32 else { return nil }
        self.id = id; self.key = key
    }
}

/// What a Handoff activity carries: the review's identity, plus the packet itself when small or a Bonjour offer when not.
public struct ReviewHandoffPayload: Sendable, Equatable {
    public let reviewID: String
    public let title: String
    public let packet: Data?
    public let offer: ReviewPeerOffer?

    /// Handoff is meant for a few kilobytes; anything larger goes over Bonjour.
    public static let maxInlineBytes = 3000

    public init(session: FleetReviewSession, packet: Data, offer: ReviewPeerOffer? = nil) {
        reviewID = session.id; title = session.title
        self.packet = packet.count <= Self.maxInlineBytes ? packet : nil
        self.offer = self.packet == nil ? offer : nil
    }
    public init?(userInfo: [AnyHashable: Any]?) {
        guard let u = userInfo, let id = u["review_id"] as? String, FleetDeepLink.isValidID(id) else { return nil }
        reviewID = id; title = u["title"] as? String ?? ""
        packet = u["packet"] as? Data
        offer = ReviewPeerOffer(id: u["offer_id"] as? String, key: u["offer_key"] as? Data)
    }
    public var userInfo: [String: Any] {
        var u: [String: Any] = ["review_id": reviewID, "title": title]
        if let packet { u["packet"] = packet }
        if let offer { u["offer_id"] = offer.id; u["offer_key"] = offer.key }
        return u
    }
}

public enum ReviewTransferState: Equatable, Sendable {
    case idle, advertising, connecting, sent, received, failed(String)
    public var label: String {
        switch self {
        case .idle: return "Ready"
        case .advertising: return "Waiting for your other device"
        case .connecting: return "Connecting"
        case .sent: return "Sent"
        case .received: return "Received"
        case .failed(let m): return m
        }
    }
}

public enum ReviewHandoffError: Error, Equatable, LocalizedError {
    case nothingToReceive, unavailable, timedOut, connectionClosed
    public var errorDescription: String? {
        switch self {
        case .nothingToReceive: return "This Handoff has no review to open."
        case .unavailable: return "Nearby transfer isn't available on this device."
        case .timedOut: return "The other device didn't respond."
        case .connectionClosed: return "The transfer was interrupted."
        }
    }
}

/// Length-prefixed frames for the TCP stream: four big-endian bytes, then the sealed packet.
enum ReviewFrame {
    /// AES-GCM adds a 12-byte nonce and a 16-byte tag.
    static let overhead = 28
    static func header(for count: Int) -> Data {
        let n = UInt32(count)
        return Data([UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)])
    }
    /// nil when the length is impossible, so a hostile peer can't make the app buffer without limit.
    static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let n = header.reduce(0) { $0 << 8 | Int($1) }
        return (overhead + 1...FleetReviewCodec.maxBytes + overhead).contains(n) ? n : nil
    }
}

/// Moves a review between your devices: Handoff announces it, Bonjour carries it when it is too large for Handoff, and
/// `.pfreview` files cover everything else.
@MainActor
public final class ReviewHandoffManager: ObservableObject {
    public nonisolated static let activityType = "com.asifalfheim.tensorfold.fleet.review"

    @Published public private(set) var state: ReviewTransferState = .idle
    /// Names of the reviews being offered nearby. Opening one still needs the key from Handoff.
    @Published public private(set) var nearbyOfferIDs: [String] = []

    /// Identifies the current share or receive; callbacks from an older one are ignored.
    private var transferID = 0
    #if canImport(ObjectiveC)
    private var activity: NSUserActivity?
    #endif
    #if canImport(Network) && os(iOS)
    private var listener: NWListener?
    private var browser: NWBrowser?
    #endif

    public init() {}

    // MARK: Files

    /// Writes a `.pfreview` file for the share sheet.
    public func exportFile(_ session: FleetReviewSession, imageA: Data? = nil, imageB: Data? = nil,
                           directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let data = try FleetReviewCodec.encode(session, imageA: imageA, imageB: imageB)
        let name = String(session.title.map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(60))
        let url = directory.appendingPathComponent(name.isEmpty ? "review" : name).appendingPathExtension(FleetReviewCodec.fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: Share

    /// Offers the review to your other devices until `stop()`, or until a nearby device has taken it.
    public func share(_ session: FleetReviewSession, imageA: Data? = nil, imageB: Data? = nil) throws {
        stop()
        let packet = try FleetReviewCodec.encode(session, imageA: imageA, imageB: imageB)
        var offer: ReviewPeerOffer?
        #if canImport(Network) && os(iOS)
        if packet.count > ReviewHandoffPayload.maxInlineBytes {
            let o = ReviewPeerOffer()
            try advertise(packet, offer: o)
            offer = o
        }
        #endif
        let payload = ReviewHandoffPayload(session: session, packet: packet, offer: offer)
        guard payload.packet != nil || payload.offer != nil else { throw ReviewHandoffError.unavailable }
        #if canImport(ObjectiveC)
        let a = NSUserActivity(activityType: Self.activityType)
        a.title = session.title
        a.userInfo = payload.userInfo
        a.requiredUserInfoKeys = Set(payload.userInfo.keys)
        a.isEligibleForHandoff = true
        a.isEligibleForSearch = false
        a.becomeCurrent()
        activity = a
        #endif
        state = .advertising
    }

    public func stop() {
        transferID += 1
        #if canImport(ObjectiveC)
        activity?.invalidate(); activity = nil
        #endif
        #if canImport(Network) && os(iOS)
        listener?.cancel(); listener = nil
        #endif
        state = .idle
    }

    // MARK: Receive

    #if canImport(ObjectiveC)
    /// Call from `onContinueUserActivity(ReviewHandoffManager.activityType)`. Returns `.pfreview` data for `importReview`.
    public func receive(_ activity: NSUserActivity) async throws -> Data {
        guard activity.activityType == Self.activityType, let p = ReviewHandoffPayload(userInfo: activity.userInfo) else {
            throw ReviewHandoffError.nothingToReceive
        }
        return try await receive(p)
    }
    #endif

    public func receive(_ payload: ReviewHandoffPayload) async throws -> Data {
        stop()
        let id = transferID
        do {
            let data: Data
            if let packet = payload.packet { data = packet }
            else if let offer = payload.offer {
                #if canImport(Network) && os(iOS)
                state = .connecting
                data = try await ReviewPeerLink.fetch(offer: offer)
                #else
                _ = offer
                throw ReviewHandoffError.unavailable
                #endif
            } else { throw ReviewHandoffError.nothingToReceive }
            // The activity names the review, so a packet for a different one is refused.
            guard try FleetReviewCodec.decode(data).id == payload.reviewID else { throw FleetReviewCodecError.invalidContent }
            if id == transferID { state = .received }
            return data
        } catch {
            if id == transferID { state = .failed((error as? LocalizedError)?.errorDescription ?? "The transfer failed.") }
            throw error
        }
    }

    // MARK: Bonjour

    #if canImport(Network) && os(iOS)
    private func advertise(_ packet: Data, offer: ReviewPeerOffer) throws {
        let sealed = try ReviewPeerLink.seal(packet, offer: offer)
        let l = try NWListener(using: ReviewPeerLink.parameters())
        let id = transferID
        l.service = NWListener.Service(name: offer.id, type: ReviewPeerOffer.serviceType)
        l.stateUpdateHandler = { [weak self] s in
            guard case .failed(let error) = s else { return }
            let message = error.localizedDescription
            Task { @MainActor in self?.finish(id, .failed(message)) }
        }
        l.newConnectionHandler = { [weak self] connection in
            Task {
                // A peer that drops out leaves the offer open for a retry.
                guard (try? await ReviewPeerLink.send(sealed, over: connection)) != nil else { return }
                await self?.finish(id, .sent)
            }
        }
        l.start(queue: ReviewPeerLink.queue)
        listener = l
    }

    private func finish(_ id: Int, _ result: ReviewTransferState) {
        guard id == transferID else { return }
        stop()
        state = result
    }

    /// Lists reviews being offered nearby while the Review screen is open.
    public func startBrowsing() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: ReviewPeerOffer.serviceType, domain: nil), using: ReviewPeerLink.parameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { r -> String? in
                if case .service(let name, _, _, _) = r.endpoint { return name }
                return nil
            }.sorted()
            Task { @MainActor in
                guard let self, self.browser != nil else { return }
                self.nearbyOfferIDs = names
            }
        }
        b.start(queue: ReviewPeerLink.queue)
        browser = b
    }
    public func stopBrowsing() { browser?.cancel(); browser = nil; nearbyOfferIDs = [] }
    #else
    public func startBrowsing() {}
    public func stopBrowsing() {}
    #endif
}

#if canImport(Network) && os(iOS)
/// One-shot transfer: the listener sends a single sealed frame, and the receiver confirms it with one byte.
enum ReviewPeerLink {
    static let queue = DispatchQueue(label: "com.asifalfheim.tensorfold.fleet.review")
    static let timeout: UInt64 = 30_000_000_000
    private static let ack = Data([1])

    static func parameters() -> NWParameters {
        let p = NWParameters.tcp
        p.includePeerToPeer = true
        return p
    }

    static func seal(_ packet: Data, offer: ReviewPeerOffer) throws -> Data {
        let box = try AES.GCM.seal(packet, using: SymmetricKey(data: offer.key), authenticating: Data(offer.id.utf8))
        guard let combined = box.combined else { throw FleetReviewCodecError.invalidContent }
        return combined
    }

    static func send(_ sealed: Data, over connection: NWConnection) async throws {
        try await withDeadline(connection) {
            try await write(ReviewFrame.header(for: sealed.count) + sealed, to: connection)
            guard try await read(1, from: connection) == ack else { throw ReviewHandoffError.connectionClosed }
        }
    }

    static func fetch(offer: ReviewPeerOffer) async throws -> Data {
        let endpoint = NWEndpoint.service(name: offer.id, type: ReviewPeerOffer.serviceType, domain: "local.", interface: nil)
        let connection = NWConnection(to: endpoint, using: parameters())
        return try await withDeadline(connection) {
            guard let length = ReviewFrame.length(try await read(4, from: connection)) else { throw FleetReviewCodecError.invalidContent }
            let sealed = try await read(length, from: connection)
            // Only a device holding the Handoff key could have produced this, so opening it also authenticates the sender.
            let packet = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: SymmetricKey(data: offer.key),
                                          authenticating: Data(offer.id.utf8))
            try await write(ack, to: connection)
            return packet
        }
    }

    /// Cancelling the connection fails any pending read or write, which is what ends a stalled transfer.
    private static func withDeadline<T: Sendable>(_ connection: NWConnection, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        connection.start(queue: queue)
        defer { connection.cancel() }
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await work() }
                group.addTask {
                    try await Task.sleep(nanoseconds: timeout)
                    connection.cancel()
                    throw ReviewHandoffError.timedOut
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw ReviewHandoffError.connectionClosed }
                return result
            }
        } onCancel: { connection.cancel() }
    }

    private static func write(_ data: Data, to connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            })
        }
    }

    private static func read(_ count: Int, from connection: NWConnection) async throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            let want = min(64 * 1024, count - bytes.count)
            let chunk = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data?, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: want) { data, _, _, error in
                    if let error { c.resume(throwing: error) } else { c.resume(returning: data) }
                }
            }
            guard let chunk, !chunk.isEmpty else { throw ReviewHandoffError.connectionClosed }
            bytes.append(chunk)
        }
        return bytes
    }
}
#endif
