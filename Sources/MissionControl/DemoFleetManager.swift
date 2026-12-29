import Foundation

/// Demo data for every Fleet Manager screen. The same `now` always gives the same snapshot.
public enum DemoFleetManager {
    public static func snapshot(now: Date = Date()) -> FleetManagerSnapshot {
        // Whole seconds, so the snapshot survives an ISO-8601 round trip unchanged.
        let now = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        return FleetManagerSnapshot(
            generatedAt: now, relayConfigured: true, relayStatus: "connected", burnHistory: burn(now: now), pacers: pacers(now: now),
            lanes: lanes(now: now), laneFeed: feed(now: now), services: services(now: now), topology: topology, models: models,
            alerts: alerts(now: now), settings: FleetManagerSettings(relayTokenSet: true, controlsEnabled: true), reviews: reviews(now: now))
    }

    private static func ago(_ now: Date, _ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    /// Seven New York calendar days, oldest first, ending today.
    static func burn(now: Date) -> [FleetBurnPoint] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? cal.timeZone
        let days: [(Double, Double)] = [(11.42, 412), (14.88, 538), (9.75, 351), (18.36, 667), (22.91, 824), (16.04, 590), (7.63, 274)]
        return days.enumerated().map { i, d in
            let c = cal.dateComponents([.year, .month, .day], from: cal.date(byAdding: .day, value: i - 6, to: now) ?? now)
            return FleetBurnPoint(date: String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0), costUSD: d.0, units: d.1)
        }
    }

    /// One account in each pace state.
    static func pacers(now: Date) -> [FleetAccountPacer] {
        func p(_ id: String, _ name: String, _ provider: String, _ used: Double, resetIn hours: Double, _ url: String) -> FleetAccountPacer {
            FleetPacerEngine.pacer(accountID: id, displayName: name, provider: provider, usedPct: used,
                                   resetAt: now.addingTimeInterval(hours * 3600), now: now, usageURL: url)
        }
        return [
            p("claude", "Claude Code", "anthropic", 64, resetIn: 63, "https://claude.ai/settings/usage"),
            p("codex_biz1", "Codex Biz 1", "openai", 58, resetIn: 96, "https://chatgpt.com/codex/settings/usage"),
            p("codex_plus", "Codex Plus", "openai", 81, resetIn: 84, "https://chatgpt.com/codex/settings/usage"),
            p("agy", "Agy", "google", 26, resetIn: 90, "https://aistudio.google.com/usage"),
        ]
    }

    static func lanes(now: Date) -> [CodingLane] {
        func lane(_ id: String, _ name: String, _ engine: String, _ model: String, repo: String = "alena", _ machine: String,
                  _ status: CodingLaneStatus, _ task: String, started: Double, updated: Double, _ progress: Double,
                  parent: String? = nil, needs: [String] = [], tokens: Int, cost: Double) -> CodingLane {
            CodingLane(id: id, name: name, engine: engine, model: model, repo: repo, branch: id, machine: machine, status: status, task: task,
                       startedAt: ago(now, started), updatedAt: ago(now, updated),
                       elapsedSec: Int((status == .running ? started : started - updated) * 60), progressPct: progress,
                       parentID: parent, dependsOn: needs, tokensUsed: tokens, costUSD: cost, canControl: status != .completed)
        }
        return [
            lane("fm-lane1-web-api", "Web API", "claude", "Opus", "studio", .completed, "Fleet endpoints, schema and tests",
                 started: 142, updated: 31, 100, tokens: 1_840_000, cost: 9.42),
            lane("fm-lane2-web-ui", "Web UI", "codex", "GPT-5 Codex", "studio", .running, "Fleet Manager dashboard panels",
                 started: 96, updated: 1, 68, parent: "fm-lane1-web-api", needs: ["fm-lane1-web-api"], tokens: 1_120_000, cost: 4.18),
            lane("fm-lane3-ios-core", "iOS Core", "claude", "Opus", "studio", .running, "Swift models, client and transport",
                 started: 74, updated: 2, 82, parent: "fm-lane1-web-api", tokens: 960_000, cost: 5.07),
            lane("fm-lane4-ios-ui", "iOS UI", "codex", "GPT-5 Codex", "rogster", .blocked, "Waiting for the Swift core to merge",
                 started: 58, updated: 12, 35, parent: "fm-lane3-ios-core", needs: ["fm-lane3-ios-core"], tokens: 610_000, cost: 2.36),
            lane("minimap-replay", "Replay Scrubber", "agy", "Gemini 3 Pro", repo: "live-minimap", "studio", .paused, "Timeline scrubbing for replays",
                 started: 210, updated: 47, 44, tokens: 730_000, cost: 1.94),
        ]
    }

    static func feed(now: Date) -> [LaneFeedEvent] {
        func e(_ n: Int, _ lane: String, _ name: String, _ type: String, _ msg: String, _ min: Double, _ machine: String = "studio") -> LaneFeedEvent {
            LaneFeedEvent(id: "demo-feed-\(n)", laneID: lane, laneName: name, eventType: type, message: msg, timestamp: ago(now, min), machine: machine)
        }
        return [
            e(7, "fm-lane2-web-ui", "Web UI", "progress", "Topology panel renders all four nodes", 1),
            e(6, "fm-lane3-ios-core", "iOS Core", "milestone", "Models and client compile on Linux", 2),
            e(5, "fm-lane4-ios-ui", "iOS UI", "blocked", "Needs the Swift core from iOS Core", 12, "rogster"),
            e(4, "fm-lane1-web-api", "Web API", "completed", "All endpoints and tests are in", 31),
            e(3, "minimap-replay", "Replay Scrubber", "control", "Paused from Alena", 47),
            e(2, "fm-lane3-ios-core", "iOS Core", "started", "Started on fm-lane3-ios-core", 74),
            e(1, "fm-lane2-web-ui", "Web UI", "started", "Started on fm-lane2-web-ui", 96),
        ]
    }

    static func services(now: Date) -> [FleetServiceItem] {
        func later(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
        return [
            FleetServiceItem(id: "relay", name: "Fleet Relay", kind: "service", machine: "fly", status: "healthy", uptimePct: 99.97, lastRunAt: ago(now, 0.5), detail: "live-minimap-ak.fly.dev"),
            FleetServiceItem(id: "studio-watcher", name: "Studio Watcher", kind: "service", machine: "studio", status: "healthy", uptimePct: 99.9, lastRunAt: ago(now, 0.2), detail: "Heartbeat every 15s"),
            FleetServiceItem(id: "rogster-inference", name: "ROGSTER Inference", kind: "service", machine: "rogster", status: "degraded", uptimePct: 97.2, lastRunAt: ago(now, 4), detail: "Paused while gaming mode is on"),
            FleetServiceItem(id: "proled-watcher", name: "PROLED Watcher", kind: "service", machine: "proled", status: "standby", uptimePct: 71.5, lastRunAt: ago(now, 190), detail: "Optional standby, asleep"),
            FleetServiceItem(id: "ai-fleet-sync", name: "AI Fleet Sync", kind: "routine", machine: "studio", status: "healthy", uptimePct: 99.4, lastRunAt: ago(now, 6), nextRunAt: later(9), detail: "Every 15 minutes"),
            FleetServiceItem(id: "daily-brief", name: "Daily Brief", kind: "routine", machine: "studio", status: "healthy", uptimePct: 100, lastRunAt: ago(now, 300), nextRunAt: later(1140), detail: "Every morning"),
        ]
    }

    static let topology = FleetTopology(
        nodes: [
            TopologyNode(id: "studio", label: "Mac Studio", role: "leader", status: "online", host: "studio.local", badges: ["Leader", "AI"], cpuPct: 38, ramPct: 61, gpuPct: 47, x: 0.5, y: 0.45),
            TopologyNode(id: "proled", label: "PROLED", role: "optional_standby", status: "standby", host: "proled.local", badges: ["Optional standby"], x: 0.18, y: 0.78),
            TopologyNode(id: "rogster", label: "ROGSTER", role: "gaming", status: "gaming", host: "rogster.local", badges: ["AI", "Gaming"], cpuPct: 54, ramPct: 48, gpuPct: 92, x: 0.82, y: 0.78),
            TopologyNode(id: "relay", label: "Fly Relay", role: "relay", status: "online", host: "live-minimap-ak.fly.dev", badges: ["HTTPS"], x: 0.5, y: 0.12),
        ],
        links: [
            TopologyLink(id: "studio-proled", fromID: "studio", toID: "proled", label: "TB5 RDMA", kind: "tb5_rdma", status: "standby", bandwidthGbps: 80, latencyMs: 0.05),
            TopologyLink(id: "studio-rogster", fromID: "studio", toID: "rogster", label: "Tailscale", kind: "tailscale", status: "active", bandwidthGbps: 2.5, latencyMs: 1.8),
            TopologyLink(id: "studio-relay", fromID: "studio", toID: "relay", label: "HTTPS relay", kind: "https_relay", status: "active", latencyMs: 24),
        ])

    static let models: [FleetAIModelItem] = [
        FleetAIModelItem(id: "studio-qwen3-coder", name: "Qwen3 Coder 30B", provider: "Alibaba", location: "local", hostOrAccount: "studio", status: "loaded", vramGB: 32, contextK: 256, quantization: "MLX 8-bit", speedTPS: 58),
        FleetAIModelItem(id: "studio-gpt-oss-120b", name: "gpt-oss 120B", provider: "OpenAI", location: "local", hostOrAccount: "studio", status: "unloaded", vramGB: 64, contextK: 128, quantization: "MXFP4", speedTPS: 41),
        FleetAIModelItem(id: "rogster-gemma3-27b", name: "Gemma 3 27B", provider: "Google", location: "local", hostOrAccount: "rogster", status: "unloaded", vramGB: 17, contextK: 128, quantization: "Q4_K_M", speedTPS: 36),
        FleetAIModelItem(id: "claude-opus", name: "Claude Opus", provider: "Anthropic", location: "cloud", hostOrAccount: "Claude Code", status: "available", contextK: 200),
        FleetAIModelItem(id: "gpt-5-codex", name: "GPT-5 Codex", provider: "OpenAI", location: "cloud", hostOrAccount: "Codex Plus", status: "rate_limited", contextK: 400),
        FleetAIModelItem(id: "deepseek-chat", name: "DeepSeek Chat", provider: "DeepSeek", location: "cloud", hostOrAccount: "DeepSeek API", status: "available", contextK: 128),
    ]

    static func alerts(now: Date) -> [FleetAlertItem] {
        [
            FleetAlertItem(key: "pace:codex_plus", severity: .critical, source: "codex_plus", title: "Codex Plus is burning fast", message: "81% used with half the week left.", createdAt: ago(now, 18)),
            FleetAlertItem(key: "lane:fm-lane4-ios-ui", severity: .warning, source: "fm-lane4-ios-ui", title: "iOS UI is blocked", message: "Waiting on iOS Core.", createdAt: ago(now, 12)),
            FleetAlertItem(key: "service:rogster-inference", severity: .warning, source: "rogster", title: "ROGSTER inference paused", message: "Gaming mode is on.", createdAt: ago(now, 40), state: .snoozed, snoozedUntil: ago(now, -20)),
            FleetAlertItem(key: "machine:proled", severity: .info, source: "proled", title: "PROLED is asleep", message: "Optional standby. No action needed.", createdAt: ago(now, 190)),
            FleetAlertItem(key: "credits:deepseek", severity: .info, source: "deepseek", title: "DeepSeek balance topped up", message: "Balance is well above your threshold.", createdAt: ago(now, 420), state: .acknowledged),
        ]
    }

    static func reviews(now: Date) -> [FleetReviewSession] {
        func pts(_ p: [(Double, Double)]) -> [ReviewStrokePoint] { p.map { ReviewStrokePoint(x: $0.0, y: $0.1) } }
        return [
            FleetReviewSession(id: "demo-review-overview", title: "Overview spacing", notes: "Burn chart touches the card edge in landscape. Add 12pt.", status: "needs_fix",
                               imageALabel: "Build 281428", imageBLabel: "Build 281549",
                               strokes: [ReviewStroke(id: "s1", tool: "box", colorHex: "#FF5A5F", lineWidth: 4, points: pts([(0.08, 0.22), (0.92, 0.48)])),
                                         ReviewStroke(id: "s2", tool: "arrow", colorHex: "#FFC857", lineWidth: 4, points: pts([(0.7, 0.72), (0.88, 0.5)]))],
                               diffMode: .slider, updatedAt: ago(now, 26)),
            FleetReviewSession(id: "demo-review-desk", title: "Desk Mode at night", notes: "Dimming reads well from across the room.", status: "approved",
                               imageALabel: "Day", imageBLabel: "Night",
                               strokes: [ReviewStroke(id: "s1", tool: "highlight", colorHex: "#4DD0E1", lineWidth: 14, points: pts([(0.2, 0.3), (0.5, 0.31), (0.8, 0.3)]))],
                               diffMode: .sideBySide, updatedAt: ago(now, 180)),
        ]
    }

    // MARK: Demo actions

    public static func control(lane: CodingLane, action: LaneControlAction) -> LaneControlResult {
        LaneControlResult(ok: true, laneID: lane.id, action: action, forwardedToRelay: true, status: action.resultingStatus.rawValue,
                          message: "Demo: \(action.rawValue) applied to \(lane.name).")
    }
    static func controlEvent(lane: CodingLane, action: LaneControlAction, now: Date) -> LaneFeedEvent {
        LaneFeedEvent(id: UUID().uuidString, laneID: lane.id, laneName: lane.name, eventType: "control",
                      message: "\(action.title) from Alena", timestamp: now, machine: lane.machine)
    }
}
