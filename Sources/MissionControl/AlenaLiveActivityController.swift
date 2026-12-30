import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Starts/updates/ends the trade Live Activity. Never starts anything while the user preference is OFF.
@MainActor
public final class AlenaLiveActivityController {
    public static let shared = AlenaLiveActivityController()
    public init() {}

    public func sync(_ update: LiveActivityUpdate?) async {
        guard !Task.isCancelled else { return }
        guard let update, case let .startOrUpdate(symbol, pnl, pct) = update.plan else {
            await endAll()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = AlenaTradeActivityAttributes.ContentState(symbol: symbol, unrealizedPnL: pnl, pnlPct: pct,
            closeoutLabel: update.deadline.map { ExchangeSession($0).cutoff } ?? "",
            closeoutTargetDate: update.deadline, updatedAt: update.observedAt)
        let content = ActivityContent(state: state, staleDate: update.staleAt)
        if let existing = Activity<AlenaTradeActivityAttributes>.activities.first {
            await existing.update(content)
        } else {
            _ = try? Activity.request(attributes: AlenaTradeActivityAttributes(), content: content, pushType: nil)
        }
    }

    public func endAll() async {
        for a in Activity<AlenaTradeActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
