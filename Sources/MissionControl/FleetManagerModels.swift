import Foundation
#if canImport(Combine)
import Combine
#endif

// MARK: - Fleet Manager (/api/fleet/*): models, pure engines and the view model
//
// The wire format is the snake_case contract of `/api/fleet/status`. Identity, state and timestamp fields are required,
// so a broken server answer surfaces as a decoding error; numbers accept Postgres NUMERIC strings and default to 0.

extension KeyedDecodingContainer where K == R8Key {
    /// A field with no honest default: missing or malformed throws instead of inventing a value.
    func fmRequire<T: Decodable>(_ t: T.Type, _ keys: String...) throws -> T {
        for k in keys where contains(R8Key(k)) { return try decode(T.self, forKey: R8Key(k)) }
        let key = R8Key(keys.first ?? "")
        throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing \(key.stringValue)"))
    }
    /// Missing/null reads as empty; a malformed element throws so rows never disappear silently.
    func fmList<T: Decodable>(_ t: T.Type, _ key: String) throws -> [T] {
        try decodeIfPresent([T].self, forKey: R8Key(key)) ?? []
    }
    func fmInt(_ key: String) -> Int? { r8Double(key).flatMap { Int(exactly: $0.rounded()) } }
}

public enum FleetSection: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case overview, aiFleet, lanes, machines, topology, services, models, alerts, review, settings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .aiFleet: return "AI Fleet"
        case .lanes: return "Lanes"
        case .machines: return "Machines"
        case .topology: return "Topology"
        case .services: return "Services"
        case .models: return "Models"
        case .alerts: return "Alerts"
        case .review: return "Review"
        case .settings: return "Settings"
        }
    }
    public var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .aiFleet: return "sparkles"
        case .lanes: return "arrow.triangle.branch"
        case .machines: return "desktopcomputer"
        case .topology: return "point.3.connected.trianglepath.dotted"
        case .services: return "gearshape.2"
        case .models: return "cpu"
        case .alerts: return "bell.badge"
        case .review: return "pencil.and.outline"
        case .settings: return "slider.horizontal.3"
        }
    }
}

// MARK: - Burn and pace

public struct FleetBurnPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { date }
    public let date: String
    public let costUSD: Double
    public let units: Double

    public init(date: String, costUSD: Double, units: Double) { self.date = date; self.costUSD = costUSD; self.units = units }
    private enum CodingKeys: String, CodingKey { case date, costUSD = "cost_usd", units }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        date = try c.fmRequire(String.self, "date")
        costUSD = c.r8Double("cost_usd", "total_cost_usd") ?? 0; units = c.r8Double("units", "total_units") ?? 0
    }
}

public enum PaceStatus: String, Codable, Sendable, Equatable { case under, onTrack = "on_track", hot, critical }

public struct FleetAccountPacer: Codable, Sendable, Equatable, Identifiable {
    public var id: String { accountID }
    public let accountID: String
    public let displayName: String
    public let provider: String
    public let usedPct: Double
    public let expectedPct: Double
    public let deltaPct: Double
    public let status: PaceStatus
    public let resetAt: Date?
    public let hoursUntilReset: Double?
    public let projectedEndPct: Double
    public let usageURL: String?

    public init(accountID: String, displayName: String, provider: String, usedPct: Double, expectedPct: Double, deltaPct: Double,
                status: PaceStatus, resetAt: Date?, hoursUntilReset: Double?, projectedEndPct: Double, usageURL: String?) {
        self.accountID = accountID; self.displayName = displayName; self.provider = provider; self.usedPct = usedPct
        self.expectedPct = expectedPct; self.deltaPct = deltaPct; self.status = status; self.resetAt = resetAt
        self.hoursUntilReset = hoursUntilReset; self.projectedEndPct = projectedEndPct; self.usageURL = usageURL
    }
    private enum CodingKeys: String, CodingKey {
        case accountID = "account_id", displayName = "display_name", provider, usedPct = "used_pct", expectedPct = "expected_pct"
        case deltaPct = "delta_pct", status, resetAt = "reset_at", hoursUntilReset = "hours_until_reset"
        case projectedEndPct = "projected_end_pct", usageURL = "usage_url"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        accountID = try c.fmRequire(String.self, "account_id")
        displayName = c.r8String("display_name") ?? accountID; provider = c.r8String("provider") ?? ""
        usedPct = c.r8Double("used_pct") ?? 0; expectedPct = c.r8Double("expected_pct") ?? 0
        deltaPct = c.r8Double("delta_pct") ?? (usedPct - expectedPct)
        status = try c.fmRequire(PaceStatus.self, "status")
        resetAt = c.r8(Date.self, "reset_at"); hoursUntilReset = c.r8Double("hours_until_reset")
        projectedEndPct = c.r8Double("projected_end_pct") ?? usedPct; usageURL = c.r8String("usage_url")
    }
    /// The usage page, only when it is a real https link.
    public var usageLink: URL? {
        guard let usageURL, let u = URL(string: usageURL), u.scheme?.lowercased() == "https", u.host != nil else { return nil }
        return u
    }
}

// MARK: - Lanes

public enum CodingLaneStatus: String, Codable, Sendable, CaseIterable, Equatable {
    case running, idle, paused, blocked, error, completed
    public var title: String { rawValue.capitalized }
}

public struct CodingLane: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let engine: String
    public let model: String
    public let repo: String
    public let branch: String
    public let machine: String
    public var status: CodingLaneStatus
    public let task: String
    public let startedAt: Date
    public let updatedAt: Date
    public let elapsedSec: Int
    public let progressPct: Double
    public let parentID: String?
    public let dependsOn: [String]
    public let tokensUsed: Int
    public let costUSD: Double
    public let canControl: Bool

    public init(id: String, name: String, engine: String, model: String, repo: String, branch: String, machine: String,
                status: CodingLaneStatus, task: String, startedAt: Date, updatedAt: Date, elapsedSec: Int, progressPct: Double,
                parentID: String? = nil, dependsOn: [String] = [], tokensUsed: Int = 0, costUSD: Double = 0, canControl: Bool = false) {
        self.id = id; self.name = name; self.engine = engine; self.model = model; self.repo = repo; self.branch = branch
        self.machine = machine; self.status = status; self.task = task; self.startedAt = startedAt; self.updatedAt = updatedAt
        self.elapsedSec = elapsedSec; self.progressPct = progressPct; self.parentID = parentID; self.dependsOn = dependsOn
        self.tokensUsed = tokensUsed; self.costUSD = costUSD; self.canControl = canControl
    }
    private enum CodingKeys: String, CodingKey {
        case id, name, engine, model, repo, branch, machine, status, task, startedAt = "started_at", updatedAt = "updated_at"
        case elapsedSec = "elapsed_sec", progressPct = "progress_pct", parentID = "parent_id", dependsOn = "depends_on"
        case tokensUsed = "tokens_used", costUSD = "cost_usd", canControl = "can_control"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id")
        name = c.r8String("name") ?? id; engine = c.r8String("engine") ?? ""; model = c.r8String("model") ?? ""
        repo = c.r8String("repo") ?? ""; branch = c.r8String("branch") ?? ""; machine = c.r8String("machine") ?? ""
        status = try c.fmRequire(CodingLaneStatus.self, "status"); task = c.r8String("task") ?? ""
        startedAt = try c.fmRequire(Date.self, "started_at"); updatedAt = try c.fmRequire(Date.self, "updated_at")
        elapsedSec = max(0, c.fmInt("elapsed_sec") ?? 0); progressPct = min(100, max(0, c.r8Double("progress_pct") ?? 0))
        parentID = c.r8String("parent_id"); dependsOn = try c.fmList(String.self, "depends_on")
        tokensUsed = c.fmInt("tokens_used") ?? 0; costUSD = c.r8Double("cost_usd") ?? 0
        // Controls stay off unless the server grants them.
        canControl = c.r8(Bool.self, "can_control") ?? false
    }

    /// Live clock: a running lane keeps counting from the last server reading; every other state holds still.
    public func elapsed(at now: Date) -> Int {
        guard status == .running else { return elapsedSec }
        return max(elapsedSec, Int(min(max(0, now.timeIntervalSince(startedAt)), 3.15e9)))
    }
    /// `4m 05s`, `2h 07m`, `1d 03h`.
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        if s < 86_400 { return String(format: "%dh %02dm", s / 3600, s % 3600 / 60) }
        return String(format: "%dd %02dh", s / 86_400, s % 86_400 / 3600)
    }
}

