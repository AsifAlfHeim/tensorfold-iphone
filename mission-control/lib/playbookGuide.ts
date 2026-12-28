/** Built-in Playbook & Indicator Guide. Plain data, client-safe; look entries up with playbookEntry(id). */
export type PlaybookCategory = "indicator" | "active_strategy" | "parked_strategy" | "guardrail";
export type PlaybookItem = {
  id: string; title: string; category: PlaybookCategory; badge: string;
  whatItMeasures: string; watchingFor: string; triggers: string[];
  /** Parked strategies only: why it is shadow-only on a $254 account, and what promotes it. */
  whyParked?: string; promotion?: string;
  /** Active tiers only: target share of the account in the 4-Tier Hybrid Playbook. */
  allocationPct?: number;
};
type Body = Omit<PlaybookItem, "category" | "badge">;

export const INDICATORS: PlaybookItem[] = ([
  { id: "vwap", title: "VWAP", badge: "Trend",
    whatItMeasures: "The average price paid since the 9:30 AM ET open, weighted by volume.",
    watchingFor: "Which side of VWAP price holds. Above means buyers are in control; below means sellers are.",
    triggers: ["Above and holding: favor calls or bull put spreads.", "Below and holding: favor puts or bear call spreads.", "A 5-minute close back through VWAP against the position is a stop signal for credit spreads."] },
  { id: "orb", title: "Opening Range (ORB)", badge: "Breakout",
    whatItMeasures: "The high and low set between 9:30 and 10:05 AM ET.",
    watchingFor: "A break that holds outside the finished range, or price staying inside it on a calm day.",
    triggers: ["Above ORB with volume: trend day long bias.", "Below ORB with volume: trend day short bias.", "Inside ORB after 10:00 AM: conditions suit credit spreads.", "A break back inside the range cancels a breakout."] },
  { id: "ema_9_20", title: "EMA 9/20", badge: "Trend",
    whatItMeasures: "Two moving averages that weight recent prices more: a fast 9 and a slower 20.",
    watchingFor: "The 9 above the 20 with both rising, or below with both falling. Tangled lines mean no trend.",
    triggers: ["9 above 20 and price above the 9: uptrend is aligned.", "9 below 20 and price below the 9: downtrend is aligned.", "A cross against the position means trim or exit."] },
  { id: "rsi_14", title: "RSI (14)", badge: "Momentum",
    whatItMeasures: "The speed of recent gains versus losses over 14 bars, from 0 to 100.",
    watchingFor: "Readings above 70 or below 30, and price making a new extreme that RSI does not confirm.",
    triggers: ["Above 70 or below 30: do not chase; consider trimming.", "Holding above 50 supports longs; below 50 supports shorts.", "Never an entry on its own."] },
  { id: "macd", title: "MACD", badge: "Momentum",
    whatItMeasures: "The gap between a fast and a slow average, compared with its own signal line.",
    watchingFor: "A signal-line cross and whether the histogram is growing or shrinking.",
    triggers: ["A cross in the trade's direction confirms the setup.", "A shrinking histogram says momentum is fading: tighten the stop or trim."] },
  { id: "rvol", title: "Relative Volume (RVOL)", badge: "Participation",
    whatItMeasures: "Current volume compared with normal. 1.0x is typical.",
    watchingFor: "Real participation behind a move.",
    triggers: ["1.5x or more: breakouts are more trustworthy.", "Below 1.0x: skip breakouts.", "A dash means no reading, not zero volume."] },
  { id: "atr", title: "ATR", badge: "Volatility",
    whatItMeasures: "How far price typically travels in one bar, gaps included.",
    watchingFor: "Whether the stop sits outside normal noise and the target is within a realistic move.",
    triggers: ["Stop closer than 1 ATR: likely to be hit by noise.", "If a sensible stop costs more than the risk limit, skip the trade."] },
  { id: "vix", title: "VIX", badge: "Regime Gauge · Never Traded",
    whatItMeasures: "Expected S&P 500 volatility over the next 30 days. It is a volatility and regime gauge only and is never traded.",
    watchingFor: "The level and any sudden jump. It also fills in for implied volatility when a contract has none.",
    triggers: ["Below 20: normal to calm; credit spreads are viable.", "20 to 25: elevated; expect wider swings and size down.", "Above 25: stressed; stand aside or use defined-risk debit trades only.", "Never open a VIX position."] },
  { id: "greeks", title: "Greeks (Delta, Gamma, Theta $/hr, Vega)", badge: "Options Risk",
    whatItMeasures: "How the position's dollar value responds. Delta: per $1 move in the underlying. Gamma: how fast delta changes. Theta $/hr: value gained or lost in the next hour. Vega: per 1-point change in volatility.",
    watchingFor: "Theta working for you (credit spreads) or against you (long options), and gamma rising sharply near expiration.",
    triggers: ["Long option stalling while theta $/hr grows: trim or exit.", "Short strike near the price on 0DTE: gamma is high, so honor the stop immediately.", "Check that delta matches the intended direction before entry."] },
  { id: "confluence", title: "Confluence Score (0–100, A+ to C)", badge: "Setup Quality",
    whatItMeasures: "How many signals agree: VWAP side, ORB, EMA trend, RVOL, VIX regime and news. A+ is 90 or more, A is 80, B+ is 70, B is 60, and C is anything lower.",
    watchingFor: "Several independent signals pointing the same way.",
    triggers: ["A or A+: setup qualifies if risk fits.", "B or B+: needs a clear reason to take it.", "C: no trade.", "Insufficient data: treat as no trade, not as a low score."] },
  { id: "internals", title: "Market Internals (10Y Yield, DXY, Sector ETFs)", badge: "Market Backdrop",
    whatItMeasures: "The wider market: the 10-year Treasury yield, the US dollar index, and sector ETFs XLK, SMH, XLF and XLE.",
    watchingFor: "Whether the backdrop agrees with an SPY or QQQ trade.",
    triggers: ["Three or more sectors green with VIX at 18 or lower: Risk-On.", "Three or more sectors red, or VIX at 22 or higher: Risk-Off.", "Yields and the dollar jumping together: be careful with QQQ longs."] },
] satisfies (Body & { badge: string })[]).map((x) => ({ ...x, category: "indicator" }));

