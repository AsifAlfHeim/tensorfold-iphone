import Foundation

public enum PlaybookCategory: String, Sendable, CaseIterable {
    case indicator, activeStrategy, parkedStrategy, guardrail
}

public struct PlaybookEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let category: PlaybookCategory
    public let title: String
    public let whatItMeasures: String
    public let watchingFor: String
    public let triggers: String
    /// Tier allocation of trading capital (percent), for active 4-Tier strategies.
    public let allocationPct: Int?

    public init(id: String, category: PlaybookCategory, title: String, whatItMeasures: String, watchingFor: String,
                triggers: String, allocationPct: Int? = nil) {
        self.id = id; self.category = category; self.title = title; self.whatItMeasures = whatItMeasures
        self.watchingFor = watchingFor; self.triggers = triggers; self.allocationPct = allocationPct
    }
}

/// Plain-English Playbook & Indicator Guide. Look entries up by `id`.
public enum PlaybookGuideData {
    private static func e(_ id: String, _ c: PlaybookCategory, _ title: String, _ measures: String, _ watching: String,
                          _ triggers: String, allocationPct: Int? = nil) -> PlaybookEntry {
        PlaybookEntry(id: id, category: c, title: title, whatItMeasures: measures, watchingFor: watching, triggers: triggers,
                      allocationPct: allocationPct)
    }

    public static let indicators: [PlaybookEntry] = [
        e("vwap", .indicator, "VWAP", "The average price paid today, weighted by volume.",
          "Whether price holds above (buyers in control) or below (sellers in control).",
          "Lean long above VWAP and short below it. A close back through it is a warning to exit."),
        e("orb", .indicator, "Opening Range (ORB)", "The high and low of 9:30–10:05 AM ET.",
          "A decisive break and hold outside that range.",
          "Above the high favors calls, below the low favors puts. Back inside the range cancels the idea."),
        e("ema_9_20", .indicator, "EMA 9 / 20", "Short and medium trend: two moving averages that favor recent prices.",
          "The 9 above the 20 (up) or below it (down).", "Enter with the trend on a pullback to the 9. A cross against you is an exit."),
        e("rsi_14", .indicator, "RSI (14)", "Speed of recent gains versus losses, from 0 to 100.",
          "Stretched readings above 70 or below 30, and divergence from price.", "Do not chase a stretched reading. Use it to trim, not to enter alone."),
        e("macd", .indicator, "MACD", "Momentum: the gap between a fast and slow average, plus its signal line.",
          "Signal-line crosses and a growing or shrinking histogram.", "A cross confirms a setup. A fading histogram says tighten the stop."),
        e("rvol", .indicator, "Relative Volume (RVOL)", "Today's volume compared with normal for this time of day.",
          "1.5x or more, meaning real participation.", "Favor breakouts at 1.5x or higher. Skip them below 1.0x."),
        e("atr", .indicator, "ATR", "The typical size of a price swing.",
          "How far price normally travels before a stop or target makes sense.", "Keep stops outside normal noise and targets within a realistic move."),
        e("vix", .indicator, "VIX", "Expected S&P 500 volatility. A regime gauge only; it is never traded.",
          "Calm (under 16), normal, or stressed (25 and up).", "Higher VIX means richer premiums and faster moves: cut size or stand aside."),
        e("greeks", .indicator, "Greeks", "Delta: move per $1. Gamma: how fast delta changes. Theta: time decay in dollars per hour. Vega: move per point of implied volatility.",
          "Whether theta works for you (credit) or against you (debit), and gamma risk late on expiry day.",
          "Exit a long option when theta outruns the move. Close short spreads before gamma spikes."),
        e("confluence", .indicator, "Confluence Score", "A 0–100 score (A+ to C) of how many signals agree.",
          "Agreement across VWAP, ORB, EMAs, news, RVOL and VIX.", "A or better is worth a look. C means wait. It never overrides the risk limits."),
        e("internals", .indicator, "Market Internals", "The 10-year yield, the dollar index (DXY) and sector ETFs.",
          "Whether the wider market supports the trade's direction.", "Rising yields or dollar pressure growth names. Stand aside when internals disagree."),
    ]

    /// Asif's 4-Tier Hybrid Playbook. Allocations sum to 100%.
    public static let activeStrategies: [PlaybookEntry] = [
        e("credit_spread_1_4dte", .activeStrategy, "Tier 1 · Core — 55%: 1–4 DTE High-Theta Credit Spreads",
          "Core sleeve (55%): defined-risk credit spreads collecting fast 1–4 DTE time decay.",
          "A calm or trending tape with a clear level to sell beyond and VWAP on your side.",
          "May hold overnight. Take profit at 50–65% of the credit. Force-close ~3:00–3:20 PM ET only once the spread is 0DTE.",
          allocationPct: 55),
        e("momentum_single_option", .activeStrategy, "Tier 2 · 0DTE Momentum Sprint — 25%",
          "Sprint sleeve (25%, once deposits settle): single-leg 0DTE momentum buys on the 1m/5m timeframe.",
          "High RVOL, a level break and aligned EMAs. Max $75–$95 per entry with a 30-min watch window.",
          "Live -30% stop-loss. Tiered exits at +50% and +100%. 0DTE flat by 3:20 PM ET.",
          allocationPct: 25),
        e("leveraged_etf_oco", .activeStrategy, "Tier 3 · Whole-Share ETF OCO — 15%",
          "ETF sleeve (15%): whole-share leveraged ETF breakouts with a paired OCO target and stop.",
          "A regular-hours breakout with volume, at a share price of $95 or less.",
          "Regular hours only. Enter whole shares with an OCO bracket; the stop leg is the exit if the breakout fails.",
          allocationPct: 15),
        e("crypto_gtc_momentum", .activeStrategy, "Tier 4 · Selective Crypto — 5%",
          "Crypto sleeve (5%): selective momentum entries using GTC orders only.",
          "Clean momentum with a defined level; skip choppy weekends.",
          "GTC orders only. Keep size within the 5% sleeve.",
          allocationPct: 5),
    ]

