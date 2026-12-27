import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MissionControl

final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var req = request
        if req.httpBody == nil, let s = req.httpBodyStream {
            s.open(); var d = Data(); var buf = [UInt8](repeating: 0, count: 1024)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: 1024); if n <= 0 { break }; d.append(buf, count: n) }
            req.httpBody = d
        }
        Self.seen.append(req)
        let (code, data) = Self.handler?(req) ?? (500, Data())
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: c)
    }
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

func hb(_ id: MachineID, age: TimeInterval = 2, gaming: Bool = false, now: Date = t0) -> MachineHeartbeat {
    MachineHeartbeat(id: id, lastBeat: now.addingTimeInterval(-age), cpuPercent: 10, ramPercent: 20, tempC: 40, gamingMode: gaming)
}

func sampleIndicators() -> MarketIndicators {
    MarketIndicators(symbol: "SPY", price: 612.5, vwap: 611.9, orbHigh: 612.0, orbLow: 609.0, ema9: 612.1, ema20: 611.0,
                     rvol: 1.8, atr: 3.1, regime: .trendUp, asOf: t0)
}

func samplePacket() -> EventPacket {
    EventPacket(id: "pkt-1", createdAt: t0, symbol: "SPY", headline: "Fed minutes hawkish", source: "Reuters",
                prediction: MovePrediction(direction: .bearish, impact: .high, confidence: 0.71, rationale: "Rates up."),
                indicators: sampleIndicators(), notes: ["Paper only"])
}
