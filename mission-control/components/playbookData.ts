/** UI adapter over lib/playbookGuide.ts, the single source of guide content. Maps entries to the short ids used by "?" popovers. */
import { PLAYBOOK_SECTIONS } from "../lib/playbookGuide";

export function indicatorId(label:string):string {
  return /vwap|orb|ema|rsi|macd|rvol|atr|vix|greeks|confluence|internals/i.exec(label)?.[0].toLowerCase()??"";
}
export const groups = ["Indicators","Active","Parked / Shadow","Guardrails"] as const;
const shortIds: Record<string,string> = {
  ema_9_20:"ema", rsi_14:"rsi",
  credit_spread_35_40d_0dte:"credit", atm_debit_spread:"debit", momentum_single_option:"momentum",
  opening_range_breakout:"breakout", ema_9_20_trend:"trend", vwap_reclaim:"reclaim", leveraged_etf_oco:"oco",
  multi_trade_scalping:"scalp", credit_spread_15_20d_0dte:"far-credit", preservation_sleeve:"sleeve",
  max_risk_per_trade:"risk", daily_loss_cap:"daily", daily_trade_limit:"slots", hard_flat_closeout:"flat",
  crypto_gtc_momentum:"crypto", bp_reserve:"reserve", consecutive_loss_pause:"pause",
};
export const topics = PLAYBOOK_SECTIONS.flatMap((s,group)=>s.items.map(x=>({
  group, id:shortIds[x.id]??x.id, title:x.title, what:x.whatItMeasures, watch:x.watchingFor,
  trigger:x.triggers.join(" "), whyParked:x.whyParked, promotion:x.promotion,
})));
export function strategyTopic(value:unknown) {
  const s=String(value).replaceAll("_"," ");
  return /15.?20/i.test(s)?"far-credit":/preserv|sleeve/i.test(s)?"sleeve":/scalp/i.test(s)?"scalp":/crypto|gtc/i.test(s)?"crypto":/oco|leverag/i.test(s)?"oco":/vwap/i.test(s)?"reclaim":/ema/i.test(s)?"trend":/orb|opening range/i.test(s)?"breakout":/credit|bull put|bear call/i.test(s)?"credit":/debit|vertical|bull call|bear put/i.test(s)?"debit":/single|momentum|house money/i.test(s)?"momentum":"risk";
}
