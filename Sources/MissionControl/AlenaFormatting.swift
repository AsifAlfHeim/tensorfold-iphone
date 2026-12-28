import Foundation

/// Shared display text so every screen words labels, missing values and the closeout the same way.
public enum AlenaFormatting {
    public static let closeoutTimeText = "3:20 PM ET"
    public static let missing = "—"

    private static let known = [
        "calm_range": "Calm/Range", "trend_catalyst": "Trend/Catalyst", "brokerage_manager": "Brokerage Manager",
        "above_orb": "Above ORB", "below_orb": "Below ORB", "inside_orb": "Inside ORB", "off_hours": "Off-Hours",
        "open_drive": "Open Drive",
    ]

    public static func humanizeLabel(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        if let hit = known[key] { return hit }
        return key.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// "—" for nil or non-finite, and for 0 when `zeroAsDash` (off-hours zeros are absent data).
    public static func cleanMetric(_ value: Double?, suffix: String = "", zeroAsDash: Bool = true) -> String {
        guard let v = value, v.isFinite, !(zeroAsDash && v == 0) else { return missing }
        return String(format: "%.2f", v) + suffix
    }
}
