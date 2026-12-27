import Foundation

extension DemoMissionControlService {
    /// Demo scorecard: the demo hub's strategies/trades plus the demo SPY/QQQ shadow runner, computed with the same
    /// local engine used as the live fallback so demo and live math never diverge.
    public func fetchStrategyScorecard() async throws -> StrategyScorecardResponse {
        let hub = try await portfolio()
        let sh = try await shadow()
        var r = StrategyScorecard.local(hub: hub, shadow: sh)
        r.source = "demo"
        return r
    }

    /// Demo IV-tagged option legs (used by previews / tests).
    public static let demoIronCondorLegs: [OptionLeg] = [
        OptionLeg(strike: 590, expiry: "2026-12-31", optionType: "put", side: "buy", qty: 1, entryPrice: 0.62, iv: 0.17),
        OptionLeg(strike: 595, expiry: "2026-12-31", optionType: "put", side: "sell", qty: 1, entryPrice: 1.05, iv: 0.16),
        OptionLeg(strike: 625, expiry: "2026-12-31", optionType: "call", side: "sell", qty: 1, entryPrice: 0.98, iv: 0.15),
        OptionLeg(strike: 630, expiry: "2026-12-31", optionType: "call", side: "buy", qty: 1, entryPrice: 0.55, iv: 0.15),
    ]
}
