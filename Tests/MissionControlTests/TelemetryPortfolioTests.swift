import XCTest
@testable import MissionControl

/// Live machine telemetry on /api/heartbeat and the Robinhood MCP hub on /api/portfolio.
final class TelemetryPortfolioTests: XCTestCase {
    func list<T: Decodable>(_ json: String, _ keys: [String], as: T.Type = T.self) throws -> [T] {
        try MissionControlClient.decodeList(Data(json.utf8), keys: keys)
    }

    // MARK: Heartbeat telemetry

    func testHeartbeatTopLevelTelemetryWithNilTemp() throws {
        let beats = try list("""
        {"machines":[{"machine_id":"studio","gaming_mode":false,"cpu_pct":"23.5","gpu_pct":41,"ram_pct":38.2,"temp_c":null,
          "ram_used_gb":24.4,"ram_total_gb":64,"uptime_seconds":162000,"power_state":"AC","battery_pct":null,"meta":{},
          "last_seen":"2026-12-26T15:00:00.000Z"}]}
        """, ["machines"], as: MachineHeartbeat.self)
        let hb = beats[0]
        XCTAssertEqual(hb.cpuPercent, 23.5)
        XCTAssertEqual(hb.gpuPercent, 41)
        XCTAssertEqual(hb.ramPercent, 38.2)
        XCTAssertNil(hb.tempC, "missing temp must stay nil, never 0°C")
        XCTAssertEqual(hb.ramUsedGB, 24.4)
        XCTAssertEqual(hb.ramTotalGB, 64)
        XCTAssertEqual(hb.uptimeSeconds, 162_000)
        XCTAssertEqual(hb.uptimeText, "1d 21h")
        XCTAssertEqual(hb.powerState, "ac")
        XCTAssertEqual(hb.powerText, "AC")
        XCTAssertNil(hb.batteryPercent)
    }

    func testHeartbeatTelemetryFromMetaAndGaming() throws {
        let beats = try list("""
        {"machines":[{"machine_id":"rogster","gaming_mode":true,"cpu_pct":null,"gpu_pct":null,"ram_pct":null,"temp_c":null,
          "meta":{"cpu_pct":64.0,"gpu_pct":"92.5","ram_used_gb":24,"ram_total_gb":32,"temp_c":71.5,"uptime_seconds":2520,
                  "power_state":"battery","battery_pct":84,"keepalive":"idle"},
          "last_seen":"2026-12-26 15:00:00+00"}]}
        """, ["machines"], as: MachineHeartbeat.self)
        let hb = beats[0]
        XCTAssertEqual(hb.cpuPercent, 64)
        XCTAssertEqual(hb.gpuPercent, 92.5)
        XCTAssertEqual(hb.ramPercent, 75, accuracy: 0.001, "RAM % derived from used/total when only meta GB is sent")
        XCTAssertEqual(hb.tempC, 71.5)
        XCTAssertEqual(hb.uptimeText, "42m")
        XCTAssertEqual(hb.powerText, "Battery 84%")
        XCTAssertTrue(hb.gamingMode)
        XCTAssertEqual(hb.keepalive, .idle)
    }

    func testTopLevelTelemetryWinsOverMeta() throws {
        let hb = try list("""
        [{"machine_id":"proled","cpu_pct":10,"meta":{"cpu_pct":99},"last_seen":"2026-12-26T15:00:00Z"}]
        """, ["machines"], as: MachineHeartbeat.self)[0]
        XCTAssertEqual(hb.cpuPercent, 10)
        XCTAssertNil(hb.gpuPercent); XCTAssertNil(hb.uptimeText); XCTAssertNil(hb.powerText)
    }

    func testLegacyInitStillCompiles() {
        let hb = MachineHeartbeat(id: .studio, lastBeat: Date(), cpuPercent: 1, ramPercent: 2, tempC: 40)
        XCTAssertEqual(hb.tempC, 40)
        XCTAssertEqual(MachineHeartbeat(id: .studio, lastBeat: Date(), cpuPercent: 1, ramPercent: 2, uptimeSeconds: 3 * 3600 + 5 * 60).uptimeText, "3h 05m")
    }

    // MARK: Portfolio

