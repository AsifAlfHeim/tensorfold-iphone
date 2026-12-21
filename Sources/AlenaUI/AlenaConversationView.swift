import AVKit
import AlenaCore
import SwiftUI

struct AlenaConversationView: View {
  @ObservedObject var store: AlenaAppStore
  var body: some View {
    let id = store.session.id
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 14) {
        suggestions
        if store.session.mode == .race {
          race
        } else {
          if store.path.isEmpty {
            Label("What shall we work on?", systemImage: "cat.fill").font(.title2.bold()).copper()
          }
          ForEach(store.path) { message in
            card(message).id(message.id)
          }
        }
      }.scrollTargetLayout()
    }.scrollPosition(
      id: Binding(
        get: { store.anchors[id] }, set: { if let value = $0 { store.anchors[id] = value } }))
  }
  var suggestions: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack {
        ForEach(store.data.suggestions.filter { !$0.dismissed }) { suggestion in
          HStack {
            Button(suggestion.title) {
              store.session.presetId = suggestion.actionPresetId
              store.submit(suggestion.summary)
            }
            Button("Dismiss", systemImage: "xmark") {
              if let i = store.data.suggestions.firstIndex(where: { $0.id == suggestion.id }) {
                store.data.suggestions[i].dismissed = true
              }
            }.labelStyle(.iconOnly)
          }.badge()
        }
      }
    }
  }
  var race: some View {
    let question = store.path.last { $0.role == .user }
    let replies = store.messages.filter { $0.role == .assistant && $0.parentId == question?.id }
    return ScrollView(.horizontal) {
      HStack(alignment: .top) {
        ForEach(replies) { reply in
          VStack {
            Button("Promote to thread") {
              store.session.activeLeafMessageId = reply.id
              store.changeMode(.orchestrated)
              store.anchors[store.session.id] = reply.id
            }.buttonStyle(.bordered)
            card(reply)
          }.frame(width: 285)
        }
        if replies.count < 2 { Text("Send a prompt to compare replies").frame(width: 230).copper() }
      }
    }.groupID("race.stage")
  }
  func card(_ message: AlenaMessageNode) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text(message.role == .user ? "You" : message.branchLabel ?? "Alena").font(.headline)
        Spacer()
        Menu {
          ForEach(store.data.presets) { preset in
            Button(preset.name) { store.fork(message, preset) }
          }
        } label: {
          Label("Fork", systemImage: "arrow.triangle.branch").font(.caption)
        }
        .accessibilityIdentifier("alena.fork.button")
      }
      if store.session.mode != .race {
        ForEach(store.dag.siblings(of: message.id)) { sibling in
          Button(sibling.branchLabel ?? "Other branch") {
            store.session.activeLeafMessageId = sibling.id
          }.badge()
        }
      }
      ForEach(message.blocks) { block in
        if store.streaming.contains(message.id) && block.kind == .text {
          StreamingText(text: block.text ?? "")
        } else {
          artifact(block)
        }
      }
      if let p = message.provenance {
        Button("Why Did It Say That?") {
          if !store.expanded.insert(message.id).inserted { store.expanded.remove(message.id) }
        }.badge().accessibilityIdentifier("alena.provenance.pill")
        if store.expanded.contains(message.id) {
          Text(
            [p.nodeName, p.modelId, p.engineId, p.presetId].compactMap { $0 }.joined(
              separator: " · ")
          ).font(.caption.monospaced())
          ForEach(p.injectedMemoryIds, id: \.self) { id in
            Text(store.data.memories.first { $0.id == id }?.content ?? "Forgotten fact").font(
              .caption)
          }
        }
      }
    }.copper()
  }
  @ViewBuilder func artifact(_ b: AlenaArtifactBlock) -> some View {
    switch b.kind {
    case .text: Text(b.text ?? "").textSelection(.enabled)
    case .thinking: DisclosureGroup("Thinking") { Text(b.text ?? "").foregroundStyle(.secondary) }
    case .codeDiff:
      ScrollView(.horizontal) {
        Text(b.text ?? "").font(.caption.monospaced()).foregroundStyle(.mint).textSelection(
          .enabled)
      }.padding(10).background(.black.opacity(0.4))
    case .toolCall:
      if let call = b.toolCall {
        VStack(alignment: .leading) {
          Label(call.summary, systemImage: "terminal")
          Text(call.diffPreview ?? call.argumentsJson).font(.caption.monospaced())
          if call.approvalState == .pending {
            HStack {
              Button("Approve") { store.decide(call.id, .approved) }.accessibilityIdentifier(
                "alena.approval.approve")
              Button("Reject", role: .destructive) { store.decide(call.id, .rejected) }
                .accessibilityIdentifier("alena.approval.reject")
            }.buttonStyle(.bordered)
          } else {
            Text(call.approvalState.rawValue.capitalized).badge()
          }
        }.copper()
      }
    default:
      VStack(alignment: .leading) {
        Label(
          b.text ?? b.kind.rawValue.capitalized,
          systemImage: b.kind == .audio
            ? "waveform" : b.kind == .video ? "film" : b.kind == .image ? "photo" : "paperclip")
        if !store.offline && !store.session.localOnly {
          if let link = b.previewUrl ?? (b.kind == .image ? b.sourceNodeUrl : nil),
            let url = URL(string: link)
          {
            AsyncImage(url: url) { image in
              image.resizable().scaledToFit()
            } placeholder: {
              Image(systemName: "photo")
            }.frame(maxHeight: 210)
          }
          if let link = b.hlsUrl ?? b.sourceNodeUrl, let url = URL(string: link) {
            if b.kind == .video || b.kind == .audio {
              VideoPlayer(player: AVPlayer(url: url)).frame(height: b.kind == .audio ? 80 : 180)
            } else {
              Link("Open attachment", destination: url)
            }
          }
        }
        ProgressView(value: b.progress)
      }.copper()
    }
  }
}
private struct StreamingText: View {
  let text: String
  @State private var count = 0
  var body: some View {
    Text(String(text.prefix(count))).task {
      while count < text.count && !Task.isCancelled {
        count += max(1, text.count / 24)
        try? await Task.sleep(for: .milliseconds(34))
      }
    }
  }
}
