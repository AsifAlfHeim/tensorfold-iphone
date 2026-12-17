import Foundation

/// Which scene to draw next. Closest to the reading position wins.
public enum SceneRenderPlanner {
    /// The scene being read, then the ones ahead of it, then the one just left.
    public static func window(position: Int, count: Int, lookAhead: Int) -> [Int] {
        guard count > 0 else { return [] }
        let here = min(max(0, position), count - 1)
        var order = Array(here...min(count - 1, here + max(0, lookAhead)))
        if here > 0, lookAhead > 0 { order.append(here - 1) }
        return order
    }

    public static func next(position: Int, count: Int, lookAhead: Int, done: Set<Int>) -> Int? {
        window(position: position, count: count, lookAhead: lookAhead).first { !done.contains($0) }
    }

    /// Whether the scene being drawn should be abandoned after the reader moved. Reading on keeps it as long as it
    /// is still wanted; a jump keeps it only if it is also what should be drawn first at the new place.
    public static func shouldCancel(inFlight: Int, from old: Int, to new: Int, count: Int, lookAhead: Int,
                                    done: Set<Int>) -> Bool {
        guard window(position: new, count: count, lookAhead: lookAhead).contains(inFlight) else { return true }
        guard abs(new - old) > 1 else { return false }
        return next(position: new, count: count, lookAhead: lookAhead, done: done) != inFlight
    }
}

public enum SceneThermal: Int, Comparable, Sendable {
    case nominal, fair, serious, critical

    public static func < (lhs: SceneThermal, rhs: SceneThermal) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct SceneDeviceState: Equatable, Sendable {
    public var thermal: SceneThermal
    /// 0...1, or negative when unknown (simulator, some Macs).
    public var batteryLevel: Double
    public var isCharging: Bool
    public var isLowPower: Bool
    public var isBackground: Bool
    /// Memory the process may still take, nil when unknown.
    public var availableBytes: Int?
    public var isModelLoaded: Bool

    public init(thermal: SceneThermal = .nominal, batteryLevel: Double = -1, isCharging: Bool = false,
                isLowPower: Bool = false, isBackground: Bool = false, availableBytes: Int? = nil,
                isModelLoaded: Bool = false) {
        self.thermal = thermal
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.isLowPower = isLowPower
        self.isBackground = isBackground
        self.availableBytes = availableBytes
        self.isModelLoaded = isModelLoaded
    }
}

public enum ScenePauseReason: Equatable, Sendable {
    case heat, battery, lowPower, memory

    public var message: String {
        switch self {
        case .heat: return "Paused while the device cools down."
        case .battery: return "Paused to save battery. Charge to continue."
        case .lowPower: return "Paused in Low Power Mode."
        case .memory: return "Not enough free memory for the scene model. Close other apps and try again."
        }
    }
}

public enum SceneGuardDecision: Equatable, Sendable {
    case run(lookAhead: Int)
    case pause(ScenePauseReason)
}

/// Heat, battery and memory limits on drawing.
public enum SceneRenderGuard {
    public static let loadBytes = 1_500_000_000

    public static func decide(_ state: SceneDeviceState, lookAhead: Int = 4) -> SceneGuardDecision {
        if state.thermal >= .serious { return .pause(.heat) }
        if !state.isCharging, state.batteryLevel >= 0, state.batteryLevel < (state.isBackground ? 0.3 : 0.15) {
            return .pause(.battery)
        }
        if state.isLowPower, !state.isCharging, state.isBackground { return .pause(.lowPower) }
        if !state.isModelLoaded, let available = state.availableBytes, available < loadBytes {
            return .pause(.memory)
        }
        // Warm or saving power in the foreground: draw what is being read and one ahead.
        if state.thermal == .fair || state.isLowPower { return .run(lookAhead: min(1, lookAhead)) }
        return .run(lookAhead: lookAhead)
    }
}
