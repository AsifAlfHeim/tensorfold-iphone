import Foundation

// MARK: - Round 8: AI Fleet + System Health (/api/ai-fleet, /api/ai-fleet/sync, /api/ai-fleet/reauth, /api/health-summary)
//
// Wire format is snake_case. Decoders are tolerant: they accept both the documented iOS contract names
// (`best_available_lane`, `spend_summary`, `sparkline_7d`, `status`) and the Next.js server names
// (`best_lane`, `spend`, `sparkline`, `level`/`overall`), so either server revision decodes cleanly.

struct R8Key: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension KeyedDecodingContainer where K == R8Key {
    func r8<T: Decodable>(_ t: T.Type, _ keys: String...) -> T? {
        for k in keys { if let v = try? decodeIfPresent(T.self, forKey: R8Key(k)) { return v } }
        return nil
    }
    /// Numbers that may arrive as strings (Postgres NUMERIC) or ints.
    func r8Double(_ keys: String...) -> Double? {
        for k in keys {
            if let v = try? decodeIfPresent(Double.self, forKey: R8Key(k)) { return v }
            if let s = try? decodeIfPresent(String.self, forKey: R8Key(k)), let v = Double(s) { return v }
        }
        return nil
    }
    func r8String(_ keys: String...) -> String? {
        for k in keys {
            if let v = try? decodeIfPresent(String.self, forKey: R8Key(k)) { return v }
            if let n = try? decodeIfPresent(Int.self, forKey: R8Key(k)) { return String(n) }
        }
        return nil
    }
}

public enum AiAccountStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case ok, low, needsReauth = "needs_reauth", stale, unknown

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AiAccountStatus(rawValue: raw.lowercased()) ?? .unknown
    }
    public var displayLabel: String {
        switch self { case .ok: return "OK"; case .low: return "Low"; case .needsReauth: return "Re-auth needed"
        case .stale: return "Stale"; case .unknown: return "Unknown" }
    }
    /// Higher = worse.
    public var severityRank: Int {
        switch self { case .ok: return 0; case .unknown: return 1; case .stale: return 2; case .low: return 3; case .needsReauth: return 4 }
    }
}

public struct AiAccountWindow: Codable, Sendable, Equatable {
    public var kind: String
    public var label: String
    public var remainingPct: Double?
    public var usedPct: Double?
    public var resetsAt: Date?
    public var balanceUsd: Double?
    public var credits: Double?

    public init(kind: String, label: String, remainingPct: Double? = nil, usedPct: Double? = nil, resetsAt: Date? = nil,
                balanceUsd: Double? = nil, credits: Double? = nil) {
        self.kind = kind; self.label = label; self.remainingPct = remainingPct; self.usedPct = usedPct
        self.resetsAt = resetsAt; self.balanceUsd = balanceUsd; self.credits = credits
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        kind = c.r8String("kind", "name") ?? "window"
        label = c.r8String("label", "name", "kind") ?? kind
        remainingPct = c.r8Double("remaining_pct"); usedPct = c.r8Double("used_pct")
        resetsAt = c.r8(Date.self, "resets_at"); balanceUsd = c.r8Double("balance_usd"); credits = c.r8Double("credits")
        if usedPct == nil, let r = remainingPct { usedPct = max(0, 100 - r) }
    }
    private enum CK: String, CodingKey { case kind, label, remaining_pct, used_pct, resets_at, balance_usd, credits }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(kind, forKey: .kind); try c.encode(label, forKey: .label)
        try c.encodeIfPresent(remainingPct, forKey: .remaining_pct); try c.encodeIfPresent(usedPct, forKey: .used_pct)
        try c.encodeIfPresent(resetsAt, forKey: .resets_at); try c.encodeIfPresent(balanceUsd, forKey: .balance_usd)
        try c.encodeIfPresent(credits, forKey: .credits)
    }
}

public struct AiDailyPoint: Codable, Sendable, Equatable {
    public var date: String
    public var usedPct: Double
    public var spendUsd: Double
    public var creditsUsed: Double
    public init(date: String, usedPct: Double, spendUsd: Double = 0, creditsUsed: Double = 0) {
        self.date = date; self.usedPct = usedPct; self.spendUsd = spendUsd; self.creditsUsed = creditsUsed
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        date = c.r8String("date", "usage_date") ?? ""
        usedPct = c.r8Double("used_pct") ?? 0; spendUsd = c.r8Double("spend_usd") ?? 0; creditsUsed = c.r8Double("credits_used") ?? 0
    }
    private enum CK: String, CodingKey { case date, used_pct, spend_usd, credits_used }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(date, forKey: .date); try c.encode(usedPct, forKey: .used_pct)
        try c.encode(spendUsd, forKey: .spend_usd); try c.encode(creditsUsed, forKey: .credits_used)
    }
}

