import Foundation

public extension EventPacket {
    /// Stable, pretty-printed JSON (sorted keys, ISO-8601 dates) for pasting into a cloud agent.
    func jsonString() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(MissionControlCoding.iso(date))
        }
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Readable Markdown brief: headline, predicted move, indicator context, notes.
    func markdown() -> String {
        var out: [String] = []
        out.append("# Event Packet: \(symbol)")
        out.append("")
        out.append("**Headline:** \(headline)")
        out.append("**Source:** \(source)")
        out.append("**Created:** \(MissionControlCoding.iso(createdAt))")
        out.append("**Packet ID:** \(id)")
        out.append("")
        out.append("## Predicted move")
        out.append("- Direction: \(prediction.direction.rawValue)")
        out.append("- Impact: \(prediction.impact.rawValue)")
        out.append("- Confidence: \(Int((prediction.confidence * 100).rounded()))%")
        out.append("- Model: \(prediction.model)")
        out.append("- Rationale: \(prediction.rationale)")
        if let i = indicators {
            out.append("")
            out.append("## Market context (\(i.symbol))")
            out.append("- Price: \(Fmt.price(i.price))")
            out.append("- VWAP: \(Fmt.price(i.vwap)) (\(i.aboveVWAP ? "above" : "below"))")
            out.append("- ORB: \(Fmt.price(i.orbLow)) - \(Fmt.price(i.orbHigh)) (\(i.openingRange.rawValue))")
            out.append("- EMA 9/20: \(Fmt.price(i.ema9)) / \(Fmt.price(i.ema20)) (\(i.emaBullish ? "bullish" : "bearish"))")
            out.append("- RVOL: \(String(format: "%.2f", i.rvol))x")
            out.append("- ATR: \(Fmt.price(i.atr))")
            out.append("- Regime: \(i.regime.label)")
        }
        if !notes.isEmpty {
            out.append("")
            out.append("## Notes")
            out.append(contentsOf: notes.map { "- \($0)" })
        }
        out.append("")
        return out.joined(separator: "\n")
    }
}

public enum Fmt {
    /// Locale-independent so exports are identical on every phone.
    public static func price(_ v: Double) -> String { String(format: "%.2f", v) }
    public static func money(_ v: Double) -> String {
        let s = String(format: "%.2f", abs(v))
        return (v < 0 ? "-$" : "+$") + s
    }
    public static func percent(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }
}
