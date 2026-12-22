import AlenaCore
import Foundation
import Testing

@Test func phase2WireModels() throws {
  func check<T: Codable & Equatable>(_ value: T, keys: [String]) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(value)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(keys).isSubset(of: json.keys))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    #expect(try decoder.decode(T.self, from: data) == value)
  }
  try check(
    AlenaDemoCluster.rdmaTelemetry,
    keys: ["m5ProMemoryUsedGB", "tb5BandwidthGbps", "lockedPeerNodeIds", "updatedAt"])
  try check(
    AlenaDemoCluster.gamingFlagStatus(active: true), keys: ["pausedJobIds", "bannerText", "source"])
  #expect(!AlenaDemoCluster.gamingFlagStatus().active)
  for kind in MediaForgeKind.allCases {
    try check(
      MediaForgeRequest(
        sessionId: "s", prompt: "aurora", kind: kind, aspectRatio: "16:9", durationSeconds: 4,
        voicePreset: "studio_neutral", modelId: "m"),
      keys: ["sessionId", "aspectRatio", "durationSeconds", "voicePreset", "modelId"])
    try check(
      MediaForgeProgress(
        jobId: "j", artifactId: "a", kind: kind, progress: 0.25, step: 1, totalSteps: 4,
        etaSeconds: 3, vramUsedGB: 8, vramTotalGB: 12, previewUrl: "sky.png",
        previewDataBase64: "YQ==", pausedForGaming: true),
      keys: ["previewUrl", "previewDataBase64", "pausedForGaming", "vramTotalGB"])
  }
}

@Test func offlineMedia() throws {
  let snapshot = AlenaDemoCluster.makeDefaultSnapshot(gamingFlag: true)
  #expect(snapshot.nodes.contains { $0.id == "node_rogster" && $0.gamingFlag })
  let blocks = snapshot.messagesBySession["sess_02"]?.last?.blocks ?? []
  #expect(blocks.map(\.kind) == [.image, .video, .audio])
  for block in blocks {
    let url = try #require(block.sourceNodeUrl.flatMap(URL.init(string:)))
    #expect(url.isFileURL)
    #expect(try !Data(contentsOf: url).isEmpty)
  }
}

@Test(arguments: ["node_studio", "node_m5pro"])
func exclusiveRDMA(peer: String) throws {
  var nodes = AlenaDemoCluster.makeDefaultSnapshot().nodes
  for i in nodes.indices { nodes[i].activeLeaseSessionId = nil }
  var manager = AlenaLeaseManager(nodes: nodes)
  try manager.acquire(sessionId: "one", nodeIds: [peer], engineIds: [], localOnly: true)
  let before = manager
  #expect(throws: AlenaLeaseError.unavailable) {
    try manager.acquire(sessionId: "two", nodeIds: ["node_rdma"], engineIds: [], localOnly: true)
  }
  #expect(manager == before)
  manager.softPause(sessionId: "one", releaseForRDMA: true)
  try manager.acquire(sessionId: "two", nodeIds: ["node_rdma"], engineIds: [], localOnly: true)
  let locked = manager
  #expect(manager.table.nodes.filter { $0.activeLeaseSessionId == "two" }.count == 3)
  #expect(throws: AlenaLeaseError.unavailable) { try manager.resume(sessionId: "one") }
  manager.softPause(sessionId: "two")
  #expect(manager.table.nodes.allSatisfy { $0.activeLeaseSessionId == nil })
  try manager.resume(sessionId: "two")
  #expect(manager == locked)
  try manager.hardSwap(from: "two", to: "one", nodeIds: [peer], engineIds: [])
  #expect(manager.table.nodes.filter { $0.activeLeaseSessionId != nil }.map(\.id) == [peer])
  try manager.hardSwap(from: "one", to: "two", nodeIds: ["node_rdma"], engineIds: [])
  #expect(manager == locked)
}