export const ACTIVE_STRATEGIES: PlaybookItem[] = ([
  { id: "credit_spread_35_40d_0dte", allocationPct: 55, title: "Tier 1 (Core): 55% — 1–4 DTE High-Theta Credit Spreads",
    whatItMeasures: "The core of the 4-Tier Hybrid Playbook: sells 1–4 DTE defined-risk credit spreads on SPY/QQQ where theta decay is highest. Time decay works for you and the loss is capped.",
    watchingFor: "Calm/Range conditions with price respecting VWAP and the opening range, and enough credit for the width.",
    triggers: ["Allocation: 55% of the account (Core).", "Enter: 1–4 DTE credit spread on a Calm/Range read, sized within available buying power (no per-trade cap).", "Hold overnight: non-0DTE credit spreads may hold past close.", "Target: 50–65% of max profit.", "Stop: a VWAP or ORB break against the spread.", "Force-close around 3:00–3:20 PM ET only once the spread is 0DTE (expiration day)."] },
  { id: "momentum_single_option", allocationPct: 25, title: "Tier 2 (0DTE Sprint): 25% — Single-Leg 0DTE Momentum Buys",
    whatItMeasures: "Buys one 0DTE call or put to ride a fast intraday move on the 1m/5m timeframe. Activates once deposits settle.",
    watchingFor: "Strong momentum on the 1m/5m chart: VWAP, ORB and EMAs aligned with RVOL confirming.",
    triggers: ["Allocation: 25% of the account, once deposits settle.", "Activates once deposits settle.", "Enter: single-leg 0DTE momentum buy on a 1m/5m signal, max $75–$95 premium.", "Watch window: 30 minutes; exit if the move does not develop.", "Stop: live -30% stop-loss on the premium.", "Exits: tiered, trim at +50% and again at +100%.", "Flat by 3:20 PM ET, runner included."] },
  { id: "leveraged_etf_oco", allocationPct: 15, title: "Tier 3 (ETF OCO): 15% — Whole-Share Leveraged ETF Breakouts",
    whatItMeasures: "Buys whole shares of a leveraged ETF on a breakout with a linked OCO target and stop, where one fill cancels the other.",
    watchingFor: "A confirmed breakout during regular hours with tight spreads in the ETF.",
    triggers: ["Allocation: 15% of the account.", "Enter: regular hours only, whole shares, position cost at most $95.", "Exit: whichever OCO leg (target or stop) fills first."] },
  { id: "crypto_gtc_momentum", allocationPct: 5, title: "Tier 4 (Selective Crypto): 5% — GTC-Only Momentum",
    whatItMeasures: "Selective crypto momentum entries placed only as good-til-canceled (GTC) orders.",
    watchingFor: "Clean momentum in a liquid coin; skip choppy or thin markets.",
    triggers: ["Allocation: 5% of the account.", "Orders: GTC only.", "Selective: take only clear momentum setups.", "The 25% daily equity loss cap and 2-loss pause still apply."] },
] satisfies Omit<Body, "whyParked" | "promotion">[]).map((x) => ({ ...x, category: "active_strategy", badge: "Active" }));