    func testUnsyncedPortfolioHasNoNumbers() throws {
        let json = """
        {"synced":false,"account":null,"risk":null,"trades":[],"strategies":[],
         "real_vs_shadow":{"real":{"closed_trades":0,"closed_pnl":0,"win_rate_pct":null,"day_realized_pnl":null,"day_unrealized_pnl":null},
           "shadow":{"strategies":0,"closed_trades":0,"total_pnl":0,"leaderboard":[]},"delta_pnl":0},
         "prediction_scorecard":{"rows":[],"summary":{"total":0,"graded":0,"pending":0,"hits":0,"hit_rate_pct":null}}}
        """
        let hub = try MissionControlClient.decodePortfolio(Data(json.utf8))
        XCTAssertFalse(hub.synced)
        XCTAssertFalse(hub.isLive)
        XCTAssertNil(hub.account)
        XCTAssertNil(hub.risk)
        XCTAssertTrue(hub.trades.isEmpty)
        XCTAssertTrue(hub.predictionScorecard.isEmpty)
        XCTAssertNil(hub.realVsShadow?.real.dayRealizedPnL)
    }

    func testSyncedTrueWithoutAccountIsTreatedAsUnsynced() throws {
        let hub = try MissionControlClient.decodePortfolio(Data(#"{"synced":true,"account":null,"trades":[]}"#.utf8))
        XCTAssertFalse(hub.synced)
        XCTAssertNil(hub.risk)
    }

    static let syncedPortfolio = """
    {"synced":true,
     "account":{"account_mask":"0642","total_equity":742.18,"cash":312.4,"buying_power":"312.40","day_realized_pnl":38.5,
       "day_unrealized_pnl":-12.25,"open_positions_count":1,"daily_trades_count":1,"daily_trades_limit":2,
       "max_risk_per_trade_pct":25,"daily_loss_cap_pct":24,"updated_at":"2026-12-26T15:30:00.000Z"},
     "risk":{"max_risk_per_trade":{"pct":25,"usd":185.55},
       "daily_loss_cap":{"pct":24,"cap_usd":178.12,"drawdown_usd":0,"used_pct":0,"breached":false},
       "daily_trades":{"count":1,"limit":2,"remaining":1,"exhausted":false},
       "ladder":{"equity":742.18,"current_tier":0,"current_tier_name":"Growth (25% risk)","next_milestone":1000,
         "next_risk_label":"10% risk","steps":[{"target":1000,"risk_label":"10% risk","progress_pct":74.22,"reached":false},
           {"target":5000,"risk_label":"2-5% preservation","progress_pct":14.84,"reached":false}],"progress_to_next_pct":74.22}},
     "trades":[
       {"id":"t1","symbol":"spy","strategy":"ORB + VWAP hold","day_type":"trend","side":"long","qty":1,"entry_price":610.2,
        "exit_price":614.05,"pnl":38.5,"outcome":"win","notes":"Held VWAP","opened_at":"2026-12-26T14:35:00Z","closed_at":"2026-12-26T15:05:00Z",
        "updated_at":"2026-12-26T15:05:00Z"},
       {"id":"t2","symbol":"NVDA","strategy":null,"day_type":null,"side":"long","qty":2,"entry_price":187.4,"exit_price":null,
        "pnl":null,"outcome":"open","notes":null,"opened_at":"2026-12-26T15:10:00Z","closed_at":null}],
     "strategies":[{"name":"ORB + VWAP hold","rating":4,"weight_pct":50,"active":true,"notes":"Primary"},
       {"name":"RVOL fade","rating":null,"weight_pct":null,"active":false,"notes":null}],
     "real_vs_shadow":{"real":{"closed_trades":1,"closed_pnl":38.5,"win_rate_pct":100,"day_realized_pnl":38.5,"day_unrealized_pnl":-12.25},
       "shadow":{"strategies":4,"closed_trades":12,"total_pnl":3552.5,"leaderboard":[]},"delta_pnl":-3514},
     "prediction_scorecard":{"rows":[
       {"id":7,"symbol":"NVDA","headline":"NVIDIA lifts guidance","scored_by":"deepseek","predicted_move_pct":2.4,"direction":"up",
        "last_price":187.2,"actual_move_pct":3.1,"status":"graded","label":"Hit","direction_hit":true,"error_pct":0.7},
       {"id":8,"symbol":"SPY","headline":"Fed minutes","scored_by":null,"predicted_move_pct":-0.6,"direction":"down",
        "last_price":null,"actual_move_pct":null,"status":"pending","label":"Pending market data","direction_hit":null,"error_pct":null}],
       "summary":{"total":2,"graded":1,"pending":1,"hits":1,"hit_rate_pct":100}}}
    """

    func testSyncedPortfolioDecodes() throws {
        let hub = try MissionControlClient.decodePortfolio(Data(Self.syncedPortfolio.utf8))
        XCTAssertTrue(hub.isLive)
        let a = try XCTUnwrap(hub.account)
        XCTAssertEqual(a.maskedDisplay, "••••0642")
        XCTAssertEqual(a.totalEquity, 742.18)
        XCTAssertEqual(a.buyingPower, 312.4)
        XCTAssertEqual(a.dayUnrealizedPnL, -12.25)
        XCTAssertEqual(a.openPositionsCount, 1)
        XCTAssertEqual(a.dailyTradesLimit, 2)
        XCTAssertNotNil(a.updatedAt)

        let r = try XCTUnwrap(hub.risk)
        XCTAssertEqual(r.maxRiskPerTradePct, 25)
        XCTAssertEqual(r.maxRiskPerTradeUSD, 185.55)
        XCTAssertEqual(r.dailyLossCapPct, 24)
        XCTAssertEqual(r.dailyLossCapUSD, 178.12)
        XCTAssertEqual(r.dailyTradesCount, 1)
        XCTAssertFalse(r.tradesExhausted)
        XCTAssertEqual(r.preservationLadder.currentEquity, 742.18)
        XCTAssertEqual(r.preservationLadder.tier, 0)
        XCTAssertEqual(r.preservationLadder.nextMilestoneUSD, 1000)
        XCTAssertEqual(r.preservationLadder.progressTo1000Pct, 74.22)
        XCTAssertEqual(r.preservationLadder.progressTo5000Pct, 14.84)

        XCTAssertEqual(hub.trades.count, 2)
        XCTAssertEqual(hub.trades[0].symbol, "SPY")
        XCTAssertEqual(hub.trades[0].dayType, "trend")
        XCTAssertEqual(hub.trades[0].pnl, 38.5)
        XCTAssertNil(hub.trades[1].exitPrice)
        XCTAssertEqual(hub.trades[1].outcome, "open")

        XCTAssertEqual(hub.strategies.map(\.rating), [4, nil])
        XCTAssertEqual(hub.strategies[0].weightPct, 50)
        XCTAssertFalse(hub.strategies[1].active)

        let rvs = try XCTUnwrap(hub.realVsShadow)
        XCTAssertEqual(rvs.real.closedPnL, 38.5)
        XCTAssertEqual(rvs.shadow.totalPnL, 3552.5)
        XCTAssertEqual(rvs.deltaPnL, -3514)

        XCTAssertEqual(hub.predictionScorecard.count, 2)
        XCTAssertEqual(hub.predictionScorecard[0].id, "7")
        XCTAssertEqual(hub.predictionScorecard[0].status, .graded)
        XCTAssertEqual(hub.predictionScorecard[0].directionHit, true)
        XCTAssertTrue(hub.predictionScorecard[1].isPending)
        XCTAssertEqual(hub.predictionScorecard[1].label, "Pending market data")
    }

    func testGradedWithoutActualMoveStaysPending() throws {
        let hub = try MissionControlClient.decodePortfolio(Data("""
        {"synced":false,"account":null,"prediction_scorecard":[{"id":"x","headline":"h","status":"graded","label":"Hit","actual_move_pct":null}]}
        """.utf8))
        XCTAssertEqual(hub.predictionScorecard[0].status, .pending)
        XCTAssertEqual(hub.predictionScorecard[0].label, "Pending market data")
    }

    func testLadderTiers() {
        XCTAssertEqual(PreservationLadder.from(equity: 500).tier, 0)
        XCTAssertEqual(PreservationLadder.from(equity: 1200).nextMilestoneUSD, 5000)
        XCTAssertNil(PreservationLadder.from(equity: 6000).nextMilestoneUSD)
        XCTAssertEqual(PreservationLadder.from(equity: 6000).progressTo5000Pct, 100)
    }

    func testServiceWithoutPortfolioFeedIsUnsynced() async throws {
        struct Bare: MissionControlService {
            func heartbeats() async throws -> [MachineHeartbeat] { [] }
            func market() async throws -> [MarketIndicators] { [] }
            func positions() async throws -> [PositionMonitor] { [] }
            func shadow() async throws -> [ShadowStrategy] { [] }
            func catalysts() async throws -> [NewsHeadline] { [] }
            func packets() async throws -> [EventPacket] { [] }
            func sendTestAlert() async throws -> AlertTestResult { AlertTestResult(delivered: false, message: "") }
        }
        let hub = try await Bare().portfolio()
        XCTAssertEqual(hub, .unsynced)
    }
}
