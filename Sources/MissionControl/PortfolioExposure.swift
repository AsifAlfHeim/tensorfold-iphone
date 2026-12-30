import Foundation

/// Reconcile the brokerage snapshot and monitor feed without treating missing rows as proof of flatness.
public struct PortfolioExposure {
    public let positions: [PositionMonitor]
    public let options: [OptionStrategyView]
    public let complete: Bool
    public let warning: String?
    public var equities: [PositionMonitor] { positions.filter { !$0.isOption } }
    public var zeroDTECount: Int { options.filter { $0.dte == 0 }.count }
    public var expiryCoverageKnown: Bool { complete && options.allSatisfy { $0.dte != nil && $0.dataError == nil } }
    public var openPnL: Double? {
        guard complete, !positions.isEmpty else { return nil }
        let values = positions.compactMap(\.reportedPnL)
        return values.count == positions.count ? values.reduce(0, +) : nil
    }

    /// The legacy fallback sums only rows with an explicit live_pnl. Include marked
    /// shares too, and never report a partial sum as the combined trade result.
    public func tradePnL(in hub: PortfolioHub) -> GrokBotPnL? {
        guard complete, hub.isLive else { return nil }
        if let server = hub.grokBotPnL {
            return server.openPositionsCount == positions.count ? server : nil
        }
        guard let unrealized = positions.isEmpty ? 0 : openPnL else { return nil }
        var result = hub.effectiveGrokBotPnL
        result.openPositionsCount = positions.count
        result.unrealizedPnL = GrokBotPnL.round2(unrealized)
        result.totalPnL = GrokBotPnL.round2(result.realizedPnL + result.unrealizedPnL)
        return result
    }

    public var stressLoss: Double? {
        guard complete, !positions.isEmpty else { return nil }
        let values = equities.compactMap(\.initialRiskUSD) + options.compactMap(\.maximumRisk)
        return values.count == positions.count ? values.reduce(0, +) : nil
    }

    public init(monitors: [PositionMonitor], hub: PortfolioHub, now: Date, delayed: Bool = false) {
        let account = hub.account
        let stamp = account?.updatedAt
        var rows = monitors
        var consumed = Set<Int>()
        var ambiguous = false
        for (index, item) in hub.openPositions.enumerated() {
            var holding = item.monitor(at: stamp, index: index)
            guard let key = holding.instrumentKey,
                  let i = monitors.indices.first(where: { !consumed.contains($0) && monitors[$0].instrumentKey == key })
            else { rows.append(holding); continue }
            consumed.insert(i)
            let old = monitors[i]
            if let updated = old.updatedAt, updated <= now, updated > (stamp ?? .distantPast) { continue }
            if old.quantity != holding.quantity && (stamp == nil || old.updatedAt == stamp) { ambiguous = true }
            holding.id = old.id
            holding.stop = holding.stop ?? old.stop
            holding.target = holding.target ?? old.target
            holding.options.stopLoss = holding.options.stopLoss ?? old.stopLoss
            holding.options.targetPrice = holding.options.targetPrice ?? old.targetPrice
            holding.thoughtProcess = old.thoughtProcess
            if old.lastIsLive && (!holding.lastIsLive || (old.markAt ?? .distantPast) > (holding.markAt ?? .distantPast)) {
                holding.last = old.last
                holding.markAt = old.markAt
                holding.lastIsLive = true
                holding.livePnL = nil
            }
            rows[i] = holding
        }
        positions = rows
        options = rows.compactMap { $0.strategy(at: now) }
        let count = account?.openPositionsCount ?? 0
        if !hub.isLive { warning = "Holdings unavailable" }
        else if delayed || ExchangeSession.syncLevel(at: stamp, now: now, allowOpeningGrace: false) != .green {
            warning = "Holdings may be stale"
        } else if hub.unreadablePositions > 0 {
            warning = "\(hub.unreadablePositions) unreadable position(s)"
        } else if ambiguous || rows.contains(where: { $0.options.dataError != nil }) {
            warning = "Check conflicting or invalid position data"
        } else if account?.countReported == true && (count != hub.openPositions.count || count != rows.count) {
            warning = "\(count) reported · position details incomplete"
        } else if account?.countReported != true && !hub.positionsReported {
            warning = "Position count unknown"
        } else if consumed.count < monitors.count {
            warning = "Unconfirmed monitor positions"
        } else { warning = nil }
        complete = warning == nil
    }
}

private extension PortfolioOpenPosition {
    func monitor(at stamp: Date?, index: Int) -> PositionMonitor {
        let direction: PositionSide = side == "short" || side == "sell" || (quantity ?? 0) < 0 ? .short : .long
        var row = PositionMonitor(id: "broker-\(id)-\(index)", symbol: symbol.uppercased(), side: direction,
                                  quantity: abs(quantity ?? legs.first?.qty ?? 0), entry: avgEntry ?? 0,
                                  last: markPrice ?? 0, target: targetPrice, stop: stopLoss)
        row.options = details
        row.updatedAt = stamp
        row.markAt = markPrice != nil || livePnL != nil ? stamp : nil
        row.lastIsLive = markPrice != nil
        return row
    }
}

public extension PositionMonitor {
    /// Contract identity excludes lot size and display names. Never match an unidentifiable option by ticker.
    fileprivate var instrumentKey: String? {
        if !isOption { return "equity|\(symbol.uppercased())|\(side.rawValue)" }
        guard !legs.isEmpty, legs.allSatisfy({ $0.isValidContract && !$0.expiry.isEmpty }) else { return nil }
        let contracts = legs.map { "\($0.expiry)|\($0.optionType)|\($0.strike)|\($0.side)" }.sorted()
        return "option|\((underlying ?? symbol).uppercased())|" + contracts.joined(separator: "/")
    }

    func strategy(at now: Date) -> OptionStrategyView? {
        guard isOption, var result = OptionStrategyView.merge(positions: [self], open: []).first else { return nil }
        if result.legs.count == 1, result.legs[0].entryPrice == nil, entry > 0 { result.legs[0].entryPrice = entry }
        let cal = SessionPhaseEngine.cal
        let expiries = legs.compactMap { $0.expiration }
        if let first = expiries.min(), expiries.count == legs.count {
            result.dte = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: first)).day
        } else if !legs.isEmpty { result.dte = nil }
        return result
    }
}

public extension PreFlightReport {
    static func forPosition(_ p: PositionMonitor, account: PortfolioAccount?, risk: PortfolioRiskMeters?, now: Date = Date()) -> PreFlightReport? {
        guard let account, let risk, p.quantity > 0 else { return nil }
        let loss: Double, cost: Double
        let strategy = p.strategy(at: now)
        if let strategy {
            guard let maximum = strategy.maximumRisk, let spot = strategy.legs.first?.strike else { return nil }
            loss = maximum
            let valued = strategy.payoffStrategy(spot: spot, vix: nil, now: now)
            cost = valued.isCredit ? maximum : valued.netPremiumUSD
        } else {
            guard let initial = p.initialRiskUSD else { return nil }
            loss = initial
            cost = p.entry * p.quantity
        }
        return PreFlightEngine.evaluate(PreFlightInput(riskUsd: loss, accountEquity: account.totalEquity,
            dayPnlUsd: -risk.dailyDrawdownUSD, dailyLossLimitPct: risk.dailyLossCapPct, now: now,
            dayTradesUsed: risk.dailyTradesCount, buyingPower: account.buyingPower, costUsd: cost, dteDays: strategy?.dte.map(Double.init)))
    }
}
