import Foundation

/// Round 4 House-Money Scale-Out: trim enough of a multi-unit position to recover the initial cost basis,
/// leaving risk-free runners. Pure logic, shared contract with API and web:
/// multiplier = isOption ? 100 : 1; trimQty default ceil(qty/2) clamped 1..(qty-1);
/// totalCostBasis = |avgEntry| * qty * multiplier; trimTargetPrice = (|avgEntry| * qty) / trimQty;
/// remainingRunners = max(0, qty - trimQty); riskFreeRunner = scaled_out || initial_cost_recovered.
public struct HouseMoneyScaleOut: Sendable, Equatable {
    public let quantity: Int
    public let avgEntry: Double
    public let markPrice: Double?
    public let isOption: Bool
    public let trimQty: Int
    public let scaledOut: Bool
    public let initialCostRecovered: Bool
    public let contractsTrimmed: Int?

    public var multiplier: Double { isOption ? 100 : 1 }
    public var totalCostBasis: Double { abs(avgEntry) * Double(quantity) * multiplier }
    public var trimTargetPrice: Double { (abs(avgEntry) * Double(quantity)) / Double(max(1, trimQty)) }
    public var remainingRunners: Int { max(0, quantity - trimQty) }
    public var isRiskFreeRunner: Bool { scaledOut || initialCostRecovered }
    /// Proceeds if trimQty units were sold at the current mark.
    public var trimProceedsAtMark: Double { (markPrice ?? 0) * Double(trimQty) * multiplier }
    /// 0...1 progress of the mark from entry toward the trim target (1 once risk-free).
    public var progressPct: Double {
        if isRiskFreeRunner { return 1 }
        guard let mark = markPrice else { return 0 }
        let entry = abs(avgEntry), target = trimTargetPrice
        guard target > entry else { return mark >= target ? 1 : 0 }
        return min(1, max(0, (mark - entry) / (target - entry)))
    }
    public var targetReached: Bool { (markPrice ?? 0) >= trimTargetPrice }

    public static func defaultTrim(for qty: Int) -> Int { clampTrim(Int((Double(qty) / 2).rounded(.up)), qty: qty) }
    public static func clampTrim(_ t: Int, qty: Int) -> Int { qty < 2 ? 1 : min(max(1, t), qty - 1) }
    public static func eligible(quantity: Double?) -> Bool { Int(abs(quantity ?? 0)) >= 2 }

    /// Nil when qty < 2 or the entry is missing/zero.
    public init?(quantity: Double, avgEntry: Double, markPrice: Double? = nil, isOption: Bool, trimQty: Int? = nil,
                 scaledOut: Bool? = nil, initialCostRecovered: Bool? = nil, contractsTrimmed: Int? = nil) {
        let q = Int(abs(quantity))
        guard q >= 2, avgEntry != 0, avgEntry.isFinite else { return nil }
        self.quantity = q; self.avgEntry = avgEntry; self.markPrice = markPrice; self.isOption = isOption
        self.trimQty = trimQty.map { Self.clampTrim($0, qty: q) } ?? Self.defaultTrim(for: q)
        self.scaledOut = scaledOut ?? false; self.initialCostRecovered = initialCostRecovered ?? false
        self.contractsTrimmed = contractsTrimmed
    }

    public func withTrim(_ t: Int) -> HouseMoneyScaleOut {
        HouseMoneyScaleOut(quantity: Double(quantity), avgEntry: avgEntry, markPrice: markPrice, isOption: isOption, trimQty: t,
                           scaledOut: scaledOut, initialCostRecovered: initialCostRecovered, contractsTrimmed: contractsTrimmed)!
    }
}

public extension PositionMonitor {
    func houseMoney(trimQty: Int? = nil) -> HouseMoneyScaleOut? {
        HouseMoneyScaleOut(quantity: quantity, avgEntry: isOption ? (netDebitCredit ?? entry) : entry, markPrice: last,
                           isOption: isOption, trimQty: trimQty, scaledOut: scaledOut,
                           initialCostRecovered: initialCostRecovered, contractsTrimmed: contractsTrimmed)
    }
}

public extension PortfolioOpenPosition {
    func houseMoney(trimQty: Int? = nil) -> HouseMoneyScaleOut? {
        guard let q = quantity, let e = avgEntry ?? netDebitCredit else { return nil }
        return HouseMoneyScaleOut(quantity: q, avgEntry: e, markPrice: markPrice, isOption: details.isOption, trimQty: trimQty,
                                  scaledOut: scaledOut, initialCostRecovered: initialCostRecovered, contractsTrimmed: contractsTrimmed)
    }
}