public struct AiReauthSession: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var accountId: String
    public var status: String
    public var verificationUrl: String?
    public var userCode: String?
    public var instructions: String?
    public var expiresAt: Date?

    public init(id: String, accountId: String, status: String, verificationUrl: String? = nil, userCode: String? = nil,
                instructions: String? = nil, expiresAt: Date? = nil) {
        self.id = id; self.accountId = accountId; self.status = status; self.verificationUrl = verificationUrl
        self.userCode = userCode; self.instructions = instructions; self.expiresAt = expiresAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        id = c.r8String("id") ?? UUID().uuidString; accountId = c.r8String("account_id") ?? ""
        status = c.r8String("status") ?? "pending"
        verificationUrl = c.r8String("verification_url"); userCode = c.r8String("user_code")
        instructions = c.r8String("instructions"); expiresAt = c.r8(Date.self, "expires_at")
    }
    private enum CK: String, CodingKey { case id, account_id, status, verification_url, user_code, instructions, expires_at }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(id, forKey: .id); try c.encode(accountId, forKey: .account_id); try c.encode(status, forKey: .status)
        try c.encodeIfPresent(verificationUrl, forKey: .verification_url); try c.encodeIfPresent(userCode, forKey: .user_code)
        try c.encodeIfPresent(instructions, forKey: .instructions); try c.encodeIfPresent(expiresAt, forKey: .expires_at)
    }
    /// Human label for the session state.
    public var statusLabel: String {
        switch status {
        case "pending": return "Pending"
        case "awaiting_user": return "Awaiting you"
        case "completed", "ok": return "Completed"
        case "expired": return "Expired"
        case "failed": return "Failed"
        case "unsupported_manual": return "Manual"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    public var isComplete: Bool { status == "completed" || status == "ok" }
}

public struct AiFleetAccount: Codable, Sendable, Equatable, Identifiable {
    public var accountId: String
    public var displayName: String
    public var provider: String
    public var models: [String]
    public var billingMode: String
    public var monthlyCostUsd: Double
    public var status: AiAccountStatus
    public var remainingPct: Double?
    public var balanceUsd: Double?
    public var creditsRemaining: Double?
    public var primaryWindow: String?
    public var windows: [AiAccountWindow]
    public var resetsAt: Date?
    public var source: String
    public var collectorMachine: String?
    public var detail: String?
    public var isPrimary: Bool
    public var lastSyncedAt: Date?
    public var sparkline7d: [AiDailyPoint]
    public var reauth: AiReauthSession?

    public var id: String { accountId }

    public init(accountId: String, displayName: String, provider: String, models: [String] = [], billingMode: String = "subscription",
                monthlyCostUsd: Double = 0, status: AiAccountStatus = .ok, remainingPct: Double? = nil, balanceUsd: Double? = nil,
                creditsRemaining: Double? = nil, primaryWindow: String? = nil, windows: [AiAccountWindow] = [], resetsAt: Date? = nil,
                source: String = "collector", collectorMachine: String? = nil, detail: String? = nil, isPrimary: Bool = false,
                lastSyncedAt: Date? = nil, sparkline7d: [AiDailyPoint] = [], reauth: AiReauthSession? = nil) {
        self.accountId = accountId; self.displayName = displayName; self.provider = provider; self.models = models
        self.billingMode = billingMode; self.monthlyCostUsd = monthlyCostUsd; self.status = status; self.remainingPct = remainingPct
        self.balanceUsd = balanceUsd; self.creditsRemaining = creditsRemaining; self.primaryWindow = primaryWindow
        self.windows = windows; self.resetsAt = resetsAt; self.source = source; self.collectorMachine = collectorMachine
        self.detail = detail; self.isPrimary = isPrimary; self.lastSyncedAt = lastSyncedAt; self.sparkline7d = sparkline7d
        self.reauth = reauth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        accountId = c.r8String("account_id", "id") ?? ""
        displayName = c.r8String("display_name", "name") ?? accountId
        provider = c.r8String("provider") ?? ""
        models = c.r8([String].self, "models") ?? []
        billingMode = c.r8String("billing_mode") ?? "subscription"
        monthlyCostUsd = c.r8Double("monthly_cost_usd") ?? 0
        // Prefer the server's computed effective status (stale / low thresholds applied server-side).
        status = c.r8(AiAccountStatus.self, "effective_status", "status") ?? .unknown
        remainingPct = c.r8Double("remaining_pct"); balanceUsd = c.r8Double("balance_usd")
        creditsRemaining = c.r8Double("credits_remaining"); primaryWindow = c.r8String("primary_window")
        windows = c.r8([AiAccountWindow].self, "windows") ?? []
        resetsAt = c.r8(Date.self, "resets_at"); source = c.r8String("source") ?? ""
        collectorMachine = c.r8String("collector_machine"); detail = c.r8String("detail")
        isPrimary = c.r8(Bool.self, "is_primary") ?? false
        lastSyncedAt = c.r8(Date.self, "last_synced_at")
        sparkline7d = c.r8([AiDailyPoint].self, "sparkline_7d", "sparkline") ?? []
        reauth = c.r8(AiReauthSession.self, "reauth")
    }
    private enum CK: String, CodingKey {
        case account_id, display_name, provider, models, billing_mode, monthly_cost_usd, status, remaining_pct, balance_usd,
             credits_remaining, primary_window, windows, resets_at, source, collector_machine, detail, is_primary, last_synced_at,
             sparkline_7d, reauth
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(accountId, forKey: .account_id); try c.encode(displayName, forKey: .display_name)
        try c.encode(provider, forKey: .provider); try c.encode(models, forKey: .models)
        try c.encode(billingMode, forKey: .billing_mode); try c.encode(monthlyCostUsd, forKey: .monthly_cost_usd)
        try c.encode(status, forKey: .status); try c.encodeIfPresent(remainingPct, forKey: .remaining_pct)
        try c.encodeIfPresent(balanceUsd, forKey: .balance_usd); try c.encodeIfPresent(creditsRemaining, forKey: .credits_remaining)
        try c.encodeIfPresent(primaryWindow, forKey: .primary_window); try c.encode(windows, forKey: .windows)
        try c.encodeIfPresent(resetsAt, forKey: .resets_at); try c.encode(source, forKey: .source)
        try c.encodeIfPresent(collectorMachine, forKey: .collector_machine); try c.encodeIfPresent(detail, forKey: .detail)
        try c.encode(isPrimary, forKey: .is_primary); try c.encodeIfPresent(lastSyncedAt, forKey: .last_synced_at)
        try c.encode(sparkline7d, forKey: .sparkline_7d); try c.encodeIfPresent(reauth, forKey: .reauth)
    }

    public var isDeepseek: Bool { accountId == "deepseek" || provider.lowercased() == "deepseek" }
    /// Next reset: the account-level timestamp, else the soonest window reset.
    public var nextResetAt: Date? { resetsAt ?? windows.compactMap(\.resetsAt).min() }
    /// Seven bar heights (0...1), oldest first, padded with zeros so the sparkline always draws 7 bars.
    public var sparklineBars: [Double] {
        let tail = Array(sparkline7d.suffix(7)).map { min(1, max(0, $0.usedPct / 100)) }
        return Array(repeating: 0, count: max(0, 7 - tail.count)) + tail
    }
}

public struct BestAvailableLane: Codable, Sendable, Equatable {
    public var accountId: String
    public var displayName: String
    public var reason: String
    public var remainingPct: Double?
    public var balanceUsd: Double?
    public var creditsRemaining: Double?
    public init(accountId: String, displayName: String, reason: String, remainingPct: Double? = nil, balanceUsd: Double? = nil,
                creditsRemaining: Double? = nil) {
        self.accountId = accountId; self.displayName = displayName; self.reason = reason
        self.remainingPct = remainingPct; self.balanceUsd = balanceUsd; self.creditsRemaining = creditsRemaining
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        accountId = c.r8String("account_id") ?? ""; displayName = c.r8String("display_name") ?? accountId
        reason = c.r8String("reason") ?? ""; remainingPct = c.r8Double("remaining_pct")
        balanceUsd = c.r8Double("balance_usd"); creditsRemaining = c.r8Double("credits_remaining")
    }
    private enum CK: String, CodingKey { case account_id, display_name, reason, remaining_pct, balance_usd, credits_remaining }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(accountId, forKey: .account_id); try c.encode(displayName, forKey: .display_name); try c.encode(reason, forKey: .reason)
        try c.encodeIfPresent(remainingPct, forKey: .remaining_pct); try c.encodeIfPresent(balanceUsd, forKey: .balance_usd)
        try c.encodeIfPresent(creditsRemaining, forKey: .credits_remaining)
    }
}