public enum LaneControlAction: String, Codable, Sendable, CaseIterable, Equatable {
    case pause, resume, restart
    public var title: String { rawValue.capitalized }
    /// What the lane becomes once the relay has actually applied the action.
    public var resultingStatus: CodingLaneStatus { self == .pause ? .paused : .running }

    /// The buttons that make sense for a lane right now.
    public static func available(for lane: CodingLane) -> [LaneControlAction] {
        guard lane.canControl else { return [] }
        switch lane.status {
        case .running: return [.pause, .restart]
        case .paused, .idle: return [.resume, .restart]
        case .blocked, .error, .completed: return [.restart]
        }
    }
}

public struct LaneControlResult: Codable, Sendable, Equatable {
    public let ok: Bool
    public let laneID: String
    public let action: LaneControlAction
    public let forwardedToRelay: Bool
    public let status: String
    public let message: String

    public init(ok: Bool, laneID: String, action: LaneControlAction, forwardedToRelay: Bool, status: String, message: String) {
        self.ok = ok; self.laneID = laneID; self.action = action; self.forwardedToRelay = forwardedToRelay
        self.status = status; self.message = message
    }
    private enum CodingKeys: String, CodingKey {
        case ok, laneID = "lane_id", action, forwardedToRelay = "forwarded_to_relay", status, message
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        ok = try c.fmRequire(Bool.self, "ok"); laneID = try c.fmRequire(String.self, "lane_id")
        action = try c.fmRequire(LaneControlAction.self, "action")
        forwardedToRelay = c.r8(Bool.self, "forwarded_to_relay") ?? false
        status = c.r8String("status") ?? ""; message = c.r8String("message", "error") ?? ""
    }
    /// True only when a machine really acted: not for a request that stopped at the server, nor for a relay dry run.
    public var changedLane: Bool { ok && forwardedToRelay && status != "dry_run" }
}

public struct LaneFeedEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let laneID: String
    public let laneName: String
    public let eventType: String
    public let message: String
    public let timestamp: Date
    public let machine: String

    public init(id: String, laneID: String, laneName: String, eventType: String, message: String, timestamp: Date, machine: String) {
        self.id = id; self.laneID = laneID; self.laneName = laneName; self.eventType = eventType; self.message = message
        self.timestamp = timestamp; self.machine = machine
    }
    private enum CodingKeys: String, CodingKey {
        case id, laneID = "lane_id", laneName = "lane_name", eventType = "event_type", message, timestamp, machine
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); laneID = c.r8String("lane_id") ?? ""; laneName = c.r8String("lane_name") ?? laneID
        eventType = c.r8String("event_type") ?? "progress"; message = c.r8String("message") ?? ""
        timestamp = try c.fmRequire(Date.self, "timestamp"); machine = c.r8String("machine") ?? ""
    }
}

// MARK: - Services, topology, models

public struct FleetServiceItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let kind: String // "service" | "routine"
    public let machine: String
    public let status: String // "healthy" | "degraded" | "standby" | "down"
    public let uptimePct: Double
    public let lastRunAt: Date?
    public let nextRunAt: Date?
    public let detail: String

    public init(id: String, name: String, kind: String, machine: String, status: String, uptimePct: Double,
                lastRunAt: Date? = nil, nextRunAt: Date? = nil, detail: String = "") {
        self.id = id; self.name = name; self.kind = kind; self.machine = machine; self.status = status
        self.uptimePct = uptimePct; self.lastRunAt = lastRunAt; self.nextRunAt = nextRunAt; self.detail = detail
    }
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, machine, status, uptimePct = "uptime_pct", lastRunAt = "last_run_at", nextRunAt = "next_run_at", detail
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); name = c.r8String("name") ?? id; kind = c.r8String("kind") ?? "service"
        machine = c.r8String("machine") ?? ""; status = try c.fmRequire(String.self, "status")
        uptimePct = min(100, max(0, c.r8Double("uptime_pct") ?? 0))
        lastRunAt = c.r8(Date.self, "last_run_at"); nextRunAt = c.r8(Date.self, "next_run_at"); detail = c.r8String("detail") ?? ""
    }
    public var isRoutine: Bool { kind == "routine" }
}

public struct TopologyNode: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let role: String // "leader" | "standby" | "optional_standby" | "gaming" | "relay" | "down"
    public let status: String // "online" | "standby" | "gaming" | "offline"
    public let host: String
    public let badges: [String]
    public let cpuPct: Double?
    public let ramPct: Double?
    public let gpuPct: Double?
    /// Unit coordinates (0...1) so every layout scales the same map.
    public let x: Double
    public let y: Double

    public init(id: String, label: String, role: String, status: String, host: String, badges: [String] = [],
                cpuPct: Double? = nil, ramPct: Double? = nil, gpuPct: Double? = nil, x: Double, y: Double) {
        self.id = id; self.label = label; self.role = role; self.status = status; self.host = host; self.badges = badges
        self.cpuPct = cpuPct; self.ramPct = ramPct; self.gpuPct = gpuPct; self.x = x; self.y = y
    }
    private enum CodingKeys: String, CodingKey {
        case id, label, role, status, host = "ip_or_host", badges, cpuPct = "cpu_pct", ramPct = "ram_pct", gpuPct = "gpu_pct", x, y
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); label = c.r8String("label") ?? id
        role = try c.fmRequire(String.self, "role"); status = try c.fmRequire(String.self, "status")
        host = c.r8String("ip_or_host", "host") ?? ""; badges = try c.fmList(String.self, "badges")
        cpuPct = c.r8Double("cpu_pct"); ramPct = c.r8Double("ram_pct"); gpuPct = c.r8Double("gpu_pct")
        x = c.r8Double("x") ?? 0.5; y = c.r8Double("y") ?? 0.5
    }
    public var isOptionalStandby: Bool { role == "optional_standby" || OptionalStandbyMachine.isOptional(id) }
    public var isGaming: Bool { role == "gaming" || status == "gaming" }
    /// A sleeping PROLED is normal; only a required machine going dark needs attention.
    public var needsAttention: Bool { !isOptionalStandby && (status == "offline" || role == "down") }
}

