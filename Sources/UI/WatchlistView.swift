import SwiftUI

// MARK: - Add Ticker (shared by Market + Watchlist)

/// "+ Add" toggle. Opening sets the shared UIState flag; the bar below owns focus.
struct AddTickerToggle: View {
    @Binding var isOpen: Bool
    let idPrefix: String
    var compactLabel = false
    var body: some View {
        Button { isOpen.toggle() } label: {
            // Round 10: expanded state reads "Cancel" (never "× Add").
            Label(isOpen ? "Cancel" : (compactLabel ? "Add" : "Add Ticker"), systemImage: isOpen ? "xmark" : "plus")
                .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Capsule().stroke(Alena.cyan.opacity(0.6), lineWidth: 1))
                .foregroundStyle(Alena.cyan)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOpen ? "Close Add Ticker" : "Add Ticker")
        .accessibilityIdentifier("\(idPrefix).addTicker")
    }
}

/// The Add Ticker search field. Open/draft state is bound to UIState (above the posture switch), and focus is driven
/// by @FocusState: opening focuses the field, tapping inside keeps it focused, and nothing about polling refreshes or
/// the keyboard resizing the window can close it. Only Add/submit or the toggle closes it.
struct AddTickerBar: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    @Binding var isOpen: Bool
    @Binding var text: String
    let idPrefix: String
    var onAdded: (String) async -> Void = { _ in }
    @FocusState private var focused: Bool

    private var suggestions: [String] {
        let q = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard !q.isEmpty else { return [] }
        let pool = Array(Set(store.snapshot.indicators.map { $0.symbol.uppercased() } + store.tickerHistory.map(\.symbol)))
        return pool.filter { $0.hasPrefix(q) && !store.watchlist.contains($0) }.sorted().prefix(5).map { $0 }
    }

    var body: some View {
        if isOpen {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("", text: $text, prompt: Text("Ticker (e.g. NVDA)").foregroundColor(Alena.textMuted))
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        .keyboardType(.asciiCapable)
                        #endif
                        .autocorrectionDisabled(true)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(submit)
                        .alenaField()
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { focused = true })
                        .accessibilityIdentifier("\(idPrefix).addTicker.field")
                    Button(action: submit) {
                        Text("Add").font(.subheadline.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(WatchlistSymbol.normalize(text) == nil ? Alena.cyan.opacity(0.55) : Alena.cyan))
                    }
                    .buttonStyle(.plain)
                    .disabled(WatchlistSymbol.normalize(text) == nil || store.watchlistBusy)
                    .accessibilityIdentifier("\(idPrefix).addTicker.submit")
                }
                if !suggestions.isEmpty {
                    InsetHScroll(spacing: 6) {
                        ForEach(suggestions, id: \.self) { s in
                            Button { text = s; focused = true } label: {
                                Text(s).font(.caption.weight(.semibold).monospaced()).foregroundStyle(Alena.text)
                                    .padding(.horizontal, 10).frame(minHeight: 32)
                                    .background(Capsule().fill(Alena.cardRaised))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .onAppear { focusSoon() }
            .transition(.opacity)
        }
    }

    private func focusSoon() {
        // One runloop later so the field is in the hierarchy before it becomes first responder.
        DispatchQueue.main.async { focused = true }
    }

    private func submit() {
        guard let sym = WatchlistSymbol.normalize(text) else { focused = true; return }
        Task {
            await store.addWatchlistSymbol(sym)
            await onAdded(sym)
            text = ""
            focused = false
            isOpen = false
            ui.toast("Added \(sym)")
        }
    }
}

// MARK: - Watchlist tab

/// Round 6 top-level Watchlist: live rows (price flash, extended-hours pill, sparkline), Add Ticker, quick remove for
/// non-core symbols, tap to open Market (logs a "viewed" history event), and Recent History (last 100) with filters.
struct WatchlistView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var ui: UIState
    @State private var route: TickerRoute?

    private var symbols: [String] {
        MarketWatchlist.chips(watchlist: store.watchlist, core: store.coreSymbols, marketSymbols: store.marketOrdered.map(\.symbol))
    }

    var body: some View {
        TabScroll(tab: .watchlist) {
            HStack(spacing: 8) {
                SectionTitle(text: "Watchlist", trailing: "\(symbols.count) symbols · 1D")
                Button { withAnimation { ui.watchlistEditing.toggle() } } label: {
                    Text(ui.watchlistEditing ? "Done" : "Edit").font(.subheadline.weight(.semibold)).foregroundStyle(Alena.cyan)
                        .padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .accessibilityIdentifier("alena.watchlist.edit")
                AddTickerToggle(isOpen: $ui.watchlistAdding, idPrefix: "alena.watchlist", compactLabel: true)
            }.scrollPlace("title")
            AddTickerBar(isOpen: $ui.watchlistAdding, text: $ui.watchlistNewTicker, idPrefix: "alena.watchlist").scrollPlace("add")
            if symbols.isEmpty {
                EmptyState(icon: "list.star", title: "No symbols yet", detail: "Add a ticker to start watching it.").scrollPlace("empty")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(symbols.enumerated()), id: \.element) { idx, sym in
                        if idx > 0 { Rectangle().fill(Alena.hairline).frame(height: 1) }
                        WatchlistRow(symbol: sym, editing: ui.watchlistEditing, onOpen: { open(sym) }, onDetail: { route = TickerRoute(sym) }).scrollPlace("watch-\(sym)")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
                .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).strokeBorder(Alena.hairline, lineWidth: 1))
                .scrollPlace("rows")
            }
            RecentHistorySection().scrollPlace("history")
        }
        .tickerDetailSheet($route)
        .task { await store.fetchTickerHistory() }
        // Round 7: ONE batched sparkline request for every unique base symbol across Watchlist + History.
        .task(id: sparklineKey) { await store.loadSparklines(for: sparklineSymbols) }
    }

    private var sparklineSymbols: [String] { SparklinesResponse.batchSymbols(symbols + store.tickerHistory.map(\.symbol)) }
    private var sparklineKey: String { sparklineSymbols.joined(separator: ",") }

    private func open(_ sym: String) {
        layout.nav.symbol = sym
        layout.select(.market)
        Task { await store.recordTickerViewed(sym) }
    }
}

