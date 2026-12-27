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
            LockScreenBanner(state: context.state)
                .activityBackgroundTint(Color.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.symbol).font(.headline.weight(.bold))
                        Text("Unrealized").font(.caption2).foregroundStyle(LA.muted)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(LA.money(s.unrealizedPnL)).font(.headline.monospacedDigit()).foregroundStyle(LA.pnlColor(s.unrealizedPnL))
                        Text(LA.pct(s.pnlPct)).font(.caption2.monospacedDigit()).foregroundStyle(LA.pnlColor(s.pnlPct))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Image(systemName: "flag.checkered").foregroundStyle(LA.amber)
                        Text("Flat by \(s.closeoutLabel)").font(.caption)
                        Spacer()
                        Text(timerInterval: Date()...max(Date(), s.closeoutTargetDate), countsDown: true)
                            .font(.caption.monospacedDigit()).foregroundStyle(LA.amber).multilineTextAlignment(.trailing)
                    }
                }
            } compactLeading: {
                Text(s.symbol).font(.caption2.weight(.bold))
            } compactTrailing: {
                Text(LA.money(s.unrealizedPnL)).font(.caption2.monospacedDigit()).foregroundStyle(LA.pnlColor(s.unrealizedPnL))
            } minimal: {
                Image(systemName: s.unrealizedPnL >= 0 ? "arrow.up.right" : "arrow.down.right").foregroundStyle(LA.pnlColor(s.unrealizedPnL))
            }
        }
    }
}

private struct LockScreenBanner: View {
    let state: AlenaTradeActivityAttributes.ContentState
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Alena · \(state.symbol)").font(.headline).foregroundStyle(.white)
                HStack(spacing: 6) {
                    Text(LA.money(state.unrealizedPnL)).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(LA.pnlColor(state.unrealizedPnL))
                    Text(LA.pct(state.pnlPct)).font(.subheadline.monospacedDigit()).foregroundStyle(LA.pnlColor(state.pnlPct))
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text("Flat by \(state.closeoutLabel)").font(.caption).foregroundStyle(LA.muted)
                Text(timerInterval: Date()...max(Date(), state.closeoutTargetDate), countsDown: true)
                    .font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(LA.amber).multilineTextAlignment(.trailing)
            }
        }
        .padding(16)
    }
}