public struct AiSpendSummary: Codable, Sendable, Equatable {
    public var paidApiMonthUsd: Double
    public var flatSubsMonthUsd: Double
    public var totalAiMonthUsd: Double
    public var tradingPnlMonthUsd: Double?
    public var netAfterAiUsd: Double?
    public var deepseekBalanceUsd: Double?
    public init(paidApiMonthUsd: Double, flatSubsMonthUsd: Double, totalAiMonthUsd: Double, tradingPnlMonthUsd: Double? = nil,
                netAfterAiUsd: Double? = nil, deepseekBalanceUsd: Double? = nil) {
        self.paidApiMonthUsd = paidApiMonthUsd; self.flatSubsMonthUsd = flatSubsMonthUsd; self.totalAiMonthUsd = totalAiMonthUsd
        self.tradingPnlMonthUsd = tradingPnlMonthUsd; self.netAfterAiUsd = netAfterAiUsd; self.deepseekBalanceUsd = deepseekBalanceUsd
    }
    public static let empty = AiSpendSummary(paidApiMonthUsd: 0, flatSubsMonthUsd: 0, totalAiMonthUsd: 0)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        paidApiMonthUsd = c.r8Double("paid_api_month_usd") ?? 0; flatSubsMonthUsd = c.r8Double("flat_subs_month_usd") ?? 0
        totalAiMonthUsd = c.r8Double("total_ai_month_usd") ?? (paidApiMonthUsd + flatSubsMonthUsd)
        tradingPnlMonthUsd = c.r8Double("trading_pnl_month_usd"); netAfterAiUsd = c.r8Double("net_after_ai_usd")
        deepseekBalanceUsd = c.r8Double("deepseek_balance_usd")
    }
    private enum CK: String, CodingKey { case paid_api_month_usd, flat_subs_month_usd, total_ai_month_usd, trading_pnl_month_usd, net_after_ai_usd, deepseek_balance_usd }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(paidApiMonthUsd, forKey: .paid_api_month_usd); try c.encode(flatSubsMonthUsd, forKey: .flat_subs_month_usd)
        try c.encode(totalAiMonthUsd, forKey: .total_ai_month_usd); try c.encodeIfPresent(tradingPnlMonthUsd, forKey: .trading_pnl_month_usd)
        try c.encodeIfPresent(netAfterAiUsd, forKey: .net_after_ai_usd); try c.encodeIfPresent(deepseekBalanceUsd, forKey: .deepseek_balance_usd)
    }
}

