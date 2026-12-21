import Foundation

public enum AlenaPresetExecutionKind: String, Codable, Sendable, Hashable, CaseIterable {
  case single, pipeline, parallelMultimodal, race
}
public enum AlenaCompanionRole: String, Codable, Sendable, Hashable, CaseIterable {
  case controller, stage, mirror
}
public struct AlenaPresetStep: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var roleLabel: String
  public var targetNodeId: String?
  public var targetEngineId: String?
  public var capability: AlenaModelCapability
  public init(
    id: String = UUID().uuidString, roleLabel: String, targetNodeId: String? = nil,
    targetEngineId: String? = nil, capability: AlenaModelCapability
  ) {
    self.id = id
    self.roleLabel = roleLabel
    self.targetNodeId = targetNodeId
    self.targetEngineId = targetEngineId
    self.capability = capability
  }
}
public struct AlenaPreset: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var summary: String
  public var executionKind: AlenaPresetExecutionKind
  public var steps: [AlenaPresetStep]
  public var requiresLocalOnlySafe: Bool
  public init(
    id: String = UUID().uuidString, name: String, summary: String = "",
    executionKind: AlenaPresetExecutionKind, steps: [AlenaPresetStep],
    requiresLocalOnlySafe: Bool = false
  ) {
    self.id = id
    self.name = name
    self.summary = summary
    self.executionKind = executionKind
    self.steps = steps
    self.requiresLocalOnlySafe = requiresLocalOnlySafe
  }
}
public struct AlenaSessionBlueprint: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var summary: String
  public var iconName: String
  public var presetId: String
  public var mode: AlenaSessionMode
  public var localOnly: Bool
  public var nodeIds: [String]
  public var engineIds: [String]
  public init(
    id: String = UUID().uuidString, name: String, summary: String = "", iconName: String,
    presetId: String, mode: AlenaSessionMode = .orchestrated, localOnly: Bool = false,
    nodeIds: [String] = [], engineIds: [String] = []
  ) {
    self.id = id
    self.name = name
    self.summary = summary
    self.iconName = iconName
    self.presetId = presetId
    self.mode = mode
    self.localOnly = localOnly
    self.nodeIds = nodeIds
    self.engineIds = engineIds
  }
}
public struct AlenaLedgerEntry: Codable, Sendable, Hashable {
  public var inputTokens: Int
  public var outputTokens: Int
  public var avgTokensPerSec: Double
  public var mediaRenderSeconds: Double
  public var estimatedCostUsd: Double
  public init(
    inputTokens: Int = 0, outputTokens: Int = 0, avgTokensPerSec: Double = 0,
    mediaRenderSeconds: Double = 0, estimatedCostUsd: Double = 0
  ) {
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.avgTokensPerSec = avgTokensPerSec
    self.mediaRenderSeconds = mediaRenderSeconds
    self.estimatedCostUsd = estimatedCostUsd
  }
}
public struct AlenaSessionLedger: Codable, Sendable, Hashable {
  public var sessionId: String
  public var inputTokens: Int
  public var outputTokens: Int
  public var avgTokensPerSec: Double
  public var mediaRenderSeconds: Double
  public var estimatedCostUsd: Double
  public var byParticipant: [String: AlenaLedgerEntry]
  public init(
    sessionId: String, inputTokens: Int = 0, outputTokens: Int = 0, avgTokensPerSec: Double = 0,
    mediaRenderSeconds: Double = 0, estimatedCostUsd: Double = 0,
    byParticipant: [String: AlenaLedgerEntry] = [:]
  ) {
    self.sessionId = sessionId
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.avgTokensPerSec = avgTokensPerSec
    self.mediaRenderSeconds = mediaRenderSeconds
    self.estimatedCostUsd = estimatedCostUsd
    self.byParticipant = byParticipant
  }
}
public struct AlenaHandoffPayload: Codable, Sendable, Hashable {
  public var sessionId: String
  public var activeLeafMessageId: String?
  public var sourceDeviceId: String
  public var targetDeviceId: String
  public var role: AlenaCompanionRole
  public var scrollAnchorId: String?
  public var draftText: String
  public var timestamp: Date
  public init(
    sessionId: String, activeLeafMessageId: String? = nil, sourceDeviceId: String,
    targetDeviceId: String, role: AlenaCompanionRole, scrollAnchorId: String? = nil,
    draftText: String = "", timestamp: Date = Date()
  ) {
    self.sessionId = sessionId
    self.activeLeafMessageId = activeLeafMessageId
    self.sourceDeviceId = sourceDeviceId
    self.targetDeviceId = targetDeviceId
    self.role = role
    self.scrollAnchorId = scrollAnchorId
    self.draftText = draftText
    self.timestamp = timestamp
  }
}
