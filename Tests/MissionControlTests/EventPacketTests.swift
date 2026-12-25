import XCTest
@testable import MissionControl

final class EventPacketTests: XCTestCase {
    func testMarkdownContainsEverySection() {
        let md = samplePacket().markdown()
        XCTAssertTrue(md.hasPrefix("# Event Packet: SPY\n"))
        for needle in ["**Headline:** Fed minutes hawkish", "**Source:** Reuters", "**Packet ID:** pkt-1",
                       "- Direction: bearish", "- Impact: high", "- Confidence: 71%", "- Rationale: Rates up.",
                       "## Market context (SPY)", "- Price: 612.50", "- VWAP: 611.90 (above)",
                       "- ORB: 609.00 - 612.00 (aboveRange)", "- EMA 9/20: 612.10 / 611.00 (bullish)",
                       "- RVOL: 1.80x", "- Regime: Trend up", "## Notes", "- Paper only"] {
            XCTAssertTrue(md.contains(needle), "missing: \(needle)\n\(md)")
        }
    }

    func testMarkdownOmitsOptionalSections() {
        var p = samplePacket(); p.indicators = nil; p.notes = []
        let md = p.markdown()
        XCTAssertFalse(md.contains("Market context")); XCTAssertFalse(md.contains("## Notes"))
    }

    func testMarkdownIsDeterministic() { XCTAssertEqual(samplePacket().markdown(), samplePacket().markdown()) }

    func testJSONIsValidSortedISODatesAndDecodesBack() throws {
        let p = samplePacket()
        let json = p.jsonString()
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(obj["symbol"] as? String, "SPY")
        XCTAssertEqual(obj["createdAt"] as? String, MissionControlCoding.iso(t0))
        XCTAssertEqual((obj["prediction"] as? [String: Any])?["direction"] as? String, "bearish")
        XCTAssertEqual(json, p.jsonString())
        let topKeys = json.split(separator: "\n").filter { $0.hasPrefix("  \"") }
            .map { $0.drop(while: { $0 == " " || $0 == "\"" }).prefix { $0 != "\"" } }.map(String.init)
        XCTAssertEqual(topKeys, ["createdAt", "headline", "id", "indicators", "notes", "prediction", "source", "symbol"])
        XCTAssertEqual(try MissionControlCoding.decoder().decode(EventPacket.self, from: Data(json.utf8)), p)
    }

    func testDemoPacketsExportCleanly() async throws {
        for p in try await DemoMissionControlService(clock: { t0 }).packets() {
            XCTAssertFalse(p.markdown().isEmpty)
            XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(p.jsonString().utf8)))
        }
    }
}