struct WatchlistRow: View {
    @EnvironmentObject private var store: MissionControlStore
    let symbol: String
    /// Round 10: remove controls appear only in Edit mode (leading), so price + % pills align on one column.
    var editing: Bool = false
    let onOpen: () -> Void
    let onDetail: () -> Void
    @State private var showDollar = false
    @State private var swipe: CGFloat = 0

    var body: some View {
        let quote = store.quoteSnapshot(symbol)
        let bars = store.bars(for: symbol, range: .oneDay)
        let price = quote?.price
        let session = MarketSession.at(Date())
        let removable = !store.isCoreSymbol(symbol) && store.watchlist.contains(symbol)
        HStack(spacing: 10) {
            if editing && removable {
                Button { Task { await store.removeWatchlistSymbol(symbol) } } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(Alena.red).frame(width: 28, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(symbol)")
                .accessibilityIdentifier("alena.watchlist.remove.\(symbol)")
            }
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(symbol).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.text)
                            .lineLimit(1).fixedSize()
                        if let ext = extendedChange(bars), session.isExtended {
                            Text("\(session.chartTag ?? "EXT") \(Fmt.signedPct(ext))")
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(pnlColor(ext))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(pnlColor(ext).opacity(0.16)))
                                .accessibilityIdentifier("alena.watchlist.ext.\(symbol)")
                        }
                    }
                    Spacer(minLength: 4)
                    InlineSparklineView(points: store.sparkline(symbol)?.points ?? (bars?.bars.suffix(60).map(\.close)) ?? [])
                        .frame(width: 56, height: 22)
                        .accessibilityIdentifier("alena.watchlist.sparkline.\(symbol)")
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.price(price))
                            .font(.system(size: 17, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.7)
                            .priceTickFlash(price, enabled: session.isTrading)
                            .frame(minWidth: 64, alignment: .trailing)
                        if price != nil { QuoteAgeLabel(time: quote?.updatedAt) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.watchlist.row.\(symbol)")
            changePill(quote)
        }
        .frame(minHeight: 52)
        .offset(x: swipe)
        // Swipe left past 80pt to remove a non-core symbol (rows live in a card VStack, not a List).
        .simultaneousGesture(DragGesture(minimumDistance: 24).onChanged { v in
            guard removable, abs(v.translation.width) > abs(v.translation.height) else { return }
            swipe = min(0, max(-100, v.translation.width))
        }.onEnded { v in
            if removable && v.translation.width < -80 { Task { await store.removeWatchlistSymbol(symbol) } }
            withAnimation(.easeOut(duration: 0.2)) { swipe = 0 }
        })
        .contextMenu {
            Button(action: onDetail) { Label("Open \(symbol) details", systemImage: "info.circle") }
            if removable {
                Button(role: .destructive) { Task { await store.removeWatchlistSymbol(symbol) } } label: { Label("Remove \(symbol)", systemImage: "trash") }
            }
        }
    }

    private func changePill(_ quote: TickerSnapshot?) -> some View {
        let spark = store.sparkline(symbol)
        let pct = quote?.resolvedChangePct ?? (spark?.points.last == quote?.price ? spark?.changePct : nil)
        let dollars = quote?.resolvedChange
        let v = showDollar ? dollars : pct
        let c = v.map(pnlColor) ?? Alena.textDim
        return Button { showDollar.toggle() } label: {
            Text(v == nil ? "—" : (showDollar ? Fmt.signedPrice(dollars) : Fmt.signedPct(pct)))
                .font(.system(size: 13, weight: .bold, design: .monospaced).monospacedDigit())
                .foregroundStyle(v == nil ? Alena.textDim : Color.black)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 72, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(v == nil ? Alena.cardRaised : c))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.watchlist.change.\(symbol)")
    }

    /// Change of the latest extended-hours bar vs. the last regular-session close.
    private func extendedChange(_ r: MarketBarsResponse?) -> Double? {
        guard let r, let last = r.bars.last, last.resolvedSession.isExtended,
              let rth = r.bars.last(where: { $0.resolvedSession == .regular }), rth.close > 0 else { return nil }
        return (last.close - rth.close) / rth.close * 100
    }
}

