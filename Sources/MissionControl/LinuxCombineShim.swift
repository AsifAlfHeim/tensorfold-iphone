// Linux-only stand-ins so `swift test` builds the platform-neutral core without Combine.
// On Apple platforms Combine exists and this file compiles to nothing.
#if !canImport(Combine)
public protocol ObservableObject: AnyObject {}

@propertyWrapper
public struct Published<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
#endif

#if !canImport(Security)
import Foundation
/// No Keychain off Apple platforms: Linux test builds keep the key in memory only.
public typealias KeychainSecretStore = InMemorySecretStore
#endif