export const PARKED_STRATEGIES: PlaybookItem[] = ([
  { id: "opening_range_breakout", title: "Opening Range Breakout",
    whatItMeasures: "Buys or shorts shares when price breaks the 9:30–10:05 AM ET range.",
    watchingFor: "A clean break on 1.5x or higher RVOL that holds on a retest.",
    triggers: ["Shadow entry: 5-minute close outside the range with volume.", "Shadow stop: back inside the range."],
    whyParked: "With $254, share size is too small for the move to matter, and false breaks would add losses toward the 25% daily equity loss cap. The ORB signal is already used in the active debit spread.",
    promotion: "A positive shadow record over at least 30 trades and equity of $1,000 or more." },
  { id: "atm_debit_spread", title: "ATM Vertical Debit Spread",
    whatItMeasures: "Buys an at-the-money option and sells one $1–$2 further out, 0–3 DTE. Risk is defined and the short leg offsets most of the theta drag.",
    watchingFor: "Trend/Breakout days with price holding outside the opening range and RVOL confirming.",
    triggers: ["Shadow entry: Trend/Breakout day in the direction of the break, $1–$2 wide.", "Shadow exit: +50% to +100% of the debit, or the breakout fails back through ORB or VWAP."],
    whyParked: "It is not one of the 4 tiers of the Hybrid Playbook; Tier 2 single-leg 0DTE buys cover directional momentum.",
    promotion: "A positive shadow record that beats Tier 2 on risk-adjusted return." },
  { id: "ema_9_20_trend", title: "EMA 9/20 Trend",
    whatItMeasures: "Follows the trend while the 9 EMA stays on one side of the 20 EMA.",
    watchingFor: "Separated, sloping averages and shallow pullbacks to the 9.",
    triggers: ["Shadow entry: pullback to the 9 that holds.", "Shadow exit: 9/20 cross against the trade."],
    whyParked: "It re-enters often and gets chopped up on range days, which can stack losses toward the 25% daily equity loss cap on $254.",
    promotion: "A positive shadow record over at least 30 trades, including range days, and equity of $1,000 or more." },
  { id: "vwap_reclaim", title: "VWAP Reclaim",
    whatItMeasures: "Trades the move after price loses VWAP and then takes it back.",
    watchingFor: "A reclaim on rising volume that holds VWAP on the first retest.",
    triggers: ["Shadow entry: first successful retest after the reclaim.", "Shadow stop: 5-minute close back through VWAP."],
    whyParked: "Reclaims fail often in midday chop, and one full loss at this size costs up to 25% of the account.",
    promotion: "A shadow win rate and average win that stay profitable over at least 30 trades, and equity of $1,000 or more." },
  { id: "multi_trade_scalping", title: "Multi-Trade Scalping",
    whatItMeasures: "Takes many small, fast trades for a few cents each.",
    watchingFor: "Very tight spreads and constant attention.",
    triggers: ["Shadow only: logs what repeated entries would have earned after costs."],
    whyParked: "Bid/ask costs overwhelm gains at one contract, and it cannot be managed from a phone at work.",
    promotion: "Equity of $5,000 or more, and shadow profits after costs." },
  { id: "credit_spread_15_20d_0dte", title: "15–20Δ 0DTE Credit Spread",
    whatItMeasures: "Sells a further out-of-the-money same-day spread with a higher win rate and a smaller credit.",
    watchingFor: "Very calm days with price far from the short strike.",
    triggers: ["Shadow entry: after 10:00 AM ET on a Calm/Range day at 15–20 delta.", "Shadow stop: short strike tested."],
    whyParked: "A $1-wide spread collects only about $0.15–$0.20, so it risks $80–$85. That is more than 25% of $254, and one loss erases four to five wins.",
    promotion: "Equity of $1,000 or more, where $80–$85 fits the 10% tier, plus a shadow record that covers its losses." },
  { id: "preservation_sleeve", title: "7–30 DTE Preservation Sleeve ($1k+/$5k+)",
    whatItMeasures: "Slower defined-risk trades with 7–30 DTE meant to protect a larger account.",
    watchingFor: "Steady trends and moderate volatility, sized at a small share of equity.",
    triggers: ["Shadow entry: defined-risk spread, 7–30 DTE.", "Shadow exit: half of max profit, or the planned stop."],
    whyParked: "It holds overnight, which is fine for non-0DTE swings but ties up capital, and it would lock up most of a $254 account for weeks.",
    promotion: "Starts at $1,000+ and becomes the main sleeve at $5,000+." },
] satisfies Body[]).map((x) => ({ ...x, category: "parked_strategy", badge: "Parked · Shadow Only" }));

