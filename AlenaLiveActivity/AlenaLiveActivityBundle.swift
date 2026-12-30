import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity only. Intentionally contains ZERO Home Screen widgets.
@main
struct AlenaLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        AlenaTradeLiveActivity()
    }
}

private enum LA {
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)
    static let amber = Color(red: 1.0, green: 0.690, blue: 0.125)
    static let muted = Color(white: 0.72)
    static func pnlColor(_ v: Double) -> Color { v > 0 ? green : (v < 0 ? red : muted) }
    static func money(_ v: Double) -> String { (v < 0 ? "-$" : "+$") + String(format: "%.2f", abs(v)) }
    static func pct(_ v: Double) -> String { String(format: "%+.1f%%", v) }
}

struct AlenaTradeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlenaTradeActivityAttributes.self) { context in
            LockScreenBanner(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.symbol).font(.headline.weight(.bold))
                        Text(context.isStale ? "Stale" : "Unrealized").font(.caption2).foregroundStyle(LA.muted)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.isStale ? "—" : LA.money(s.unrealizedPnL)).font(.headline.monospacedDigit()).foregroundStyle(LA.pnlColor(s.unrealizedPnL))
                        Text(context.isStale ? "Stale" : LA.pct(s.pnlPct)).font(.caption2.monospacedDigit()).foregroundStyle(LA.pnlColor(s.pnlPct))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityTiming(state: s, stale: context.isStale)
                }
            } compactLeading: {
                Text(s.symbol).font(.caption2.weight(.bold))
            } compactTrailing: {
                Text(context.isStale ? "—" : LA.money(s.unrealizedPnL)).font(.caption2.monospacedDigit()).foregroundStyle(LA.pnlColor(s.unrealizedPnL))
            } minimal: {
                if context.isStale { Image(systemName: "clock") }
                else { Image(systemName: s.unrealizedPnL >= 0 ? "arrow.up.right" : "arrow.down.right").foregroundStyle(LA.pnlColor(s.unrealizedPnL)) }
            }
        }
    }
}

private struct LockScreenBanner: View {
    let state: AlenaTradeActivityAttributes.ContentState
    let stale: Bool
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Alena · \(state.symbol)").font(.headline).foregroundStyle(.white)
                HStack(spacing: 6) {
                    Text(stale ? "Stale" : LA.money(state.unrealizedPnL)).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(LA.pnlColor(state.unrealizedPnL))
                    Text(stale ? "—" : LA.pct(state.pnlPct)).font(.subheadline.monospacedDigit()).foregroundStyle(LA.pnlColor(state.pnlPct))
                }
            }
            Spacer(minLength: 8)
            ActivityTiming(state: state, stale: stale)
        }
        .padding(16)
    }
}

private struct ActivityTiming: View {
    let state: AlenaTradeActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("As of \(state.updatedAt, style: .time)").font(.caption2).foregroundStyle(LA.muted)
            if let deadline = state.closeoutTargetDate, !stale {
                let now = Date()
                Text("Flat by \(state.closeoutLabel)").font(.caption)
                if deadline > now {
                    Text(timerInterval: now...deadline, countsDown: true)
                        .font(.caption.monospacedDigit()).foregroundStyle(LA.amber).multilineTextAlignment(.trailing)
                } else {
                    Text("Past cutoff").font(.caption).foregroundStyle(LA.amber)
                }
            }
        }
    }
}
