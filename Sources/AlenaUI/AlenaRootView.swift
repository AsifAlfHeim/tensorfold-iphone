import AlenaCore
import SwiftUI

struct AlenaRootView: View {
  let model: AppModel
  @ObservedObject var store: AlenaAppStore
  @ObservedObject private var place: TFPlaceState
  @Environment(\.horizontalSizeClass) private var sizeClass
  let previewPosture: TFHingePosture?
  init(model: AppModel, store: AlenaAppStore, previewPosture: TFHingePosture? = nil) {
    self.model = model
    self.store = store
    self.place = model.place
    self.previewPosture = previewPosture
  }
  var body: some View {
    GeometryReader { geo in
      let inset = geo.safeAreaInsets
      let window = TFWindowSize(
        width: Double(geo.size.width + inset.leading + inset.trailing),
        height: Double(geo.size.height + inset.top + inset.bottom))
      let posture = previewPosture ?? place.posture
      let choice = resolve(window, posture)
      let pad = window.width >= 1000 || UIDevice.current.userInterfaceIdiom == .pad
      let table = choice.kind == .tabletop || posture == .halfOpen && choice.kind == .landscape
      let compact = choice.kind == .compact || (window.minSide < 460 && posture == nil && !pad)
      let title =
        pad
        ? "iPad Stage" : table ? "Tabletop" : compact ? "Compact" : choice.kind.rawValue.capitalized
      VStack(spacing: 8) {
        header(title)
        if let banner = store.notices.first {
          Button {
            store.notices.removeFirst()
          } label: {
            Label(banner, systemImage: "xmark.circle")
          }.badge(.yellow).accessibilityIdentifier("alena.banner.inline")
        }
        if pad {
          stage(geo.size.width).groupID("ipad.stage")
        } else if table {
          VStack {
            AlenaConversationView(store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
          }.frame(height: max(95, geo.size.height / 2 - 72)).groupID("tabletop.stage")
          Divider().overlay(AlenaTheme.orange)
          ScrollView {
            VStack {
              composer
              controls
              tabs
              if store.panel != .chat { inspector.frame(height: 240) }
              ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                  ForEach(store.data.nodes) { node in
                    AlenaModelMenu(store: store, node: node, quick: true).padding(6)
                  }
                }
              }
              AlenaCompanion(store: store)
              AlenaTelemetryRibbon(store: store, compact: true)
              if store.panel == .chat { AlenaRDMATelemetryCard(store: store) }
            }
          }.groupID("tabletop.deck")
        } else if choice.kind == .landscape && !compact {
          HStack(alignment: .top) {
            VStack {
              tabs
              AlenaSessionSidebarView(store: store)
            }.frame(width: geo.size.width * 0.29)
            Divider()
            VStack {
              AlenaTelemetryRibbon(store: store)
              main
            }
          }
        } else {
          AlenaTelemetryRibbon(store: store, compact: compact)
          if !compact {
            Text(store.session.title).font(.title3.bold()).frame(
              maxWidth: .infinity, alignment: .leading)
          }
          tabs
          main
        }
      }.padding(.horizontal, compact ? 10 : 16).padding(.vertical, 6)
        .overlay(alignment: .topLeading) {
          TFUITestReadouts(
            layout: choice.kind, posture: posture,
            workspace: window.minSide >= TFLayoutPlan.workspaceShortSide
              && geo.size.width >= CGFloat(TFLayoutPlan.workspaceShortSide))
        }
        .onChange(of: choice, initial: true) { _, new in place.layoutSettled(new) }
    }
    .background {
      TFHingeObserver { reading in place.hingeMoved(to: reading) }.allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .background(AlenaTheme.canvas.ignoresSafeArea())
    .groupID("root")
    .sheet(isPresented: $store.sessionsOpen) {
      AlenaSessionSidebarView(store: store).padding().presentationDragIndicator(.visible)
        .background(AlenaTheme.canvas)
    }
    .preferredColorScheme(.dark).tint(AlenaTheme.orange)
    .task(id: store.offline ? "" : store.connectedURL + store.connectionRevision.uuidString) {
      await store.observeHub()
    }
  }
  func resolve(_ window: TFWindowSize, _ posture: TFHingePosture?) -> TFLayoutTracker.Choice {
    var choice = place.layout.choose(
      window: window, posture: posture, isTyping: false, windowIsAuthoritative: true)
    #if DEBUG
      if let forced = TFDebugLayout.kind { choice.kind = forced }
    #endif
    return choice
  }
  func header(_ title: String) -> some View {
    HStack {
      Button {
        store.sessionsOpen = true
      } label: {
        Label("Alena", systemImage: "cat.fill").font(.headline)
      }
      .accessibilityIdentifier("alena.session.switcher")
      Text(title).badge().accessibilityIdentifier("alena.posture.badge")
      Spacer()
      if title != "Tabletop" { controls }
    }.lineLimit(1).minimumScaleFactor(0.75)
  }
  var controls: some View {
    HStack {
      Button {
        store.pause()
      } label: {
        let active = store.session.status == .active
        Label(active ? "Pause" : "Resume", systemImage: active ? "pause.fill" : "play.fill")
      }.labelStyle(.iconOnly).frame(minWidth: 32, minHeight: 36).accessibilityIdentifier(
        "alena.session.pauseToggle")
      Button {
        store.changeMode(store.session.mode == .race ? .orchestrated : .race)
        store.panel = .chat
      } label: {
        Text(store.session.mode == .race ? "Race" : "Orchestrated").badge()
      }
      .accessibilityIdentifier("alena.mode.toggle")
    }
  }
  var tabs: some View {
    HStack(spacing: 1) {
      ForEach(AlenaPanel.allCases, id: \.self) { panel in
        Button {
          store.panel = panel
        } label: {
          Text(panel.rawValue.capitalized).font(.caption.bold()).minimumScaleFactor(0.7).lineLimit(
            1
          ).frame(maxWidth: .infinity, minHeight: 32)
            .foregroundStyle(store.panel == panel ? Color.black : Color.secondary)
            .background(store.panel == panel ? AlenaTheme.orange : Color.clear, in: Capsule())
        }.accessibilityIdentifier("alena.tab." + panel.rawValue)
      }
    }.padding(3).background(AlenaTheme.card, in: Capsule())
  }
  var composer: some View { AlenaComposerBar(store: store, voice: model.voice) }
  @ViewBuilder var inspector: some View {
    if store.panel == .memory {
      AlenaMemoryVaultView(store: store)
    } else {
      AlenaClusterInspectorView(store: store)
    }
  }
  var main: some View {
    VStack {
      if store.panel == .chat { AlenaConversationView(store: store) } else { inspector }
      composer
    }
  }
  @ViewBuilder func stage(_ width: CGFloat) -> some View {
    if width >= 900 && sizeClass != .compact {
      HStack(alignment: .top, spacing: 14) {
        AlenaSessionSidebarView(store: store, companion: false).frame(width: width * 0.20)
        Divider()
        VStack {
          AlenaTelemetryRibbon(store: store)
          AlenaConversationView(store: store)
          composer
        }
        Divider()
        VStack {
          tabs
          inspector
          AlenaCompanion(store: store)
        }.frame(width: width * 0.28)
      }
    } else {
      AlenaTelemetryRibbon(store: store, compact: true)
      tabs
      main
    }
  }
}
