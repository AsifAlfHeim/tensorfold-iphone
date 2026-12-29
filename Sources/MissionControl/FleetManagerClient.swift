import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Service

public protocol FleetManagerService: Sendable {
    /// GET /api/fleet/status
    func status() async throws -> FleetManagerSnapshot
    /// GET /api/fleet/lanes
    func lanes() async throws -> [CodingLane]
    /// GET /api/fleet/lane-feed
    func laneFeed() async throws -> [LaneFeedEvent]
    /// POST /api/fleet/control
    func control(laneID: String, action: LaneControlAction, reason: String?) async throws -> LaneControlResult
    /// GET /api/fleet/alerts
    func alerts() async throws -> [FleetAlertItem]
    /// POST /api/fleet/alerts
    func triageAlert(key: String, action: FleetAlertAction) async throws -> FleetAlertTriageResult
    /// GET /api/fleet/settings
    func settings() async throws -> FleetManagerSettings
    /// PUT /api/fleet/settings
    func saveSettings(_ settings: FleetManagerSettings) async throws -> FleetManagerSettings
    /// GET /api/fleet/reviews
    func reviews() async throws -> [FleetReviewSession]
    /// POST /api/fleet/reviews
    func saveReview(_ review: FleetReviewSession) async throws -> FleetReviewSession
    /// DELETE /api/fleet/reviews?id=
    func deleteReview(id: String) async throws
}

public struct FleetAlertTriageResult: Codable, Sendable, Equatable {
    public let ok: Bool
    public let key: String
    public let state: FleetAlertState
    public let snoozedUntil: Date?
    public init(ok: Bool, key: String, state: FleetAlertState, snoozedUntil: Date? = nil) {
        self.ok = ok; self.key = key; self.state = state; self.snoozedUntil = snoozedUntil
    }
    private enum CodingKeys: String, CodingKey { case ok, key, state, snoozedUntil = "snoozed_until" }
}

/// Direct access to the fleet relay, for when Alena's server can't forward a command. Needs its own token: the Alena
/// API key is never sent to the relay, and a relay URL reported by the server is never trusted with this token.
public struct FleetRelayConfiguration: Sendable, Equatable {
    public static let defaultURL = "https://live-minimap-ak.fly.dev"
    public let controlURL: URL
    let token: String

    /// Accepts the relay's root, `/fleet`, or any `/fleet/v1/...` URL.
    public init(url: String = FleetRelayConfiguration.defaultURL, token: String) throws {
        let base = try MissionControlClient.normalizedBaseURL(url)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw MissionControlError.missingAPIKey }
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw MissionControlError.invalidEndpoint }
        var parts = comps.path.split(separator: "/").map(String.init)
        if let i = parts.lastIndex(of: "fleet") { parts = Array(parts[..<i]) }
        comps.path = "/" + (parts + ["fleet", "v1", "control"]).joined(separator: "/")
        guard let u = comps.url else { throw MissionControlError.invalidEndpoint }
        controlURL = u; self.token = token
    }
}

// MARK: - HTTPS client

public struct FleetManagerClient: FleetManagerService {
    private let api: MissionControlClient
    private let relay: FleetRelayConfiguration?
    private let session: URLSession
    /// Extra attempts for GETs after a network error, 408, 429 or 5xx. Writes are sent once.
    public var maxRetries = 1
    public var retryDelay: Double = 0.5

    public init(endpoint: String, apiKey: String, relay: FleetRelayConfiguration? = nil, session: URLSession = .shared) throws {
        api = try MissionControlClient(endpoint: endpoint, apiKey: apiKey, session: session)
        self.relay = relay; self.session = session
    }

    // MARK: Reads

