import Foundation

public struct AlenaLeaseTable: Codable, Sendable, Hashable {
  public var nodes: [AlenaComputeNode]
  public var engines: [AlenaCloudEngine]
  public init(nodes: [AlenaComputeNode] = [], engines: [AlenaCloudEngine] = []) {
    self.nodes = nodes
    self.engines = engines
  }
}
public struct AlenaLeaseSelection: Codable, Sendable, Hashable {
  public var nodeIds: [String]
  public var engineIds: [String]
  public var localOnly: Bool
  public init(nodeIds: [String], engineIds: [String], localOnly: Bool) {
    self.nodeIds = nodeIds
    self.engineIds = engineIds
    self.localOnly = localOnly
  }
}

public enum AlenaLeaseError: String, Error, Codable, Sendable, Equatable {
  case unavailable, localOnly, unknownSession, invalidModel, invalidPolicy
}
public struct AlenaLeaseManager: Codable, Sendable, Equatable {
  public private(set) var table: AlenaLeaseTable
  public private(set) var paused: Set<String> = []
  private var selections: [String: AlenaLeaseSelection] = [:]
  public init(
    nodes: [AlenaComputeNode], engines: [AlenaCloudEngine] = [], sessions: [AlenaSession] = []
  ) {
    table = .init(nodes: nodes, engines: engines)
    for s in sessions {
      selections[s.id] = .init(
        nodeIds: s.selectedNodeIds, engineIds: s.selectedEngineIds, localOnly: s.localOnly)
      if s.status == .paused { paused.insert(s.id) }
    }
    for n in nodes {
      if let id = n.activeLeaseSessionId, !sessions.contains(where: { $0.id == id }) {
        selections[id, default: .init(nodeIds: [], engineIds: [], localOnly: false)].nodeIds.append(
          n.id)
      }
    }
    for e in engines {
      if let id = e.busySessionId, !sessions.contains(where: { $0.id == id }) {
        selections[id, default: .init(nodeIds: [], engineIds: [], localOnly: false)].engineIds
          .append(e.id)
      }
    }
  }
  private func usable(_ n: AlenaComputeNode) -> Bool {
    n.online && !n.gamingFlag && (n.kind != .rdmaCluster || n.rdmaLinkActive)
  }
  private mutating func release(_ id: String) {
    for i in table.nodes.indices where table.nodes[i].activeLeaseSessionId == id {
      table.nodes[i].activeLeaseSessionId = nil
    }
    for i in table.engines.indices where table.engines[i].busySessionId == id {
      table.engines[i].busySessionId = nil
      if table.engines[i].availability == .busy {
        let e = table.engines[i]
        table.engines[i].availability =
          e.chinaPeakActive ? .peakHours : (e.weeklyQuotaPercentUsed >= 90 ? .quotaLow : .free)
      }
    }
  }
  public mutating func acquire(
    sessionId id: String, nodeIds: [String], engineIds: [String], localOnly: Bool
  ) throws {
    let locked = localOnly || selections[id]?.localOnly == true
    guard !locked || engineIds.isEmpty else { throw AlenaLeaseError.localOnly }
    // Validate the entire request before releasing the previous selection.
    var resources = Set(nodeIds)
    let peers: Set<String> = ["node_studio", "node_m5pro"]
    if resources.contains("node_rdma") {
      resources.formUnion(peers)
    } else if !resources.isDisjoint(with: peers),
      let owner = table.nodes.first(where: { $0.id == "node_rdma" })?.activeLeaseSessionId,
      owner != id
    {
      throw AlenaLeaseError.unavailable
    }
    for key in resources {
      guard let n = table.nodes.first(where: { $0.id == key }), usable(n),
        n.activeLeaseSessionId == nil || n.activeLeaseSessionId == id
      else { throw AlenaLeaseError.unavailable }
    }
    for key in engineIds {
      guard let e = table.engines.first(where: { $0.id == key }), e.availability != .offline,
        e.busySessionId == id || (e.busySessionId == nil && e.availability != .busy)
      else { throw AlenaLeaseError.unavailable }
    }
    release(id)
    for i in table.nodes.indices where resources.contains(table.nodes[i].id) {
      table.nodes[i].activeLeaseSessionId = id
    }
    for i in table.engines.indices where engineIds.contains(table.engines[i].id) {
      table.engines[i].busySessionId = id
      table.engines[i].availability = .busy
    }
    selections[id] = .init(nodeIds: nodeIds, engineIds: engineIds, localOnly: locked)
    paused.remove(id)
  }
  /// Call after checkpointing. RDMA releases both peers, ordinary leases stay warm.
  public mutating func softPause(sessionId: String, releaseForRDMA: Bool = false) {
    guard let selection = selections[sessionId] else { return }
    paused.insert(sessionId)
    if releaseForRDMA || selection.nodeIds.contains("node_rdma") { release(sessionId) }
  }
  public mutating func hardSwap(
    from: String, to: String, nodeIds: [String], engineIds: [String], localOnly: Bool = false
  ) throws {
    guard selections[from] != nil else { throw AlenaLeaseError.unknownSession }
    var staged = self
    staged.softPause(sessionId: from)
    staged.release(from)
    try staged.acquire(sessionId: to, nodeIds: nodeIds, engineIds: engineIds, localOnly: localOnly)
    self = staged
  }
  public mutating func resume(sessionId: String) throws {
    guard let s = selections[sessionId] else { throw AlenaLeaseError.unknownSession }
    try acquire(
      sessionId: sessionId, nodeIds: s.nodeIds, engineIds: s.engineIds, localOnly: s.localOnly)
  }
  private func index(_ id: String) throws -> Int {
    guard let i = table.nodes.firstIndex(where: { $0.id == id }), usable(table.nodes[i]) else {
      throw AlenaLeaseError.unavailable
    }
    return i
  }
  public mutating func loadModel(nodeId: String, modelId: String) throws {
    let i = try index(nodeId)
    var n = table.nodes[i]
    guard let m = n.availableModels.first(where: { $0.id == modelId && $0.cachedOnDisk }) else {
      throw AlenaLeaseError.invalidModel
    }
    let old = n.availableModels.first { $0.id == n.loadedModelId }?.memoryGB ?? 0
    n.freeMemoryGB = min(n.totalMemoryGB, n.freeMemoryGB + old) - m.memoryGB
    guard n.freeMemoryGB >= 0 else { throw AlenaLeaseError.invalidModel }
    n.loadedModelId = modelId
    table.nodes[i] = n
  }
  public mutating func unloadModel(nodeId: String) throws {
    let i = try index(nodeId)
    var n = table.nodes[i]
    if let old = n.availableModels.first(where: { $0.id == n.loadedModelId }) {
      n.freeMemoryGB = min(n.totalMemoryGB, n.freeMemoryGB + old.memoryGB)
    }
    n.loadedModelId = nil
    table.nodes[i] = n
  }
  public mutating func setAutoUnload(nodeId: String, minutes: Int?) throws {
    if let minutes, minutes <= 0 { throw AlenaLeaseError.invalidPolicy }
    table.nodes[try index(nodeId)].autoUnloadIdleMinutes = minutes
  }
  public func resolveFallbackNode(
    for nodeId: String, whenGamingOrOffline capability: AlenaModelCapability
  ) -> AlenaComputeNode? {
    guard let original = table.nodes.first(where: { $0.id == nodeId }) else { return nil }
    if usable(original) { return original }
    return table.nodes.first { n in
      usable(n)
        && (n.activeLeaseSessionId == nil
          || n.activeLeaseSessionId == original.activeLeaseSessionId)
        && n.availableModels.contains {
          $0.cachedOnDisk && $0.capabilities.contains(capability)
            && ($0.id == n.loadedModelId || $0.memoryGB <= n.freeMemoryGB)
        }
    }
  }
}
