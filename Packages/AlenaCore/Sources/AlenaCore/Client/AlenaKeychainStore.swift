import Foundation

#if canImport(Security)
  import Security
#endif

public struct AlenaKeychainStore: Sendable {
  // All token access is serialized by lock.
  private final class Memory: @unchecked Sendable {
    let lock = NSLock()
    var token: String?
  }
  private let memory: Memory?
  private let service: String
  private let account: String

  public init(
    service: String = "com.asifalfheim.tensorfold.alena.hub",
    account: String = "hub_bearer_token", inMemory: Bool = false
  ) {
    self.service = service
    self.account = account
    #if canImport(Security)
      memory = inMemory ? Memory() : nil
    #else
      memory = Memory()
    #endif
  }

  #if canImport(Security)
    private var query: [String: Any] {
      [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
        kSecAttrAccount as String: account,
      ]
    }
    private func check(_ status: OSStatus) throws {
      guard status == errSecSuccess else {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
      }
    }
  #endif

  public func saveToken(_ token: String) throws {
    if let memory { return memory.lock.withLock { memory.token = token } }
    #if canImport(Security)
      let attributes: [String: Any] = [
        kSecValueData as String: Data(token.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      let item = query.merging(attributes) { _, new in new }
      let status = SecItemAdd(item as CFDictionary, nil)
      if status == errSecDuplicateItem {
        try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
      } else {
        try check(status)
      }
    #endif
  }

  public func loadToken() -> String? {
    if let memory { return memory.lock.withLock { memory.token } }
    #if canImport(Security)
      var search = query
      search[kSecReturnData as String] = true
      var result: CFTypeRef?
      guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
        let data = result as? Data
      else { return nil }
      return String(data: data, encoding: .utf8)
    #else
      return nil
    #endif
  }

  public func deleteToken() throws {
    if let memory { return memory.lock.withLock { memory.token = nil } }
    #if canImport(Security)
      let status = SecItemDelete(query as CFDictionary)
      if status != errSecItemNotFound { try check(status) }
    #endif
  }
}