public struct AiFleetSyncState: Codable, Sendable, Equatable {
    public var lastRequestedAt: Date?
    public var cooldownRemainingSec: Int
    public var pendingRequestId: String?
    public init(lastRequestedAt: Date? = nil, cooldownRemainingSec: Int = 0, pendingRequestId: String? = nil) {
        self.lastRequestedAt = lastRequestedAt; self.cooldownRemainingSec = cooldownRemainingSec; self.pendingRequestId = pendingRequestId
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        lastRequestedAt = c.r8(Date.self, "last_requested_at")
        cooldownRemainingSec = Int(c.r8Double("cooldown_remaining_sec") ?? 0)
        pendingRequestId = c.r8String("pending_request_id") ?? ((c.r8(Bool.self, "pending") ?? false) ? "pending" : nil)
    }
    private enum CK: String, CodingKey { case last_requested_at, cooldown_remaining_sec, pending_request_id }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encodeIfPresent(lastRequestedAt, forKey: .last_requested_at); try c.encode(cooldownRemainingSec, forKey: .cooldown_remaining_sec)
        try c.encodeIfPresent(pendingRequestId, forKey: .pending_request_id)
    }
}

public struct AiFleetAlertThresholds: Codable, Sendable, Equatable {
    public var deepseekMinUsd: Double
    public var primaryLaneMinPct: Double
    public var reauthAlertEnabled: Bool
    public init(deepseekMinUsd: Double = 5, primaryLaneMinPct: Double = 15, reauthAlertEnabled: Bool = true) {
        self.deepseekMinUsd = deepseekMinUsd; self.primaryLaneMinPct = primaryLaneMinPct; self.reauthAlertEnabled = reauthAlertEnabled
    }
    public static let `default` = AiFleetAlertThresholds()
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        deepseekMinUsd = c.r8Double("deepseek_min_usd") ?? 5; primaryLaneMinPct = c.r8Double("primary_lane_min_pct") ?? 15
        reauthAlertEnabled = c.r8(Bool.self, "reauth_alert_enabled") ?? true
    }
    private enum CK: String, CodingKey { case deepseek_min_usd, primary_lane_min_pct, reauth_alert_enabled }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(deepseekMinUsd, forKey: .deepseek_min_usd); try c.encode(primaryLaneMinPct, forKey: .primary_lane_min_pct)
        try c.encode(reauthAlertEnabled, forKey: .reauth_alert_enabled)
    }
}

public struct AiFleetResponse: Codable, Sendable, Equatable {
    public var accounts: [AiFleetAccount]
    public var bestAvailableLane: BestAvailableLane?
    public var spendSummary: AiSpendSummary
    public var sync: AiFleetSyncState
    public var alertThresholds: AiFleetAlertThresholds

    public init(accounts: [AiFleetAccount], bestAvailableLane: BestAvailableLane? = nil, spendSummary: AiSpendSummary = .empty,
                sync: AiFleetSyncState = AiFleetSyncState(), alertThresholds: AiFleetAlertThresholds = .default) {
        self.accounts = accounts; self.bestAvailableLane = bestAvailableLane; self.spendSummary = spendSummary
        self.sync = sync; self.alertThresholds = alertThresholds
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        accounts = c.r8([AiFleetAccount].self, "accounts") ?? []
        bestAvailableLane = c.r8(BestAvailableLane.self, "best_available_lane", "best_lane")
        spendSummary = c.r8(AiSpendSummary.self, "spend_summary", "spend") ?? .empty
        sync = c.r8(AiFleetSyncState.self, "sync") ?? AiFleetSyncState()
        alertThresholds = c.r8(AiFleetAlertThresholds.self, "alert_thresholds") ?? .default
    }
    private enum CK: String, CodingKey { case accounts, best_available_lane, spend_summary, sync, alert_thresholds }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(accounts, forKey: .accounts); try c.encodeIfPresent(bestAvailableLane, forKey: .best_available_lane)
        try c.encode(spendSummary, forKey: .spend_summary); try c.encode(sync, forKey: .sync)
        try c.encode(alertThresholds, forKey: .alert_thresholds)
    }
    public func account(_ id: String) -> AiFleetAccount? { accounts.first { $0.accountId == id } }
}

