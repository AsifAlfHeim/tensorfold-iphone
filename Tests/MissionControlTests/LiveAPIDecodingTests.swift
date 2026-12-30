import XCTest
@testable import MissionControl

/// Payloads shaped exactly like the live Next.js + Neon API (raw Postgres rows, snake_case,
/// NUMERIC as strings, BIGSERIAL ids as numbers or strings, nullable columns).
final class LiveAPIDecodingTests: XCTestCase {
    let dec = MissionControlCoding.decoder()

    func list<T: Decodable>(_ json: String, _ keys: [String], as: T.Type = T.self) throws -> [T] {
        try MissionControlClient.decodeList(Data(json.utf8), keys: keys)
    }

    // Real /api/heartbeat response captured 2026-12-25 6:57 PM ET (cpu/ram/temp null, meta {}).
    static let liveHeartbeat = """
    {"machines":[
      {"machine_id":"studio","priority":1,"gaming_mode":false,"is_leader":true,"lease_holder":null,"lease_expires_at":null,
       "cpu_pct":null,"gpu_pct":null,"ram_pct":null,"temp_c":null,"meta":{},"last_seen":"2026-12-25T23:56:49.919Z"},
      {"machine_id":"rogster","priority":2,"gaming_mode":false,"is_leader":false,"lease_holder":null,"lease_expires_at":null,
       "cpu_pct":null,"gpu_pct":null,"ram_pct":null,"temp_c":null,"meta":{},"last_seen":"2026-12-25T23:56:49.718Z"},
      {"machine_id":"proled","priority":3,"gaming_mode":false,"is_leader":false,"lease_holder":null,"lease_expires_at":null,
       "cpu_pct":null,"gpu_pct":null,"ram_pct":null,"temp_c":null,"meta":{},"last_seen":"2026-12-25T23:56:50.339Z"}],
     "failover":{"leader":"studio","states":{"studio":"leader","rogster":"standby","proled":"standby"},"degraded":false}}
    """

    func testLiveHeartbeatResponseDecodes() throws {
        let beats = try list(Self.liveHeartbeat, ["machines", "heartbeats"], as: MachineHeartbeat.self)
        XCTAssertEqual(beats.map(\.id), [.studio, .rogster, .proled])
        XCTAssertEqual(beats[0].cpuPercent, 0)
        XCTAssertFalse(beats[1].gamingMode)
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertEqual(beats[0].lastBeat, f.date(from: "2026-12-25T23:56:49.919Z"))
        let fleet = FailoverResolver.resolve(beats, now: beats[2].lastBeat.addingTimeInterval(1))
        XCTAssertEqual(fleet.leader, .studio)
    }

    func testHeartbeatWithPopulatedMetricsAndGaming() throws {
        let beats = try list("""
        {"machines":[{"machine_id":"rogster","priority":2,"gaming_mode":true,"cpu_pct":71.5,"ram_pct":"66.0","temp_c":74,
          "meta":{"keepalive":"idle"},"last_seen":"2026-12-28 15:01:02.5+00"}],"failover":{}}
        """, ["machines"], as: MachineHeartbeat.self)
        XCTAssertEqual(beats[0].cpuPercent, 71.5)
        XCTAssertEqual(beats[0].ramPercent, 66.0)
        XCTAssertTrue(beats[0].gamingMode)
        XCTAssertEqual(beats[0].keepalive, .idle)
    }

