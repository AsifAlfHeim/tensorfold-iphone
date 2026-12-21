import AlenaCore
import SwiftUI

enum AlenaPanel: String, CaseIterable { case chat, nodes, engines, memory }

@MainActor final class AlenaAppStore: ObservableObject {
  @Published var data = AlenaDemoCluster.makeDefaultSnapshot()
  @Published var activeID = ""
  @Published var drafts = [String: String]()
  @Published var anchors = [String: String]()
  @Published var panel = AlenaPanel.chat
  @Published var sessionsOpen = false
  @Published var focusNode: String?
  @Published var expanded = Set<String>()
  @Published var scope = AlenaMemoryScope.global
  @Published var fact = ""
  @Published var notices = [String]()
  @Published var offline = false
  private var privateQueueIDs = Set<String>()
  @Published var queue = AlenaOfflineQueue()
  @Published var hubURL = ProcessInfo.processInfo.environment["ALENA_HUB_URL"] ?? ""
  @Published var connectedURL = ProcessInfo.processInfo.environment["ALENA_HUB_URL"] ?? ""
  @Published var streaming = Set<String>()
  var index: Int { data.sessions.firstIndex { $0.id == activeID } ?? 0 }
  var session: AlenaSession {
    get { data.sessions[index] }
    set { data.sessions[index] = newValue }
  }
  var draft: String {
    get { drafts[session.id] ?? "" }
    set { drafts[session.id] = newValue }
  }
  var messages: [AlenaMessageNode] { data.messagesBySession[session.id] ?? [] }
  var dag: AlenaChatDAG { .init(messages: messages) }
  var path: [AlenaMessageNode] {
    dag.activePath(leafId: session.activeLeafMessageId ?? messages.last?.id ?? "")
  }
  var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad-pro-13" : "iphone-duo" }
  var role: AlenaCompanionRole {
    get { session.companionRoles[device] ?? (device == "iphone-duo" ? .controller : .stage) }
    set {
      session.companionRoles[device] = newValue
      post(
        "sessions/\(session.id)/companion-role", ["deviceId": device, "role": newValue.rawValue])
    }
  }
  init() { activeID = data.sessions.first?.id ?? "" }
  func handoff() {
    let peer = device == "iphone-duo" ? "ipad-pro-13" : "iphone-duo"
    role = .stage
    session.companionRoles[peer] = .controller
    post("sessions/\(session.id)/companion-role", ["deviceId": peer, "role": "controller"])
    notices.append("Controller → \(peer)")
  }
  var client: LiveAlenaHubClient? {
    guard !offline, let url = URL(string: connectedURL), url.host != nil,
      ["http", "https"].contains(url.scheme)
    else { return nil }
    return LiveAlenaHubClient(baseURL: url)
  }
  func observeHub() async {
    guard let client else { return }
    await sync()
    var cursor: String?
    while !Task.isCancelled {
      do {
        for try await event in client.stream(lastEventId: cursor) {
          guard !Task.isCancelled else { return }
          cursor = event.id
          switch event.kind {
          case .token, .thinking:
            if let delta = event.textDelta {
              var history = data.messagesBySession[event.sessionId] ?? []
              if let i = history.firstIndex(where: { $0.id == event.messageId }) {
                let kind: AlenaArtifactKind = event.kind == .token ? .text : .thinking
                if let j = history[i].blocks.lastIndex(where: { $0.kind == kind }) {
                  history[i].blocks[j].text = (history[i].blocks[j].text ?? "") + delta
                } else {
                  history[i].blocks.append(.init(kind: kind, text: delta))
                }
                data.messagesBySession[event.sessionId] = history
              } else {
                await sync()
              }
            }
          case .nodeTelemetry, .leaseUpdated:
            let state = try await client.fetchSnapshot()
            guard !Task.isCancelled else { return }
            data.nodes = state.nodes
            data.engines = state.engines
          default: await sync()
          }
        }
      } catch {
        if !Task.isCancelled && notices.last != "Hub disconnected · retrying" {
          notices.append("Hub disconnected · retrying")
        }
      }
      try? await Task.sleep(for: .seconds(5))
    }
  }
  func sync() async {
    guard let client else { return }
    do {
      let state = try await client.fetchSnapshot()
      guard !Task.isCancelled, !state.sessions.isEmpty, !offline else { return }
      let local = data.sessions.filter { $0.localOnly }
      let histories = data.messagesBySession
      data = state
      for session in local {
        if let i = data.sessions.firstIndex(where: { $0.id == session.id }) {
          data.sessions[i] = session
        } else {
          data.sessions.append(session)
        }
        data.messagesBySession[session.id] = histories[session.id]
      }
      if !state.sessions.contains(where: { $0.id == activeID }) { activeID = session.id }
    } catch { notices.append("Hub unavailable · keeping local workspace") }
  }
  private var requests: Task<Void, Never>?
  func post<T: Encodable>(_ path: String, _ body: T, method: String = "POST") {
    guard let client else { return }
    let destination = connectedURL
    let previous = requests
    requests = Task {
      await previous?.value
      guard destination == connectedURL, !offline else { return }
      do { try await client.send(method, path: path, body: body) } catch {
        notices.append("Couldn’t sync \(path)")
      }
    }
  }
  func lease(_ action: (inout AlenaLeaseManager) throws -> Void) -> Bool {
    var manager = AlenaLeaseManager(
      nodes: data.nodes, engines: data.engines, sessions: data.sessions)
    do {
      try action(&manager)
      data.nodes = manager.table.nodes
      data.engines = manager.table.engines
      return true
    } catch {
      notices.append("Resource unavailable · check leases and gaming status")
      return false
    }
  }
  func load(_ model: AlenaModelDescriptor, on node: AlenaComputeNode) {
    var nodes = data.nodes
    guard let i = nodes.firstIndex(where: { $0.id == node.id }),
      let j = nodes[i].availableModels.firstIndex(where: { $0.id == model.id })
    else { return }
    // Simulate staging a cold model before asking the lease manager to validate memory.
    nodes[i].availableModels[j].cachedOnDisk = true
    var manager = AlenaLeaseManager(nodes: nodes, engines: data.engines, sessions: data.sessions)
    do {
      try manager.loadModel(nodeId: node.id, modelId: model.id)
      data.nodes = manager.table.nodes
      post(
        "nodes/\(node.id)/model",
        ["action": node.loadedModelId == nil ? "load" : "swap", "modelId": model.id])
    } catch { notices.append("Cannot load \(model.name) · check available memory") }
  }
  func select(nodes: [String], engines: [String], swap: String? = nil) {
    let s = session
    guard
      lease({ m in
        if let swap {
          try m.hardSwap(
            from: swap, to: s.id, nodeIds: nodes, engineIds: engines, localOnly: s.localOnly)
        } else {
          try m.acquire(sessionId: s.id, nodeIds: nodes, engineIds: engines, localOnly: s.localOnly)
        }
      })
    else { return }
    if let i = data.sessions.firstIndex(where: { $0.id == swap }) {
      data.sessions[i].status = .paused
      post("sessions/\(data.sessions[i].id)/pause", ["mode": "hard"])
    }
    session.selectedNodeIds = nodes
    session.selectedEngineIds = engines
    session.status = .active
    post("sessions/\(s.id)", session, method: "PATCH")
  }
  func pause() {
    let s = session
    if s.status == .active {
      _ = lease { $0.softPause(sessionId: s.id) }
      session.status = .paused
      post("sessions/\(s.id)/pause", ["mode": "soft"])
    } else if lease({ try $0.resume(sessionId: s.id) }) {
      session.status = .active
      post("sessions/\(s.id)/resume", [String: String]())
    }
  }
  func privacy() {
    session.localOnly.toggle()
    if session.localOnly && !session.selectedEngineIds.isEmpty {
      session.selectedEngineIds = []
      for i in data.engines.indices where data.engines[i].busySessionId == session.id {
        data.engines[i].busySessionId = nil
        data.engines[i].availability = .free
      }
      notices.append("Local only · cloud engines deselected")
    }
    post("sessions/\(session.id)", session, method: "PATCH")
  }
  func launch(_ b: AlenaSessionBlueprint) {
    let s = AlenaSession(
      title: b.name, status: .idle, mode: b.mode, localOnly: b.localOnly, presetId: b.presetId,
      blueprintId: b.id, selectedNodeIds: b.nodeIds,
      selectedEngineIds: b.localOnly ? [] : b.engineIds)
    data.sessions.append(s)
    activeID = s.id
    sessionsOpen = false
    panel = .chat
    post("sessions", s)
    pause()
  }
  func submit(_ text: String) {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if session.status != .active {
      notices.append("Resume this session before sending")
      draft = text
      return
    }
    draft = ""
    panel = .chat
    let item = AlenaQueuedPrompt(sessionId: session.id, text: text, presetId: session.presetId)
    if offline {
      if session.localOnly { privateQueueIDs.insert(item.id) }
      queue.enqueue(item)
      notices.append("Saved in offline queue")
    } else {
      run(item)
    }
  }
  func reconnect() {
    offline.toggle()
    if !offline { for item in queue.drainForSync() { run(item) } }
  }
  func changeMode(_ mode: AlenaSessionMode) {
    session.mode = mode
    panel = .chat
    post("sessions/\(session.id)", session, method: "PATCH")
  }
  func fork(_ message: AlenaMessageNode, _ preset: AlenaPreset) {
    guard !offline, session.status == .active else {
      notices.append("Resume and go online before re-running")
      return
    }
    guard let question = dag.activePath(leafId: message.id).last(where: { $0.role == .user }) else {
      return
    }
    session.presetId = preset.id
    run(
      .init(sessionId: session.id, text: question.blocks.first?.text ?? "", presetId: preset.id),
      from: question.id)
  }
  private func run(_ item: AlenaQueuedPrompt, from: String? = nil) {
    let id = item.sessionId
    guard let i = data.sessions.firstIndex(where: { $0.id == id }) else {
      queue.enqueue(item)
      return
    }
    var s = data.sessions[i]
    if privateQueueIDs.remove(item.id) != nil { s.localOnly = true }
    let preset = data.presets.first { $0.id == item.presetId }
    var history = data.messagesBySession[id] ?? []
    let question = from ?? item.id
    if from == nil {
      history.append(
        .init(
          id: question, sessionId: id, parentId: s.activeLeafMessageId, role: .user,
          blocks: [.init(kind: .text, text: item.text)]))
      if !s.localOnly { post("sessions/\(id)/messages", item) }
    } else if !s.localOnly {
      post("sessions/\(id)/fork", ["fromMessageId": question, "presetId": item.presetId ?? ""])
    }
    var graph = AlenaChatDAG(messages: history)
    let nodes = data.nodes.filter {
      s.selectedNodeIds.contains($0.id) && $0.online && !$0.gamingFlag
    }
    let engines = data.engines.filter { !s.localOnly && s.selectedEngineIds.contains($0.id) }
    let memories = AlenaMemoryVault(facts: data.memories).topRelevant(for: item.text).map(\.id)
    var ledger = data.ledgers[id] ?? .init(sessionId: id)
    ledger.inputTokens += max(1, item.text.count / 4)
    let count = s.mode == .race ? max(2, nodes.count + engines.count) : 1
    for n in 0..<count {
      let engine = engines.indices.contains(n - nodes.count) ? engines[n - nodes.count] : nil
      let node = engine == nil ? (nodes.indices.contains(n) ? nodes[n] : nodes.first) : nil
      let name = engine?.name ?? node?.name ?? "Duo"
      let model = engine?.defaultModel ?? node?.loadedModelId ?? "On-device"
      let label = s.mode == .race ? "\(n+1) · \(name)" : preset?.name ?? "Daily Brain"
      guard var reply = graph.fork(from: question, branchLabel: label) else { continue }
      var answer =
        n == 0
        ? "Start with a small prototype for “\(item.text)”. Verify the primary path, then measure latency."
        : "For “\(item.text)”, define a success metric first. Compare a baseline with one alternative."
      if data.styleProfile.brevity == .concise {
        answer = String(answer.prefix(while: { $0 != "." })) + "."
      }
      reply.blocks = [
        .init(kind: .thinking, text: "\(label) · \(memories.count) relevant memories"),
        .init(kind: .text, text: answer),
      ]
      if preset?.executionKind == .parallelMultimodal {
        for kind in [AlenaArtifactKind.image, .audio, .video] {
          reply.blocks.append(.init(kind: kind, text: item.text, progress: 0.65))
        }
      }
      if item.text.lowercased().contains("test") {
        reply.blocks.append(
          .init(kind: .toolCall, toolCall: .init(toolName: "shell.run", summary: "Run swift test")))
      }
      reply.provenance = .init(
        nodeId: node?.id, nodeName: name, modelId: model, presetId: item.presetId,
        engineId: engine?.id, injectedMemoryIds: memories, tokensPerSec: 52, latencyMs: 320)
      history.append(reply)
      data.sessions[i].activeLeafMessageId = reply.id
      ledger.outputTokens += answer.count / 4
      ledger.avgTokensPerSec = 52
      let participant = engine?.id ?? node?.id ?? "node_duo"
      var usage = ledger.byParticipant[participant] ?? AlenaLedgerEntry()
      usage.inputTokens += max(1, item.text.count / 4)
      usage.outputTokens += answer.count / 4
      usage.avgTokensPerSec = 52
      usage.estimatedCostUsd += engine == nil ? 0 : 0.002
      ledger.byParticipant[participant] = usage
      if engine != nil { ledger.estimatedCostUsd += 0.002 }
      animate(reply, session: s, name: name, model: model)
    }
    data.messagesBySession[id] = history
    data.ledgers[id] = ledger
    anchors[id] = history.last?.id
  }
  private func animate(
    _ reply: AlenaMessageNode, session: AlenaSession, name: String, model: String
  ) {
    let id = reply.id
    streaming.insert(id)
    Task {
      var state = AlenaJobActivityAttributes.ContentState(
        sessionTitle: session.title, jobKind: "Preview", nodeName: name, modelName: model,
        progress: 0, tokensPerSec: 52, statusText: "Generating")
      if !TFUITesting.isOn {
        await AlenaLiveActivityManager.startOrUpdate(jobId: id, sessionId: session.id, state: state)
      }
      try? await Task.sleep(for: .seconds(1))
      streaming.remove(id)
      if let i = data.messagesBySession[session.id]?.firstIndex(where: { $0.id == id }) {
        if let blocks = data.messagesBySession[session.id]?[i].blocks {
          for j in blocks.indices { data.messagesBySession[session.id]?[i].blocks[j].progress = 1 }
        }
      }
      state.progress = 1
      state.statusText = "Complete"
      await AlenaLiveActivityManager.end(jobId: id, finalState: state)
    }
  }
  func decide(_ id: String, _ decision: AlenaApprovalState) {
    var history = messages
    for i in history.indices {
      for j in history[i].blocks.indices where history[i].blocks[j].toolCall?.id == id {
        history[i].blocks[j].toolCall?.approvalState = decision
        history[i].blocks[j].toolCall?.decidedAt = Date()
      }
    }
    data.messagesBySession[session.id] = history
    post("approvals/" + id, ["decision": decision.rawValue])
  }
}