public struct AiFleetSyncResult: Codable, Sendable, Equatable {
    public var ok: Bool
    public var id: String?
    public var cooldownRemainingSec: Int
    public var error: String?
    public init(ok: Bool, id: String? = nil, cooldownRemainingSec: Int = 0, error: String? = nil) {
        self.ok = ok; self.id = id; self.cooldownRemainingSec = cooldownRemainingSec; self.error = error
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        ok = c.r8(Bool.self, "ok") ?? false; id = c.r8String("id")
        cooldownRemainingSec = Int(c.r8Double("cooldown_remaining_sec") ?? 0); error = c.r8String("error")
    }
    private enum CK: String, CodingKey { case ok, id, cooldown_remaining_sec, error }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(ok, forKey: .ok); try c.encodeIfPresent(id, forKey: .id)
        try c.encode(cooldownRemainingSec, forKey: .cooldown_remaining_sec); try c.encodeIfPresent(error, forKey: .error)
    }
}

public struct AiFleetReauthResult: Codable, Sendable, Equatable {
    public var ok: Bool
    public var session: AiReauthSession?
    public var error: String?
    public init(ok: Bool, session: AiReauthSession? = nil, error: String? = nil) { self.ok = ok; self.session = session; self.error = error }
}

public enum HealthLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case green, amber, red
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = HealthLevel(rawValue: raw.lowercased()) ?? .amber
    }
    public var rank: Int { switch self { case .green: return 0; case .amber: return 1; case .red: return 2 } }
    public var label: String { switch self { case .green: return "Healthy"; case .amber: return "Degraded"; case .red: return "Action needed" } }
}

/// Where "Jump to Issue" lands. `tab` is "fleet" / "portfolio" (case-insensitive), `subtab` "ai-fleet" / "machines".
public struct HealthJumpTarget: Codable, Sendable, Equatable {
    public var tab: String
    public var subtab: String?
    public var accountId: String?
    public var reason: String
    public init(tab: String, subtab: String? = nil, accountId: String? = nil, reason: String) {
        self.tab = tab; self.subtab = subtab; self.accountId = accountId; self.reason = reason
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        tab = c.r8String("tab") ?? "fleet"; subtab = c.r8String("subtab"); accountId = c.r8String("account_id")
        reason = c.r8String("reason") ?? ""
    }
    private enum CK: String, CodingKey { case tab, subtab, account_id, reason }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(tab, forKey: .tab); try c.encodeIfPresent(subtab, forKey: .subtab)
        try c.encodeIfPresent(accountId, forKey: .account_id); try c.encode(reason, forKey: .reason)
    }
    public var missionControlTab: MissionControlTab { tab.lowercased() == "portfolio" ? .portfolio : .fleet }
    public var fleetSegment: FleetSegment? {
        guard missionControlTab == .fleet else { return nil }
        return (subtab ?? "").lowercased().contains("machine") ? .machines : .aiFleet
    }
}

public struct HealthPillar: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var status: HealthLevel
    public var detail: String
    public var tab: String?
    public var subtab: String?
    public var accountId: String?
    public init(id: String, name: String, status: HealthLevel, detail: String, tab: String? = nil, subtab: String? = nil, accountId: String? = nil) {
        self.id = id; self.name = name; self.status = status; self.detail = detail; self.tab = tab; self.subtab = subtab; self.accountId = accountId
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        name = c.r8String("name") ?? "Pillar"
        id = c.r8String("id") ?? HealthPillar.slug(name)
        status = c.r8(HealthLevel.self, "status", "level") ?? .amber
        detail = c.r8String("detail") ?? ""
        let jt = c.r8(HealthJumpTarget.self, "jump_target")
        tab = c.r8String("tab") ?? jt?.tab; subtab = c.r8String("subtab") ?? jt?.subtab; accountId = c.r8String("account_id") ?? jt?.accountId
    }
    private enum CK: String, CodingKey { case id, name, status, detail, tab, subtab, account_id }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(status, forKey: .status)
        try c.encode(detail, forKey: .detail); try c.encodeIfPresent(tab, forKey: .tab); try c.encodeIfPresent(subtab, forKey: .subtab)
        try c.encodeIfPresent(accountId, forKey: .account_id)
    }
    static func slug(_ s: String) -> String {
        switch s.lowercased() {
        case "watchers": return "watchers"; case "robinhood sync": return "robinhood"; case "ai accounts": return "ai"
        default: return s.lowercased().replacingOccurrences(of: " ", with: "-")
        }
    }
    public var jumpTarget: HealthJumpTarget? {
        guard let tab else { return nil }
        return HealthJumpTarget(tab: tab, subtab: subtab, accountId: accountId, reason: detail)
    }
}

// MARK: - Optional standby machines (Dec 28, 2026)

