import Foundation

// MARK: - Coding

public enum MissionControlCoding {
    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f
    }
    public static func iso(_ date: Date) -> String { formatter(fractional: false).string(from: date) }

    /// Accepts ISO-8601 with or without fractional seconds (Postgres/Neon emits both), or epoch seconds/millis.
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) {
                return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n)
            }
            let s = try c.decode(String.self)
            if let d = formatter(fractional: true).date(from: s) ?? formatter(fractional: false).date(from: s) { return d }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unrecognised date: \(s)")
        }
        return d
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer(); try c.encode(iso(date))
        }
        return e
    }
}

// MARK: - Service

public enum MissionControlError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case insecureEndpoint
    case missingAPIKey
    case unauthorized
    case http(Int)
    case decoding(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "The Mission Control URL is not valid."
        case .insecureEndpoint: return "Mission Control needs an https:// URL."
        case .missingAPIKey: return "Add your API key in Settings."
        case .unauthorized: return "The server rejected the API key (401/403)."
        case .http(let c): return "The server answered HTTP \(c)."
        case .decoding(let m): return "Could not read the server's answer: \(m)"
        case .transport(let m): return m
        }
    }
}

public protocol MissionControlService: Sendable {
    func heartbeats() async throws -> [MachineHeartbeat]
    func market() async throws -> [MarketIndicators]
    func positions() async throws -> [PositionMonitor]
    func shadow() async throws -> [ShadowStrategy]
    func catalysts() async throws -> [NewsHeadline]
    func packets() async throws -> [EventPacket]
    func sendTestAlert() async throws -> AlertTestResult
}

public extension MissionControlService {
    /// Fetches every endpoint concurrently. Throws the first failure so the caller keeps its previous data.
    func snapshot(now: Date = Date()) async throws -> MissionControlSnapshot {
        async let h = heartbeats(), m = market(), p = positions(), s = shadow(), c = catalysts(), k = packets()
        return try await MissionControlSnapshot(heartbeats: h, indicators: m, positions: p, shadow: s,
                                                headlines: c, packets: k, fetchedAt: now)
    }
}

/// Public-HTTPS client for Alena's Vercel/Neon API. No Tailscale, no VPN: plain `https://` with an API key.
public struct MissionControlClient: MissionControlService {
    public let baseURL: URL
    private let apiKey: String
    private let session: URLSession

    /// Validates the endpoint (https only) and the key up front.
    public init(endpoint: String, apiKey: String, session: URLSession = .shared) throws {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else {
            throw MissionControlError.invalidEndpoint
        }
        guard scheme == "https" else { throw MissionControlError.insecureEndpoint }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw MissionControlError.missingAPIKey }
        self.baseURL = url; self.apiKey = key; self.session = session
    }

    public func request(path: String, method: String = "GET") -> URLRequest {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let base = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.path = base + path
        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if method != "GET" { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch is CancellationError { throw CancellationError() }
        catch { throw MissionControlError.transport((error as NSError).localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw MissionControlError.transport("No HTTP response.") }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw MissionControlError.unauthorized
        default: throw MissionControlError.http(http.statusCode)
        }
    }

    /// Endpoints may return a bare array or `{ "<key>": [...] }`; both are accepted.
    private func list<T: Decodable>(_ path: String, key: String, as: T.Type) async throws -> [T] {
        let data = try await send(request(path: path))
        return try Self.decodeList(data, key: key)
    }

    static func decodeList<T: Decodable>(_ data: Data, key: String) throws -> [T] {
        let dec = MissionControlCoding.decoder()
        do {
            if let arr = try? dec.decode([T].self, from: data) { return arr }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let inner = obj[key] else {
                throw MissionControlError.decoding("expected an array or an object with \"\(key)\"")
            }
            return try dec.decode([T].self, from: JSONSerialization.data(withJSONObject: inner))
        } catch let e as MissionControlError {
            throw e
        } catch {
            throw MissionControlError.decoding(String(String(describing: error).prefix(160)))
        }
    }

    public func heartbeats() async throws -> [MachineHeartbeat] { try await list("/api/heartbeat", key: "machines", as: MachineHeartbeat.self) }
    public func market() async throws -> [MarketIndicators] { try await list("/api/market", key: "indicators", as: MarketIndicators.self) }
    public func positions() async throws -> [PositionMonitor] { try await list("/api/positions", key: "positions", as: PositionMonitor.self) }
    public func shadow() async throws -> [ShadowStrategy] { try await list("/api/shadow", key: "strategies", as: ShadowStrategy.self) }
    public func catalysts() async throws -> [NewsHeadline] { try await list("/api/catalysts", key: "headlines", as: NewsHeadline.self) }
    public func packets() async throws -> [EventPacket] { try await list("/api/packets", key: "packets", as: EventPacket.self) }

    /// POSTs `/api/alerts/test`: the server pushes a real webhook alert to the configured channel.
    public func sendTestAlert() async throws -> AlertTestResult {
        var req = request(path: "/api/alerts/test", method: "POST")
        req.httpBody = Data("{\"source\":\"alena-ios\"}".utf8)
        let data = try await send(req)
        if let r = try? MissionControlCoding.decoder().decode(AlertTestResult.self, from: data) { return r }
        // A 2xx with an unrecognised body still means the server accepted the request.
        return AlertTestResult(delivered: true, message: "Server accepted the test alert.", sentAt: Date())
    }
}
