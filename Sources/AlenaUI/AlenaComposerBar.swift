import AlenaCore
import SwiftUI

struct AlenaComposerBar: View {
  @ObservedObject var store: AlenaAppStore
  @ObservedObject var voice: VoiceChat
  var body: some View {
    VStack(spacing: 8) {
      AlenaMediaForgePanel(store: store)
      if let notice = voice.notices.first {
        Button(notice.title + " · " + notice.message) { voice.dismissNotice(notice.id) }.font(
          .caption)
      }
      HStack {
        Menu {
          ForEach(store.data.presets) { p in
            Button(p.name) {
              store.session.presetId = p.id
              store.changeMode(p.executionKind == .race ? .race : .orchestrated)
            }
          }
        } label: {
          Text(store.data.presets.first { $0.id == store.session.presetId }?.name ?? "Preset")
            .lineLimit(1).badge()
        }
        Spacer()
        Button {
          store.privacy()
        } label: {
          Label(
            store.session.localOnly ? "Local only" : "Allow cloud",
            systemImage: store.session.localOnly ? "lock.fill" : "lock.open")
        }.labelStyle(.iconOnly).accessibilityIdentifier("alena.localOnly.toggle")
        Button {
          store.reconnect()
        } label: {
          Label(
            "\(store.queue.pendingCount)", systemImage: store.offline ? "icloud.slash" : "icloud")
        }.accessibilityLabel("Offline queue, \(store.queue.pendingCount)")
      }
      HStack {
        Button {
          voice.micTapped()
        } label: {
          Image(systemName: voice.mode == .listening ? "stop.circle.fill" : "mic.fill").frame(
            width: 36, height: 40)
        }.accessibilityLabel("Voice").accessibilityIdentifier("alena.composer.voice")
        TextField("Ask Alena…", text: $store.draft, axis: .vertical).lineLimit(1...4)
          .accessibilityIdentifier("alena.composer.field")
        Button {
          if voice.mode == .listening { voice.micTapped() } else { store.submit(store.draft) }
        } label: {
          Image(systemName: "arrow.up.circle.fill").font(.title)
        }.accessibilityLabel("Send").accessibilityIdentifier("alena.composer.send")
      }
      if !voice.transcript.isEmpty { Text(voice.transcript).font(.caption) }
    }.copper()
  }
}
