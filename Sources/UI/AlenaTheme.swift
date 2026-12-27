import SwiftUI

/// True-black OLED palette: pixels stay off wherever possible; cards are barely lifted, with hairline borders.
enum Alena {
    static let bg = Color(red: 0, green: 0, blue: 0)                              // #000000
    static let card = Color(red: 0.043, green: 0.047, blue: 0.055)                // #0B0C0E
    static let cardRaised = Color(red: 0.086, green: 0.090, blue: 0.106)          // #16171B
    static let hairline = Color.white.opacity(0.08)
    static let text = Color(white: 0.94)
    static let textMuted = Color(white: 0.72)                                     // ~10:1 on #000 / card
    static let textDim = Color(white: 0.58)                                       // ~6.4:1, WCAG AA for small text
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)               // #30D158
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)                   // #FF453A
    static let amber = Color(red: 1.0, green: 0.690, blue: 0.125)                 // #FFB020
    static let cyan = Color(red: 0.392, green: 0.824, blue: 1.0)                  // #64D2FF
    static let violet = Color(red: 0.749, green: 0.545, blue: 1.0)                // #BF8BFF
    static let radius: CGFloat = 16
}

struct CardModifier: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
            .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous)
                .strokeBorder((tint ?? Alena.hairline).opacity(tint == nil ? 1 : 0.55), lineWidth: 1))
    }
}

extension View {
    func alenaCard(tint: Color? = nil) -> some View { modifier(CardModifier(tint: tint)) }
}

struct Badge: View {
    let text: String
    var color: Color = Alena.cyan
    var filled = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(filled ? Color.black : color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(filled ? color : color.opacity(0.18)))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct SectionTitle: View {
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(text).font(.system(size: 13, weight: .semibold)).textCase(.uppercase).tracking(1.1)
                .foregroundStyle(Alena.textMuted).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim).lineLimit(1) }
        }
        .padding(.top, 6)
    }
}

/// Horizontal meter with a fill from 0...1.
struct Meter: View {
    let value: Double
    var color: Color = Alena.cyan
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
    }
}

struct MetricRow: View {
    let label: String
    let value: String
    var color: Color = Alena.text
    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(Alena.textMuted).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

func pnlColor(_ v: Double) -> Color { v > 0 ? Alena.green : (v < 0 ? Alena.red : Alena.textMuted) }

extension Date {
    var shortClock: String { formatted(date: .omitted, time: .standard) }
}

/// Grid whose column count follows the Duo posture.
struct AdaptiveGrid<Content: View>: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    var columns: Int? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        let n = max(1, columns ?? layout.posture.columns)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: n), spacing: 12, content: content)
    }
}

/// Scroll container whose position is stored in `LayoutCoordinator`, so folds and rotations keep the place.
struct TabScroll<Content: View>: View {
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var store: MissionControlStore
    let tab: MissionControlTab
    @ViewBuilder var content: () -> Content

    var body: some View {
        let anchor = Binding<String?>(
            get: { layout.scrollAnchor(for: tab) },
            set: { layout.setScrollAnchor($0, for: tab) })
        ScrollView {
            VStack(spacing: 14) {
                StatusBanner().id("status")
                content()
            }
            .scrollTargetLayout()
            .padding(.horizontal, layout.posture == .compact ? 16 : 22).padding(.vertical, 12)
            .frame(maxWidth: layout.posture == .portrait ? 900 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition(id: anchor, anchor: .top)
        .refreshable { await store.refresh() }
        .scrollIndicators(.hidden)
        .background(Alena.bg)
    }
}

/// Error / offline / loading banner shown at the top of every tab. Never leaves a blank screen.
struct StatusBanner: View {
    @EnvironmentObject private var store: MissionControlStore
    var body: some View {
        if let err = store.lastError {
            ErrorBanner(text: err)
        } else if store.snapshot.fetchedAt == MissionControlSnapshot.empty.fetchedAt && store.isRefreshing {
            HStack(spacing: 10) {
                ProgressView().tint(Alena.cyan)
                Text(store.isDemo ? "Loading demo data…" : "Connecting over public HTTPS…")
                    .font(.footnote).foregroundStyle(Alena.text)
                Spacer(minLength: 0)
            }
            .alenaCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("alena.status.banner")
        }
    }
}

struct ErrorBanner: View {
    @EnvironmentObject private var store: MissionControlStore
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(Alena.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.isDemo ? "Data unavailable" : "Can't reach Mission Control (public HTTPS)")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Alena.text)
                    Text(text).font(.footnote).foregroundStyle(Alena.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Showing the last good data. No VPN needed.").font(.caption).foregroundStyle(Alena.textDim)
                }
                Spacer(minLength: 0)
            }
            Button { Task { await store.refresh() } } label: {
                HStack(spacing: 6) {
                    if store.isRefreshing { ProgressView().tint(.black) } else { Image(systemName: "arrow.clockwise") }
                    Text(store.isRefreshing ? "Retrying…" : "Retry").fontWeight(.semibold)
                }
                .font(.footnote).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.amber))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(store.isRefreshing)
            .accessibilityIdentifier("alena.action.retry")
        }
        .alenaCard(tint: Alena.amber)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.status.banner")
    }
}

