import Foundation

public struct AlenaQueuedPrompt: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var sessionId: String
  public var text: String
  public var presetId: String?
  public var createdAt: Date
  public var fallbackUsedOnDevice: Bool
  public init(
    id: String = UUID().uuidString, sessionId: String, text: String, presetId: String? = nil,
    createdAt: Date = Date(), fallbackUsedOnDevice: Bool = false
  ) {
    self.id = id
    self.sessionId = sessionId
    self.text = text
    self.presetId = presetId
    self.createdAt = createdAt
    self.fallbackUsedOnDevice = fallbackUsedOnDevice
  }
}

public struct AlenaOfflineQueue: Codable, Sendable, Equatable {
  public private(set) var pending: [AlenaQueuedPrompt] = []
  public init() {}
  public var pendingCount: Int { pending.count }
  public mutating func enqueue(_ prompt: AlenaQueuedPrompt) {
    if !pending.contains(where: { $0.id == prompt.id }) { pending.append(prompt) }
  }
  public mutating func markOnDeviceFallback(id: String) {
    if let i = pending.firstIndex(where: { $0.id == id }) { pending[i].fallbackUsedOnDevice = true }
  }
  public mutating func drainForSync() -> [AlenaQueuedPrompt] {
    defer { pending.removeAll() }
    return pending
  }
}
