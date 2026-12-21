import Foundation

public enum AlenaStreamEventKind: String, Codable, Sendable, Hashable, CaseIterable {
  case token, thinking, artifactProgress, artifactReady, toolApprovalRequested,
    toolApprovalResolved, nodeTelemetry, leaseUpdated, sessionUpdated, jobCompleted, jobPaused,
    jobError
}
public struct AlenaStreamEvent: Identifiable, Codable, Sendable, Hashable {
  public var jobId: String
  public var seq: Int
  public var sessionId: String
  public var messageId: String
  public var kind: AlenaStreamEventKind
  public var textDelta: String?
  public var progress: Double?
  public var timestamp: Date
  public var additionalPayload: [String: AlenaJSONValue] = [:]
  public init(
    jobId: String, seq: Int, sessionId: String, messageId: String, kind: AlenaStreamEventKind,
    textDelta: String? = nil, progress: Double? = nil, timestamp: Date = Date()
  ) {
    self.jobId = jobId
    self.seq = seq
    self.sessionId = sessionId
    self.messageId = messageId
    self.kind = kind
    self.textDelta = textDelta
    self.progress = progress
    self.timestamp = timestamp
  }
}

extension AlenaStreamEvent {
  public var id: String { "\(jobId):\(seq)" }
  private enum Keys: CodingKey {
    case jobId, seq, sessionId, messageId, kind, payload, textDelta, progress, timestamp
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let p = try c.contains(.payload) ? c.nestedContainer(keyedBy: Keys.self, forKey: .payload) : c
    var extra = try c.decodeIfPresent([String: AlenaJSONValue].self, forKey: .payload) ?? [:]
    extra.removeValue(forKey: "textDelta")
    extra.removeValue(forKey: "progress")
    try self.init(
      jobId: c.decode(String.self, forKey: .jobId), seq: c.decode(Int.self, forKey: .seq),
      sessionId: c.decode(String.self, forKey: .sessionId),
      messageId: c.decode(String.self, forKey: .messageId),
      kind: c.decode(AlenaStreamEventKind.self, forKey: .kind),
      textDelta: p.decodeIfPresent(String.self, forKey: .textDelta),
      progress: p.decodeIfPresent(Double.self, forKey: .progress),
      timestamp: c.decode(Date.self, forKey: .timestamp))
    additionalPayload = extra
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(jobId, forKey: .jobId)
    try c.encode(seq, forKey: .seq)
    try c.encode(sessionId, forKey: .sessionId)
    try c.encode(messageId, forKey: .messageId)
    try c.encode(kind, forKey: .kind)
    try c.encode(timestamp, forKey: .timestamp)
    var payload = additionalPayload
    payload["textDelta"] = textDelta.map(AlenaJSONValue.string)
    payload["progress"] = progress.map(AlenaJSONValue.number)
    try c.encode(payload, forKey: .payload)
  }
}
public struct ResumableStreamBuffer: Codable, Sendable, Equatable {
  private var next: [String: Int] = [:]
  private var pending: [String: [Int: AlenaStreamEvent]] = [:]
  private let firstSequence: Int
  public private(set) var lastEventId: String?
  public private(set) var events: [AlenaStreamEvent] = []
  public init(lastEventId: String? = nil, firstSequence: Int = 1) {
    self.firstSequence = firstSequence
    if let id = lastEventId, let split = id.lastIndex(of: ":"),
      let seq = Int(id[id.index(after: split)...]), seq < Int.max
    {
      next[String(id[..<split])] = seq + 1
      self.lastEventId = id
    }
  }
  /// Only acknowledge contiguous sequences. Replays cannot overwrite a waiting chunk.
  @discardableResult public mutating func ingest(_ event: AlenaStreamEvent) -> [AlenaStreamEvent] {
    let job = event.jobId
    var seq = next[job] ?? firstSequence
    guard event.seq >= seq, event.seq < Int.max, pending[job]?[event.seq] == nil else { return [] }
    pending[job, default: [:]][event.seq] = event
    var ready: [AlenaStreamEvent] = []
    while let chunk = pending[job]?.removeValue(forKey: seq) {
      ready.append(chunk)
      lastEventId = chunk.id
      seq += 1
    }
    next[job] = seq
    events += ready
    return ready
  }
  public func mergedText(messageId: String) -> String {
    events.filter { $0.messageId == messageId && $0.kind == .token }.compactMap(\.textDelta)
      .joined()
  }
}

/// Preserve artifact, approval and telemetry fields across replay.
public enum AlenaJSONValue: Codable, Sendable, Hashable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([Self])
  case object([String: Self])
  public init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer()
    if value.decodeNil() {
      self = .null
    } else if let b = try? value.decode(Bool.self) {
      self = .bool(b)
    } else if let n = try? value.decode(Double.self) {
      self = .number(n)
    } else if let s = try? value.decode(String.self) {
      self = .string(s)
    } else if let array = try? value.decode([Self].self) {
      self = .array(array)
    } else {
      self = .object(try value.decode([String: Self].self))
    }
  }
  public func encode(to encoder: Encoder) throws {
    var value = encoder.singleValueContainer()
    switch self {
    case .null: try value.encodeNil()
    case .bool(let b): try value.encode(b)
    case .number(let n): try value.encode(n)
    case .string(let s): try value.encode(s)
    case .array(let a): try value.encode(a)
    case .object(let o): try value.encode(o)
    }
  }
}
