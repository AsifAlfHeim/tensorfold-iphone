/** Pure helpers for the Brokerage Manager Trade-Following Hub. Never fabricate numbers: unknown => null. */
type Row = Record<string, any>;
const f = (v: unknown): number | null =>
  v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v);
const r2 = (x: number) => Math.round(x * 100) / 100;

export const CLOSEOUT_ET = { h: 15, m: 15 };
export const LADDER_START = 254;

/** Wall-clock parts in America/New_York. */
export function etParts(now: Date) {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York", weekday: "short", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  }).formatToParts(now).map((x) => [x.type, x.value]));
  return { weekday: p.weekday as string, h: Number(p.hour), m: Number(p.minute), s: Number(p.second) };
}

/** Countdown to the 3:15 PM ET flat-closeout rule. */
export function closeoutCountdown(now: Date): { state: "weekend" | "counting" | "flatten" | "after"; seconds: number | null; label: string } {
  const { weekday, h, m, s } = etParts(now);
  if (weekday === "Sat" || weekday === "Sun") return { state: "weekend", seconds: null, label: "Market closed (weekend)" };
  const secs = h * 3600 + m * 60 + s, cut = CLOSEOUT_ET.h * 3600 + CLOSEOUT_ET.m * 60;
  if (secs >= 16 * 3600 + 15 * 60) return { state: "after", seconds: null, label: "Session over" };
  if (secs >= cut) return { state: "flatten", seconds: 0, label: "3:15 PM ET passed: be flat" };
  const left = cut - secs, hh = Math.floor(left / 3600), mm = Math.floor((left % 3600) / 60), ss = left % 60;
  return { state: "counting", seconds: left, label: `${hh}h ${String(mm).padStart(2, "0")}m ${String(ss).padStart(2, "0")}s to 3:15 PM ET flat` };
}

export type PositionRisk = {
  price: number | null; pnl_usd: number | null; pnl_pct: number | null;
  progress_pct: number | null; house_money: "armed" | "ready" | "n/a";
};

/** Live risk for one position given the latest price (null when price unknown). */
export function positionRisk(p: Row, price: number | null): PositionRisk {
  const entry = f(p.avg_entry), qty = f(p.qty), sign = String(p.side ?? "long") === "short" ? -1 : 1;
  const stop = f(p.trailing_stop) ?? f(p.stop_price), target = f(p.target_price), scale = f(p.scale_out_price);
  const pnl_usd = price !== null && entry !== null && qty !== null ? r2(sign * (price - entry) * qty) : null;
  const pnl_pct = price !== null && entry ? r2((sign * (price - entry) / entry) * 100) : null;
  const progress_pct = price !== null && stop !== null && target !== null && target !== stop
    ? r2(Math.min(100, Math.max(0, ((price - stop) / (target - stop)) * 100))) : null;
  let house_money: PositionRisk["house_money"] = "n/a";
  if ((qty ?? 0) >= 2) {
    const hit = (scale !== null && price !== null && sign * (price - scale) >= 0) || (pnl_pct !== null && pnl_pct >= 100);
    house_money = hit ? "ready" : "armed";
  }
  return { price, pnl_usd, pnl_pct, progress_pct, house_money };
}

export type TradeEvent = {
  key: string; kind: "entry" | "scale_out" | "exit"; at: string | null; symbol: string; strategy: string | null;
  day_type: string | null; side: string | null; qty: number | null; price: number | null; pnl: number | null;
  outcome: string | null; notes: string | null;
};

/** Chronological (newest first) entries / scale-outs / exits from portfolio_trades rows. */
export function buildTradeEvents(trades: Row[]): TradeEvent[] {
  const ev: TradeEvent[] = [];
  for (const t of trades) {
    const base = { symbol: String(t.symbol), strategy: t.strategy ?? null, day_type: t.day_type ?? null, side: t.side ?? null,
      qty: f(t.qty), outcome: t.outcome ?? (t.closed_at ? null : "open"), notes: t.notes ?? null };
    const scale = /scale|trim|house/i.test(String(t.notes ?? ""));
    if (t.opened_at || !t.closed_at)
      ev.push({ ...base, key: `${t.id}:in`, kind: "entry", at: t.opened_at ? new Date(t.opened_at).toISOString() : null, price: f(t.entry_price), pnl: null });
    if (t.closed_at)
      ev.push({ ...base, key: `${t.id}:out`, kind: scale && t.outcome === "open" ? "scale_out" : "exit",
        at: new Date(t.closed_at).toISOString(), price: f(t.exit_price), pnl: f(t.pnl) });
    else if (scale && f(t.exit_price) !== null)
      ev.push({ ...base, key: `${t.id}:scale`, kind: "scale_out", at: t.updated_at ? new Date(t.updated_at).toISOString() : null, price: f(t.exit_price), pnl: f(t.pnl) });
  }
  return ev.sort((a, b) => (b.at ?? "").localeCompare(a.at ?? ""));
}

export type FeedFilter = "all" | "wins" | "losses" | "open";
export function filterEvents(ev: TradeEvent[], filter: FeedFilter, strategy: string | null = null) {
  return ev.filter((e) => {
    if (strategy && e.strategy !== strategy) return false;
    if (filter === "wins") return e.outcome === "win";
    if (filter === "losses") return e.outcome === "loss";
    if (filter === "open") return e.outcome === "open";
    return true;
  });
}

/** Per-strategy closed-trade win rate and net P&L. */
export function strategyStats(trades: Row[]) {
  const by = new Map<string, { strategy: string; trades: number; wins: number; net_pnl: number }>();
  for (const t of trades) {
    const pnl = f(t.pnl);
    if (!t.closed_at || pnl === null) continue;
    const k = t.strategy ?? "Unlabeled";
    const s = by.get(k) ?? { strategy: k, trades: 0, wins: 0, net_pnl: 0 };
    s.trades++; s.wins += pnl > 0 ? 1 : 0; s.net_pnl = r2(s.net_pnl + pnl);
    by.set(k, s);
  }
  return [...by.values()].map((s) => ({ ...s, win_rate_pct: s.trades ? r2((s.wins / s.trades) * 100) : null }))
    .sort((a, b) => b.net_pnl - a.net_pnl);
}
