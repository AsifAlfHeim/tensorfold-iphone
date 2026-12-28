import SwiftUI

/// The Focus tab: a `Plan | News | Shadow` segmented control (Round 6 folds Shadow in here) on top, so News stays one tap away without a sixth tab.
/// The segment lives in `LayoutCoordinator.nav.focusPane`, above the posture switch, so it survives fold/rotate.
struct FocusTabView: View {
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        VStack(spacing: 0) {
            Picker("Plan, News or Shadow", selection: Binding(get: { layout.nav.focusPane }, set: { layout.nav.focusPane = $0 })) {
                ForEach(FocusPane.allCases) { p in
                    Text(p.title).tag(p).accessibilityIdentifier("alena.focus.segment.\(p.rawValue)")
                }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .padding(.horizontal, layout.horizontalInset).padding(.top, 6).padding(.bottom, 2)
            .accessibilityIdentifier("alena.focus.segment")

            switch layout.nav.focusPane {
            case .focus: FocusView()
            case .news: NewsView()
            case .shadow: ShadowLabView()
            }
        }
        .accessibilityIdentifier("alena.screen.focus")
    }
}

/// Candidate tickers from the watcher and Brokerage Manager. Every missing number renders "—".
struct FocusView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var route: TickerRoute?

    var body: some View {
        let feed = store.focus
        TabScroll(tab: .focus) {
            SessionPhaseBarView(compact: layout.posture == .compact).id("sessionPhase")
            MarketInternalsStripView(compact: layout.posture == .compact).id("internals")
            // Round 3: daily control + briefs sit above the board so the day's plan is one glance away.
            DailyControlPanelView().id("dailyControl")
            DailyBriefsView().id("dailyBriefs")
            CatalystCalendarView(limit: layout.posture == .compact ? 4 : 6).id("catalystCalendar")
            HStack(spacing: 6) {
                SectionTitle(text: "Focus board", trailing: feed.updatedAt.map { "updated \($0.shortClock)" })
                InfoPopoverButton(topicID: "confluence")
            }.id("title")
            if feed.items.isEmpty {
                EmptyState(icon: "scope", title: "No focus candidates yet",
                           detail: "SPY, QQQ and catalyst tickers appear once the watcher or Brokerage Manager posts to /api/focus.")
                    .id("empty")
            } else {
                switch layout.posture {
                case .compact, .portrait:
                    AdaptiveGrid(columns: layout.posture == .compact ? 1 : 2) {
                        ForEach(feed.items) { i in FocusCard(item: i, wide: false) { route = TickerRoute(i.symbol) } }
                    }.id("items")
                case .landscape:
                    // 2-column landscape cards stay vertical (`wide: false`) so the levels grid never crushes the left column.
                    AdaptiveGrid(columns: 2) {
                        ForEach(feed.items) { i in FocusCard(item: i, wide: false) { route = TickerRoute(i.symbol) } }
                    }.id("items")
                case .tabletop:
                    // Single-column wide rows: identity + catalyst on the left, levels grid on the right.
                    AdaptiveGrid(columns: 1) {
                        ForEach(feed.items) { i in FocusCard(item: i, wide: true) { route = TickerRoute(i.symbol) } }
                    }.id("items")
                }
            }
        }
        .tickerDetailSheet($route)
    }
}

struct FocusCard: View {
    @EnvironmentObject private var store: MissionControlStore
    let item: FocusItem
    let wide: Bool
    var onOpen: (() -> Void)? = nil

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) { header; badges; catalystBlock; footer }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    levelsGrid.frame(maxWidth: 240)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) { header; badges; catalystBlock; levelsGrid; footer }
            }
        }
        .alenaCard(tint: item.source == .brokerageManager ? Alena.cyan : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.focus.item.\(item.symbol)")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Button { onOpen?() } label: {
                HStack(spacing: 4) {
                    Text(item.symbol).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(Alena.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if onOpen != nil { Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Alena.cyan) }
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(onOpen == nil)
            .accessibilityIdentifier("alena.focus.open.\(item.symbol)")
            ConfluenceBadgeView(symbol: item.symbol, result: store.confluence(for: item.symbol, focus: item))
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.price.map(Fmt.price) ?? "—")
                    .font(.system(.title3, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(item.changePct.map { String(format: "%+.2f%%", $0) } ?? "—")
                    .font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit())
                    .foregroundStyle(item.changePct.map(pnlColor) ?? Alena.textDim)
            }
        }
    }

    private var badges: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { directionBadge; dayBadge; sourceBadge; Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { directionBadge; dayBadge }
                sourceBadge
            }
        }
    }

    private var directionBadge: some View {
        Badge(text: "\(item.predictedDirection.label) · \(item.confidenceText)", color: directionColor, filled: item.predictedDirection != .neutral)
            .accessibilityLabel("Predicted \(item.predictedDirection.label), confidence \(item.confidenceText)")
    }
    private var dayBadge: some View {
        Badge(text: AlenaUIFormat.humanize(item.dayTypeFit.rawValue), color: item.dayTypeFit == .trendCatalyst ? Alena.violet : (item.dayTypeFit == .calmRange ? Alena.cyan : Alena.textMuted))
    }
    private var sourceBadge: some View {
        Badge(text: AlenaUIFormat.humanize(item.source.label), color: item.source == .brokerageManager ? Alena.cyan : Alena.textMuted)
    }

    private var directionColor: Color {
        switch item.predictedDirection {
        case .bullish: return Alena.green
        case .bearish: return Alena.red
        case .volatile: return Alena.amber
        case .neutral: return Alena.textMuted
        }
    }

    @ViewBuilder private var catalystBlock: some View {
        Text(item.catalyst.isEmpty ? "No catalyst noted" : item.catalyst)
            .font(.subheadline).foregroundStyle(item.catalyst.isEmpty ? Alena.textDim : Alena.text)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            MetricRow(label: "Playbook", value: item.playbookStrategy.isEmpty ? "—" : AlenaUIFormat.humanize(item.playbookStrategy), color: Alena.cyan)
            if !item.playbookStrategy.isEmpty {
                InfoPopoverButton(topicID: AlenaGuideCatalog.topicID(forStrategyName: item.playbookStrategy))
            }
        }
        if !item.notes.isEmpty {
            Text(item.notes).font(.caption).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var levelsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(item.levels.rows, id: \.label) { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.label).font(.caption2).textCase(.uppercase).foregroundStyle(Alena.textDim)
                    Text(row.value.map(Fmt.price) ?? "—")
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit())
                        .foregroundStyle(row.value == nil ? Alena.textDim : Alena.text).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Key levels")
    }

    private var footer: some View {
        Text(item.updatedAt.map { "Updated \($0.shortClock)" } ?? "Updated —")
            .font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
    }
}