    public func status() async throws -> FleetManagerSnapshot { try await get("/api/fleet/status") }
    public func lanes() async throws -> [CodingLane] {
        struct R: Decodable { let lanes: [CodingLane] }
        return try await get("/api/fleet/lanes", as: R.self).lanes
    }
    public func laneFeed() async throws -> [LaneFeedEvent] {
        struct R: Decodable { let events: [LaneFeedEvent] }
        return try await get("/api/fleet/lane-feed", as: R.self).events
    }
    public func alerts() async throws -> [FleetAlertItem] {
        struct R: Decodable { let alerts: [FleetAlertItem] }
        return try await get("/api/fleet/alerts", as: R.self).alerts
    }
    public func settings() async throws -> FleetManagerSettings {
        struct R: Decodable { let settings: FleetManagerSettings }
        return try await get("/api/fleet/settings", as: R.self).settings
    }
    public func reviews() async throws -> [FleetReviewSession] {
        struct R: Decodable { let reviews: [FleetReviewSession] }
        return try await get("/api/fleet/reviews", as: R.self).reviews
    }

    // MARK: Writes

    public func triageAlert(key: String, action: FleetAlertAction) async throws -> FleetAlertTriageResult {
        try await write("/api/fleet/alerts", "POST", ["key": key, "action": action.rawValue])
    }

    public func saveSettings(_ settings: FleetManagerSettings) async throws -> FleetManagerSettings {
        struct R: Decodable { let ok: Bool; let settings: FleetManagerSettings }
        var body = try Self.object(settings)
        body["relay_token_set"] = nil // reported by the server, never set from here
        let r = try await write("/api/fleet/settings", "PUT", body, as: R.self)
        guard r.ok else { throw MissionControlError.transport("The server did not save the settings.") }
        return r.settings
    }

    public func saveReview(_ review: FleetReviewSession) async throws -> FleetReviewSession {
        struct R: Decodable { let ok: Bool; let review: FleetReviewSession }
        var body = try Self.object(review)
        body["updated_at"] = nil
        let r = try await write("/api/fleet/reviews", "POST", body, as: R.self)
        guard r.ok else { throw MissionControlError.transport("The server did not save the review.") }
        // Labels and diff mode are not part of the server contract, so keep what was just sent.
        let s = r.review
        return FleetReviewSession(id: s.id, title: s.title, notes: s.notes, status: s.status, imageALabel: review.imageALabel,
                                  imageBLabel: review.imageBLabel, strokes: review.strokes, diffMode: review.diffMode, updatedAt: s.updatedAt)
    }

    public func deleteReview(id: String) async throws {
        struct R: Decodable { let ok: Bool }
        let req = api.request(path: "/api/fleet/reviews", method: "DELETE", query: [URLQueryItem(name: "id", value: id)])
        guard try Self.decode(R.self, await checked(req)).ok else { throw MissionControlError.transport("The server did not delete the review.") }
    }

    // MARK: Lane control

    public func control(laneID: String, action: LaneControlAction, reason: String? = nil) async throws -> LaneControlResult {
        var body: [String: Any] = ["lane_id": laneID, "action": action.rawValue]
        if let reason, !reason.isEmpty { body["reason"] = reason }
        var req = api.request(path: "/api/fleet/control", method: "POST")
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        do {
            let (code, data) = try await send(req)
            if let r = try? MissionControlCoding.decoder().decode(LaneControlResult.self, from: data) {
                if let relay, Self.mayUseRelay(after: r, action: action) { return try await direct(relay, laneID, action) }
                return (200..<300).contains(code) || !r.ok ? r : try Self.fail(code)
            }
            guard (200..<300).contains(code) else { return try Self.fail(code) }
            return try Self.decode(LaneControlResult.self, data)
        } catch let e as MissionControlError {
            guard let relay, Self.mayUseRelay(after: e, action: action) else { throw e }
            return try await direct(relay, laneID, action)
        }
    }

    /// The server answered but could not deliver. Any other refusal (controls off, relay said no) is final.
    static func mayUseRelay(after result: LaneControlResult, action: LaneControlAction) -> Bool {
        guard !result.forwardedToRelay else { return false }
        if result.ok || result.status == "unconfigured" { return true }
        return result.status == "unreachable" && action != .restart
    }