/// PROLED is an optional standby machine: it sleeps normally when unused, so an offline/stale PROLED never turns
/// Watchers (or the System Health Dot) amber/red and never counts as a stale-machine alert. Mirrors the server's
/// `isOptionalStandbyMachine` (live DB id is exactly "proled"; matching is case-insensitive).
public enum OptionalStandbyMachine {
    public static let ids: Set<String> = ["proled"]
    public static func isOptional(_ id: String?) -> Bool {
        let s = (id ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ids.contains { s == $0 || s.hasPrefix($0 + "-") || s.hasPrefix($0 + "_") }
    }
    public static func isOptional(_ id: MachineID) -> Bool { isOptional(id.rawValue) }
}

public enum MachineHealthStatus: String, Codable, Sendable, Equatable {
    case healthy, standby, stale
}

public struct MachineHealth: Codable, Sendable, Equatable, Identifiable {
    public var machineId: String
    public var label: String
    public var optional: Bool
    public var standby: Bool
    public var status: MachineHealthStatus
    public var ageSeconds: Double?
    public var id: String { machineId }
    public init(machineId: String, label: String? = nil, optional: Bool, standby: Bool, status: MachineHealthStatus, ageSeconds: Double? = nil) {
        self.machineId = machineId; self.label = label ?? machineId; self.optional = optional; self.standby = standby
        self.status = status; self.ageSeconds = ageSeconds
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        machineId = c.r8String("machine_id", "machineId", "id") ?? ""
        label = c.r8String("label") ?? machineId
        optional = c.r8(Bool.self, "optional") ?? OptionalStandbyMachine.isOptional(machineId)
        status = c.r8(MachineHealthStatus.self, "status") ?? .healthy
        standby = c.r8(Bool.self, "standby") ?? (status == .standby)
        ageSeconds = c.r8(Double.self, "age_seconds", "ageSeconds")
    }
    private enum CK: String, CodingKey { case machine_id, label, optional, standby, status, age_seconds }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(machineId, forKey: .machine_id); try c.encode(label, forKey: .label); try c.encode(optional, forKey: .optional)
        try c.encode(standby, forKey: .standby); try c.encode(status, forKey: .status); try c.encodeIfPresent(ageSeconds, forKey: .age_seconds)
    }
}

public struct StaleMachineAlert: Codable, Sendable, Equatable, Identifiable {
    public var key: String
    public var machineId: String
    public var title: String
    public var body: String
    public var id: String { key }
    public init(key: String, machineId: String, title: String, body: String) {
        self.key = key; self.machineId = machineId; self.title = title; self.body = body
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        key = c.r8String("key") ?? ""
        machineId = c.r8String("machine_id", "machineId") ?? ""
        title = c.r8String("title") ?? ""
        body = c.r8String("body") ?? ""
    }
    private enum CK: String, CodingKey { case key, machine_id, title, body }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(key, forKey: .key); try c.encode(machineId, forKey: .machine_id)
        try c.encode(title, forKey: .title); try c.encode(body, forKey: .body)
    }
}

public struct SystemHealthSummary: Codable, Sendable, Equatable {
    public var status: HealthLevel
    public var pillars: [HealthPillar]
    public var jumpTarget: HealthJumpTarget?
    public var checkedAt: Date
    /// Per-machine health from /api/health-summary (nil on older servers). PROLED resting reads `standby`.
    public var machines: [MachineHealth]?
    /// Stale-machine alert candidates from the server; optional standby machines (PROLED) are never included.
    public var staleMachineAlerts: [StaleMachineAlert]?
    public init(status: HealthLevel, pillars: [HealthPillar], jumpTarget: HealthJumpTarget? = nil, checkedAt: Date,
                machines: [MachineHealth]? = nil, staleMachineAlerts: [StaleMachineAlert]? = nil) {
        self.status = status; self.pillars = pillars; self.jumpTarget = jumpTarget; self.checkedAt = checkedAt
        self.machines = machines; self.staleMachineAlerts = staleMachineAlerts
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: R8Key.self)
        pillars = c.r8([HealthPillar].self, "pillars") ?? []
        status = c.r8(HealthLevel.self, "status", "overall") ?? (pillars.map(\.status).max { $0.rank < $1.rank } ?? .amber)
        jumpTarget = c.r8(HealthJumpTarget.self, "jump_target")
        checkedAt = c.r8(Date.self, "checked_at", "generated_at") ?? Date()
        machines = c.r8([MachineHealth].self, "machines")
        staleMachineAlerts = c.r8([StaleMachineAlert].self, "stale_machine_alerts")
    }
    private enum CK: String, CodingKey { case status, pillars, jump_target, checked_at, machines, stale_machine_alerts }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CK.self)
        try c.encode(status, forKey: .status); try c.encode(pillars, forKey: .pillars)
        try c.encodeIfPresent(jumpTarget, forKey: .jump_target); try c.encode(checkedAt, forKey: .checked_at)
        try c.encodeIfPresent(machines, forKey: .machines); try c.encodeIfPresent(staleMachineAlerts, forKey: .stale_machine_alerts)
    }
}

public enum FleetSegment: String, Codable, Sendable, CaseIterable, Identifiable, Equatable {
    case aiFleet = "AI Fleet", machines = "Machines"
    public var id: String { rawValue }
    public var title: String { rawValue }
}

// MARK: - Pure helpers

