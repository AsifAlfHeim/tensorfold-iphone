import Foundation

public enum TB5LinkState: String, Codable, Sendable, Hashable, CaseIterable {
  case connected, degraded, disconnected
}
public enum RDMASwapMode: String, Codable, Sendable, Hashable, CaseIterable {
  case softPause, hardSwap
}
public enum MediaForgeKind: String, Codable, Sendable, Hashable, CaseIterable {
  case image, video, audio
}
public enum GamingFlagSource: String, Codable, Sendable, Hashable, CaseIterable {
  case flagFile, manual, process
}
public struct RDMAClusterTelemetry: Codable, Sendable, Hashable {
  public var clusterNodeId: String
  public var subnet: String
  public var tb5LinkState: TB5LinkState
  public var tb5BandwidthGbps: Double
  public var combinedTotalMemoryGB: Double
  public var combinedUsedMemoryGB: Double
  public var combinedFreeMemoryGB: Double
  public var studioMemoryUsedGB: Double
  public var studioMemoryTotalGB: Double
  public var m5ProMemoryUsedGB: Double
  public var m5ProMemoryTotalGB: Double
  public var loadedModelId: String?
  public var tokensPerSec: Double
  public var autoUnloadRemainingSeconds: Int?
  public var exclusiveLeaseSessionId: String?
  public var lockedPeerNodeIds: [String]
  public var updatedAt: Date
  public init(
    clusterNodeId: String, subnet: String, tb5LinkState: TB5LinkState, tb5BandwidthGbps: Double,
    combinedTotalMemoryGB: Double, combinedUsedMemoryGB: Double, combinedFreeMemoryGB: Double,
    studioMemoryUsedGB: Double, studioMemoryTotalGB: Double, m5ProMemoryUsedGB: Double,
    m5ProMemoryTotalGB: Double, loadedModelId: String? = nil, tokensPerSec: Double,
    autoUnloadRemainingSeconds: Int? = nil, exclusiveLeaseSessionId: String? = nil,
    lockedPeerNodeIds: [String], updatedAt: Date
  ) {
    self.clusterNodeId = clusterNodeId
    self.subnet = subnet
    self.tb5LinkState = tb5LinkState
    self.tb5BandwidthGbps = tb5BandwidthGbps
    self.combinedTotalMemoryGB = combinedTotalMemoryGB
    self.combinedUsedMemoryGB = combinedUsedMemoryGB
    self.combinedFreeMemoryGB = combinedFreeMemoryGB
    self.studioMemoryUsedGB = studioMemoryUsedGB
    self.studioMemoryTotalGB = studioMemoryTotalGB
    self.m5ProMemoryUsedGB = m5ProMemoryUsedGB
    self.m5ProMemoryTotalGB = m5ProMemoryTotalGB
    self.loadedModelId = loadedModelId
    self.tokensPerSec = tokensPerSec
    self.autoUnloadRemainingSeconds = autoUnloadRemainingSeconds
    self.exclusiveLeaseSessionId = exclusiveLeaseSessionId
    self.lockedPeerNodeIds = lockedPeerNodeIds
    self.updatedAt = updatedAt
  }
}
public struct MediaForgeRequest: Codable, Sendable, Hashable {
  public var sessionId: String
  public var prompt: String
  public var kind: MediaForgeKind
  public var aspectRatio: String?
  public var durationSeconds: Int?
  public var voicePreset: String?
  public var modelId: String?
  public init(
    sessionId: String, prompt: String, kind: MediaForgeKind, aspectRatio: String? = nil,
    durationSeconds: Int? = nil, voicePreset: String? = nil, modelId: String? = nil
  ) {
    self.sessionId = sessionId
    self.prompt = prompt
    self.kind = kind
    self.aspectRatio = aspectRatio
    self.durationSeconds = durationSeconds
    self.voicePreset = voicePreset
    self.modelId = modelId
  }
}
public struct MediaForgeProgress: Codable, Sendable, Hashable {
  public var jobId: String
  public var artifactId: String
  public var kind: MediaForgeKind
  public var progress: Double
  public var step: Int
  public var totalSteps: Int
  public var etaSeconds: Double
  public var vramUsedGB: Double
  public var vramTotalGB: Double
  public var previewUrl: String?
  public var previewDataBase64: String?
  public var pausedForGaming: Bool
  public init(
    jobId: String, artifactId: String, kind: MediaForgeKind, progress: Double, step: Int,
    totalSteps: Int, etaSeconds: Double, vramUsedGB: Double, vramTotalGB: Double,
    previewUrl: String? = nil, previewDataBase64: String? = nil, pausedForGaming: Bool
  ) {
    self.jobId = jobId
    self.artifactId = artifactId
    self.kind = kind
    self.progress = progress
    self.step = step
    self.totalSteps = totalSteps
    self.etaSeconds = etaSeconds
    self.vramUsedGB = vramUsedGB
    self.vramTotalGB = vramTotalGB
    self.previewUrl = previewUrl
    self.previewDataBase64 = previewDataBase64
    self.pausedForGaming = pausedForGaming
  }
}
public struct GamingFlagStatus: Codable, Sendable, Hashable {
  public var active: Bool
  public var source: GamingFlagSource
  public var pausedJobIds: [String]
  public var bannerText: String?
  public var updatedAt: Date
  public init(
    active: Bool, source: GamingFlagSource, pausedJobIds: [String], bannerText: String? = nil,
    updatedAt: Date
  ) {
    self.active = active
    self.source = source
    self.pausedJobIds = pausedJobIds
    self.bannerText = bannerText
    self.updatedAt = updatedAt
  }
}