public struct TopologyLink: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let fromID: String
    public let toID: String
    public let label: String
    public let kind: String // "tb5_rdma" | "tailscale" | "https_relay" | "lan"
    public let status: String // "active" | "standby" | "degraded" | "down"
    public let bandwidthGbps: Double?
    public let latencyMs: Double?

    public init(id: String, fromID: String, toID: String, label: String, kind: String, status: String,
                bandwidthGbps: Double? = nil, latencyMs: Double? = nil) {
        self.id = id; self.fromID = fromID; self.toID = toID; self.label = label; self.kind = kind; self.status = status
        self.bandwidthGbps = bandwidthGbps; self.latencyMs = latencyMs
    }
    private enum CodingKeys: String, CodingKey {
        case id, fromID = "from", toID = "to", label, kind, status, bandwidthGbps = "bandwidth_gbps", latencyMs = "latency_ms"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); fromID = try c.fmRequire(String.self, "from", "from_id")
        toID = try c.fmRequire(String.self, "to", "to_id"); label = c.r8String("label") ?? ""
        kind = try c.fmRequire(String.self, "kind"); status = try c.fmRequire(String.self, "status")
        bandwidthGbps = c.r8Double("bandwidth_gbps"); latencyMs = c.r8Double("latency_ms")
    }
}

public struct FleetTopology: Codable, Sendable, Equatable {
    public let nodes: [TopologyNode]
    public let links: [TopologyLink]
    public init(nodes: [TopologyNode] = [], links: [TopologyLink] = []) { self.nodes = nodes; self.links = links }
    public func node(_ id: String) -> TopologyNode? { nodes.first { $0.id == id } }
}

public struct FleetAIModelItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let provider: String
    public let location: String // "local" | "cloud"
    public let hostOrAccount: String
    public let status: String // "loaded" | "unloaded" | "available" | "rate_limited"
    public let vramGB: Double?
    public let contextK: Int?
    public let quantization: String?
    public let speedTPS: Double?

    public init(id: String, name: String, provider: String, location: String, hostOrAccount: String, status: String,
                vramGB: Double? = nil, contextK: Int? = nil, quantization: String? = nil, speedTPS: Double? = nil) {
        self.id = id; self.name = name; self.provider = provider; self.location = location; self.hostOrAccount = hostOrAccount
        self.status = status; self.vramGB = vramGB; self.contextK = contextK; self.quantization = quantization; self.speedTPS = speedTPS
    }
    private enum CodingKeys: String, CodingKey {
        case id, name, provider, location, hostOrAccount = "host_or_account", status, vramGB = "vram_gb", contextK = "context_k"
        case quantization, speedTPS = "speed_tps"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); name = c.r8String("name") ?? id; provider = c.r8String("provider") ?? ""
        location = try c.fmRequire(String.self, "location"); hostOrAccount = c.r8String("host_or_account") ?? ""
        status = try c.fmRequire(String.self, "status"); vramGB = c.r8Double("vram_gb"); contextK = c.fmInt("context_k")
        quantization = c.r8String("quantization"); speedTPS = c.r8Double("speed_tps")
    }
    public var isLocal: Bool { location == "local" }
}

// MARK: - Alerts

public enum FleetAlertSeverity: String, Codable, Sendable, CaseIterable, Equatable {
    case critical, warning, info
    /// Lower sorts first.
    public var rank: Int { switch self { case .critical: return 0; case .warning: return 1; case .info: return 2 } }
}

public enum FleetAlertState: String, Codable, Sendable, Equatable {
    case active, acknowledged, snoozed
}

public struct FleetAlertItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { key }
    public let key: String
    public let severity: FleetAlertSeverity
    public let source: String
    public let title: String
    public let message: String
    public let createdAt: Date
    public var state: FleetAlertState
    public var snoozedUntil: Date?

    public init(key: String, severity: FleetAlertSeverity, source: String, title: String, message: String, createdAt: Date,
                state: FleetAlertState = .active, snoozedUntil: Date? = nil) {
        self.key = key; self.severity = severity; self.source = source; self.title = title; self.message = message
        self.createdAt = createdAt; self.state = state; self.snoozedUntil = snoozedUntil
    }
    private enum CodingKeys: String, CodingKey {
        case key, severity, source, title, message, createdAt = "created_at", state, snoozedUntil = "snoozed_until"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        key = try c.fmRequire(String.self, "key"); severity = try c.fmRequire(FleetAlertSeverity.self, "severity")
        source = c.r8String("source") ?? ""; title = c.r8String("title") ?? key; message = c.r8String("message") ?? ""
        createdAt = try c.fmRequire(Date.self, "created_at"); state = try c.fmRequire(FleetAlertState.self, "state")
        snoozedUntil = c.r8(Date.self, "snoozed_until")
    }

    /// A snooze that has run out counts as active again without waiting for the next refresh.
    public func effectiveState(at now: Date) -> FleetAlertState {
        guard state == .snoozed else { return state }
        guard let until = snoozedUntil, until > now else { return .active }
        return .snoozed
    }
}

public enum FleetAlertAction: String, Codable, Sendable, CaseIterable, Equatable {
    case acknowledge, snooze1h = "snooze_1h", unsnooze
}

public enum FleetAlertEngine {
    public static let snoozeSeconds: TimeInterval = 3600

    public static func apply(_ action: FleetAlertAction, to alert: FleetAlertItem, now: Date) -> FleetAlertItem {
        var a = alert
        switch action {
        case .acknowledge: a.state = .acknowledged; a.snoozedUntil = nil
        case .snooze1h: a.state = .snoozed; a.snoozedUntil = now.addingTimeInterval(snoozeSeconds)
        case .unsnooze: a.state = .active; a.snoozedUntil = nil
        }
        return a
    }

    /// Alerts that want attention now, worst first then newest.
    public static func active(_ alerts: [FleetAlertItem], settings: FleetManagerSettings, now: Date) -> [FleetAlertItem] {
        alerts.filter { $0.effectiveState(at: now) == .active && !(settings.muteOptionalStandby && OptionalStandbyMachine.isOptional($0.source)) }
            .sorted { ($0.severity.rank, $1.createdAt) < ($1.severity.rank, $0.createdAt) }
    }
}

// MARK: - Settings

public enum AccountTapBehavior: String, Codable, Sendable, CaseIterable, Equatable {
    case details, usageURL = "usage_url", preferApp = "prefer_app"
}

public struct FleetManagerSettings: Codable, Sendable, Equatable {
    public var relayURL: String
    /// Read-only: the server reports whether it holds a token. The token itself never reaches the app.
    public var relayTokenSet: Bool
    public var controlsEnabled: Bool
    public var laneFeedURL: String
    public var laneFeedPollSec: Int
    public var accountTapAction: AccountTapBehavior
    public var deskNightDimming: Bool
    public var deskDimStartHour: Int
    public var deskDimEndHour: Int
    public var deskBurnInShift: Bool
    public var muteOptionalStandby: Bool
    public var lowCreditThresholdUSD: Double
    /// Points above an even burn before an account reads hot (1...100), not a share of its quota.
    public var highPaceThresholdPct: Double
    public var snoozeDefaultMinutes: Int

