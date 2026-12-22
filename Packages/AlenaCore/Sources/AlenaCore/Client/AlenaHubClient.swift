import Foundation

public struct AlenaClusterSnapshot: Codable, Sendable, Hashable {
  public var nodes: [AlenaComputeNode]
  public var engines: [AlenaCloudEngine]
  public var sessions: [AlenaSession]
  public var messagesBySession: [String: [AlenaMessageNode]]
  public var presets: [AlenaPreset]
  public var blueprints: [AlenaSessionBlueprint]
  public var memories: [AlenaMemoryFact]
  public var styleProfile: CommunicationStyleProfile
  public var suggestions: [ProactiveSuggestion]
  public var ledgers: [String: AlenaSessionLedger]
  public init(
    nodes: [AlenaComputeNode], engines: [AlenaCloudEngine], sessions: [AlenaSession],
    messagesBySession: [String: [AlenaMessageNode]], presets: [AlenaPreset],
    blueprints: [AlenaSessionBlueprint], memories: [AlenaMemoryFact],
    styleProfile: CommunicationStyleProfile, suggestions: [ProactiveSuggestion],
    ledgers: [String: AlenaSessionLedger]
  ) {
    self.nodes = nodes
    self.engines = engines
    self.sessions = sessions
    self.messagesBySession = messagesBySession
    self.presets = presets
    self.blueprints = blueprints
    self.memories = memories
    self.styleProfile = styleProfile
    self.suggestions = suggestions
    self.ledgers = ledgers
  }
}

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
public enum AlenaHubError: Error, Sendable, Codable, Equatable {
  case http(Int)
  case invalidEvent, unsupportedRequest
}
public typealias AlenaEventStream = AsyncThrowingStream<AlenaStreamEvent, Error>
public protocol AlenaHubTransport: Sendable {
  func request(_ method: String, path: String, body: Data?) async throws -> Data
  func stream(lastEventId: String?) -> AlenaEventStream
}
extension AlenaHubTransport {
  public func fetchSnapshot() async throws -> AlenaClusterSnapshot {
    try await get("state")
  }
  public func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
    let decoder = hubDecoder()

