import XCTest
@testable import MissionControl

final class PushRegistrationTests: XCTestCase {
    override func tearDown() {
        StubProtocol.handler = nil
        StubProtocol.seen = []
        super.tearDown()
    }

    private func client() throws -> MissionControlClient {
        try MissionControlClient(endpoint: "https://alena.example.com/base", apiKey: "secret", session: StubProtocol.session())
    }

    func testTokenHexEncodingPreservesLeadingZerosAndLowercase() {
        let data = Data([0x00, 0x0a, 0xff, 0x10, 0xab, 0xcd])
        XCTAssertEqual(APNsTokenEncoding.hexString(from: data), "000aff10abcd")
        XCTAssertEqual(APNsTokenEncoding.hexString(from: Data()), "")
        let token32 = Data(repeating: 0x0f, count: 32)
        XCTAssertEqual(APNsTokenEncoding.hexString(from: token32), String(repeating: "0f", count: 32))
    }

    func testRegisterDevicePostsExpectedPathHeadersAndBody() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"{"ok":true,"registered":true,"environment":"production","token_prefix":"deadbeef"}"#.utf8))
        }
        let hex = String(repeating: "deadbeef", count: 8)
        let res = try await client().registerDevice(token: hex, environment: .production, label: "iPhone Duo")
        XCTAssertTrue(res.ok)
        XCTAssertTrue(res.registered)
        XCTAssertEqual(res.environment, "production")
        XCTAssertEqual(res.tokenPrefix, "deadbeef")

        let req = try XCTUnwrap(StubProtocol.seen.last)
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.path, "/base/api/devices")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(req.httpBody)
        let decoded = try JSONDecoder().decode(DeviceRegistrationPayload.self, from: body)
        XCTAssertEqual(decoded.deviceToken, hex)
        XCTAssertEqual(decoded.environment, .production)
        XCTAssertEqual(decoded.label, "iPhone Duo")
    }

    @MainActor
    func testStoreHandleDeviceTokenRegistersInLiveMode() async throws {
        let suite = "alena.push.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let secrets = InMemorySecretStore("secret-key")

        StubProtocol.handler = { _ in
            (200, Data(#"{"ok":true,"registered":true,"environment":"production","token_prefix":"01020304"}"#.utf8))
        }

        let store = MissionControlStore(defaults: defaults, secrets: secrets) { settings, key in
            try MissionControlClient(endpoint: settings.endpoint, apiKey: key, session: StubProtocol.session())
        }
        store.settings = MissionControlSettings(endpoint: "https://alena.example.com", refreshSeconds: 30, mode: .live)

        let tokenBytes = Data([0x01, 0x02, 0x03, 0x04] + Array(repeating: UInt8(0xaa), count: 28))
        store.handleDeviceToken(tokenBytes, environment: .production, label: "Duo")
        await store.syncDeviceRegistrationIfNeeded()

        XCTAssertEqual(store.deviceToken, "01020304" + String(repeating: "aa", count: 28))
        XCTAssertEqual(store.pushState, .registered(tokenPrefix: "01020304"))
        defaults.removePersistentDomain(forName: suite)
    }
}