    public init(relayURL: String = "https://live-minimap-ak.fly.dev", relayTokenSet: Bool = false, controlsEnabled: Bool = false,
                laneFeedURL: String = "https://pocket-fleet-suggest.vercel.app/api/lanes", laneFeedPollSec: Int = 20,
                accountTapAction: AccountTapBehavior = .details, deskNightDimming: Bool = true, deskDimStartHour: Int = 22,
                deskDimEndHour: Int = 7, deskBurnInShift: Bool = true, muteOptionalStandby: Bool = true,
                lowCreditThresholdUSD: Double = 5, highPaceThresholdPct: Double = 15, snoozeDefaultMinutes: Int = 60) {
        self.relayURL = relayURL; self.relayTokenSet = relayTokenSet; self.controlsEnabled = controlsEnabled
        self.laneFeedURL = laneFeedURL; self.laneFeedPollSec = laneFeedPollSec; self.accountTapAction = accountTapAction
        self.deskNightDimming = deskNightDimming; self.deskDimStartHour = deskDimStartHour; self.deskDimEndHour = deskDimEndHour
        self.deskBurnInShift = deskBurnInShift; self.muteOptionalStandby = muteOptionalStandby
        self.lowCreditThresholdUSD = lowCreditThresholdUSD; self.highPaceThresholdPct = highPaceThresholdPct
        self.snoozeDefaultMinutes = snoozeDefaultMinutes
    }
    public static let `default` = FleetManagerSettings()

    private enum CodingKeys: String, CodingKey {
        case relayURL = "relay_url", relayTokenSet = "relay_token_set", controlsEnabled = "controls_enabled"
        case laneFeedURL = "lane_feed_url", laneFeedPollSec = "lane_feed_poll_sec", accountTapAction = "account_tap_action"
        case deskNightDimming = "desk_night_dimming", deskDimStartHour = "desk_dim_start_hour", deskDimEndHour = "desk_dim_end_hour"
        case deskBurnInShift = "desk_burn_in_shift", alertPrefs = "alert_prefs"
    }
    private enum AlertKeys: String, CodingKey {
        case muteOptionalStandby = "mute_optional_standby", lowCreditThresholdUSD = "low_credit_threshold_usd"
        case highPaceThresholdPct = "high_pace_threshold_pct", snoozeDefaultMinutes = "snooze_default_minutes"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self), d = FleetManagerSettings.default
        let a = try? c.nestedContainer(keyedBy: R8Key.self, forKey: R8Key("alert_prefs"))
        self.init(relayURL: c.r8String("relay_url") ?? d.relayURL,
                  relayTokenSet: c.r8(Bool.self, "relay_token_set") ?? false,
                  controlsEnabled: c.r8(Bool.self, "controls_enabled") ?? false,
                  laneFeedURL: c.r8String("lane_feed_url") ?? d.laneFeedURL,
                  laneFeedPollSec: c.fmInt("lane_feed_poll_sec") ?? d.laneFeedPollSec,
                  accountTapAction: c.r8(AccountTapBehavior.self, "account_tap_action") ?? d.accountTapAction,
                  deskNightDimming: c.r8(Bool.self, "desk_night_dimming") ?? d.deskNightDimming,
                  deskDimStartHour: c.fmInt("desk_dim_start_hour") ?? d.deskDimStartHour,
                  deskDimEndHour: c.fmInt("desk_dim_end_hour") ?? d.deskDimEndHour,
                  deskBurnInShift: c.r8(Bool.self, "desk_burn_in_shift") ?? d.deskBurnInShift,
                  muteOptionalStandby: a?.r8(Bool.self, "mute_optional_standby") ?? d.muteOptionalStandby,
                  lowCreditThresholdUSD: a?.r8Double("low_credit_threshold_usd") ?? d.lowCreditThresholdUSD,
                  highPaceThresholdPct: a?.r8Double("high_pace_threshold_pct") ?? d.highPaceThresholdPct,
                  snoozeDefaultMinutes: a?.fmInt("snooze_default_minutes") ?? d.snoozeDefaultMinutes)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(relayURL, forKey: .relayURL); try c.encode(relayTokenSet, forKey: .relayTokenSet)
        try c.encode(controlsEnabled, forKey: .controlsEnabled); try c.encode(laneFeedURL, forKey: .laneFeedURL)
        try c.encode(laneFeedPollSec, forKey: .laneFeedPollSec); try c.encode(accountTapAction, forKey: .accountTapAction)
        try c.encode(deskNightDimming, forKey: .deskNightDimming); try c.encode(deskDimStartHour, forKey: .deskDimStartHour)
        try c.encode(deskDimEndHour, forKey: .deskDimEndHour); try c.encode(deskBurnInShift, forKey: .deskBurnInShift)
        var a = c.nestedContainer(keyedBy: AlertKeys.self, forKey: .alertPrefs)
        try a.encode(muteOptionalStandby, forKey: .muteOptionalStandby)
        try a.encode(lowCreditThresholdUSD, forKey: .lowCreditThresholdUSD)
        try a.encode(highPaceThresholdPct, forKey: .highPaceThresholdPct)
        try a.encode(snoozeDefaultMinutes, forKey: .snoozeDefaultMinutes)
    }

    /// Trims URLs and keeps every number in the range the server accepts; it rejects the whole save otherwise.
    public func sanitized() -> FleetManagerSettings {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double { v.isFinite ? min(hi, max(lo, v)) : fallback }
        var s = self
        s.relayURL = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        s.laneFeedURL = laneFeedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        s.laneFeedPollSec = min(3600, max(5, laneFeedPollSec))
        s.deskDimStartHour = min(23, max(0, deskDimStartHour)); s.deskDimEndHour = min(23, max(0, deskDimEndHour))
        s.lowCreditThresholdUSD = clamp(lowCreditThresholdUSD, 0, 10_000, Self.default.lowCreditThresholdUSD)
        s.highPaceThresholdPct = clamp(highPaceThresholdPct, 1, 100, Self.default.highPaceThresholdPct)
        s.snoozeDefaultMinutes = min(1440, max(1, snoozeDefaultMinutes))
        return s
    }
}

// MARK: - Screenshot review

/// Unit coordinates (0...1) of the image, so markup lands in the same place at every window size.
public struct ReviewStrokePoint: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct ReviewStroke: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let tool: String // "pen" | "highlight" | "box" | "arrow"
    public let colorHex: String
    public let lineWidth: Double
    public let points: [ReviewStrokePoint]
    public init(id: String = UUID().uuidString, tool: String, colorHex: String, lineWidth: Double, points: [ReviewStrokePoint]) {
        self.id = id; self.tool = tool; self.colorHex = colorHex; self.lineWidth = lineWidth; self.points = points
    }
    private enum CodingKeys: String, CodingKey { case id, tool, colorHex = "color_hex", lineWidth = "line_width", points }
}

public enum ReviewDiffMode: String, Codable, Sendable, CaseIterable, Equatable {
    case single, sideBySide, slider
}

public struct FleetReviewSession: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var title: String
    public var notes: String
    public var status: String // "open" | "approved" | "needs_fix"
    public var imageALabel: String
    public var imageBLabel: String
    public var strokes: [ReviewStroke]
    public var diffMode: ReviewDiffMode
    public var updatedAt: Date

    public static let statuses = ["open", "approved", "needs_fix"]

    public init(id: String = UUID().uuidString, title: String, notes: String = "", status: String = "open", imageALabel: String = "Before",
                imageBLabel: String = "After", strokes: [ReviewStroke] = [], diffMode: ReviewDiffMode = .single, updatedAt: Date = Date()) {
        self.id = id; self.title = title; self.notes = notes; self.status = status; self.imageALabel = imageALabel
        self.imageBLabel = imageBLabel; self.strokes = strokes; self.diffMode = diffMode; self.updatedAt = updatedAt
    }
    /// `annotations` is the server's name for the strokes.
    private enum CodingKeys: String, CodingKey {
        case id, title, notes, status, imageALabel = "image_a_label", imageBLabel = "image_b_label", strokes = "annotations"
        case diffMode = "diff_mode", updatedAt = "updated_at"
    }
    private struct Lossy: Decodable {
        let stroke: ReviewStroke?
        init(from decoder: Decoder) throws { stroke = try? ReviewStroke(from: decoder) }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = try c.fmRequire(String.self, "id"); title = c.r8String("title") ?? "Untitled review"; notes = c.r8String("notes") ?? ""
        status = c.r8String("status") ?? "open"
        imageALabel = c.r8String("image_a_label") ?? "Before"; imageBLabel = c.r8String("image_b_label") ?? "After"
        // The server stores annotations untyped, so a shape another client drew is skipped instead of hiding the review.
        strokes = (try c.fmList(Lossy.self, "annotations")).compactMap(\.stroke)
        diffMode = c.r8(ReviewDiffMode.self, "diff_mode") ?? .single
        updatedAt = try c.fmRequire(Date.self, "updated_at", "created_at")
    }
}