    return try decoder.decode(type, from: await request("GET", path: path, body: nil))
  }
  @discardableResult public func send<T: Encodable>(_ method: String, path: String, body: T)
    async throws -> Data
  {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try await request(method, path: path, body: encoder.encode(body))
  }
}
public struct MockAlenaHubTransport: AlenaHubTransport {
  public let snapshot: AlenaClusterSnapshot
  public let events: [AlenaStreamEvent]
  public init(
    snapshot: AlenaClusterSnapshot = AlenaDemoCluster.makeDefaultSnapshot(),
    events: [AlenaStreamEvent] = []
  ) {
    self.snapshot = snapshot
    self.events = events
  }
  public func request(_ method: String, path: String, body: Data?) async throws -> Data {
    guard method == "GET", path == "state" else { throw AlenaHubError.unsupportedRequest }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(snapshot)
  }
  public func stream(lastEventId: String? = nil) -> AlenaEventStream {
    AlenaEventStream { sink in
      let start = events.firstIndex { $0.id == lastEventId }.map { $0 + 1 } ?? 0
      for event in events.dropFirst(start) { sink.yield(event) }
      sink.finish()
    }
  }
}
public struct LiveAlenaHubClient: AlenaHubTransport {
  public let baseURL: URL
  private let session: URLSession
  private let tokenProvider: @Sendable () -> String?
  public init(
    baseURL: URL, session: URLSession = .shared, token: String? = nil,
    tokenProvider: (@Sendable () -> String?)? = nil
  ) {
    self.tokenProvider = tokenProvider ?? { token }
    self.baseURL = baseURL
    self.session = session
  }
  private func endpoint(_ path: String) -> URLRequest {
    var request = URLRequest(
      url: baseURL.appendingPathComponent("api/v1").appendingPathComponent(path))
    if let token = tokenProvider(), !token.isEmpty {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    return request
  }

  public func webSocketRequest() throws -> URLRequest {
    var request = endpoint("ws")
    guard var parts = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: true) })
    else { throw URLError(.badURL) }
    switch parts.scheme?.lowercased() {
    case "https", "wss": parts.scheme = "wss"
    case "http", "ws": parts.scheme = "ws"
    default: throw URLError(.unsupportedURL)
    }
    guard let url = parts.url else { throw URLError(.badURL) }
    request.url = url
    return request
  }

  public func webSocketTask() throws -> URLSessionWebSocketTask {
    session.webSocketTask(with: try webSocketRequest())
  }

  public func fetchRDMATelemetry() async throws -> RDMAClusterTelemetry {
    try await get("rdma/telemetry")
  }

  public func requestRDMASwap(sessionId: String, mode: RDMASwapMode, modelId: String? = nil)
    async throws
  {
    var body = ["sessionId": sessionId, "mode": mode.rawValue]
    body["modelId"] = modelId
    try await send("POST", path: "rdma/swap", body: body)
  }

  public func startMediaForge(request: MediaForgeRequest) async throws -> Data {
    try await send("POST", path: "sessions/\(request.sessionId)/forge", body: request)
  }

  public func fetchGamingFlagStatus() async throws -> GamingFlagStatus {
    try await get("rogster/gaming-flag")
  }

  public func setGamingFlag(active: Bool) async throws -> GamingFlagStatus {
    let data = try await send("POST", path: "rogster/gaming-flag", body: ["active": active])
    return try hubDecoder().decode(GamingFlagStatus.self, from: data)
  }
  public func request(_ method: String, path: String, body: Data?) async throws -> Data {
    var req = endpoint(path)
    req.httpMethod = method
    req.httpBody = body
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let (data, response) = try await session.data(for: req)
    try validate(response)
    return data
  }
  public func stream(lastEventId: String? = nil) -> AlenaEventStream {
    var req = endpoint("stream")
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    req.setValue(lastEventId, forHTTPHeaderField: "Last-Event-ID")
    return AlenaEventStream { sink in
      let connection = URLSession(
        configuration: session.configuration, delegate: StreamDelegate(sink), delegateQueue: nil)
      let task = connection.dataTask(with: req)
      sink.onTermination = { _ in connection.invalidateAndCancel() }
      task.resume()
    }
  }
}
private func validate(_ response: URLResponse) throws {
  let status = (response as? HTTPURLResponse)?.statusCode ?? 0
  guard (200..<300).contains(status) else { throw AlenaHubError.http(status) }
}
struct SSEParser {
  private var bytes = Data()
  private var lines: [String] = []
  private var id: String?
  mutating func consume(_ data: Data, emit: (AlenaStreamEvent) -> Void) throws {
    bytes.append(data)
    while let end = bytes.firstIndex(of: 10) {
      let line = String(decoding: bytes[..<end], as: UTF8.self).trimmingCharacters(in: .newlines)
      bytes.removeSubrange(...end)
      if line.hasPrefix("id:") {
        id = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
      } else if line.hasPrefix("data:") {
        lines.append(String(line.dropFirst(5)))
      } else if line.isEmpty {
        defer {
          lines.removeAll()
          id = nil
        }
        guard !lines.isEmpty else { continue }
        let decoder = hubDecoder()

        let event = try decoder.decode(
          AlenaStreamEvent.self, from: Data(lines.joined(separator: "\n").utf8))
        guard id == nil || id == event.id else { throw AlenaHubError.invalidEvent }
        emit(event)
      }
    }
  }
}
// URLSession serializes delegate callbacks on its default delegate queue.
private final class StreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let sink: AlenaEventStream.Continuation
  private var parser = SSEParser()
  init(_ sink: AlenaEventStream.Continuation) { self.sink = sink }
  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    do {
      try validate(response)
      completionHandler(.allow)
    } catch {
      sink.finish(throwing: error)
      completionHandler(.cancel)
    }
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    do { try parser.consume(data) { sink.yield($0) } } catch { sink.finish(throwing: error) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    sink.finish(throwing: error)
  }
}

private func hubDecoder() -> JSONDecoder {
  let decoder = JSONDecoder()
  decoder.dateDecodingStrategy = .custom { decoder in
    let value = try decoder.singleValueContainer()
    let text = try value.decode(String.self)
    if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
      return date
    }
    return try Date.ISO8601FormatStyle().parse(text)
  }
  return decoder
}
