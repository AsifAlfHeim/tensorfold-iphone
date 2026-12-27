import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Starts/updates/ends the trade Live Activity. Never starts anything while the user preference is OFF.
@MainActor
public final class AlenaLiveActivityController {
    public static let shared = AlenaLiveActivityController()
    public init() {}

    public func sync(enabled: Bool, position: PositionMonitor?, now: Date = Date()) async {
        switch LiveActivityPlan.decide(enabled: enabled, position: position) {
        case .endAll, .none:
            await endAll()
        case let .startOrUpdate(symbol, pnl, pct):
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let state = AlenaTradeActivityAttributes.ContentState(symbol: symbol, unrealizedPnL: pnl, pnlPct: pct,
                closeoutTargetDate: LiveActivityPreference.closeoutTarget(after: now), updatedAt: now)
            let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(15 * 60))
            if let existing = Activity<AlenaTradeActivityAttributes>.activities.first {
                await existing.update(content)
            } else {
                _ = try? Activity.request(attributes: AlenaTradeActivityAttributes(), content: content, pushType: nil)
            }
        }
    }

    public func endAll() async {
        for a in Activity<AlenaTradeActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