// MARK: - Snapshot

public struct FleetManagerSnapshot: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var relayConfigured: Bool
    public var relayStatus: String
    public var burnHistory: [FleetBurnPoint]
    public var pacers: [FleetAccountPacer]
    public var lanes: [CodingLane]
    public var laneFeed: [LaneFeedEvent]
    public var services: [FleetServiceItem]
    public var topology: FleetTopology
    public var models: [FleetAIModelItem]
    public var alerts: [FleetAlertItem]
    public var settings: FleetManagerSettings
    public var reviews: [FleetReviewSession]

    public init(generatedAt: Date, relayConfigured: Bool, relayStatus: String, burnHistory: [FleetBurnPoint] = [],
                pacers: [FleetAccountPacer] = [], lanes: [CodingLane] = [], laneFeed: [LaneFeedEvent] = [],
                services: [FleetServiceItem] = [], topology: FleetTopology = FleetTopology(), models: [FleetAIModelItem] = [],
                alerts: [FleetAlertItem] = [], settings: FleetManagerSettings = .default, reviews: [FleetReviewSession] = []) {
        self.generatedAt = generatedAt; self.relayConfigured = relayConfigured; self.relayStatus = relayStatus
        self.burnHistory = burnHistory; self.pacers = pacers; self.lanes = lanes; self.laneFeed = laneFeed; self.services = services
        self.topology = topology; self.models = models; self.alerts = alerts; self.settings = settings; self.reviews = reviews
    }
    public static let empty = FleetManagerSnapshot(generatedAt: Date(timeIntervalSince1970: 0), relayConfigured: false, relayStatus: "unconfigured")

    private enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at", relayConfigured = "relay_configured", relayStatus = "relay_status", burn, lanes
        case laneFeed = "lane_feed", services, topology, models, alerts, settings, reviews
    }
    private enum BurnKeys: String, CodingKey { case periodDays = "period_days", daily, pacers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        generatedAt = try c.fmRequire(Date.self, "generated_at")
        relayConfigured = c.r8(Bool.self, "relay_configured") ?? false; relayStatus = c.r8String("relay_status") ?? "unconfigured"
        if c.contains(R8Key("burn")), try !c.decodeNil(forKey: R8Key("burn")) {
            let b = try c.nestedContainer(keyedBy: R8Key.self, forKey: R8Key("burn"))
            burnHistory = try b.fmList(FleetBurnPoint.self, "daily"); pacers = try b.fmList(FleetAccountPacer.self, "pacers")
        } else { burnHistory = []; pacers = [] }
        lanes = try c.fmList(CodingLane.self, "lanes"); laneFeed = try c.fmList(LaneFeedEvent.self, "lane_feed")
        services = try c.fmList(FleetServiceItem.self, "services")
        topology = try c.decodeIfPresent(FleetTopology.self, forKey: R8Key("topology")) ?? FleetTopology()
        models = try c.fmList(FleetAIModelItem.self, "models"); alerts = try c.fmList(FleetAlertItem.self, "alerts")
        settings = try c.decodeIfPresent(FleetManagerSettings.self, forKey: R8Key("settings")) ?? .default
        reviews = try c.fmList(FleetReviewSession.self, "reviews")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(generatedAt, forKey: .generatedAt); try c.encode(relayConfigured, forKey: .relayConfigured)
        try c.encode(relayStatus, forKey: .relayStatus)
        var b = c.nestedContainer(keyedBy: BurnKeys.self, forKey: .burn)
        try b.encode(burnHistory.count, forKey: .periodDays); try b.encode(burnHistory, forKey: .daily); try b.encode(pacers, forKey: .pacers)
        try c.encode(lanes, forKey: .lanes); try c.encode(laneFeed, forKey: .laneFeed); try c.encode(services, forKey: .services)
        try c.encode(topology, forKey: .topology); try c.encode(models, forKey: .models); try c.encode(alerts, forKey: .alerts)
        try c.encode(settings, forKey: .settings); try c.encode(reviews, forKey: .reviews)
    }

    public func lane(_ id: String) -> CodingLane? { lanes.first { $0.id == id } }
    public var burnTotalUSD: Double { burnHistory.reduce(0) { $0 + $1.costUSD } }
    public var burnPeakUSD: Double { burnHistory.map(\.costUSD).max() ?? 0 }
}

// MARK: - Pure engines

public struct FleetPace: Sendable, Equatable {
    public let status: PaceStatus
    public let projectedEndPct: Double
    public init(status: PaceStatus, projectedEndPct: Double) { self.status = status; self.projectedEndPct = projectedEndPct }
}

public enum FleetPacerEngine {
    public static let weekHours: Double = 168
    /// Same rules as the server's `computePacer`, so demo, web and app never disagree about an account.
    public static let defaultThreshold: Double = 15
    static let nearlySpent: Double = 95

    /// `threshold` is how many points above an even burn reads hot; twice that, while on course to run out, is critical.
    public static func computePace(usedPct: Double, elapsedFraction: Double, threshold: Double = defaultThreshold) -> FleetPace {
        let used = usedPct.isFinite ? min(100, max(0, usedPct)) : 0
        let t = elapsedFraction.isFinite ? min(1, max(0, elapsedFraction)) : 0
        let delta = used - t * 100
        // Under 2% of the window elapsed, a straight-line projection is noise.
        let projected = min(999, max(used, used / max(t, 0.02)))
        let status: PaceStatus
        if used >= nearlySpent || (delta >= threshold * 2 && projected > 100) { status = .critical }
        else if delta >= threshold { status = .hot }
        else if delta <= -10 { status = .under }
        else { status = .onTrack }
        return FleetPace(status: status, projectedEndPct: projected)
    }

    /// Builds a pacer row from a reset time. When the reset is unknown or already past there is no pace to judge.
    public static func pacer(accountID: String, displayName: String, provider: String, usedPct: Double, resetAt: Date?, now: Date,
                             windowHours: Double = weekHours, threshold: Double = defaultThreshold, usageURL: String? = nil) -> FleetAccountPacer {
        let hours = resetAt.map { max(0, $0.timeIntervalSince(now) / 3600) }
        let fraction = hours.flatMap { $0 > 0 && windowHours > 0 ? min(1, max(0, 1 - $0 / windowHours)) : nil }
        let expected = fraction.map { $0 * 100 } ?? usedPct
        let pace = fraction.map { computePace(usedPct: usedPct, elapsedFraction: $0, threshold: threshold) }
            ?? FleetPace(status: usedPct >= nearlySpent ? .critical : .onTrack, projectedEndPct: usedPct)
        return FleetAccountPacer(accountID: accountID, displayName: displayName, provider: provider, usedPct: usedPct,
                                 expectedPct: expected, deltaPct: usedPct - expected, status: pace.status, resetAt: resetAt,
                                 hoursUntilReset: hours, projectedEndPct: pace.projectedEndPct, usageURL: usageURL)
    }
}