public enum AiFleetFormatting {
    public static func resetCountdown(from resetsAt: Date?, now: Date) -> String {
        guard let resetsAt else { return "Reset unknown" }
        let s = Int(resetsAt.timeIntervalSince(now))
        if s <= 0 { return "Resetting now" }
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        return d > 0 ? "Resets in \(d)d \(h)h" : "Resets in \(h)h \(m)m"
    }
    public static func relativeSync(from date: Date?, now: Date) -> String {
        guard let date else { return "Never synced" }
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "Last synced just now" }
        if s < 3600 { return "Last synced \(s / 60)m ago" }
        if s < 86_400 { return "Last synced \(s / 3600)h ago" }
        return "Last synced \(s / 86_400)d ago"
    }
    public static func usd(_ v: Double) -> String { String(format: v < 0 ? "-$%.2f" : "$%.2f", abs(v)) }
    public static func credits(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0; f.locale = Locale(identifier: "en_US")
        return (f.string(from: NSNumber(value: v)) ?? "\(Int(v))") + " cr"
    }
    public static func cooldownLabel(_ remaining: Int) -> String { remaining > 0 ? "Cooldown \(remaining)s" : "Sync Now" }
}

public enum AiFleetLogic {
    public static let accountStaleMinutes: Double = 90
    public static let heartbeatStaleSeconds: Double = 180
    public static let robinhoodStaleMinutes: Double = 30
    public static let syncCooldownSeconds = 60

    /// Mirrors the server: needs_reauth sticks, OK but old sync -> stale, DeepSeek/primary thresholds -> low.
    public static func effectiveStatus(_ a: AiFleetAccount, now: Date, thresholds: AiFleetAlertThresholds = .default) -> AiAccountStatus {
        if a.status == .needsReauth { return .needsReauth }
        if a.status == .ok {
            guard let s = a.lastSyncedAt, now.timeIntervalSince(s) <= accountStaleMinutes * 60 else { return .stale }
        }
        if a.isDeepseek, let b = a.balanceUsd, b < thresholds.deepseekMinUsd { return .low }
        if a.isPrimary, let p = a.remainingPct, p < thresholds.primaryLaneMinPct { return .low }
        return a.status
    }

    public static func bestAvailableLane(from accounts: [AiFleetAccount], now: Date) -> BestAvailableLane? {
        let healthy = accounts.filter { effectiveStatus($0, now: now) == .ok }
        func lane(_ a: AiFleetAccount, _ r: String) -> BestAvailableLane {
            BestAvailableLane(accountId: a.accountId, displayName: a.displayName, reason: r, remainingPct: a.remainingPct,
                              balanceUsd: a.balanceUsd, creditsRemaining: a.creditsRemaining)
        }
        if let p = healthy.first(where: { $0.accountId == "perplexity_pro" && (($0.creditsRemaining ?? 0) > 0 || ($0.remainingPct ?? 0) >= 20) }) {
            return lane(p, "Perplexity Pro healthy with headroom")
        }
        if let top = healthy.filter({ $0.remainingPct != nil }).max(by: { ($0.remainingPct ?? 0) < ($1.remainingPct ?? 0) }) {
            return lane(top, "Highest headroom · \(Int((top.remainingPct ?? 0).rounded()))% left")
        }
        if let ds = healthy.first(where: { $0.isDeepseek && ($0.balanceUsd ?? 0) >= 10 }) {
            return lane(ds, "Pay-as-you-go · \(AiFleetFormatting.usd(ds.balanceUsd ?? 0)) balance")
        }
        return nil
    }

