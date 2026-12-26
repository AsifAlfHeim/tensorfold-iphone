import Foundation

public enum APNsEnvironment: String, Codable, Sendable, Equatable {
    case production
    case sandbox
}

public enum APNsTokenEncoding {
    /// Lowercase 2-digit hex representation of an APNs device token.
    public static func hexString(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

public struct DeviceRegistrationPayload: Codable, Sendable, Equatable {
    public var deviceToken: String
    public var environment: APNsEnvironment
    public var label: String?

    enum CodingKeys: String, CodingKey {
        case deviceToken = "device_token"
        case environment
        case label
    }

    public init(deviceToken: String, environment: APNsEnvironment = .production, label: String? = nil) {
        self.deviceToken = deviceToken
        self.environment = environment
        self.label = label
    }
}

public struct DeviceRegistrationResult: Codable, Sendable, Equatable {
    public var ok: Bool
    public var registered: Bool
    public var environment: String?
    public var tokenPrefix: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case registered
        case environment
        case tokenPrefix = "token_prefix"
    }

    public init(ok: Bool, registered: Bool, environment: String? = nil, tokenPrefix: String? = nil) {
        self.ok = ok
        self.registered = registered
        self.environment = environment
        self.tokenPrefix = tokenPrefix
    }
}

public enum PushRegistrationState: Equatable, Sendable {
    case unknown
    case notAuthorized
    case denied
    case awaitingToken
    case registered(tokenPrefix: String)
    case failed(String)

    public var isRegistered: Bool {
        if case .registered = self { return true }
        return false
    }

    public var needsPermissionPrompt: Bool {
        switch self {
        case .unknown, .notAuthorized: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .unknown: return "Push: Not configured"
        case .notAuthorized: return "Push: Not enabled"
        case .denied: return "Push: Denied (enable in iOS Settings)"
        case .awaitingToken: return "Push: Waiting for Apple token…"
        case .registered(let prefix): return "Push: Registered (\(prefix)…)"
        case .failed(let msg): return "Push error: \(msg)"
        }
    }
}

/// Platform-neutral mirror of UNAuthorizationStatus so the store stays testable on macOS.
public enum PushAuthorizationStatus: String, Sendable, Equatable, CaseIterable {
    case notDetermined, denied, authorized, provisional, ephemeral
}

/// Launch arguments XCUITests pass. Production launches carry none of these and are unchanged.
public struct LaunchConfiguration: Sendable, Equatable {
    public var isUITesting: Bool
    public var forceDemo: Bool
    public init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        isUITesting = arguments.contains("-ui-testing")
        forceDemo = isUITesting || arguments.contains("-demo-mode")
    }
}
