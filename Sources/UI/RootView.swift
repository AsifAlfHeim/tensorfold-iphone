import SwiftUI

/// Reads the live window size, resolves the Duo posture, and picks the container. All state (tab, symbol, scroll
/// anchors) lives in `LayoutCoordinator`, above this switch, so folding or rotating swaps the container only.
struct RootView: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var fleetManager: FleetManagerViewModel
    /// Owned here, above the posture switch, so filters/expansions/drafts survive folds and rotations.
    @StateObject private var ui = UIState()

    @ObservedObject private var theme = ThemeManager.shared

    var body: some View {
        // Round 6 (Bug Fix 1 + Bug Fix 2):
        // - Layer 1: a keyboard-ignoring GeometryReader on Color.clear measures the true safe-area container size
        //   (e.g. 382x644 on iPhone Duo closed, never inflated by HeaderBar/child ideal sizes and never shrunk by the
        //   software keyboard, so DuoPosture never flips mid-typing).
        // - Layer 2: a second GeometryReader hard-clamps `shell` to the exact safe-area bounds so no child can ever
        //   push `shell` wider than the safe area or center it into negative x on Duo closed.
        ZStack {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        layout.update(size: geo.size)
                        UIApplication.shared.isIdleTimerDisabled = UserDefaults.standard.bool(forKey: "alena.deskDisplay")
                    }
                    .onChange(of: geo.size) { _, new in layout.update(size: new) }
            }
            .ignoresSafeArea(.keyboard)

            GeometryReader { geo in
                shell
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .id(store.generation)
                    .id(theme.theme)   // re-render every static Alena.* token immediately on theme switch (state lives above)
            }
        }
            .onChange(of: store.generation) { _, _ in fleetManager.invalidateIdentity() }
            .overlay { ToastOverlay() }
            .sheet(isPresented: $ui.showSettings) {
                NavigationStack {
                    SettingsView()
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { ui.showSettings = false }.accessibilityIdentifier("alena.settings.done")
                            }
                        }
                }
                .environmentObject(ui).environmentObject(store).environmentObject(layout).environmentObject(theme)
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $ui.showPlaybookGuide) {
                PlaybookGuideSheet(initialTopicID: ui.guideInitialTopicID)
                    .environmentObject(ui).environmentObject(store).environmentObject(layout).environmentObject(theme)
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $ui.showQuickSearch) {
                QuickSearchSheetView()
                    .environmentObject(ui).environmentObject(store).environmentObject(layout).environmentObject(theme)
                    .presentationDetents([.large])
                    .preferredColorScheme(.dark)
            }
            .sheet(item: Binding(get: { ui.payoffPreviewSymbol.map(TickerRoute.init) }, set: { ui.payoffPreviewSymbol = $0?.symbol })) { r in
                NavigationStack { OptionsChainSandboxView(symbol: r.symbol) }
                    .environmentObject(ui).environmentObject(store).environmentObject(layout).environmentObject(theme)
                    .presentationDetents([.large])
                    .preferredColorScheme(.dark)
            }
            .fullScreenCover(isPresented: $ui.showAmbient) {
                AmbientDeskView()
                    .environmentObject(ui).environmentObject(store).environmentObject(layout).environmentObject(theme)
                    .environment(\.alenaDensity, store.displayPreferences.density)
            }
            .fullScreenCover(isPresented: $fleetManager.showDeskMode) {
                FleetDeskModeView(fm: fleetManager)
                    .environmentObject(layout).environmentObject(theme)
                    .preferredColorScheme(.dark)
            }
            .onOpenURL { url in
                if fleetManager.handleDeepLink(url) {
                    layout.select(.fleet)
                }
            }
            .onContinueUserActivity(ReviewHandoffManager.activityType) { activity in
                if let payload = ReviewHandoffPayload(userInfo: activity.userInfo) {
                    layout.select(.fleet)
                    fleetManager.selectedSection = .review
                    fleetManager.selectedReviewID = payload.reviewID
                }
            }
            .environment(\.alenaDensity, store.displayPreferences.density)
            .environmentObject(ui)
            .environmentObject(theme)
            #if canImport(ActivityKit) && os(iOS)
            // Round 5: keep the optional Live Activity in sync; OFF ends everything. Key on total P&L in cents.
            .task(id: liveActivitySyncKey) {
                await AlenaLiveActivityController.shared.sync(enabled: store.liveActivityEnabled, position: store.snapshot.positions.first)
            }
            #endif
            .background(Alena.bg.ignoresSafeArea())
            .preferredColorScheme(.dark)
            .tint(Alena.cyan)
    }

    private var liveActivitySyncKey: String {
        let cents = Int((store.snapshot.positions.reduce(0.0) { acc, p in
            if p.isOption { return acc + (p.livePnL ?? 0) }
            return acc + (p.lastIsLive ? p.unrealizedPnL : 0)
        } * 100).rounded())
        return "\(store.liveActivityEnabled)|\(store.snapshot.positions.count)|\(store.snapshot.positions.first?.id ?? "")|\(cents)"
    }

    @ViewBuilder private var shell: some View {
        switch layout.posture {
        case .compact, .portrait: tabShell
        case .landscape: railShell
        case .tabletop: tabletopShell
        }
    }

    /// Always one of the 5 bar tabs (NavigationState maps legacy news/settings onto them).
    private var selection: Binding<MissionControlTab> {
        Binding(get: { layout.nav.tab.isPrimary ? layout.nav.tab : layout.nav.tab.hostTab }, set: { layout.select($0) })
    }

    @ViewBuilder private func screen(_ tab: MissionControlTab) -> some View {
        switch tab {
        case .fleet: FleetView()
        case .market: MarketView()
        case .portfolio: PortfolioView()
        case .watchlist: WatchlistView()
        case .focus, .news, .shadow: FocusTabView()   // Shadow is a Focus segment since Round 6
        case .settings: PortfolioView()   // Settings is a sheet; never a screen in the bar.
        }
    }

    // Folded and unfolded-portrait: bottom tab bar. Exactly 5 items, so iOS never adds "More".
    private var tabShell: some View {
        VStack(spacing: 0) {
            HeaderBar(tab: selection.wrappedValue)
            TabView(selection: selection) {
                ForEach(MissionControlTab.primary) { tab in
                    screen(tab)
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
    }

    // Landscape (folded 678x466 and unfolded 951x669): side rail + multi-column content pane.
    private var railShell: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Alena").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    SystemHealthDotView(store: store) { target in
                        layout.select(target.missionControlTab)
                        if let seg = target.fleetSegment { store.fleetSegment = seg }
                    }
                    SettingsGearButton()
                }
                .padding(.bottom, 6)
                DataIdentityPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt).padding(.bottom, 6)
                HStack(spacing: 6) {
                    RefreshButton(showsLabel: true)
                    GuideHeaderButton()
                }
                .padding(.bottom, 6)
                HStack(spacing: 6) {
                    QuickSearchPill(compact: false, height: 40)
                    AmbientOpenButton(height: 40)
                }
                .padding(.bottom, 6)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(MissionControlTab.primary) { tab in
                            NavItemButton(tab: tab, selected: layout.nav.tab == tab, style: .rail) { layout.select(tab) }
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
                ForEach(MissionControlTab.primary) { tab in
                    NavItemButton(tab: tab, selected: layout.nav.tab == tab, style: .tile) { layout.select(tab) }
                }
                SystemHealthDotView(store: store) { target in
                    layout.select(target.missionControlTab)
                    if let seg = target.fleetSegment { store.fleetSegment = seg }
                }
                QuickSearchPill(compact: true, height: 52)
                AmbientOpenButton(height: 52)
                GuideHeaderButton(height: 52)
                RefreshButton(height: 52)
                SettingsGearButton(height: 52)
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

/// Top header for tab-bar layouts: `[Title] [Session pill] ······ [Fleet dot] [Search] [Ambient] [Guide] [Refresh] [⚙]`.
/// Narrow (< 420pt, Duo closed): no brand eyebrow, no guide/refresh (pull-to-refresh covers it) so the tab title
/// never truncates; icon buttons are 36pt and the Search pill is icon-only.
struct HeaderBar: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    let tab: MissionControlTab
    var body: some View {
        let narrow = layout.isCompactHeader
        // Round 7: phones (< 600pt) get the icon-only Search pill and a compact freshness pulse; Ambient joins the
        // header only when there is room (it is always on Market + Settings).
        let roomy = layout.windowWidth >= 600
        HStack(spacing: roomy ? 8 : 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(AlenaBrand.name).font(.system(size: narrow ? 10 : 11, weight: .semibold)).foregroundStyle(Alena.textDim).lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityIdentifier("alena.brand")
                Text(tab.title).font(.system(size: narrow ? 24 : 26, weight: .semibold, design: .rounded)).foregroundStyle(Alena.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(3)
                    .accessibilityIdentifier("alena.header.title")
            }
            .layoutPriority(2)
            DataIdentityPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt, compact: narrow, concise: !roomy).layoutPriority(1)
            if roomy { SessionPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt, compact: true) }
            Spacer(minLength: 2)
            SystemHealthDotView(store: store) { target in
                layout.select(target.missionControlTab)
                if let seg = target.fleetSegment { store.fleetSegment = seg }
            }
            QuickSearchPill(compact: !roomy, height: 36)
            if roomy { AmbientOpenButton(height: 36) }
            if !narrow {
                GuideHeaderButton(height: 36)
                RefreshButton(height: 36)
            }
            SettingsGearButton(height: 36)
        }
        .padding(.horizontal, layout.horizontalInset).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Alena.bg)
        .overlay(alignment: .bottom) {
            if store.isDemo { Rectangle().fill(Alena.amber.opacity(0.6)).frame(height: 2) }
        }
    }
}

