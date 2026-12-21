import AlenaCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

private final class StubProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url else { return }
    let data: String
    switch (request.httpMethod, url.path) {
    case ("GET", "/api/v1/stream")
    where request.value(forHTTPHeaderField: "Last-Event-ID") == "job:8"
      && request.value(forHTTPHeaderField: "Accept") == "text/event-stream":
      data = """
        id: job:9
        data: {"jobId":"job","seq":9,"sessionId":"s","messageId":"m","kind":"artifactProgress","payload":{"progress":0.5,"artifact":{"id":"art"}},"timestamp":"2026-12-21T12:00:00.123Z"}


        """
    case ("PATCH", "/api/v1/nodes/node_m1/policy"):
      data = "{}"
    default:
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    guard
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(data.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@Test func liveTransport() async throws {
  let config = URLSessionConfiguration.ephemeral
  config.protocolClasses = [StubProtocol.self]
  let url = try #require(URL(string: "https://hub.invalid"))
  let client = LiveAlenaHubClient(baseURL: url, session: URLSession(configuration: config))
  let result = try await client.send(
    "PATCH", path: "nodes/node_m1/policy", body: ["autoUnloadIdleMinutes": 10])
  #expect(result == Data("{}".utf8))
  var events: [AlenaStreamEvent] = []
  for try await e in client.stream(lastEventId: "job:8") { events.append(e) }
  let event = try #require(events.first)
  #expect(event.id == "job:9")
  #expect(event.progress == 0.5)
  #expect(event.additionalPayload["artifact"] == .object(["id": .string("art")]))
  #expect(
    try JSONDecoder().decode(AlenaStreamEvent.self, from: JSONEncoder().encode(event)) == event)
}
