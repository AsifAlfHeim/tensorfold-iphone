import AlenaCore
import SwiftUI

struct AlenaTelemetryRibbon: View {
  @ObservedObject var store: AlenaAppStore
  var compact = false
  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack {
        ForEach(store.data.nodes) { node in
          Button {
            store.focusNode = node.id
            store.panel = .nodes
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 5) {
                Circle().fill(node.online ? AlenaTheme.green : AlenaTheme.red).frame(
                  width: 6, height: 6)
                Text(node.shortName).bold()
                Text("\(Int(node.totalMemoryGB))GB").monospacedDigit()
                if node.gamingFlag { Text("GAMING").badge(.yellow) }
              }
              if !compact {
                Text("\(Int(node.freeMemoryGB)) GB free · \(node.loadedModelId ?? "Idle")")
                  .foregroundStyle(.secondary).lineLimit(1)
              }
            }.font(.caption).padding(9).background(
              AlenaTheme.card, in: RoundedRectangle(cornerRadius: 11))
          }.buttonStyle(.plain).accessibilityIdentifier("alena.node." + node.id)
        }
      }
    }.groupID("telemetry.ribbon")
  }
}