/// Friendly placeholder for lists with no rows.
struct EmptyState: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).foregroundStyle(Alena.textMuted)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
            if let detail { Text(detail).font(.caption).foregroundStyle(Alena.textDim).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .alenaCard()
    }
}

/// Global refresh control with spinner + "Updated" confirmation. Always >= 44x44pt.
struct RefreshButton: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var ui: UIState
    var showsLabel = false
    var body: some View {
        Button {
            Task {
                await store.refresh()
                ui.toast(store.lastError == nil ? "Updated \(Date().shortClock)" : "Refresh failed", ok: store.lastError == nil)
            }
        } label: {
            HStack(spacing: 6) {
                if store.isRefreshing { ProgressView().tint(Alena.cyan) } else { Image(systemName: "arrow.clockwise") }
                if showsLabel { Text("Refresh").font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(Alena.cyan)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, showsLabel ? 10 : 0)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cyan.opacity(0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isRefreshing)
        .accessibilityLabel("Refresh")
        .accessibilityIdentifier("alena.action.refresh")
    }
}

/// UI-only state that must survive posture swaps. Owned by RootView (above the layout switch).
@MainActor
final class UIState: ObservableObject {
    @Published var newsDirection: PredictedDirection?
    @Published var expandedStrategies: Set<String> = []
    /// Settings is a sheet behind the header gear (not a tab), so it never pushes the bar into "More".
    @Published var showSettings = false
    /// Focus | News segment mirror; the source of truth is `LayoutCoordinator.nav.focusPane` (persisted).
    @Published var focusExpanded: Set<String> = []
    /// Portfolio trade-feed filters.
    @Published var tradeFilter: TradeFeedFilter = .all
    @Published var tradeStrategy: String?
    @Published var endpointDraft: String?
    @Published var apiKeyDraft: String?
    @Published private(set) var toastText: String?
    @Published private(set) var toastOK = true
    private var toastTask: Task<Void, Never>?

    func toast(_ text: String, ok: Bool = true) {
        toastText = text; toastOK = ok
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.toastText = nil
        }
    }
}

enum TradeFeedFilter: String, CaseIterable, Identifiable {
    case all, wins, losses, open
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Top-right gear that opens Settings as a sheet. Present in the header bar, landscape rail and tabletop dock.
struct SettingsGearButton: View {
    @EnvironmentObject private var ui: UIState
    var body: some View {
        Button { ui.showSettings = true } label: {
            Image(systemName: "gearshape.fill")
                .foregroundStyle(Alena.text)
                .frame(minWidth: 44, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("alena.button.settings")
    }
}

/// Bottom toast overlay driven by `UIState`.
struct ToastOverlay: View {
    @EnvironmentObject private var ui: UIState
    var body: some View {
        VStack {
            Spacer()
            if let t = ui.toastText {
                Label(t, systemImage: ui.toastOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(ui.toastOK ? Alena.green : Alena.amber))
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("alena.toast")
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: ui.toastText)
    }
}
