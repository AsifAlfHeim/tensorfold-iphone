import Foundation

public enum AlenaSessionStatus: String, Codable, Sendable, Hashable, CaseIterable {
  case active, paused, idle, archived
}
public enum AlenaSessionMode: String, Codable, Sendable, Hashable, CaseIterable {
  case orchestrated, race
}
public enum AlenaMessageRole: String, Codable, Sendable, Hashable, CaseIterable {
  case user, assistant, system, tool
}
public enum AlenaArtifactKind: String, Codable, Sendable, Hashable, CaseIterable {
  case text, thinking, image, video, audio, codeDiff, file, toolCall
}
public enum AlenaApprovalState: String, Codable, Sendable, Hashable, CaseIterable {
  case pending, approved, rejected
}
public struct AlenaSession: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var title: String
  public var status: AlenaSessionStatus
  public var mode: AlenaSessionMode
  public var localOnly: Bool
  public var presetId: String?
  public var blueprintId: String?
  public var activeLeafMessageId: String?
  public var selectedNodeIds: [String]
  public var selectedEngineIds: [String]
  public var companionRoles: [String: AlenaCompanionRole]
  public var createdAt: Date
  public var updatedAt: Date
  public init(
    id: String = UUID().uuidString, title: String, status: AlenaSessionStatus = .active,
    mode: AlenaSessionMode = .orchestrated, localOnly: Bool = false, presetId: String? = nil,
    blueprintId: String? = nil, activeLeafMessageId: String? = nil, selectedNodeIds: [String] = [],
    selectedEngineIds: [String] = [], companionRoles: [String: AlenaCompanionRole] = [:],
    createdAt: Date = Date(), updatedAt: Date = Date()
  ) {
    self.id = id
    self.title = title
    self.status = status
    self.mode = mode
    self.localOnly = localOnly
    self.presetId = presetId
    self.blueprintId = blueprintId
    self.activeLeafMessageId = activeLeafMessageId
    self.selectedNodeIds = selectedNodeIds
    self.selectedEngineIds = selectedEngineIds
    self.companionRoles = companionRoles
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }
}
public struct AlenaMessageNode: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var sessionId: String
  public var parentId: String?
  public var role: AlenaMessageRole
  public var branchLabel: String?
  public var blocks: [AlenaArtifactBlock]
  public var provenance: AlenaProvenance?
  public var createdAt: Date
  public init(
    id: String = UUID().uuidString, sessionId: String, parentId: String? = nil,
    role: AlenaMessageRole, branchLabel: String? = nil, blocks: [AlenaArtifactBlock] = [],
    provenance: AlenaProvenance? = nil, createdAt: Date = Date()
  ) {
    self.id = id
    self.sessionId = sessionId
    self.parentId = parentId
    self.role = role
    self.branchLabel = branchLabel
    self.blocks = blocks
    self.provenance = provenance
    self.createdAt = createdAt
  }
}
public struct AlenaArtifactBlock: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var artifactId: String?
  public var kind: AlenaArtifactKind
  public var text: String?
  public var mimeType: String?
  public var sourceNodeId: String?
  public var sourceNodeUrl: String?
  public var localCachePath: String?
  public var previewUrl: String?
  public var hlsUrl: String?
  public var progress: Double
  public var toolCall: AlenaToolCall?
  public init(
    id: String = UUID().uuidString, artifactId: String? = nil, kind: AlenaArtifactKind,
    text: String? = nil, mimeType: String? = nil, sourceNodeId: String? = nil,
    sourceNodeUrl: String? = nil, localCachePath: String? = nil, previewUrl: String? = nil,
    hlsUrl: String? = nil, progress: Double = 1, toolCall: AlenaToolCall? = nil
  ) {
    self.id = id
    self.artifactId = artifactId
    self.kind = kind
    self.text = text
    self.mimeType = mimeType
    self.sourceNodeId = sourceNodeId
    self.sourceNodeUrl = sourceNodeUrl
    self.localCachePath = localCachePath
    self.previewUrl = previewUrl
    self.hlsUrl = hlsUrl
    self.progress = progress
    self.toolCall = toolCall
  }
}
public struct AlenaToolCall: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var toolName: String
  public var summary: String
  public var argumentsJson: String
  public var diffPreview: String?
  public var approvalState: AlenaApprovalState
  public var decidedAt: Date?
  public init(
    id: String = UUID().uuidString, toolName: String, summary: String, argumentsJson: String = "{}",
    diffPreview: String? = nil, approvalState: AlenaApprovalState = .pending, decidedAt: Date? = nil
  ) {
    self.id = id
    self.toolName = toolName
    self.summary = summary
    self.argumentsJson = argumentsJson
    self.diffPreview = diffPreview
    self.approvalState = approvalState
    self.decidedAt = decidedAt
  }
}
public struct AlenaProvenance: Codable, Sendable, Hashable {
  public var nodeId: String?
  public var nodeName: String?
  public var modelId: String?
  public var presetId: String?
  public var engineId: String?
  public var injectedMemoryIds: [String]
  public var tokensPerSec: Double
  public var latencyMs: Int
  public init(
    nodeId: String? = nil, nodeName: String? = nil, modelId: String? = nil, presetId: String? = nil,
    engineId: String? = nil, injectedMemoryIds: [String] = [], tokensPerSec: Double = 0,
    latencyMs: Int = 0
  ) {
    self.nodeId = nodeId
    self.nodeName = nodeName
    self.modelId = modelId
    self.presetId = presetId
    self.engineId = engineId
    self.injectedMemoryIds = injectedMemoryIds
    self.tokensPerSec = tokensPerSec
    self.latencyMs = latencyMs
  }
}

public struct AlenaChatDAG: Codable, Sendable, Equatable {
  public private(set) var messages: [AlenaMessageNode] = []
  public init(messages: [AlenaMessageNode] = []) { for message in messages { append(message) } }
  @discardableResult public mutating func append(_ message: AlenaMessageNode) -> Bool {
    guard !messages.contains(where: { $0.id == message.id }),
      messages.first.map({ $0.sessionId == message.sessionId }) ?? true
    else { return false }
    if let parent = message.parentId, !messages.contains(where: { $0.id == parent }) {
      return false
    }
    messages.append(message)
    return true
  }
  /// Start a new continuation without modifying the source branch.
  @discardableResult public mutating func fork(from id: String, branchLabel: String)
    -> AlenaMessageNode?
  {
    guard let parent = messages.first(where: { $0.id == id }) else { return nil }
    let child = AlenaMessageNode(
      sessionId: parent.sessionId, parentId: id, role: parent.role == .user ? .assistant : .user,
      branchLabel: branchLabel)
    return append(child) ? child : nil
  }
  public func activePath(leafId: String) -> [AlenaMessageNode] {
    var index = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var path: [AlenaMessageNode] = []
    var next: String? = leafId
    while let id = next, let m = index.removeValue(forKey: id) {
      path.append(m)
      next = m.parentId
    }
    return path.reversed()
  }
  public func children(of id: String) -> [AlenaMessageNode] {
    messages.filter { $0.parentId == id }
  }
  public func siblings(of id: String) -> [AlenaMessageNode] {
    guard let m = messages.first(where: { $0.id == id }) else { return [] }
    return messages.filter { $0.id != id && $0.parentId == m.parentId }
  }
}
