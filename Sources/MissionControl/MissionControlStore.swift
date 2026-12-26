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
    @Published public private(set) var pushState: PushRegistrationState = .unknown
    @Published public private(set) var deviceToken: String?
    @Published public var settings: MissionControlSettings { didSet { persistSettings(); if oldValue != settings { restartPolling() } } }

    private let defaults: UserDefaults
    private let secrets: SecretStore
    private let makeService: ServiceFactory
    private let clock: @Sendable () -> Date
    private var pollTask: Task<Void, Never>?
    private static let settingsKey = "alena.missioncontrol.settings"
    private static let deviceTokenKey = "alena.apns.deviceToken"
    private static let deviceEnvKey = "alena.apns.environment"
    private static let deviceLabelKey = "alena.apns.label"
    private var deviceEnvironment: APNsEnvironment = .production
    private var deviceLabel: String?

    public init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore(),
                clock: @escaping @Sendable () -> Date = { Date() },
                makeService: @escaping ServiceFactory = MissionControlStore.defaultFactory) {
        self.defaults = defaults; self.secrets = secrets; self.makeService = makeService; self.clock = clock
        if let d = defaults.data(forKey: Self.settingsKey),
           let s = try? JSONDecoder().decode(MissionControlSettings.self, from: d) { settings = s } else { settings = .default }
        self.deviceToken = defaults.string(forKey: Self.deviceTokenKey)
        if let rawEnv = defaults.string(forKey: Self.deviceEnvKey), let env = APNsEnvironment(rawValue: rawEnv) {
            self.deviceEnvironment = env
        }
        self.deviceLabel = defaults.string(forKey: Self.deviceLabelKey)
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

    // MARK: Native APNs push registration

    public func updatePushAuthorization(granted: Bool, denied: Bool) {
        if denied {
            pushState = .denied
        } else if !granted {
            pushState = .notAuthorized
        } else if let token = deviceToken, !token.isEmpty {
            if !pushState.isRegistered { pushState = .awaitingToken }
        } else {
            pushState = .awaitingToken
        }
    }

    public func handleDeviceToken(_ data: Data, environment: APNsEnvironment = .production, label: String? = nil) {
        let hex = APNsTokenEncoding.hexString(from: data)
        guard !hex.isEmpty else { return }
        deviceToken = hex
        deviceEnvironment = environment
        deviceLabel = label
        defaults.set(hex, forKey: Self.deviceTokenKey)
        defaults.set(environment.rawValue, forKey: Self.deviceEnvKey)
        if let label { defaults.set(label, forKey: Self.deviceLabelKey) }
        Task { await syncDeviceRegistrationIfNeeded() }
    }

    public func handlePushRegistrationError(_ message: String) {
        pushState = .failed(message)
    }

    public func syncDeviceRegistrationIfNeeded() async {
        guard let token = deviceToken, !token.isEmpty else { return }
        guard settings.usesLive, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            pushState = .awaitingToken
            return
        }
        do {
            let svc = try makeService(settings, apiKey)
            let res = try await svc.registerDevice(token: token, environment: deviceEnvironment, label: deviceLabel)
            if res.ok && res.registered {
                pushState = .registered(tokenPrefix: res.tokenPrefix ?? String(token.prefix(8)))
            } else {
                pushState = .failed("Server did not confirm registration")
            }
        } catch {
            pushState = .failed(error.localizedDescription)
        }
    }
}
