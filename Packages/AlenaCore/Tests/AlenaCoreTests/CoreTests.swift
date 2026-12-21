import Foundation
import Testing

@testable import AlenaCore

private let demo = AlenaDemoCluster.makeDefaultSnapshot()
private func event(_ seq: Int, _ text: String) -> AlenaStreamEvent {
  .init(
    jobId: "j", seq: seq, sessionId: "s", messageId: "m", kind: .token, textDelta: text,
    timestamp: Date(timeIntervalSince1970: 0))
}
@Test func branching() throws {
  var dag = AlenaChatDAG(messages: demo.messagesBySession["sess_01"] ?? [])
  let branch = dag.fork(from: "msg_01", branchLabel: "Race")
  let fork = try #require(branch)
  #expect(dag.activePath(leafId: fork.id).map(\.id) == ["msg_01", fork.id])
  #expect(dag.children(of: "msg_01").count == 3)
  #expect(dag.siblings(of: fork.id).map(\.id) == ["msg_02", "msg_03"])
  let duplicate = dag.append(fork)
  let missing = dag.append(.init(sessionId: "sess_01", parentId: "unknown", role: .user))
  let foreign = dag.append(.init(sessionId: "other", role: .user))
  #expect(!duplicate && !missing && !foreign)
}
@Test func envelope() throws {
  let block = AlenaArtifactBlock(
    id: "a", artifactId: "file", kind: .toolCall, text: "review", mimeType: "text/plain",
    sourceNodeId: "n", sourceNodeUrl: "http://localhost/a", localCachePath: "a", previewUrl: "b",
    hlsUrl: "c", progress: 0.2,
    toolCall: .init(
      toolName: "edit", summary: "Change file", diffPreview: "+ line", approvalState: .approved,
      decidedAt: Date(timeIntervalSince1970: 0)))
  let encoder = JSONEncoder()
  encoder.dateEncodingStrategy = .iso8601
  let data = try encoder.encode(block)
  #expect(String(decoding: data, as: UTF8.self).contains("1970-01-01T00:00:00Z"))
  let decoder = JSONDecoder()
  decoder.dateDecodingStrategy = .iso8601
  #expect(try decoder.decode(AlenaArtifactBlock.self, from: data) == block)
}
@Test func replay() throws {
  var b = ResumableStreamBuffer()
  b.ingest(event(3, "!"))
  b.ingest(event(1, "Hello"))
  b.ingest(event(3, "bad"))
  #expect(b.lastEventId == "j:1")
  var restored = try JSONDecoder().decode(ResumableStreamBuffer.self, from: JSONEncoder().encode(b))
  let ready = restored.ingest(event(2, " world"))
  restored.ingest(event(1, "Hello"))
  #expect(ready.map(\.seq) == [2, 3])
  #expect(restored.lastEventId == "j:3")
  #expect(restored.mergedText(messageId: "m") == "Hello world!")
  var resumed = ResumableStreamBuffer(lastEventId: "j:3")
  resumed.ingest(event(3, "!"))
  resumed.ingest(event(4, "next"))
  #expect(resumed.events == [event(4, "next")])
}
@Test func fragmentedSSE() throws {
  let wire =
    ": ping\r\nid: j:1\r\ndata: {\"jobId\":\"j\",\"seq\":1,\"sessionId\":\"s\",\"messageId\":\"m\",\r\ndata: \"kind\":\"token\",\"payload\":{\"textDelta\":\"🌙\"},\"timestamp\":\"1970-01-01T00:00:00Z\"}\r\n\r\n"
  var parser = SSEParser()
  var events: [AlenaStreamEvent] = []
  for byte in wire.utf8 { try parser.consume(Data([byte])) { events.append($0) } }
  #expect(events == [event(1, "🌙")])
  #expect(throws: AlenaHubError.invalidEvent) {
    try parser.consume(Data(wire.replacingOccurrences(of: "j:1", with: "j:2").utf8)) { _ in }
  }
}
@Test func leaseTransitions() throws {
  var m = AlenaLeaseManager(nodes: demo.nodes, engines: demo.engines, sessions: demo.sessions)
  m.softPause(sessionId: "sess_01")
  #expect(m.table.nodes.first?.activeLeaseSessionId == "sess_01")
  let before = m
  #expect(throws: AlenaLeaseError.unavailable) {
    try m.hardSwap(
      from: "sess_01", to: "new", nodeIds: ["node_studio", "node_rogster"], engineIds: [])
  }
  #expect(m == before)
  try m.hardSwap(from: "sess_01", to: "new", nodeIds: ["node_studio"], engineIds: [])
  #expect(m.table.engines.first?.busySessionId == nil)
  #expect(throws: AlenaLeaseError.unavailable) { try m.resume(sessionId: "sess_01") }
  try m.acquire(sessionId: "new", nodeIds: ["node_m5pro"], engineIds: [], localOnly: true)
  try m.resume(sessionId: "sess_01")
  #expect(m.table.engines.first?.busySessionId == "sess_01")
  #expect(!m.paused.contains("sess_01"))
  #expect(throws: AlenaLeaseError.localOnly) {
    try m.acquire(sessionId: "new", nodeIds: [], engineIds: ["eng_agy"], localOnly: false)
  }
  #expect(throws: AlenaLeaseError.localOnly) {
    try m.hardSwap(from: "sess_01", to: "new", nodeIds: [], engineIds: ["eng_codex_plus"])
  }
}
@Test func modelsAndGaming() throws {
  var nodes = demo.nodes
  nodes[3].gamingFlag = true
  var m = AlenaLeaseManager(nodes: nodes)
  #expect(
    m.resolveFallbackNode(for: "node_rogster", whenGamingOrOffline: .image)?.id == "node_m5pro")
  #expect(m.resolveFallbackNode(for: "node_rogster", whenGamingOrOffline: .video) == nil)
  #expect(throws: AlenaLeaseError.unavailable) {
    try m.acquire(sessionId: "s", nodeIds: ["node_rogster"], engineIds: [], localOnly: true)
  }
  try m.loadModel(nodeId: "node_m5pro", modelId: "flux-schnell")
  try m.loadModel(nodeId: "node_m5pro", modelId: "qwen-vl")
  #expect(m.table.nodes[1].freeMemoryGB == 43)
  try m.unloadModel(nodeId: "node_m5pro")
  try m.setAutoUnload(nodeId: "node_m5pro", minutes: 15)
  #expect(m.table.nodes[1].freeMemoryGB == 55)
  #expect(m.table.nodes[1].autoUnloadIdleMinutes == 15)
  #expect(throws: AlenaLeaseError.invalidModel) {
    try m.loadModel(nodeId: "node_m5pro", modelId: "unknown")
  }
}
@Test func chinaWeekdays() throws {
  for (time, peak) in [
    ("2026-12-21T00:59:59Z", false), ("2026-12-21T01:00:00Z", true), ("2026-12-25T12:59:59Z", true),
    ("2026-12-25T13:00:00Z", false), ("2026-12-26T01:00:00Z", false),
    ("2026-12-27T01:00:00Z", false), ("2026-07-06T01:00:00Z", true),
  ] {
    let date = try #require(ISO8601DateFormatter().date(from: time))
    #expect(DeepSeekPeakSchedule.isChinaPeakHours(at: date) == peak)
  }
}
@Test func memoryAndStyle() {
  var vault = AlenaMemoryVault()
  for f in demo.memories { vault.add(f) }
  vault.togglePin(id: "mem_01")
  #expect(vault.filter(scope: .project, query: "rogster").count == 1)
  #expect(vault.topRelevant(for: "render video", limit: 1).first?.id == "mem_02")
  var f = demo.memories[1]
  f.content = "Run locally"
  vault.update(f)
  vault.forget(id: "mem_01")
  #expect(vault.facts.map(\.content) == ["Run locally"])
  var style = CommunicationStyleProfile()
  style.adapt(fromFeedback: "More direct, concise, code first with tables")
  #expect(
    style.directness > 0.5 && style.preferCodeFirst && style.preferTables
      && style.brevity == .concise)
  style.adapt(fromFeedback: "Detailed explanation first, no tables")
  #expect(!style.preferTables && !style.preferCodeFirst && style.brevity == .detailed)
}
@Test func offline() {
  var queue = AlenaOfflineQueue()
  for id in ["1", "2", "1"] { queue.enqueue(.init(id: id, sessionId: "s", text: id)) }
  queue.markOnDeviceFallback(id: "2")
  #expect(queue.pendingCount == 2)
  let drained = queue.drainForSync()
  #expect(drained.map(\.id) == ["1", "2"])
  #expect(drained.last?.fallbackUsedOnDevice == true)
  #expect(queue.pendingCount == 0)
}
@Test func snapshotAndTransport() async throws {
  let mock = MockAlenaHubTransport(events: [event(1, "A"), event(2, "B")])
  let state = try await mock.fetchSnapshot()
  #expect(state == demo)
  #expect(Set(state.nodes.map(\.kind)) == Set(AlenaNodeKind.allCases))
  #expect(state.engines.count == 7 && state.blueprints.count == 4 && state.presets.count == 5)
  #expect(state.sessions.count == 2)
  for session in state.sessions {
    let messages = try #require(state.messagesBySession[session.id])
    #expect(messages.contains { $0.id == session.activeLeafMessageId })
    #expect(state.ledgers[session.id]?.sessionId == session.id)
    #expect(
      state.blueprints.contains { $0.id == session.blueprintId && $0.presetId == session.presetId })
  }
  #expect(
    state.messagesBySession.values.joined().flatMap(\.blocks).contains {
      $0.toolCall?.approvalState == .pending
    })
  var received: [AlenaStreamEvent] = []
  for try await value in mock.stream(lastEventId: "j:1") { received.append(value) }
  #expect(received == [event(2, "B")])
}
