import SwiftUI

/// Reads the live window size, resolves the Duo posture, and picks the container. All state (tab, symbol, scroll
/// anchors) lives in `LayoutCoordinator`, above this switch, so folding or rotating swaps the container only.
struct RootView: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    /// Owned here, above the posture switch, so filters/expansions/drafts survive folds and rotations.
    @StateObject private var ui = UIState()

    var body: some View {
        GeometryReader { geo in
            shell
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay { ToastOverlay() }
                .environmentObject(ui)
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
        case .portfolio: PortfolioView()
        case .shadow: ShadowLabView()
        case .news: NewsView()
        case .settings: SettingsView()
        }
    }

    // Folded and unfolded-portrait: bottom tab bar.
    private var tabShell: some View {
        TabView(selection: selection) {
            ForEach(MissionControlTab.allCases) { tab in
                VStack(spacing: 0) {
                    HeaderBar(tab: tab)
                    screen(tab)
                }
                .tabItem {
                    Label(tab.title, systemImage: tab.systemImage)
                        .accessibilityIdentifier("alena.tab.\(tab.rawValue)")
                }
                .tag(tab)
                .accessibilityIdentifier("alena.screen.\(tab.rawValue)")
            }
        }
        .toolbarBackground(Alena.bg, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    // Landscape (folded 678x466 and unfolded 951x669): side rail + multi-column content pane.
    private var railShell: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Alena").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    RefreshButton()
                }
                .padding(.bottom, 6)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(MissionControlTab.allCases) { tab in
                            NavItemButton(tab: tab, selected: layout.nav.tab == tab, style: .rail) { layout.nav.tab = tab }
                        }
                    }
                }
                Spacer(minLength: 4)
                LeaderChip()
            }
            .padding(12).frame(width: 196).background(Alena.card)
            Rectangle().fill(Alena.hairline).frame(width: 1)
            screen(layout.nav.tab)
        }
    }

    // Tabletop (half-open): top pane = live telemetry summary + content; bottom pane = reachable controls.
    private var tabletopShell: some View {
        VStack(spacing: 0) {
            TelemetryStrip()
            screen(layout.nav.tab).frame(maxHeight: .infinity)
            Rectangle().fill(Alena.hairline).frame(height: 1)
            HStack(spacing: 8) {
                ForEach(MissionControlTab.allCases) { tab in
                    NavItemButton(tab: tab, selected: layout.nav.tab == tab, style: .tile) { layout.nav.tab = tab }
                }
                RefreshButton()
            }
            .padding(.horizontal, 12).padding(.vertical, 10).background(Alena.bg)
        }
    }
}

/// One navigation control used by the rail and the tabletop dock. Full-area hit target, >= 44pt tall.
struct NavItemButton: View {
    enum Style { case rail, tile }
    let tab: MissionControlTab
    let selected: Bool
    let style: Style
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                switch style {
                case .rail:
                    Label(tab.title, systemImage: tab.systemImage)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                case .tile:
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage).font(.title3)
                        Text(tab.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
            }
            .foregroundStyle(selected ? Color.black : Alena.text)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Alena.cyan : (style == .tile ? Alena.cardRaised : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("alena.tab.\(tab.rawValue)")
    }
}

/// Top header for tab-bar layouts: screen title, live/demo pill, refresh.
struct HeaderBar: View {
    @EnvironmentObject private var store: MissionControlStore
    let tab: MissionControlTab
    var body: some View {
        HStack(spacing: 10) {
            Text(tab.title).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            Badge(text: store.isDemo ? "Demo" : "Live", color: store.isDemo ? Alena.amber : Alena.green)
            Spacer(minLength: 8)
            if store.snapshot.fetchedAt != .distantPast {
                Text(store.snapshot.fetchedAt.shortClock).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
                    .lineLimit(1)
            }
            RefreshButton()
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Alena.bg)
    }
}

/// Tabletop top-pane summary: leader, counts, last update at a glance.
struct TelemetryStrip: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        let fleet = store.fleet
        let pnl = store.snapshot.positions.reduce(0) { $0 + $1.unrealizedPnL }
        HStack(spacing: 16) {
            item("Leader", fleet.leader?.displayName ?? "None", fleet.leader == nil ? Alena.red : Alena.green)
            item("Up", "\(fleet.entries.filter { $0.role != .down }.count)/\(fleet.entries.count)", Alena.text)
            item("Open P&L", Fmt.money(pnl), pnlColor(pnl))
            item("Updated", store.snapshot.fetchedAt == .distantPast ? "—" : store.snapshot.fetchedAt.shortClock, Alena.textMuted)
            Spacer(minLength: 0)
            Badge(text: store.isDemo ? "Demo" : "Live", color: store.isDemo ? Alena.amber : Alena.green)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Alena.card)
        .accessibilityElement(children: .combine)
    }
    private func item(_ k: String, _ v: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                .foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct LeaderChip: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        let leader = store.fleet.leader
        VStack(alignment: .leading, spacing: 4) {
            Text("Leader").font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
            Text(leader?.displayName ?? "None").font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(leader == nil ? Alena.red : Alena.green)
            Text(store.isDemo ? "Demo data" : "Live").font(.caption2).foregroundStyle(Alena.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
