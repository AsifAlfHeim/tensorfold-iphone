/** Round 5: win/loss analytics by ET time-of-day and day type. Real closed trades only. */
export type AnalyticsBucket = { key: string; label: string; trade_count: number; wins: number; losses: number; win_rate: number | null; net_pnl: number; avg_pnl: number | null };
export type AnalyticsBreakdown = { by_time_of_day: AnalyticsBucket[]; by_day_type: AnalyticsBucket[]; total_closed_trades: number };
type O = Record<string, any>;

export const TIME_BUCKETS = [
  { key: "open_drive", label: "9:30–11:00 ET" }, { key: "midday", label: "11:00–13:00 ET" },
  { key: "power_hour", label: "13:00–15:20 ET" }, { key: "other", label: "Other / Extended" },
] as const;
export const DAY_TYPE_BUCKETS = [
  { key: "calm_range", label: "Calm/Range" }, { key: "trend_catalyst", label: "Trend/Catalyst" }, { key: "unclassified", label: "Unclassified" },
] as const;

const r2 = (x: number) => Math.round(x * 100) / 100;
const n = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const toDate = (v: unknown) => { if (!v) return null; const d = v instanceof Date ? v : new Date(String(v)); return Number.isFinite(d.getTime()) ? d : null; };

function etParts(d: Date) {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit", weekday: "short", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
    .formatToParts(d).map((x) => [x.type, x.value]));
  return { date: `${p.year}-${p.month}-${p.day}`, wd: p.weekday as string, mins: Number(p.hour) * 60 + Number(p.minute) };
}

export function timeBucket(v: unknown): string {
  const d = toDate(v);
  if (!d) return "other";
  const { wd, mins } = etParts(d);
  if (wd === "Sat" || wd === "Sun") return "other";
  if (mins >= 570 && mins < 660) return "open_drive";
  if (mins >= 660 && mins < 780) return "midday";
  if (mins >= 780 && mins < 920) return "power_hour";
  return "other";
}

export function dayTypeBucket(v: unknown): string {
  const s = String(v ?? "").toLowerCase();
  if (!s.trim()) return "unclassified";
  if (/trend|catalyst|breakout|momentum|news/.test(s)) return "trend_catalyst";
  if (/calm|range|chop|mean|rotation/.test(s)) return "calm_range";
  return "unclassified";
}

export function isClosed(t: O): boolean {
  const o = String(t?.outcome ?? "").toLowerCase();
  if (o === "open") return false;
  return o === "win" || o === "loss" || o === "breakeven" || !!t?.closed_at;
}

const etDate = (v: unknown) => { const d = toDate(v); return d ? etParts(d).date : null; };
const briefDate = (b: O) => { const v = b?.brief_date; if (typeof v === "string" && /^\d{4}-\d{2}-\d{2}/.test(v)) return v.slice(0, 10); return v instanceof Date ? v.toISOString().slice(0, 10) : null; };

/** Pure aggregation. Day type falls back to a linked decision, then that ET day's brief regime/day_type. */
export function aggregateAnalyticsBreakdown(trades: O[], briefs: O[] = [], decisions: O[] = []): AnalyticsBreakdown {
  const briefByDate = new Map<string, string>();
  for (const b of briefs ?? []) {
    const d = briefDate(b), dt = b?.day_type ?? b?.metrics?.day_type ?? b?.regime;
    if (d && dt && (!briefByDate.has(d) || b?.type === "pre_market")) briefByDate.set(d, String(dt));
  }
  const decByTrade = new Map<string, string>();
  for (const d of decisions ?? []) if (d?.trade_id && d?.day_type && !decByTrade.has(String(d.trade_id))) decByTrade.set(String(d.trade_id), String(d.day_type));

  const mk = (defs: readonly { key: string; label: string }[]) => new Map(defs.map((d) => [d.key, { ...d, trade_count: 0, wins: 0, losses: 0, win_rate: null as number | null, net_pnl: 0, avg_pnl: null as number | null }]));
  const tod = mk(TIME_BUCKETS), dtb = mk(DAY_TYPE_BUCKETS);
  let total = 0;
  for (const t of trades ?? []) {
    if (!t || !isClosed(t)) continue;
    total++;
    const when = t.opened_at ?? t.closed_at;
    const dayType = t.day_type ?? decByTrade.get(String(t.id)) ?? (etDate(when) ? briefByDate.get(etDate(when) as string) : undefined);
    const pnl = n(t.pnl) ?? 0, o = String(t.outcome ?? "").toLowerCase();
    const win = o === "win" || (o !== "loss" && o !== "breakeven" && pnl > 0);
    const loss = o === "loss" || (o !== "win" && o !== "breakeven" && pnl < 0);
    for (const b of [tod.get(timeBucket(when))!, dtb.get(dayTypeBucket(dayType))!]) {
      b.trade_count++; b.net_pnl += pnl; if (win) b.wins++; if (loss) b.losses++;
    }
  }
  const fin = (m: Map<string, AnalyticsBucket>) => [...m.values()].map((b) => ({ ...b, net_pnl: r2(b.net_pnl),
    win_rate: b.wins + b.losses > 0 ? r2((b.wins / (b.wins + b.losses)) * 100) : null, avg_pnl: b.trade_count ? r2(b.net_pnl / b.trade_count) : null }));
  return { by_time_of_day: fin(tod), by_day_type: fin(dtb), total_closed_trades: total };
}
