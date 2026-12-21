import Foundation

public enum AlenaNodeKind: String, Codable, Sendable, Hashable, CaseIterable {
  case macStudio, macBookPro, rdmaCluster, pcGpu, hub, ipad, iphoneDuo
}
public enum AlenaModelCapability: String, Codable, Sendable, Hashable, CaseIterable {
  case chat, reasoning, vision, image, video, audio, code
}
public enum AlenaEngineAvailability: String, Codable, Sendable, Hashable, CaseIterable {
  case free, busy, peakHours, quotaLow, offline
}
public struct AlenaModelDescriptor: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var memoryGB: Double
  public var cachedOnDisk: Bool
  public var capabilities: [AlenaModelCapability]
  public init(
    id: String = UUID().uuidString, name: String, memoryGB: Double, cachedOnDisk: Bool = true,
    capabilities: [AlenaModelCapability]
  ) {
    self.id = id
    self.name = name
    self.memoryGB = memoryGB
    self.cachedOnDisk = cachedOnDisk
    self.capabilities = capabilities
  }
}
public struct AlenaComputeNode: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var kind: AlenaNodeKind
  public var online: Bool
  public var totalMemoryGB: Double
  public var freeMemoryGB: Double
  public var rdmaLinkActive: Bool
  public var gamingFlag: Bool
  public var loadedModelId: String?
  public var availableModels: [AlenaModelDescriptor]
  public var autoUnloadIdleMinutes: Int?
  public var activeLeaseSessionId: String?
  public init(
    id: String = UUID().uuidString, name: String, kind: AlenaNodeKind, online: Bool = true,
    totalMemoryGB: Double, freeMemoryGB: Double, rdmaLinkActive: Bool = false,
    gamingFlag: Bool = false, loadedModelId: String? = nil,
    availableModels: [AlenaModelDescriptor] = [], autoUnloadIdleMinutes: Int? = nil,
    activeLeaseSessionId: String? = nil
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.online = online
    self.totalMemoryGB = totalMemoryGB
    self.freeMemoryGB = freeMemoryGB
    self.rdmaLinkActive = rdmaLinkActive
    self.gamingFlag = gamingFlag
    self.loadedModelId = loadedModelId
    self.availableModels = availableModels
    self.autoUnloadIdleMinutes = autoUnloadIdleMinutes
    self.activeLeaseSessionId = activeLeaseSessionId
  }
}
public struct AlenaCloudEngine: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var provider: String
  public var defaultModel: String
  public var availability: AlenaEngineAvailability
  public var busySessionId: String?
  public var weeklyQuotaPercentUsed: Double
  public var resetAt: Date?
  public var chinaPeakActive: Bool
  public var localOnlyBlocked: Bool
  public init(
    id: String = UUID().uuidString, name: String, provider: String, defaultModel: String,
    availability: AlenaEngineAvailability = .free, busySessionId: String? = nil,
    weeklyQuotaPercentUsed: Double = 0, resetAt: Date? = nil, chinaPeakActive: Bool = false,
    localOnlyBlocked: Bool = true
  ) {
    self.id = id
    self.name = name
    self.provider = provider
    self.defaultModel = defaultModel
    self.availability = availability
    self.busySessionId = busySessionId
    self.weeklyQuotaPercentUsed = weeklyQuotaPercentUsed
    self.resetAt = resetAt
    self.chinaPeakActive = chinaPeakActive
    self.localOnlyBlocked = localOnlyBlocked
  }
}

public enum DeepSeekPeakSchedule {
  public static func isChinaPeakHours(at date: Date = Date()) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    guard let zone = TimeZone(identifier: "Asia/Shanghai") else { return false }
    calendar.timeZone = zone
    return (2...6).contains(calendar.component(.weekday, from: date))
      && (9..<21).contains(calendar.component(.hour, from: date))
  }
}