export const GUARDRAILS: PlaybookItem[] = ([
  { id: "max_risk_per_trade", title: "Position Sizing", badge: "No Per-Trade Cap",
    whatItMeasures: "How much buying power is available. There is no per-trade cap: full buying power across multiple positions is allowed, plus hedging and cost-basis averaging.",
    watchingFor: "Available buying power (keeping a ~$50 BP reserve) and the 25% daily equity loss cap.",
    triggers: ["Size within available buying power.", "Stop for the day if realized plus unrealized drawdown reaches 25% of day-start equity."] },
  { id: "preservation_ladder", title: "Preservation Ladder", badge: "$1K → $5K",
    whatItMeasures: "Growth milestones on the way from today's equity to $1,000 and $5,000.",
    watchingFor: "Equity crossing $1,000 and then $5,000.",
    triggers: ["$1,000: first growth milestone.", "$5,000: preservation milestone.", "The 25% daily equity loss cap applies at every level."] },
  { id: "daily_loss_cap", title: "Daily Loss Cap", badge: "25% per Day",
    whatItMeasures: "Total realized plus open loss allowed in one day, set from equity at the session open.",
    watchingFor: "Today's realized plus unrealized loss against 25% of day-start equity: $63.50 on a $254 open.",
    triggers: ["Cap reached: close everything and stop for the day.", "The cap does not shrink or reset as losses grow."] },
  { id: "daily_trade_limit", title: "Daily Trade Count", badge: "No Daily Cap",
    whatItMeasures: "How many trades were placed today. There is no daily trade-count cap.",
    watchingFor: "Trades today, and today's drawdown against the 25% daily equity loss cap.",
    triggers: ["Multiple positions, hedging and cost-basis averaging are allowed.", "The 25% daily equity loss cap is the hard stop for the day."] },
  { id: "hard_flat_closeout", title: "Hard Flat Closeout", badge: "3:20 PM ET",
    whatItMeasures: "The time every 0DTE position must be closed. Non-0DTE swings may hold past close.",
    watchingFor: "The countdown to 3:20 PM ET.",
    triggers: ["3:20 PM ET: close all 0DTE positions, runners included. Non-0DTE swings may hold past close.", "On 1:00 PM early-close days the countdown moves up to 12:20 PM ET."] },
  { id: "bp_reserve", title: "Buying Power Reserve", badge: "~$50 Reserve",
    whatItMeasures: "A cash cushion of about $50 of buying power that new entries never spend.",
    watchingFor: "Buying power after a proposed entry staying at or above about $50.",
    triggers: ["Skip or downsize any entry that would leave less than about $50 of buying power."] },
  { id: "consecutive_loss_pause", title: "Consecutive Loss Pause", badge: "Pause After 2 Losses",
    whatItMeasures: "A circuit breaker on streaks: two losing trades in a row.",
    watchingFor: "The result of the last two closed trades.",
    triggers: ["After 2 consecutive losing trades, pause new entries.", "Existing positions keep their stops and exits; the 25% daily equity loss cap still applies."] },
] satisfies (Body & { badge: string })[]).map((x) => ({ ...x, category: "guardrail" }));

export const PLAYBOOK_SECTIONS: { id: PlaybookCategory; title: string; items: PlaybookItem[] }[] = [
  { id: "indicator", title: "Indicators", items: INDICATORS },
  { id: "active_strategy", title: "Active Strategies", items: ACTIVE_STRATEGIES },
  { id: "parked_strategy", title: "Parked / Shadow Strategies", items: PARKED_STRATEGIES },
  { id: "guardrail", title: "Risk Guardrails & Preservation Ladder", items: GUARDRAILS },
];
export const PLAYBOOK_GUIDE: PlaybookItem[] = PLAYBOOK_SECTIONS.flatMap((s) => s.items);
const byId = new Map(PLAYBOOK_GUIDE.map((x) => [x.id, x]));
/** Entry for an inline "?" popover; null when the id is unknown. */
export const playbookEntry = (id: string): PlaybookItem | null => byId.get(id) ?? null;

/** Asif's exact 4-Tier Hybrid Playbook target allocation (sums to 100%) and its guardrails. */
export const HYBRID_ALLOCATION = [
  { tier: 1, name: "Core", pct: 55, strategy: "1–4 DTE High-Theta Credit Spreads", rules: "Hold overnight, 50–65% profit target, force-close ~3:00–3:20 PM ET only once 0DTE." },
  { tier: 2, name: "0DTE Momentum Sprint", pct: 25, strategy: "Single-leg 0DTE momentum buys (once deposits settle)", rules: "1m/5m timeframe, max $75–$95, 30-min watch, live -30% stop-loss, tiered +50% / +100% exits." },
  { tier: 3, name: "Whole-Share ETF OCO", pct: 15, strategy: "Whole-share leveraged ETF breakouts", rules: "Regular hours, <= $95." },
  { tier: 4, name: "Selective Crypto", pct: 5, strategy: "GTC-only momentum", rules: "GTC orders only." },
] as const;
export const HYBRID_GUARDRAILS = { bpReserveUsd: 50, dailyEquityLossCapPct: 25, pauseAfterConsecutiveLosses: 2 } as const;
