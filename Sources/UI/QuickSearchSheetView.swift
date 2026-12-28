#if canImport(SwiftUI)
import SwiftUI

/// Persistent Quick-Search pill. Icon-only (36pt) on the narrow Duo-closed header, "Search" label when there is room.
struct QuickSearchPill: View {
    @EnvironmentObject private var ui: UIState
    var compact = false
    var height: CGFloat = 36
    var body: some View {
        Button { ui.showQuickSearch = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                if !compact { Text("Search").font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(Alena.text)
            .padding(.horizontal, compact ? 0 : 10)
            .frame(minWidth: compact ? 36 : nil, minHeight: height)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Quick search")
        .accessibilityIdentifier("alena.quickSearch.pill")
    }
}

/// Instant symbol search: watched, history, popular and any typed ticker or option contract, each with one-tap
/// Jump to Chart, Pin to Watchlist and Preview in Payoff Lab.
struct QuickSearchSheetView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var ui: UIState
    @FocusState private var focused: Bool

    private var results: [SymbolSearchResult] {
        SymbolSearchEngine(watched: store.watchlist, history: store.tickerHistory.map(\.symbol)).search(ui.quickSearchText)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text("Ticker or option contract").font(.caption).foregroundStyle(Alena.textMuted)
                    Spacer(minLength: 0)
                    DemoTag(isDemo: store.isDemo)
                }
                TextField("", text: $ui.quickSearchText, prompt: Text("Search ticker").foregroundColor(Alena.textMuted))
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .keyboardType(.asciiCapable)
                    #endif
                    .autocorrectionDisabled(true)
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit { if let r = results.first { jump(r) } }
                    .alenaField()
                    .accessibilityIdentifier("alena.quickSearch.field")
                Text("e.g. NVDA, BTC-USD or SPY250117C600").font(.caption2).foregroundStyle(Alena.textDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { r in
                            row(r)
                            Rectangle().fill(Alena.hairline).frame(height: 1)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .padding(.horizontal, 14).padding(.top, 8)
            .background(Alena.bg.ignoresSafeArea())
            .navigationTitle("Quick Search")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { ui.showQuickSearch = false }.accessibilityIdentifier("alena.quickSearch.done")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.quickSearch.sheet")
        .onAppear { ui.quickSearchText = ""; DispatchQueue.main.async { focused = true } }
        .task { await store.loadSparklines(for: results.map(\.base)) }
    }

    /// Round 10: tap the row to open the chart; one concise trailing Pin; Payoff lives in the context menu
    /// (and as a secondary action only for option contracts).
    private func row(_ r: SymbolSearchResult) -> some View {
        HStack(spacing: 8) {
            Button { jump(r) } label: {
                HStack(spacing: 8) {
                    Text(r.symbol).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Badge(text: r.kind.rawValue.capitalized, color: r.kind == .option ? Alena.violet : Alena.textMuted)
                    Spacer(minLength: 4)
                    InlineSparklineView(points: store.sparkline(r.base)?.points ?? []).frame(width: 48, height: 18)
                    Text(Fmt.price(store.quotePrice(r.base))).font(.system(.subheadline, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Alena.text).lineLimit(1).fixedSize()
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(r.symbol) chart")
            .accessibilityIdentifier("alena.quickSearch.jump.\(r.symbol)")
            if r.kind == .option {
                action("Payoff", "function", "alena.quickSearch.payoff.\(r.symbol)") { openPayoff(r) }
            }
            action("Pin", "pin.fill", "alena.quickSearch.pin.\(r.symbol)") {
                Task { await store.addWatchlistSymbol(r.base); ui.toast("Pinned \(r.base)") }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button { jump(r) } label: { Label("Open chart", systemImage: "chart.xyaxis.line") }
            Button { openPayoff(r) } label: { Label("Preview in Payoff Lab", systemImage: "function") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.quickSearch.result.\(r.symbol)")
    }

    private func openPayoff(_ r: SymbolSearchResult) {
        ui.showQuickSearch = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ui.payoffPreviewSymbol = r.base }
    }

    private func action(_ title: String, _ icon: String, _ id: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(Alena.cyan)
                .padding(.horizontal, 10).frame(minHeight: 32)
                .background(Capsule().fill(Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func jump(_ r: SymbolSearchResult) {
        layout.nav.symbol = r.base
        layout.select(.market)
        ui.showQuickSearch = false
        Task { await store.recordTickerViewed(r.base) }
    }
}

/// Crisp inline sparkline: green when the last point >= the first, red otherwise, flat hairline under 2 points.
struct InlineSparklineView: View {
    let points: [Double]
    var lineWidth: CGFloat = 1.3
    var body: some View {
        GeometryReader { g in
            let set = SparklinePointSet(symbol: "", points: points)
            if let up = set.isUp, let lo = set.points.min(), let hi = set.points.max() {
                let span = max(hi - lo, 1e-9)
                Path { p in
                    for (i, v) in set.points.enumerated() {
                        let pt = CGPoint(x: g.size.width * CGFloat(i) / CGFloat(set.points.count - 1),
                                         y: (g.size.height - lineWidth) * (1 - (v - lo) / span) + lineWidth / 2)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(up ? Alena.green : Alena.red, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            } else {
                Path { p in p.move(to: CGPoint(x: 0, y: g.size.height / 2)); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2)) }
                    .stroke(Alena.textDim.opacity(0.5), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