    /// Local fallback for /api/health-summary. Jump priority: AI > Watchers > Robinhood (reds first, then ambers).
    public static func computeLocalHealth(heartbeats: [MachineHeartbeat], portfolioSyncedAt: Date?, aiFleet: AiFleetResponse?,
                                          now: Date) -> SystemHealthSummary {
        // Optional standby machines (PROLED) that are stale/offline are left out of the Watchers evaluation.
        let machines = machineHealth(heartbeats: heartbeats, now: now)
        let counted = heartbeats.filter { !(OptionalStandbyMachine.isOptional($0.id) && now.timeIntervalSince($0.lastBeat) > heartbeatStaleSeconds) }
        let standbyCount = machines.filter(\.standby).count
        let standbyNote = standbyCount > 0 ? " · PROLED standby" : ""
        let ages = counted.map { now.timeIntervalSince($0.lastBeat) }
        let fresh = ages.filter { $0 <= heartbeatStaleSeconds }.count
        let staleNames = zip(counted, ages).filter { $0.1 > heartbeatStaleSeconds }.map { $0.0.id.displayName }
        let watchers: HealthPillar
        if counted.isEmpty || fresh == 0 {
            let why = !counted.isEmpty ? "All heartbeats stale" : heartbeats.isEmpty ? "No heartbeats" : "No primary heartbeats"
            watchers = HealthPillar(id: "watchers", name: "Watchers", status: .red, detail: why + standbyNote,
                                    tab: "fleet", subtab: "machines")
        } else if !staleNames.isEmpty {
            watchers = HealthPillar(id: "watchers", name: "Watchers", status: .amber, detail: "\(staleNames.joined(separator: ", ")) stale\(standbyNote)",
                                    tab: "fleet", subtab: "machines")
        } else {
            watchers = HealthPillar(id: "watchers", name: "Watchers", status: .green, detail: "\(fresh) machine\(fresh == 1 ? "" : "s") live\(standbyNote)")
        }

        let robinhood: HealthPillar
        if let at = portfolioSyncedAt {
            let mins = now.timeIntervalSince(at) / 60
            let rel = AiFleetFormatting.relativeSync(from: at, now: now)
            if mins > robinhoodStaleMinutes * 4 {
                robinhood = HealthPillar(id: "robinhood", name: "Robinhood Sync", status: .red, detail: rel, tab: "portfolio")
            } else if mins > robinhoodStaleMinutes {
                robinhood = HealthPillar(id: "robinhood", name: "Robinhood Sync", status: .amber, detail: rel, tab: "portfolio")
            } else {
                robinhood = HealthPillar(id: "robinhood", name: "Robinhood Sync", status: .green, detail: rel)
            }
        } else {
            robinhood = HealthPillar(id: "robinhood", name: "Robinhood Sync", status: .red, detail: "Never synced", tab: "portfolio")
        }

        let accounts = aiFleet?.accounts ?? []
        let th = aiFleet?.alertThresholds ?? .default
        let eff = accounts.map { ($0, effectiveStatus($0, now: now, thresholds: th)) }
        let ai: HealthPillar
        if let r = eff.first(where: { $0.1 == .needsReauth }) {
            // Round 10: AI accounts are not trading-critical, so re-auth / low balance is amber, never red.
            ai = HealthPillar(id: "ai", name: "AI Accounts", status: .amber, detail: "\(r.0.displayName) needs re-auth", tab: "fleet", subtab: "ai-fleet", accountId: r.0.accountId)
        } else if let ds = accounts.first(where: { $0.isDeepseek && ($0.balanceUsd ?? .infinity) < th.deepseekMinUsd }) {
            ai = HealthPillar(id: "ai", name: "AI Accounts", status: .amber, detail: "DeepSeek \(AiFleetFormatting.usd(ds.balanceUsd ?? 0)) left", tab: "fleet", subtab: "ai-fleet", accountId: ds.accountId)
        } else if let a = eff.first(where: { $0.1 == .low || $0.1 == .stale }) {
            ai = HealthPillar(id: "ai", name: "AI Accounts", status: .amber, detail: "\(a.0.displayName) \(a.1.displayLabel.lowercased())", tab: "fleet", subtab: "ai-fleet", accountId: a.0.accountId)
        } else if accounts.isEmpty {
            ai = HealthPillar(id: "ai", name: "AI Accounts", status: .amber, detail: "No accounts synced", tab: "fleet", subtab: "ai-fleet")
        } else {
            ai = HealthPillar(id: "ai", name: "AI Accounts", status: .green, detail: "\(accounts.count) accounts OK")
        }

        let pillars = [watchers, robinhood, ai]
        let overall = pillars.map(\.status).max { $0.rank < $1.rank } ?? .green
        let order = [ai, watchers, robinhood]
        let jump = (order.first { $0.status == .red } ?? order.first { $0.status == .amber })?.jumpTarget
        return SystemHealthSummary(status: overall, pillars: pillars, jumpTarget: jump, checkedAt: now,
                                   machines: machines, staleMachineAlerts: staleMachineAlerts(heartbeats: heartbeats, now: now))
    }

    /// Per-machine health, mirroring the server: a stale/offline optional standby machine reads `.standby`.
    public static func machineHealth(heartbeats: [MachineHeartbeat], now: Date) -> [MachineHealth] {
        heartbeats.map { hb in
            let age = now.timeIntervalSince(hb.lastBeat)
            let fresh = age <= heartbeatStaleSeconds
            let optional = OptionalStandbyMachine.isOptional(hb.id)
            let standby = optional && !fresh
            return MachineHealth(machineId: hb.id.rawValue, label: shortName(hb.id), optional: optional, standby: standby,
                                 status: fresh ? .healthy : standby ? .standby : .stale, ageSeconds: max(0, age))
        }
    }

    /// Stale-machine alert candidates, mirroring the server: optional standby machines (PROLED) are always skipped.
    public static func staleMachineAlerts(heartbeats: [MachineHeartbeat], now: Date) -> [StaleMachineAlert] {
        heartbeats
            .filter { !OptionalStandbyMachine.isOptional($0.id) && now.timeIntervalSince($0.lastBeat) > heartbeatStaleSeconds }
            .map { hb in
                StaleMachineAlert(key: "machine:\\(hb.id.rawValue):stale", machineId: hb.id.rawValue,
                                  title: "\\(shortName(hb.id)) watcher stale",
                                  body: "\\(shortName(hb.id)) heartbeat is older than \\(Int(heartbeatStaleSeconds))s.")
            }
    }

    static func shortName(_ id: MachineID) -> String {
        switch id { case .studio: return "Studio"; case .rogster: return "ROGSTER"; case .proled: return "PROLED" }
    }
}
