import AlenaCore
import SwiftUI

struct AlenaRDMATelemetryCard: View {
  @ObservedObject var store: AlenaAppStore
  var body: some View {
    let t = store.rdmaTelemetry
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("TB5 · " + t.tb5LinkState.rawValue).badge(
          t.tb5LinkState == .connected ? .mint : .yellow)
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise") {
          Task { await store.refreshCluster() }
        }.labelStyle(.iconOnly).disabled(store.client == nil)
      }
      Text("RDMA · \(t.tb5BandwidthGbps.formatted()) Gbps").font(.headline)
      Text("\(t.combinedUsedMemoryGB.formatted()) / \(t.combinedTotalMemoryGB.formatted()) GB")
      GeometryReader { geo in
        let share = t.studioMemoryTotalGB / max(1, t.combinedTotalMemoryGB)
        HStack(spacing: 3) {
          ProgressView(value: t.studioMemoryUsedGB, total: t.studioMemoryTotalGB)
            .frame(width: max(0, geo.size.width - 3) * CGFloat(share))
          ProgressView(value: t.m5ProMemoryUsedGB, total: t.m5ProMemoryTotalGB).tint(.mint)
        }
      }.frame(height: 5)
      HStack {
        Text("Studio \(t.studioMemoryTotalGB.formatted()) GB").foregroundStyle(AlenaTheme.orange)
        Spacer()
        Text("M5 Pro \(t.m5ProMemoryTotalGB.formatted()) GB").foregroundStyle(.mint)
      }
      Text(t.loadedModelId ?? "Unloaded").font(.caption.monospaced())
      Label(
        t.exclusiveLeaseSessionId.map { "Dual lock · " + $0 } ?? "Dual lock free",
        systemImage: t.exclusiveLeaseSessionId == nil ? "lock.open" : "lock.fill")
      Text("\(t.tokensPerSec.formatted()) tok/s").bold()
      if let seconds = t.autoUnloadRemainingSeconds {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
          let remaining = max(0, seconds - max(0, Int(tick.date.timeIntervalSince(t.updatedAt))))
          Text("Auto-unload · \(remaining / 60)m \(remaining % 60)s")
        }
      }
      HStack {
        Button("Soft Pause") { store.swapRDMA(.softPause) }
        Button("Hard Swap") { store.swapRDMA(.hardSwap) }
      }.buttonStyle(.bordered).controlSize(.small)
      Divider()
      Toggle(
        "GAMING.flag",
        isOn: Binding(
          get: { store.gamingFlag.active },
          set: { _ in store.toggleGaming() }))
    }.font(.caption.monospacedDigit()).copper().groupID("rdma.card")
  }

}

struct AlenaMediaForgePanel: View {
  @ObservedObject var store: AlenaAppStore
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if store.gamingFlag.active {
        Button("GAMING.flag · Forge paused") { store.toggleGaming() }
          .badge(.yellow).accessibilityIdentifier("alena.forge.gamingPill")
      }
      HStack(spacing: 4) {
        ForEach(MediaForgeKind.allCases, id: \.self) { kind in
          Button(kind.rawValue.capitalized) { store.forgeKind = kind }
            .badge(store.forgeKind == kind ? AlenaTheme.orange : .secondary)
            .accessibilityAddTraits(store.forgeKind == kind ? .isSelected : [])
            .accessibilityIdentifier("alena.forge.mode." + kind.rawValue)
        }
        Spacer()
        Button("Preview", systemImage: "wand.and.stars") { store.previewForge() }
          .labelStyle(.titleOnly).font(.caption.bold()).disabled(store.activeForgeProgress != nil)
      }
      HStack {
        Text("ROGSTER").foregroundStyle(.secondary)
        if store.forgeKind != .audio {
          chip("Aspect", $store.forgeAspectRatio, ["1:1", "16:9", "9:16", "4:3"])
        } else {
          chip("Voice", $store.forgeVoicePreset, ["alena_warm", "studio_neutral", "narrator"])
        }
        if store.forgeKind != .image {
          Menu("\(store.forgeDurationSeconds)s") {
            ForEach([4, 8, 15], id: \.self) { n in
              Button("\(n)s") { store.forgeDurationSeconds = n }
            }
          }.badge()
        }
      }
      if let p = store.activeForgeProgress {
        ProgressView(value: p.progress)
        Text(
          "Step \(p.step)/\(p.totalSteps) · ETA \(Int(p.etaSeconds.rounded(.up)))s · VRAM \(p.vramUsedGB, specifier: "%.1f")/12 GB"
        )
      }
    }.font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
      .groupID("forge.panel")
  }

  private func chip(_ name: String, _ selection: Binding<String>, _ values: [String]) -> some View {
    Menu(selection.wrappedValue) {
      Picker(name, selection: selection) {
        ForEach(values, id: \.self) { Text($0) }
      }
    }.badge()
  }
}