/// Tabletop top-pane summary: leader, counts, last update at a glance.
struct TelemetryStrip: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        let fleet = store.fleet
        let positions = store.snapshot.positions
        let options = OptionStrategyView.merge(positions: positions, open: store.portfolio.openPositions)
        let equities = positions.filter { !$0.isOption }
        let pnl: Double? = {
            if equities.isEmpty && options.isEmpty { return nil }
            var total = 0.0
            var anyLive = false
            for e in equities where e.lastIsLive { total += e.unrealizedPnL; anyLive = true }
            for o in options { if let lp = o.livePnL { total += lp; anyLive = true } }
            return anyLive ? total : nil
        }()
        HStack(spacing: 16) {
            item("Leader", fleet.leader?.displayName ?? "None", fleet.leader == nil ? Alena.red : Alena.green)
            item("Up", "\(fleet.entries.filter { $0.role != .down }.count)/\(fleet.entries.count)", Alena.text)
            item("Open P&L", pnl.map(Fmt.money) ?? "—", pnl.map(pnlColor) ?? Alena.textDim)
            item("Updated", store.snapshot.fetchedAt == .distantPast ? "—" : store.snapshot.fetchedAt.shortClock, Alena.textMuted)
            Spacer(minLength: 0)
            DataIdentityPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt)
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
            DataIdentityPill(isDemo: store.isDemo, lastUpdate: store.lastQuoteAt, compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum AlenaBrand { static let name = "Alena: Trade Companion" }