    public static let parkedStrategies: [PlaybookEntry] = [
        e("opening_range_breakout", .parkedStrategy, "Opening Range Breakout", "Buys the break of the 9:30–10:05 range.",
          "Parked on $254: false breaks are frequent and one loss is a large share of the account.",
          "Shadow only. Promote after at least 30 paper trades with positive expectancy and a tolerable drawdown."),
        e("ema_trend", .parkedStrategy, "EMA 9/20 Trend", "Follows moving-average crosses.",
          "Parked on $254: crosses whipsaw in ranges and long premium decays while waiting.",
          "Shadow only. Promote after 30+ paper trades that stay profitable across range and trend days."),
        e("vwap_reclaim", .parkedStrategy, "VWAP Reclaim", "Enters when price recovers VWAP after losing it.",
          "Parked on $254: not yet proven, and repeated retests can stack losses toward the 25% daily equity loss cap.",
          "Shadow only. Promote after 30+ paper trades with positive expectancy."),
        e("atm_debit_spread", .parkedStrategy, "ATM Vertical Debit Spread ($1–$2 wide, 0–3 DTE)", "A defined-risk directional bet costing only the debit.",
          "Parked under the 4-Tier Hybrid Playbook: Tier 2 single-leg sprints cover directional momentum.",
          "Shadow only. Promote after 30+ paper trades with positive expectancy."),
        e("scalping", .parkedStrategy, "Multi-Trade Scalping", "Many small, quick trades.",
          "Parked on $254: bid-ask spreads erase the edge of many small trades.",
          "Shadow only. Promote when equity and net-of-spread paper results support it."),
        e("credit_spread_15_20", .parkedStrategy, "15–20Δ 0DTE Credit Spread", "Sells further out of the money for a higher win rate and smaller credit.",
          "Parked on $254: on a $1 width the loss is many times the credit and breaks the 25% limit.",
          "Shadow only. Promote when the max loss fits the risk limit at larger equity."),
        e("preservation_sleeve", .parkedStrategy, "7–30 DTE Preservation Sleeve", "Slower, longer-dated positions meant to protect gains.",
          "Parked on $254: there is not enough capital to hold it beside the active trades.",
          "Unlocks for review at $1,000+, and expands at $5,000+."),
    ]

    public static let guardrails: [PlaybookEntry] = [
        e("bp_reserve", .guardrail, "Buying-Power Reserve", "Keep ~$50 of buying power in reserve at all times.",
          "Available buying power after every fill.", "Do not open a trade that would push buying power below ~$50."),
        e("risk_per_trade", .guardrail, "Position Sizing", "Size by tier: 55% / 25% / 15% / 5% of trading capital.",
          "Each tier's share of capital and available buying power.", "Stay inside the tier allocation; the 25% daily equity loss cap is the hard stop."),
        e("daily_loss_cap", .guardrail, "Daily Loss Cap", "The most the account may lose in a day: 25% of day-start equity, realized plus unrealized.",
          "Today's realized plus open loss.", "At the cap, stop opening trades for the day."),
        e("consecutive_loss_pause", .guardrail, "Consecutive-Loss Pause", "Pause new entries after 2 consecutive losing trades.",
          "The streak of closed losing trades.", "After 2 losses in a row, stop new entries and reset; existing exits keep running."),
        e("trade_limit", .guardrail, "Daily Trade Count", "No daily trade-count cap.",
          "How many trades were placed today.", "The loss cap and consecutive-loss pause govern activity instead."),
        e("closeout", .guardrail, "0DTE Closeout", "0DTE flat by 3:20 PM ET (non-0DTE credit spreads and swings may hold overnight).",
          "Any 0DTE position still open late in the day.", "Start exiting 0DTE by 3:00 PM ET. 0DTE flat by 3:20 PM ET."),
    ]

    /// Legacy popover IDs that still resolve to their 4-Tier replacements.
    public static let aliases: [String: String] = [
        "credit_spread_35_40": "credit_spread_1_4dte",
        "credit_spread_35_40d_0dte": "credit_spread_1_4dte",
        "momentum_single": "momentum_single_option",
    ]

    public static let all: [PlaybookEntry] = indicators + activeStrategies + parkedStrategies + guardrails
    public static func entry(id: String) -> PlaybookEntry? {
        let key = aliases[id] ?? id
        return all.first { $0.id == key }
    }
    public static func entries(in category: PlaybookCategory) -> [PlaybookEntry] { all.filter { $0.category == category } }
}
