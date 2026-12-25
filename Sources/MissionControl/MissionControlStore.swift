import Foundation
import Combine

public enum DataMode: String, Codable, Sendable, CaseIterable { case live, demo }

public struct MissionControlSettings: Codable, Sendable, Equatable {
    public var endpoint: String
    public var refreshSeconds: Double
    public var mode: DataMode

    public static let refreshChoices: [Double] = [5, 10, 15, 30, 60]
    public static let `default` = MissionControlSettings(endpoint: "", refreshSeconds: 15, mode: .demo)

    public init(endpoint: String, refreshSeconds: Double, mode: DataMode) {
        self.endpoint = endpoint; self.refreshSeconds = refreshSeconds; self.mode = mode
    }

    /// Live only when asked for AND a URL is set; otherwise the demo data keeps every screen working.
    public var usesLive: Bool { mode == .live && !endpoint.trimmingCharacters(in: .whitespaces).isEmpty }
}

@MainActor
public final class MissionControlStore: ObservableObject {
    public typealias ServiceFactory = @Sendable (MissionControlSettings, String) throws -> MissionControlService

    @Published public private(set) var snapshot: MissionControlSnapshot = .empty
    @Published public private(set) var lastError: String?
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var alertStatus: String?
    @Published public private(set) var isSendingAlert = false
    @Published public var settings: MissionControlSettings { didSet { persistSettings(); if oldValue != settings { restartPolling() } } }

    private let defaults: UserDefaults
    private let secrets: SecretStore
    private let makeService: ServiceFactory
    private let clock: @Sendable () -> Date
    private var pollTask: Task<Void, Never>?
    private static let settingsKey = "alena.missioncontrol.settings"

    public init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore(),
                clock: @escaping @Sendable () -> Date = { Date() },
                makeService: @escaping ServiceFactory = MissionControlStore.defaultFactory) {
        self.defaults = defaults; self.secrets = secrets; self.makeService = makeService; self.clock = clock
        if let d = defaults.data(forKey: Self.settingsKey),
           let s = try? JSONDecoder().decode(MissionControlSettings.self, from: d) { settings = s } else { settings = .default }
    }

    public nonisolated static let defaultFactory: ServiceFactory = { settings, key in
        settings.usesLive ? try MissionControlClient(endpoint: settings.endpoint, apiKey: key) : DemoMissionControlService()
    }

    public var apiKey: String { secrets.read() ?? "" }
    public func setAPIKey(_ key: String) {
        do { try secrets.write(key.isEmpty ? nil : key); lastError = nil }
        catch { lastError = error.localizedDescription }
        restartPolling()
    }

    public var fleet: FleetStatus { FailoverResolver.resolve(snapshot.heartbeats, now: clock()) }
    public var isDemo: Bool { !settings.usesLive }

    private func persistSettings() {
        if let d = try? JSONEncoder().encode(settings) { defaults.set(d, forKey: Self.settingsKey) }
    }

    // MARK: Refresh + polling

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let svc = try makeService(settings, apiKey)
            snapshot = try await svc.snapshot(now: clock())
            lastError = nil
        } catch is CancellationError {
            return
        } catch {
            // Keep the last good data on screen and say what went wrong.
            lastError = error.localizedDescription
        }
    }

    public func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let seconds = max(2, self.settings.refreshSeconds)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    public func stopPolling() { pollTask?.cancel(); pollTask = nil }

    private func restartPolling() {
        guard pollTask != nil else { return }
        stopPolling(); startPolling()
    }

    // MARK: Test alert

    public func sendTestAlert() async {
        guard !isSendingAlert else { return }
        isSendingAlert = true; alertStatus = nil
        defer { isSendingAlert = false }
        do {
            let r = try await makeService(settings, apiKey).sendTestAlert()
            alertStatus = (r.delivered ? "Sent: " : "Not delivered: ") + r.message
        } catch {
            alertStatus = "Failed: \(error.localizedDescription)"
        }
    }
}
