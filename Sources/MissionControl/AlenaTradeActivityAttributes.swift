import Foundation

// Shared with the AlenaLiveActivity widget extension: keep this file dependency-free (ActivityKit + Foundation only).
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

public struct AlenaTradeActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var symbol: String
        public var unrealizedPnL: Double
        public var pnlPct: Double
        public var closeoutLabel: String
        public var closeoutTargetDate: Date
        public var updatedAt: Date
        public init(symbol: String, unrealizedPnL: Double, pnlPct: Double, closeoutLabel: String = "3:20 PM ET",
                    closeoutTargetDate: Date, updatedAt: Date = Date()) {
            self.symbol = symbol; self.unrealizedPnL = unrealizedPnL; self.pnlPct = pnlPct
            self.closeoutLabel = closeoutLabel; self.closeoutTargetDate = closeoutTargetDate; self.updatedAt = updatedAt
        }
    }
    public var accountLabel: String
    public init(accountLabel: String = "Alena") { self.accountLabel = accountLabel }
}

#endif