public enum FleetDeskEngine {
    /// Opacity of the black overlay inside the night window.
    public static let nightOpacity: Double = 0.55
    private static let orbit: [(dx: Double, dy: Double)] = [(0, 0), (2, 0), (2, 2), (0, 2), (-2, 2), (-2, 0), (-2, -2), (0, -2), (2, -2)]

    /// A small closed orbit that averages to zero, so static content never sits on the same pixels.
    public static func burnInOffset(tick: Int) -> (dx: Double, dy: Double) {
        let n = orbit.count
        return orbit[((tick % n) + n) % n]
    }

    /// The end hour is exclusive and the window may cross midnight. Equal hours mean no window.
    public static func dimmingOpacity(hour: Int, startHour: Int, endHour: Int, enabled: Bool) -> Double {
        guard enabled, startHour != endHour else { return 0 }
        let inside = startHour < endHour ? (hour >= startHour && hour < endHour) : (hour >= startHour || hour < endHour)
        return inside ? nightOpacity : 0
    }
}

public enum FleetLaneGroupBy: String, Codable, Sendable, CaseIterable, Identifiable, Equatable {
    case none, status, machine, repo, engine
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public struct FleetLaneGroup: Sendable, Equatable, Identifiable {
    public let title: String
    public let lanes: [CodingLane]
    public var id: String { title }
}

public struct FleetLaneFilter: Codable, Sendable, Equatable {
    public var searchText: String
    /// nil shows every status.
    public var statusFilter: CodingLaneStatus?
    public var groupBy: FleetLaneGroupBy
    public init(searchText: String = "", statusFilter: CodingLaneStatus? = nil, groupBy: FleetLaneGroupBy = .none) {
        self.searchText = searchText; self.statusFilter = statusFilter; self.groupBy = groupBy
    }

    /// Every search word must match somewhere; the server's order is kept.
    public func apply(to lanes: [CodingLane]) -> [CodingLane] {
        let words = searchText.lowercased().split(whereSeparator: \.isWhitespace)
        return lanes.filter { l in
            guard statusFilter == nil || l.status == statusFilter else { return false }
            let hay = [l.id, l.name, l.engine, l.model, l.repo, l.branch, l.machine, l.task].joined(separator: "\n").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// Filtered lanes in sections: statuses in their natural order, everything else alphabetical.
    public func groups(for lanes: [CodingLane]) -> [FleetLaneGroup] {
        let hits = apply(to: lanes)
        guard !hits.isEmpty else { return [] }
        let key: (CodingLane) -> String
        switch groupBy {
        case .none: return [FleetLaneGroup(title: "All lanes", lanes: hits)]
        case .status:
            return CodingLaneStatus.allCases.compactMap { s in
                let g = hits.filter { $0.status == s }
                return g.isEmpty ? nil : FleetLaneGroup(title: s.title, lanes: g)
            }
        case .machine: key = { $0.machine }
        case .repo: key = { $0.repo }
        case .engine: key = { $0.engine }
        }
        return Dictionary(grouping: hits) { key($0).isEmpty ? "Unassigned" : key($0) }
            .map { FleetLaneGroup(title: $0.key, lanes: $0.value) }.sorted { $0.title < $1.title }
    }
}

/// Lane node graph: parent and dependency edges plus a column per lane, ready to draw left to right.
public struct FleetLaneGraph: Sendable, Equatable {
    public enum EdgeKind: String, Sendable, Equatable { case parent, dependency }
    public struct Edge: Sendable, Equatable, Identifiable {
        public let from: String
        public let to: String
        public let kind: EdgeKind
        public var id: String { "\(kind.rawValue):\(from)>\(to)" }
    }
    public let edges: [Edge]
    /// 0 for roots; otherwise one past the deepest upstream lane.
    public let depth: [String: Int]

    public init(lanes: [CodingLane]) {
        let ids = Set(lanes.map(\.id))
        var edges: [Edge] = [], seen = Set<String>(), incoming: [String: [String]] = [:]
        func add(_ from: String, _ to: String, _ kind: EdgeKind) {
            let e = Edge(from: from, to: to, kind: kind)
            guard from != to, ids.contains(from), seen.insert(e.id).inserted else { return }
            edges.append(e); incoming[to, default: []].append(from)
        }
        for l in lanes {
            if let p = l.parentID { add(p, l.id, .parent) }
            for d in l.dependsOn { add(d, l.id, .dependency) }
        }
        // Relax at most once per lane: enough for any acyclic graph, and a dependency loop still ends.
        var depth = Dictionary(ids.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        for _ in 0..<ids.count {
            var changed = false
            for l in lanes {
                let want = min(max(0, ids.count - 1), (incoming[l.id] ?? []).map { (depth[$0] ?? 0) + 1 }.max() ?? 0)
                if want > depth[l.id] ?? 0 { depth[l.id] = want; changed = true }
            }
            if !changed { break }
        }
        self.edges = edges; self.depth = depth
    }

    /// Dependencies that have not completed yet.
    public static func unmetDependencies(of lane: CodingLane, in lanes: [CodingLane]) -> [CodingLane] {
        lanes.filter { lane.dependsOn.contains($0.id) && $0.status != .completed }
    }
}

// MARK: - Review packets

/// The `.pfreview` file: a versioned envelope with the session and, optionally, its two screenshots.
public struct FleetReviewPacket: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    public static let kind = "alena.fleet.review"
    public let kind: String
    public let version: Int
    public let session: FleetReviewSession
    public let imageA: Data?
    public let imageB: Data?
    public init(session: FleetReviewSession, imageA: Data? = nil, imageB: Data? = nil) {
        kind = Self.kind; version = Self.currentVersion; self.session = session; self.imageA = imageA; self.imageB = imageB
    }
    private enum CodingKeys: String, CodingKey { case kind, version, session, imageA = "image_a", imageB = "image_b" }
}

public enum FleetReviewCodecError: Error, Equatable, LocalizedError {
    case tooLarge, notAReview, unsupportedVersion(Int), invalidContent
    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "This review is too large to transfer."
        case .notAReview: return "This file is not an Alena review."
        case .unsupportedVersion(let v): return "This review uses format \(v). Update Alena to open it."
        case .invalidContent: return "This review has content Alena can't display."
        }
    }
}

public enum FleetReviewCodec {
    public static let fileExtension = "pfreview"
    /// Files arrive from other devices, so size and content are bounded before anything reaches the UI.
    public static let maxBytes = 32 * 1024 * 1024
    static let maxPoints = 200_000

    public static func encode(_ session: FleetReviewSession, imageA: Data? = nil, imageB: Data? = nil) throws -> Data {
        try encode(packet: FleetReviewPacket(session: session, imageA: imageA, imageB: imageB))
    }
    public static func encode(packet: FleetReviewPacket) throws -> Data {
        let e = MissionControlCoding.encoder(); e.outputFormatting = [.sortedKeys]
        try validate(packet.session)
        let data = try e.encode(packet)
        guard data.count <= maxBytes else { throw FleetReviewCodecError.tooLarge }
        return data
    }