/// Tiny path sparkline with a dashed prior-close/open baseline.
struct Sparkline: View {
    let values: [Double]
    var baseline: Double? = nil
    var body: some View {
        GeometryReader { g in
            if values.count >= 2, let lo = (values + [baseline].compactMap { $0 }).min(), let hi = (values + [baseline].compactMap { $0 }).max() {
                let span = max(hi - lo, 1e-9)
                let y = { (v: Double) in g.size.height * (1 - (v - lo) / span) }
                let up = (values.last ?? 0) >= (baseline ?? values.first ?? 0)
                ZStack {
                    if let b = baseline {
                        Path { p in p.move(to: CGPoint(x: 0, y: y(b))); p.addLine(to: CGPoint(x: g.size.width, y: y(b))) }
                            .stroke(Alena.textDim.opacity(0.6), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    }
                    Path { p in
                        for (i, v) in values.enumerated() {
                            let pt = CGPoint(x: g.size.width * CGFloat(i) / CGFloat(values.count - 1), y: y(v))
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }
                    .stroke(up ? Alena.green : Alena.red, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            } else {
                Capsule().fill(Alena.hairline).frame(height: 1).frame(maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Recent History (last 100)

struct RecentHistorySection: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        let items = ui.historyFilter.apply(store.tickerHistory)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Recent History", trailing: "last \(TickerHistoryResponse.limit)")
            InsetHScroll(spacing: 6) {
                ForEach(HistoryFilter.allCases) { f in
                    let sel = ui.historyFilter == f
                    Button { ui.historyFilter = f } label: {
                        Text(f.title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                            .foregroundStyle(sel ? Color.black : Alena.text)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(sel ? .isSelected : [])
                    .accessibilityIdentifier("alena.history.filter.\(f.rawValue)")
                }
            }
            if items.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath", title: "No history for this filter")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, e in
                        if idx > 0 { Rectangle().fill(Alena.hairline).frame(height: 1) }
                        HistoryRow(entry: e)
                    }
                }
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
                .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).strokeBorder(Alena.hairline, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.watchlist.history")
    }
}

struct HistoryRow: View {
    @EnvironmentObject private var store: MissionControlStore
    let entry: TickerHistoryEntry
    var body: some View {
        let e = entry
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(e.symbol).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Alena.text).lineLimit(1).fixedSize()
                Badge(text: e.assetClass.label, color: assetColor(e.assetClass))
                Badge(text: e.eventType, color: e.eventType == "traded" ? Alena.green : Alena.textMuted)
                Spacer(minLength: 4)
                InlineSparklineView(points: store.sparkline(e.symbol)?.points ?? [])
                    .frame(width: 44, height: 18)
                    .accessibilityIdentifier("alena.history.sparkline.\(e.id)")
                if let p = e.price {
                    Text(RecentPriceCopy.label(isOptionStrategy: !e.legs.isEmpty, netPrice: p))
                        .font(.caption2.weight(.semibold)).foregroundStyle(Alena.textDim)
                    Text(e.assetClass == .crypto ? Fmt.currency(p, signed: false) : Fmt.price(abs(p)))
                        .font(.system(.subheadline, design: .monospaced).monospacedDigit()).foregroundStyle(Alena.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            if let s = e.strategy {
                Text(AlenaUIFormat.humanize(s)).font(.caption.weight(.semibold)).foregroundStyle(Alena.textMuted).lineLimit(1)
            }
            if !e.legs.isEmpty {
                Text(e.legSummary).font(.system(.caption, design: .monospaced)).foregroundStyle(Alena.violet)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Text(AlenaUIFormat.etTime(e.ts)).font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .scrollPlace("history-\(e.id)")
        .accessibilityIdentifier("alena.history.row.\(e.id)")
    }
    private func assetColor(_ a: HistoryAssetClass) -> Color {
        switch a { case .option: return Alena.violet; case .crypto: return Alena.amber; case .etf: return Alena.cyan; case .stock: return Alena.green }
    }
}