    /// 404/405/501: the server has no control route, so nothing was sent. After a timeout or 5xx it may already have
    /// forwarded the command; pausing or resuming twice is harmless, restarting twice is not.
    static func mayUseRelay(after error: MissionControlError, action: LaneControlAction) -> Bool {
        switch error {
        case .http(404), .http(405), .http(501): return true
        case .transport: return action != .restart
        case .http(let c) where c == 408 || c >= 500: return action != .restart
        default: return false
        }
    }

    private func direct(_ relay: FleetRelayConfiguration, _ laneID: String, _ action: LaneControlAction) async throws -> LaneControlResult {
        struct Ack: Decodable { let accepted: Bool?; let ok: Bool?; let dryRun: Bool?; let status: String?; let message: String?; let error: String? }
        var req = URLRequest(url: relay.controlURL, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(relay.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "action": action.rawValue, "laneId": laneID, "requestId": UUID().uuidString.lowercased(), "ts": MissionControlCoding.iso(Date()),
        ], options: [.sortedKeys])
        let ack = try Self.decode(Ack.self, await checked(req))
        // An answer that doesn't say yes is not treated as success.
        let ok = ack.accepted ?? ack.ok ?? false
        if ok, ack.dryRun == true {
            return LaneControlResult(ok: true, laneID: laneID, action: action, forwardedToRelay: true, status: "dry_run",
                                     message: "The relay accepted this as a dry run; the lane was not changed.")
        }
        return LaneControlResult(ok: ok, laneID: laneID, action: action, forwardedToRelay: true, status: ack.status ?? (ok ? "accepted" : "rejected"),
                                 message: ack.message ?? ack.error ?? (ok ? "\(action.title) sent through the relay." : "The relay refused the command."))
    }

    // MARK: Transport

    private func get<T: Decodable>(_ path: String, as t: T.Type = T.self) async throws -> T {
        let req = api.request(path: path)
        var attempt = 0
        while true {
            do { return try Self.decode(T.self, await checked(req)) }
            catch let e as MissionControlError {
                guard attempt < maxRetries, Self.isTransient(e) else { throw e }
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(retryDelay * Double(attempt) * 1_000_000_000))
            }
        }
    }

    private func write<T: Decodable>(_ path: String, _ method: String, _ body: [String: Any], as t: T.Type = T.self) async throws -> T {
        var req = api.request(path: path, method: method)
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (code, data) = try await send(req)
        // A 400 explains itself (`invalid alert_prefs...`), which is more use than the status code.
        if code == 400, let why = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] { throw MissionControlError.transport(why) }
        guard (200..<300).contains(code) else { return try Self.fail(code) }
        return try Self.decode(T.self, data)
    }

    private func checked(_ req: URLRequest) async throws -> Data {
        let (code, data) = try await send(req)
        guard (200..<300).contains(code) else { return try Self.fail(code) }
        return data
    }

    private func send(_ req: URLRequest) async throws -> (Int, Data) {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch where isCancellationError(error) { throw CancellationError() }
        catch { throw MissionControlError.transport((error as NSError).localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw MissionControlError.transport("No HTTP response.") }
        return (http.statusCode, data)
    }

    private static func fail<T>(_ code: Int) throws -> T {
        throw code == 401 || code == 403 ? MissionControlError.unauthorized : MissionControlError.http(code)
    }
    private static func isTransient(_ e: MissionControlError) -> Bool {
        switch e {
        case .transport: return true
        case .http(let c): return MissionControlClient.isTransient(status: c)
        default: return false
        }
    }
    private static func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T { try MissionControlClient.decode(t, data) }
    private static func object<T: Encodable>(_ v: T) throws -> [String: Any] {
        let any = try JSONSerialization.jsonObject(with: MissionControlCoding.encoder().encode(v))
        guard let o = any as? [String: Any] else { throw MissionControlError.decoding("Expected an object") }
        return o
    }
}