    public static func decode(_ data: Data) throws -> FleetReviewSession { try decodePacket(data).session }
    public static func decodePacket(_ data: Data) throws -> FleetReviewPacket {
        struct Header: Decodable { let kind: String; let version: Int }
        guard data.count <= maxBytes else { throw FleetReviewCodecError.tooLarge }
        let d = MissionControlCoding.decoder()
        guard let h = try? d.decode(Header.self, from: data) else {
            // The Review screen's own share button writes the bare session.
            guard let s = try? d.decode(FleetReviewSession.self, from: data) else { throw FleetReviewCodecError.notAReview }
            try validate(s)
            return FleetReviewPacket(session: s)
        }
        guard h.kind == FleetReviewPacket.kind else { throw FleetReviewCodecError.notAReview }
        guard h.version == FleetReviewPacket.currentVersion else { throw FleetReviewCodecError.unsupportedVersion(h.version) }
        guard let p = try? d.decode(FleetReviewPacket.self, from: data) else { throw FleetReviewCodecError.invalidContent }
        try validate(p.session)
        return p
    }

    static func validate(_ s: FleetReviewSession) throws {
        guard FleetDeepLink.isValidID(s.id), FleetReviewSession.statuses.contains(s.status),
              s.strokes.reduce(0, { $0 + $1.points.count }) <= maxPoints,
              s.strokes.allSatisfy({ k in k.lineWidth > 0 && k.lineWidth <= 200 && k.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } })
        else { throw FleetReviewCodecError.invalidContent }
    }

    /// `alena://fleet/review?id=...`
    public static func deepLink(reviewID: String) -> URL? { FleetDeepLink.review(id: reviewID).url }
    public static func reviewID(from url: URL) -> String? {
        if case .review(let id)? = FleetDeepLink(url: url) { return id }
        return nil
    }
}

// MARK: - View model

@MainActor
public final class FleetManagerViewModel: ObservableObject {
    public typealias ClientFactory = @Sendable (_ baseURL: String, _ token: String) throws -> FleetManagerService

    @Published public var snapshot: FleetManagerSnapshot
    @Published public var selectedSection: FleetSection = .aiFleet
    @Published public var selectedLaneID: String?
    @Published public var showDeskMode = false
    @Published public private(set) var isLoading = false
    @Published public var statusMessage: String?
    // Kept here rather than in view state so folding or rotating the Duo never loses the user's place.
    @Published public var selectedReviewID: String?
    @Published public var laneFilter = FleetLaneFilter()
    /// Reviews edited or received here that the server has not stored yet.
    @Published public private(set) var unsavedReviewIDs: Set<String> = []

    private enum Mode: Equatable { case none, demo, live(baseURL: String, token: String) }
    private var mode: Mode = .none
    private var service: FleetManagerService?
    private var refreshID = 0
    /// Bumped by every change made here, so a refresh that started earlier can't undo it.
    private var changeID = 0
    private let clock: @Sendable () -> Date
    private let makeClient: ClientFactory

    public init(snapshot: FleetManagerSnapshot = .empty, clock: @escaping @Sendable () -> Date = { Date() },
                relay: FleetRelayConfiguration? = nil, makeClient: ClientFactory? = nil) {
        self.snapshot = snapshot; self.clock = clock
        self.makeClient = makeClient ?? { try FleetManagerClient(endpoint: $0, apiKey: $1, relay: relay) }
    }

    public var selectedLane: CodingLane? { selectedLaneID.flatMap { snapshot.lane($0) } }
    public var selectedReview: FleetReviewSession? { snapshot.reviews.first { $0.id == selectedReviewID } }
    public var visibleLanes: [CodingLane] { laneFilter.apply(to: snapshot.lanes) }
    public var laneGroups: [FleetLaneGroup] { laneFilter.groups(for: snapshot.lanes) }
    public var activeAlerts: [FleetAlertItem] { FleetAlertEngine.active(snapshot.alerts, settings: snapshot.settings, now: clock()) }

    // MARK: Refresh

    public func invalidateIdentity() {
        refreshID += 1
        service = nil
        isLoading = false
        statusMessage = nil
        resetData()
        mode = .none
    }

    public func refresh(baseURL: String, token: String, isDemo: Bool) async {
        refreshID += 1
        let id = refreshID
        if isDemo { enterDemo(); isLoading = false; return }

        let next = Mode.live(baseURL: baseURL, token: token)
        if mode != next {
            // Demo rows (or another server's) must never pass for live data.
            let pending = mode == .none ? snapshot.reviews.filter { unsavedReviewIDs.contains($0.id) } : []
            resetData(clearSelection: mode != .none)
            snapshot.reviews = pending
            unsavedReviewIDs = Set(pending.map(\.id))
            statusMessage = nil
            mode = next; service = nil
        }
        do {
            let s = try service ?? makeClient(baseURL, token)
            service = s
            isLoading = true
            defer { if id == refreshID { isLoading = false } }
            let change = changeID
            async let reviews = try? s.reviews()
            var fresh = try await s.status()
            let stored = await reviews
            guard id == refreshID, change == changeID else { return }
            guard fresh.hasUniqueGraphIDs else {
                statusMessage = "Fleet update rejected. Duplicate lane or topology identifiers."
                return
            }
            // Reviews are secondary: if they fail to load, the last known list stays.
            fresh.reviews = mergeReviews(stored)
            snapshot = fresh
            statusMessage = stored == nil ? "Reviews could not be refreshed." : nil
        } catch {
            guard id == refreshID, !isCancellationError(error) else { return }
            statusMessage = Self.describe(error)
        }
    }

    /// Light poll for the Lanes screen (`laneFeedPollSec`): lanes and feed only.
    public func refreshLaneFeed() async {
        guard mode != .demo, let s = service else { return }
        let id = refreshID, change = changeID
        do {
            async let lanes = s.lanes()
            async let feed = s.laneFeed()
            let (l, f) = try await (lanes, feed)
            guard id == refreshID, change == changeID else { return }
            guard Set(l.map(\.id)).count == l.count else {
                statusMessage = "Lane update rejected. Duplicate lane identifiers."
                return
            }
            snapshot.lanes = l; snapshot.laneFeed = f
        } catch { if id == refreshID { report(error) } }
    }

    private func enterDemo() {
        let now = clock()
        var fresh = DemoFleetManager.snapshot(now: now)
        if mode == .demo {
            // Demo has no server, so what the user changed lives only here.
            fresh.settings = snapshot.settings; fresh.reviews = snapshot.reviews; fresh.laneFeed = snapshot.laneFeed
            for i in fresh.lanes.indices { if let old = snapshot.lane(fresh.lanes[i].id) { fresh.lanes[i].status = old.status } }
            for i in fresh.alerts.indices {
                guard let old = snapshot.alerts.first(where: { $0.key == fresh.alerts[i].key }) else { continue }
                fresh.alerts[i].state = old.state; fresh.alerts[i].snoozedUntil = old.snoozedUntil
            }
        } else {
            if mode != .none { resetData() }
            // A review opened from Handoff before the first refresh is still the user's.
            fresh.reviews = snapshot.reviews.filter { unsavedReviewIDs.contains($0.id) } + fresh.reviews
            unsavedReviewIDs = []
        }
        mode = .demo; service = nil; snapshot = fresh; statusMessage = nil
    }

