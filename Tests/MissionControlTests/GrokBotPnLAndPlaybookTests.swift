import XCTest
@testable import MissionControl

/// Grok Bot Trade P&L (trades only, excludes deposits) + Asif's 4-Tier Hybrid Playbook.
final class GrokBotPnLAndPlaybookTests: XCTestCase {
    private func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try MissionControlCoding.decoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: GrokBotPnL decoding

    func testDecodesGrokBotPnLWhenPresent() throws {
        let hub = try decode(PortfolioResponse.self, #"""
        {"synced":true,"account":{"account_mask":"0642","total_equity":245.04,"cash":211.04,"buying_power":211.04},
         "grok_bot_pnl":{"total_pnl":-4.5,"realized_pnl":7.5,"unrealized_pnl":-12,"closed_trades_count":3,
                         "open_positions_count":1,"wins":2,"losses":1,"win_rate_pct":66.67}}
        """#)
        let g = try XCTUnwrap(hub.grokBotPnL)
        XCTAssertEqual(g, GrokBotPnL(totalPnL: -4.5, realizedPnL: 7.5, unrealizedPnL: -12, closedTradesCount: 3,
                                     openPositionsCount: 1, wins: 2, losses: 1, winRatePct: 66.67, excludesDeposits: true))
        XCTAssertTrue(g.excludesDeposits, "excludes_deposits defaults to true")
        XCTAssertEqual(hub.effectiveGrokBotPnL, g)
    }

    func testDecodesWhenGrokBotPnLOmitted() throws {
        let hub = try decode(PortfolioResponse.self, #"{"synced":true}"#)
        XCTAssertNil(hub.grokBotPnL)
        let g = hub.effectiveGrokBotPnL
        XCTAssertEqual(g.totalPnL, 0); XCTAssertEqual(g.closedTradesCount, 0); XCTAssertNil(g.winRatePct)
        XCTAssertTrue(g.excludesDeposits)
    }

    func testStandaloneDecodingDefaults() throws {
        let g = try JSONDecoder().decode(GrokBotPnL.self, from: Data(#"{"total_pnl":1.25,"excludes_deposits":false}"#.utf8))
        XCTAssertEqual(g.totalPnL, 1.25); XCTAssertEqual(g.wins, 0); XCTAssertFalse(g.excludesDeposits)
    }

    // MARK: effectiveGrokBotPnL fallback

    func testFallbackComputesFromTradesAndOpenPositions() throws {
        let hub = try decode(PortfolioResponse.self, #"""
        {"synced":true,
         "account":{"account_mask":"0642","total_equity":1245.04,"cash":1211.04,"buying_power":211.04,"deposits":1000,
                    "open_positions_count":1,"day_unrealized_pnl":-99},
         "trades":[
           {"id":"t1","symbol":"SPY","pnl":20,"outcome":"win"},
           {"id":"t2","symbol":"QQQ","pnl":-8,"outcome":"loss"},
           {"id":"t3","symbol":"NVDA","pnl":5,"outcome":"open"},
           {"id":"t4","symbol":"IWM","pnl":3.5,"closed_at":"2026-12-28T15:10:00Z"},
           {"id":"t5","symbol":"TSLA"}
         ],
         "open_positions":[{"id":"p1","symbol":"NVDA","quantity":1,"live_pnl":-4.25}]}
        """#)
        let g = hub.effectiveGrokBotPnL
        XCTAssertEqual(g.realizedPnL, 15.5, accuracy: 0.001, "win + loss (no closedAt) + closed_at; open never counted")
        XCTAssertEqual(g.closedTradesCount, 3)
        XCTAssertEqual(g.wins, 2); XCTAssertEqual(g.losses, 1)
        XCTAssertEqual(g.unrealizedPnL, -4.25, accuracy: 0.001, "open positions win over account day unrealized")
        XCTAssertEqual(g.openPositionsCount, 1)
        XCTAssertEqual(g.totalPnL, 11.25, accuracy: 0.001, "trades only — deposits excluded")
        XCTAssertEqual(try XCTUnwrap(g.winRatePct), 66.67, accuracy: 0.01)
        XCTAssertTrue(g.excludesDeposits)
    }

    func testFallbackUsesAccountUnrealizedWhenNoOpenPositionRows() throws {
        let hub = try decode(PortfolioResponse.self, #"""
        {"synced":true,"account":{"account_mask":"0642","total_equity":245,"cash":200,"buying_power":200,
          "open_positions_count":2,"day_unrealized_pnl":-6.5},"trades":[]}
        """#)
        let g = hub.effectiveGrokBotPnL
        XCTAssertEqual(g.unrealizedPnL, -6.5, accuracy: 0.001)
        XCTAssertEqual(g.openPositionsCount, 2)
        XCTAssertEqual(g.totalPnL, -6.5, accuracy: 0.001)
    }

    func testDemoPopulatesGrokBotPnL() async throws {
        let hub = try await DemoMissionControlService().portfolio()
        let g = try XCTUnwrap(hub.grokBotPnL)
        XCTAssertTrue(g.excludesDeposits)
        XCTAssertEqual(g.totalPnL, g.realizedPnL + g.unrealizedPnL, accuracy: 0.001)
    }

    // MARK: 4-Tier Hybrid Playbook

    func testFourTierAllocations() {
        let tiers = PlaybookGuideData.activeStrategies
        XCTAssertEqual(tiers.map(\.id), ["credit_spread_1_4dte", "momentum_single_option", "leveraged_etf_oco", "crypto_gtc_momentum"])
        XCTAssertEqual(tiers.compactMap(\.allocationPct), [55, 25, 15, 5])
        XCTAssertEqual(tiers.compactMap(\.allocationPct).reduce(0, +), 100)
        XCTAssertTrue(tiers[0].title.contains("55%")); XCTAssertTrue(tiers[0].triggers.contains("50–65%"))
        XCTAssertTrue(tiers[0].triggers.contains("overnight"))
        XCTAssertTrue(tiers[1].watchingFor.contains("$75–$95")); XCTAssertTrue(tiers[1].triggers.contains("-30%"))
        XCTAssertTrue(tiers[1].triggers.contains("+50%") && tiers[1].triggers.contains("+100%"))
        XCTAssertTrue(tiers[2].watchingFor.contains("$95")); XCTAssertTrue(tiers[2].triggers.contains("Regular hours"))
        XCTAssertTrue(tiers[3].triggers.contains("GTC"))
    }

    func testGuardrails() throws {
        XCTAssertTrue(try XCTUnwrap(PlaybookGuideData.entry(id: "bp_reserve")).whatItMeasures.contains("~$50"))
        XCTAssertTrue(try XCTUnwrap(PlaybookGuideData.entry(id: "daily_loss_cap")).whatItMeasures.contains("25% of day-start equity"))
        XCTAssertTrue(try XCTUnwrap(PlaybookGuideData.entry(id: "consecutive_loss_pause")).whatItMeasures.contains("2 consecutive losing trades"))
        XCTAssertTrue(try XCTUnwrap(PlaybookGuideData.entry(id: "closeout")).whatItMeasures.contains("0DTE flat by 3:20 PM ET"))
        let text = PlaybookGuideData.all.map { "\($0.title) \($0.whatItMeasures) \($0.watchingFor) \($0.triggers)" }.joined(separator: " | ")
        XCTAssertFalse(text.contains("24%"))
        XCTAssertFalse(text.lowercased().contains("max 2 trades"))
    }

    func testLegacyPopoverIDsResolve() {
        for id in ["vwap", "orb", "ema_9_20", "rsi_14", "credit_spread_35_40", "credit_spread_35_40d_0dte", "momentum_single",
                   "momentum_single_option", "leveraged_etf_oco", "atm_debit_spread", "daily_loss_cap", "closeout",
                   "risk_per_trade", "trade_limit", "credit_spread_15_20"] {
            XCTAssertNotNil(PlaybookGuideData.entry(id: id), id)
        }
        XCTAssertEqual(Set(PlaybookGuideData.all.map(\.id)).count, PlaybookGuideData.all.count)
    }
}