    func testLiveEmptyWrappersDecode() throws {
        XCTAssertTrue(try list(#"{"snapshots":[]}"#, ["snapshots", "indicators"], as: MarketIndicators.self).isEmpty)
        XCTAssertTrue(try list(#"{"positions":[]}"#, ["positions"], as: PositionMonitor.self).isEmpty)
        XCTAssertTrue(try list(#"{"leaderboard":[]}"#, ["leaderboard", "strategies"], as: ShadowStrategy.self).isEmpty)
        XCTAssertTrue(try list(#"{"catalysts":[]}"#, ["catalysts", "headlines"], as: NewsHeadline.self).isEmpty)
        XCTAssertTrue(try list(#"{"packets":[]}"#, ["packets"], as: EventPacket.self).isEmpty)
    }

    func testMarketSnapshotsWithNumericStringsAndNulls() throws {
        let rows = try list("""
        {"snapshots":[
          {"symbol":"SPY","price":"612.4000","vwap":"611.9000","orb_high":"613.1000","orb_low":"609.8000","ema9":"612.1000",
           "ema20":"611.0000","rvol":1.82,"atr":"3.1000","regime":"normal","updated_at":"2026-12-28T15:02:03.123Z"},
          {"symbol":"QQQ","price":538.75,"vwap":null,"orb_high":null,"orb_low":null,"ema9":null,"ema20":null,"rvol":null,
           "atr":null,"regime":"high","updated_at":"2026-12-28T15:02:03Z"},
          {"symbol":"NVDA","price":"187.2000","vwap":"186.9","orb_high":"188","orb_low":"185","ema9":"187","ema20":"186",
           "rvol":"0.9","atr":"4.9","regime":"warming","updated_at":"2026-12-28 15:02:03.123456+00"}]}
        """, ["snapshots", "indicators"], as: MarketIndicators.self)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].price, 612.4)
        XCTAssertEqual(rows[0].vwap, 611.9)
        XCTAssertEqual(rows[0].rvol, 1.82)
        XCTAssertEqual(rows[0].regime, .range)
        XCTAssertEqual(rows[1].vwap, 538.75)
        XCTAssertEqual(rows[1].regime, .volatile)
        XCTAssertEqual(rows[2].price, 187.2)
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertEqual(rows[2].asOf.timeIntervalSince1970 ?? 0, f.date(from: "2026-12-28T15:02:03.123Z")!.timeIntervalSince1970, accuracy: 0.001)
    }

    func testPositionsLiveRowsAndPriceFill() throws {
        let positions = try list("""
        {"positions":[{"id":"12","symbol":"SPY","side":"long","qty":"40.000000","avg_entry":"611.2000","target_price":"616.0000",
          "stop_price":"609.4000","trailing_stop":null,"status":"open","read_only":true,
          "opened_at":"2026-12-28T14:35:00.000Z","updated_at":"2026-12-28T15:02:03.000Z"},
         {"id":13,"symbol":"NVDA","side":"short","qty":"60","avg_entry":"188.9000","target_price":null,
          "stop_price":null,"trailing_stop":"191.2000","status":"open","read_only":true,
          "opened_at":"2026-12-28T14:35:00.000Z","updated_at":"2026-12-28T15:02:03.000Z"}]}
        """, ["positions"], as: PositionMonitor.self)
        XCTAssertEqual(positions.map(\.id), ["12", "13"])
        XCTAssertEqual(positions[0].quantity, 40)
        XCTAssertEqual(positions[0].entry, 611.2)
        XCTAssertFalse(positions[0].lastIsLive)
        XCTAssertEqual(positions[1].side, .short)
        XCTAssertEqual(positions[1].stop, 191.2)
        XCTAssertNil(positions[1].target)
        XCTAssertFalse(positions[1].targetHit)

        let market = [MarketIndicators(symbol: "SPY", price: 613, vwap: 612, orbHigh: 613, orbLow: 609, ema9: 612, ema20: 611,
                                       rvol: 1, atr: 3, regime: .trendUp, asOf: t0)]
        let snap = MissionControlSnapshot(indicators: market, positions: positions).fillingPositionPrices()
        XCTAssertEqual(snap.positions[0].last, 613)
        XCTAssertEqual(snap.positions[0].unrealizedPnL, (613 - 611.2) * 40, accuracy: 1e-9)
        XCTAssertEqual(snap.positions[1].last, 188.9)   // no NVDA snapshot: stays at entry
    }

    func testShadowLeaderboardCountNotList() throws {
        let rows = try list("""
        {"leaderboard":[{"id":"orb","name":"ORB breakout","parked":true,"trades":4,"pnl":123.45,"win_rate":0.75},
                        {"id":"vwap","name":"VWAP hold","parked":false,"trades":0,"pnl":0,"win_rate":0}]}
        """, ["leaderboard", "strategies"], as: ShadowStrategy.self)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].virtualPnL, 123.45)
        XCTAssertEqual(rows[0].winRate, 0.75)
        XCTAssertEqual(rows[0].tradeCount, 4)
        XCTAssertTrue(rows[0].trades.isEmpty)
        XCTAssertEqual(rows[0].summary, "Parked paper strategy.")
    }

    func testShadowWithTradeListNumericStrings() throws {
        let rows = try list("""
        {"strategies":[{"id":"ema","name":"EMA cross","summary":"9/20","virtualPnL":-12.5,"winRate":0.4,"maxDrawdown":30,
          "trades":[{"id":7,"strategy_id":"ema","symbol":"SPY","side":"short","qty":"2.000000","entry_price":"610.0000",
                     "exit_price":"612.5000","pnl":"-5.0000","r_multiple":-1,"opened_at":"2026-12-28T15:00:00Z",
                     "closed_at":"2026-12-28T15:30:00Z"}]}]}
        """, ["leaderboard", "strategies"], as: ShadowStrategy.self)
        XCTAssertEqual(rows[0].trades.first?.id, "7")
        XCTAssertEqual(rows[0].trades.first?.pnl, -5)
        XCTAssertEqual(rows[0].tradeCount, 1)
    }

    func testCatalystsLiveRows() throws {
        let rows = try list("""
        {"catalysts":[
          {"id":"101","symbol":"NVDA","headline":"Chip export rules eased","source":"Reuters","url":null,
           "published_at":"2026-12-28T13:30:00.000Z","score":0.82,"predicted_move_pct":2.4,"confidence":0.71,
           "scored_by":"deepseek","rationale":"Demand tailwind.","created_at":"2026-12-28T13:30:05.000Z"},
          {"id":102,"symbol":null,"headline":"Fed minutes due","source":null,"url":null,
           "published_at":"2026-12-28T12:00:00.000Z","score":null,"predicted_move_pct":null,"confidence":null,
           "scored_by":null,"rationale":null,"created_at":"2026-12-28T12:00:01.000Z"}]}
        """, ["catalysts", "headlines"], as: NewsHeadline.self)
        XCTAssertEqual(rows.map(\.id), ["101", "102"])
        XCTAssertEqual(rows[0].title, "Chip export rules eased")
        XCTAssertEqual(rows[0].symbols, ["NVDA"])
        XCTAssertEqual(rows[0].prediction?.direction, .bullish)
        XCTAssertEqual(rows[0].prediction?.impact, .high)
        XCTAssertEqual(rows[0].prediction?.confidence, 0.71)
        XCTAssertEqual(rows[1].source, "Unknown")
        XCTAssertTrue(rows[1].symbols.isEmpty)
        XCTAssertNil(rows[1].prediction)
    }

    func testPacketsLiveRows() throws {
        let rows = try list("""
        {"packets":[{"id":"55","catalyst_id":"101","symbol":"NVDA","title":"Chip export rules eased",
          "packet_json":{"schema":"alena.event_packet.v1","symbol":"NVDA","headline":"Chip export rules eased","source":"Reuters",
            "url":null,"published_at":"2026-12-28T13:30:00.000Z",
            "assessment":{"score":0.82,"predicted_move_pct":2.4,"confidence":0.71,"scored_by":"deepseek","rationale":"Demand tailwind."},
            "market":{"symbol":"NVDA","price":"187.2000","vwap":"186.9000","orb_high":null,"orb_low":null,"ema9":"187.0000",
                      "ema20":"186.5000","rvol":1.4,"atr":"4.9000","regime":"low","updated_at":"2026-12-28T15:02:03.123Z"}},
          "packet_md":"# Event Packet","created_at":"2026-12-28T13:30:05.000Z"},
         {"id":56,"catalyst_id":null,"symbol":null,"title":"Manual packet",
          "packet_json":{"note":"custom"},"packet_md":"x","created_at":"2026-12-28T13:31:00.000Z"}]}
        """, ["packets"], as: EventPacket.self)
        XCTAssertEqual(rows.map(\.id), ["55", "56"])
        XCTAssertEqual(rows[0].symbol, "NVDA")
        XCTAssertEqual(rows[0].source, "Reuters")
        XCTAssertEqual(rows[0].prediction.direction, .bullish)
        XCTAssertEqual(rows[0].prediction.model, "deepseek")
        XCTAssertEqual(rows[0].indicators?.price, 187.2)
        XCTAssertEqual(rows[0].indicators?.orbHigh, 187.2)
        XCTAssertEqual(rows[1].symbol, "MARKET")
        XCTAssertEqual(rows[1].headline, "Manual packet")
        XCTAssertEqual(rows[1].prediction.direction, .neutral)
        XCTAssertNil(rows[1].indicators)
        XCTAssertTrue(rows[0].markdown().contains("Demand tailwind."))
    }

    func testDemoCamelCaseStillDecodes() throws {
        let p = samplePacket()
        let data = try MissionControlCoding.encoder().encode(p)
        XCTAssertEqual(try dec.decode(EventPacket.self, from: data), p)
        let bare = try list("""
        [{"id":"studio","lastBeat":"2027-01-15T08:00:00Z","cpuPercent":12,"ramPercent":40,"tempC":50,"gamingMode":false,"keepalive":"active"}]
        """, ["machines"], as: MachineHeartbeat.self)
        XCTAssertEqual(bare.first?.keepalive, .active)
    }

    func testDecodingErrorMessageIsReadable() {
        XCTAssertThrowsError(try list(#"{"machines":[{"priority":1}]}"#, ["machines"], as: MachineHeartbeat.self)) { err in
            guard case .decoding(let m)? = err as? MissionControlError else { return XCTFail("\(err)") }
            XCTAssertTrue(m.contains("machine_id"), m)
        }
    }
}
