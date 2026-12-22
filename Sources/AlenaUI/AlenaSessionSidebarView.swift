import AlenaCore
import SwiftUI

struct AlenaCompanion: View {
  @ObservedObject var store: AlenaAppStore
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("Duo ↔ iPad").bold()
        Spacer()
        Button("Handoff") { store.handoff() }
      }
      Picker("Companion role", selection: $store.role) {
        ForEach(AlenaCompanionRole.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
      }.pickerStyle(.segmented).accessibilityIdentifier("alena.companion.role")
    }.font(.caption)
  }
}
struct AlenaSessionSidebarView: View {
  @ObservedObject var store: AlenaAppStore
  var companion = true
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Sessions").font(.title3.bold())
        ForEach(store.data.sessions) { s in
          Button {
            store.activeID = s.id
            store.panel = .chat
            store.sessionsOpen = false
          } label: {
            VStack(alignment: .leading) {
              Text(s.title).font(.subheadline.bold()).multilineTextAlignment(.leading)
              Text(s.status.rawValue.capitalized).badge(s.status == .active ? .mint : .yellow)
            }.copper()
          }.foregroundStyle(store.activeID == s.id ? AlenaTheme.orange : Color.white)
        }
        Text("Blueprints").font(.headline)
        ForEach(store.data.blueprints) { b in
          Button {
            store.launch(b)
          } label: {
            Label(b.name, systemImage: b.iconName)
          }.font(.subheadline)
        }
        Divider()
        if companion { AlenaCompanion(store: store) }
        TextField("Optional Hub URL", text: $store.hubURL).textInputAutocapitalization(.never)
          .autocorrectionDisabled().textFieldStyle(.roundedBorder)
        SecureField("Hub Token", text: $store.hubToken)
          .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(
            .roundedBorder
          )
          .accessibilityIdentifier("alena.hub.token")
        Button("Connect / Refresh") {
          if store.connectedURL == store.hubURL {
            store.connectionRevision = UUID()
          } else {
            store.connectedURL = store.hubURL
          }
          if store.client == nil { store.notices.append("Enter a valid HTTP or HTTPS Hub URL") }
        }.disabled(store.offline)
        if !store.connectedURL.isEmpty { Button("Disconnect") { store.connectedURL = "" } }
      }
    }
  }
}