    private func resetData(clearSelection: Bool = true) {
        snapshot = .empty
        if clearSelection {
            selectedLaneID = nil
            selectedReviewID = nil
            showDeskMode = false
            laneFilter = FleetLaneFilter()
        }
        unsavedReviewIDs = []
        changeID += 1
    }

    private func mergeReviews(_ stored: [FleetReviewSession]?) -> [FleetReviewSession] {
        guard let stored else { return snapshot.reviews }
        let unsaved = snapshot.reviews.filter { unsavedReviewIDs.contains($0.id) }
        return unsaved + stored.filter { !unsavedReviewIDs.contains($0.id) }
    }

    // MARK: Lane control

    @discardableResult
    public func sendLaneControl(laneID: String, action: LaneControlAction) async -> LaneControlResult? {
        guard let lane = snapshot.lane(laneID) else { statusMessage = "That lane is no longer running."; return nil }
        guard snapshot.settings.controlsEnabled else { statusMessage = "Lane controls are off in Fleet settings."; return nil }
        guard lane.canControl else { statusMessage = "\(lane.name) can't be controlled from Alena."; return nil }
        do {
            let origin = mode
            let result: LaneControlResult
            if mode == .demo { result = DemoFleetManager.control(lane: lane, action: action) }
            else {
                guard let service else { return notConnected() }
                result = try await service.control(laneID: laneID, action: action, reason: nil)
            }
            guard origin == mode else { return result }
            // The status changes only once the relay has taken the command; a recorded request changes nothing yet.
            if result.changedLane {
                changeID += 1
                if let i = snapshot.lanes.firstIndex(where: { $0.id == laneID }) { snapshot.lanes[i].status = action.resultingStatus }
                if mode == .demo { snapshot.laneFeed.insert(DemoFleetManager.controlEvent(lane: lane, action: action, now: clock()), at: 0) }
            }
            if !result.message.isEmpty { statusMessage = result.message }
            else if !result.ok { statusMessage = "\(action.title) was refused for \(lane.name)." }
            else { statusMessage = result.forwardedToRelay ? "\(action.title) sent to \(lane.name)." : "\(action.title) recorded, but the relay did not receive it." }
            return result
        } catch { report(error); return nil }
    }

    // MARK: Alerts

    @discardableResult
    public func triageAlert(key: String, action: FleetAlertAction) async -> Bool {
        guard let alert = snapshot.alerts.first(where: { $0.key == key }) else { statusMessage = "That alert has cleared."; return false }
        do {
            let origin = mode
            var updated = FleetAlertEngine.apply(action, to: alert, now: clock())
            if mode != .demo {
                guard let service else { return notConnected() ?? false }
                let r = try await service.triageAlert(key: key, action: action)
                guard r.ok else { statusMessage = "The alert was not updated."; return false }
                updated.state = r.state; updated.snoozedUntil = r.snoozedUntil
            }
            guard origin == mode else { return false }
            changeID += 1
            if let i = snapshot.alerts.firstIndex(where: { $0.key == key }) { snapshot.alerts[i] = updated }
            statusMessage = nil
            return true
        } catch { report(error); return false }
    }

    /// Accepts the wire spelling (`acknowledge`, `snooze_1h`, `unsnooze`) and the alert screen's plain `snooze`.
    @discardableResult
    public func triageAlert(key: String, action: String) async -> Bool {
        guard let a = action == "snooze" ? .snooze1h : FleetAlertAction(rawValue: action) else { statusMessage = "Unknown alert action."; return false }
        return await triageAlert(key: key, action: a)
    }

    // MARK: Settings

    @discardableResult
    public func saveSettings(_ settings: FleetManagerSettings) async -> Bool {
        let clean = settings.sanitized()
        for url in [clean.relayURL, clean.laneFeedURL] where !url.isEmpty {
            do { _ = try MissionControlClient.normalizedBaseURL(url) }
            catch { statusMessage = "Fleet URLs must be valid https:// addresses."; return false }
        }
        do {
            let origin = mode
            var saved = clean
            if mode != .demo {
                guard let service else { return notConnected() ?? false }
                saved = try await service.saveSettings(clean)
            }
            guard origin == mode else { return false }
            changeID += 1
            snapshot.settings = saved; statusMessage = "Settings saved."
            return true
        } catch { report(error); return false }
    }

    // MARK: Reviews

    /// The edit is kept locally first, so a failed upload never loses markup or notes.
    @discardableResult
    public func saveReview(_ review: FleetReviewSession) async -> Bool {
        do { try FleetReviewCodec.validate(review) } catch { statusMessage = Self.describe(error); return false }
        var local = review
        local.updatedAt = clock()
        upsert(local)
        if mode == .demo { statusMessage = "Review saved."; return true }
        unsavedReviewIDs.insert(local.id)
        guard let service else { return notConnected() ?? false }
        do {
            let origin = mode
            let stored = try await service.saveReview(local)
            guard origin == mode else { return false }
            changeID += 1
            // Edited again while uploading: the newer edit stays, still marked unsaved.
            guard snapshot.reviews.first(where: { $0.id == local.id }) == local else { return true }
            unsavedReviewIDs.remove(local.id)
            if stored.id != local.id {
                snapshot.reviews.removeAll { $0.id == local.id }
                if selectedReviewID == local.id { selectedReviewID = stored.id }
            }
            upsert(stored)
            statusMessage = "Review saved."
            return true
        } catch { report(error, prefix: "Review kept on this device. "); return false }
    }

    /// Opens a `.pfreview` received by file, Handoff or Bonjour. A newer local copy is never overwritten.
    @discardableResult
    public func importReview(_ data: Data) -> Bool {
        do {
            let incoming = try FleetReviewCodec.decode(data)
            selectedSection = .review; selectedReviewID = incoming.id
            if let mine = snapshot.reviews.first(where: { $0.id == incoming.id }), mine.updatedAt >= incoming.updatedAt {
                statusMessage = mine == incoming ? nil : "Kept your newer copy of \(mine.title)."
                return true
            }
            upsert(incoming)
            if mode != .demo { unsavedReviewIDs.insert(incoming.id) }
            statusMessage = "Received \(incoming.title)."
            return true
        } catch { statusMessage = Self.describe(error); return false }
    }

    private func upsert(_ r: FleetReviewSession) {
        changeID += 1
        if let i = snapshot.reviews.firstIndex(where: { $0.id == r.id }) { snapshot.reviews[i] = r } else { snapshot.reviews.insert(r, at: 0) }
    }

    // MARK: Deep links

    /// Returns false for links that are not `alena://fleet/...`, leaving the current screen alone.
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard let link = FleetDeepLink(url: url) else { return false }
        switch link {
        case .section(let s): selectedSection = s; showDeskMode = false
        case .lane(let id): selectedSection = .lanes; selectedLaneID = id; showDeskMode = false
        case .review(let id): selectedSection = .review; selectedReviewID = id; showDeskMode = false
        case .desk: showDeskMode = true
        }
        return true
    }

    // MARK: Messages

    private func notConnected<T>() -> T? { statusMessage = "Connect to Mission Control first."; return nil }
    private func report(_ error: Error, prefix: String = "") {
        if !isCancellationError(error) { statusMessage = prefix + Self.describe(error) }
    }
    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? (error as NSError).localizedDescription
    }
}

extension FleetManagerSnapshot {
    public var hasUniqueGraphIDs: Bool {
        Set(lanes.map(\.id)).count == lanes.count && Set(topology.nodes.map(\.id)).count == topology.nodes.count
    }
}
