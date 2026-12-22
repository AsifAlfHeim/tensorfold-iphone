import AlenaCore
import SwiftUI

struct AlenaModelMenu: View {
  @ObservedObject var store: AlenaAppStore
  let node: AlenaComputeNode
  var quick = false
  var body: some View {
    Menu {
      ForEach(node.availableModels) { model in
        Button(
          "\(model.name) · \(model.memoryGB.formatted()) GB · \(model.cachedOnDisk ? "Cached" : "Cold")"
        ) {
          store.load(model, on: node)
        }
      }
      Button("Unload", role: .destructive) {
        if store.lease({ try $0.unloadModel(nodeId: node.id) }) {
          store.post("nodes/\(node.id)/model", ["action": "unload"])
        }
      }
    } label: {
      Label(
        quick ? node.shortName : node.loadedModelId ?? "Idle",
        systemImage: "chevron.up.chevron.down"
      ).font(.caption.bold())
    }
    .accessibilityIdentifier("alena.node.dropdown." + node.id)
  }
}

struct AlenaClusterInspectorView: View {
  @ObservedObject var store: AlenaAppStore
  var s: AlenaSession { store.session }
  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if store.panel == .engines {
            Text("Cloud & CLI").font(.headline)
            ForEach(store.data.engines) { e in
              VStack(alignment: .leading) {
                selection(e.id, e.name, e.busySessionId, engine: true).disabled(s.localOnly)
                Text(e.defaultModel).foregroundStyle(.secondary)
                ProgressView(value: min(100, max(0, e.weeklyQuotaPercentUsed)), total: 100)
                Text("\(Int(e.weeklyQuotaPercentUsed))% weekly · \(e.availability.rawValue)").badge(
                  e.weeklyQuotaPercentUsed >= 90 ? .yellow : .mint)
                if e.chinaPeakActive
                  || (e.id.contains("deepseek") && DeepSeekPeakSchedule.isChinaPeakHours())
                {
                  Text("China peak hours").badge(.yellow)
                }
              }.copper()
            }
          } else {
            AlenaRDMATelemetryCard(store: store)
            Text("Compute nodes").font(.headline)
            ForEach(store.data.nodes) { node in
              VStack(alignment: .leading, spacing: 9) {
                selection(node.id, node.name, node.activeLeaseSessionId, engine: false)
                Text("\(node.freeMemoryGB.formatted()) / \(node.totalMemoryGB.formatted()) GB free")
                  .font(.caption.monospaced())
                AlenaModelMenu(store: store, node: node)
                Picker(
                  "Auto-unload",
                  selection: Binding(
                    get: { node.autoUnloadIdleMinutes ?? 0 },
                    set: { minutes in
                      if store.lease({
                        try $0.setAutoUnload(nodeId: node.id, minutes: minutes == 0 ? nil : minutes)
                      }) {
                        store.post(
                          "nodes/\(node.id)/policy",
                          ["autoUnloadIdleMinutes": minutes == 0 ? nil : minutes], method: "PATCH")
                      }
                    })
                ) {
                  ForEach([0, 5, 10, 15, 30, 60], id: \.self) {
                    Text($0 == 0 ? "Off" : "\($0) min").tag($0)
                  }
                }.pickerStyle(.menu)
              }.copper().id(node.id)
            }
          }
        }.font(.subheadline)
      }.onChange(of: store.focusNode, initial: true) { _, id in
        if let id { proxy.scrollTo(id, anchor: .top) }
      }
    }
  }
  func selection(_ id: String, _ name: String, _ owner: String?, engine: Bool) -> some View {
    let ids = engine ? s.selectedEngineIds : s.selectedNodeIds
    let next = ids.contains(id) ? ids.filter { $0 != id } : ids + [id]
    let busy = owner != nil && owner != s.id
    return VStack(alignment: .leading) {
      Button {
        store.select(
          nodes: engine ? s.selectedNodeIds : next, engines: engine ? next : s.selectedEngineIds)
      } label: {
        Label(name, systemImage: ids.contains(id) ? "checkmark.square.fill" : "square").bold()
      }
      Text(
        owner.map { key in "Busy (\(store.data.sessions.first{$0.id == key}?.title ?? key))" }
          ?? "Free"
      ).badge(busy ? .yellow : .mint)
      if busy {
        Button("Hard Swap") {
          store.select(
            nodes: engine ? s.selectedNodeIds : Array(Set(s.selectedNodeIds + [id])),
            engines: engine ? Array(Set(s.selectedEngineIds + [id])) : s.selectedEngineIds,
            swap: owner)
        }
      }
    }
  }
}
