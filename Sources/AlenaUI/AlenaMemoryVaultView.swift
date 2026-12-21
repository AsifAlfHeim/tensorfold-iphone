import AlenaCore
import SwiftUI

struct AlenaMemoryVaultView: View {
  @ObservedObject var store: AlenaAppStore
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text("Memory Vault").font(.title3.bold())
        Picker("Scope", selection: $store.scope) {
          ForEach(AlenaMemoryScope.allCases, id: \.self) {
            Text($0 == .appDev ? "App Dev" : $0.rawValue.capitalized).tag($0)
          }
        }.pickerStyle(.menu)
        HStack {
          TextField("Add a fact", text: $store.fact)
          Button("Add") {
            let memory = AlenaMemoryFact(scope: store.scope, content: store.fact)
            store.data.memories.append(memory)
            if !store.session.localOnly { store.post("memories", memory) }
            store.fact = ""
          }.disabled(store.fact.isEmpty)
        }
        ForEach($store.data.memories) { $memory in
          if memory.scope == store.scope {
            VStack {
              TextField("Fact", text: $memory.content, axis: .vertical)
                .onChange(of: memory.content) { _, _ in memory.updatedAt = Date() }
              HStack {
                Button(memory.pinned ? "Unpin" : "Pin") {
                  memory.pinned.toggle()
                  memory.updatedAt = Date()
                }
                Spacer()
                Button("Save") {
                  if !store.session.localOnly {
                    store.post("memories/" + memory.id, memory, method: "PATCH")
                  }
                }
                Button("Forget", role: .destructive) {
                  let id = memory.id
                  if !store.session.localOnly {
                    store.post("memories/" + id, [String: String](), method: "DELETE")
                  }
                  store.data.memories.removeAll { $0.id == id }
                }
              }
            }.copper()
          }
        }
        VStack(alignment: .leading) {
          Text("Communication style").font(.headline)
          Picker("Brevity", selection: $store.data.styleProfile.brevity) {
            ForEach(AlenaBrevity.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
          }
          Text("Directness")
          Slider(value: $store.data.styleProfile.directness)
          Toggle("Prefer tables", isOn: $store.data.styleProfile.preferTables)
          Toggle("Code first", isOn: $store.data.styleProfile.preferCodeFirst)
          if store.client != nil && !store.session.localOnly {
            Button("Sync style") {
              store.post("style-profile", store.data.styleProfile, method: "PATCH")
            }
          }
        }.copper()
        let l =
          store.data.ledgers[store.session.id] ?? AlenaSessionLedger(sessionId: store.session.id)
        VStack(alignment: .leading) {
          Text("Session ledger").font(.headline)
          Text("\(l.inputTokens) in · \(l.outputTokens) out")
          Text(
            "\(l.avgTokensPerSec.formatted()) tok/s · \(l.mediaRenderSeconds.formatted())s media")
          Text(l.estimatedCostUsd.formatted(.currency(code: "USD").precision(.fractionLength(4))))
        }.font(.caption.monospaced()).copper()
      }.font(.subheadline).textFieldStyle(.roundedBorder)
    }.groupID("memory.vault")
  }
}
