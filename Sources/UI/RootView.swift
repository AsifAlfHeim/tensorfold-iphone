import SwiftUI

/// Reads the live window size, resolves the Duo posture, and picks the container. All state (tab, symbol, scroll
/// anchors) lives in `LayoutCoordinator`, above this switch, so folding or rotating swaps the container only.
struct RootView: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore

    var body: some View {
        GeometryReader { geo in
            shell
                .frame(width: geo.size.width, height: geo.size.height)
                .onAppear { layout.update(size: geo.size) }
                .onChange(of: geo.size) { _, new in layout.update(size: new) }
        }
        .background(Alena.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Alena.cyan)
    }

    @ViewBuilder private var shell: some View {
        switch layout.posture {
        case .compact, .portrait: tabShell
        case .landscape: railShell
        case .tabletop: tabletopShell
        }
    }

    private var selection: Binding<MissionControlTab> {
        Binding(get: { layout.nav.tab }, set: { layout.nav.tab = $0 })
    }

    @ViewBuilder private func screen(_ tab: MissionControlTab) -> some View {
        switch tab {
        case .fleet: FleetView()
        case .market: MarketView()
        case .shadow: ShadowLabView()
        case .news: NewsView()
        case .settings: SettingsView()
        }
    }

    // Folded and unfolded-portrait: bottom tab bar.
    private var tabShell: some View {
        TabView(selection: selection) {
            ForEach(MissionControlTab.allCases) { tab in
                screen(tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
        .toolbarBackground(Alena.bg, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    // Unfolded-landscape: side rail with a leader readout, three-column content.
    private var railShell: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Alena").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                    .padding(.bottom, 8)
                ForEach(MissionControlTab.allCases) { tab in
                    Button { layout.nav.tab = tab } label: {
                        Label(tab.title, systemImage: tab.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .foregroundStyle(layout.nav.tab == tab ? Color.black : Alena.text)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(layout.nav.tab == tab ? Alena.cyan : Color.clear))
                    }.buttonStyle(.plain)
                }
                Spacer()
                LeaderChip()
            }
            .padding(14).frame(width: 190).background(Alena.card)
            Rectangle().fill(Alena.hairline).frame(width: 1)
            screen(layout.nav.tab)
        }
    }

    // Half-folded: content above the hinge, controls below it.
    private var tabletopShell: some View {
        VStack(spacing: 0) {
            screen(layout.nav.tab).frame(maxHeight: .infinity)
            Rectangle().fill(Alena.hairline).frame(height: 1)
            HStack(spacing: 8) {
                ForEach(MissionControlTab.allCases) { tab in
                    Button { layout.nav.tab = tab } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.systemImage).font(.title3)
                            Text(tab.title).font(.caption2.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .foregroundStyle(layout.nav.tab == tab ? Color.black : Alena.text)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(layout.nav.tab == tab ? Alena.cyan : Alena.cardRaised))
                    }.buttonStyle(.plain)
                }
            }
            .padding(12).background(Alena.bg)
        }
    }
}

struct LeaderChip: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        let leader = store.fleet.leader
        VStack(alignment: .leading, spacing: 4) {
            Text("Leader").font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(leader?.displayName ?? "None").font(.subheadline.weight(.bold)).foregroundStyle(leader == nil ? Alena.red : Alena.green)
            Text(store.isDemo ? "Demo data" : "Live").font(.caption2).foregroundStyle(Alena.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
