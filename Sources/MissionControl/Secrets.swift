import Foundation
#if canImport(Security)
import Security
#endif

public protocol SecretStore: Sendable {
    func read() -> String?
    func write(_ value: String?) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    public init(_ value: String? = nil) { self.value = value }
    public func read() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    public func write(_ value: String?) throws { lock.lock(); self.value = value; lock.unlock() }
}

#if canImport(Security)
/// Stores the API key as a generic password in the Keychain (this device only, after first unlock).
public struct KeychainSecretStore: SecretStore {
    public let service: String
    public let account: String
    public init(service: String = "app.alena.missioncontrol", account: String = "api-key") {
        self.service = service; self.account = account
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read() -> String? {
        var q = baseQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public func write(_ value: String?) throws {
        let del = SecItemDelete(baseQuery as CFDictionary)
        guard del == errSecSuccess || del == errSecItemNotFound else { throw MissionControlError.transport("Keychain error \(del).") }
        guard let value, !value.isEmpty else { return }
        var q = baseQuery
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw MissionControlError.transport("Keychain error \(status).") }
    }
}
#endif
