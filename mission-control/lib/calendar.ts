import { sql } from "./db";
import { todayEt } from "./http";

export type CalendarEvent = {
  id: string; date: string; time_et: string | null; title: string; category: "macro" | "earnings";
  impact: "high" | "medium"; symbol: string | null; days_until: number; high_volatility_expected: boolean; description: string | null;
};
type Macro = { kind: "FOMC" | "CPI" | "PPI" | "NFP" | "GDP" | "PCE"; date: string; time: string; title: string; desc: string };

export const MEGA_CAPS = ["NVDA", "AAPL", "MSFT", "AMZN", "META", "GOOGL", "TSLA"];
const HIGH_VOL_MACRO = new Set(["FOMC", "CPI", "NFP", "PCE"]);
const m = (kind: Macro["kind"], dates: string[], time: string, title: string, desc: string): Macro[] =>
  dates.map((date) => ({ kind, date, time, title, desc }));

/** US macro calendar Dec 27 2026 – Jun 2027 (BLS / BEA / Fed schedules). */
export const MACRO_EVENTS: Macro[] = [
  ...m("FOMC", ["2027-01-27", "2027-03-17", "2027-04-28", "2027-06-16"], "14:00", "FOMC Rate Decision", "Federal Reserve policy statement; press conference 14:30 ET."),
  ...m("CPI", ["2027-01-13", "2027-02-10", "2027-03-10", "2027-04-13", "2027-05-12", "2027-06-10"], "08:30", "CPI (Consumer Price Index)", "BLS consumer inflation release."),
  ...m("PPI", ["2027-01-14", "2027-02-11", "2027-03-11", "2027-04-14", "2027-05-13", "2027-06-11"], "08:30", "PPI (Producer Price Index)", "BLS producer inflation release."),
  ...m("NFP", ["2027-01-08", "2027-02-05", "2027-03-05", "2027-04-02", "2027-05-07", "2027-06-04"], "08:30", "Nonfarm Payrolls (Jobs Report)", "BLS employment situation."),
  ...m("GDP", ["2027-01-28", "2027-04-29"], "08:30", "GDP (Advance/Prelim)", "BEA gross domestic product estimate."),
  ...m("PCE", ["2027-01-29", "2027-02-26", "2027-03-26", "2027-04-30", "2027-05-28", "2027-06-25"], "08:30", "PCE Price Index", "BEA personal income & outlays (Fed's preferred inflation gauge)."),
];

export function daysBetween(from: string, to: string) {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000);
}

export function macroEvents(today: string, daysAhead: number): CalendarEvent[] {
  return MACRO_EVENTS.map((e) => ({ e, d: daysBetween(today, e.date) })).filter(({ d }) => d >= 0 && d <= daysAhead)
    .map(({ e, d }) => ({
      id: `macro:${e.kind.toLowerCase()}:${e.date}`, date: e.date, time_et: e.time, title: e.title, category: "macro" as const,
      impact: HIGH_VOL_MACRO.has(e.kind) || e.kind === "GDP" ? "high" as const : "medium" as const, symbol: null, days_until: d,
      high_volatility_expected: HIGH_VOL_MACRO.has(e.kind), description: e.desc,
    }));
}

type Earn = { symbol: string; date: string; time_et: string | null; description: string | null };
const cache = new Map<string, { at: number; value: Earn | null; failed?: boolean }>();
const TTL = 6 * 3600 * 1000, FAIL_TTL = 15 * 60 * 1000;
export const _resetEarningsCache = () => cache.clear();

async function fetchJson(url: string, headers: Record<string, string> = {}) {
  const r = await fetch(url, { headers: { "user-agent": "Mozilla/5.0", ...headers }, signal: AbortSignal.timeout(4000) });
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return r.json() as Promise<any>;
}

async function fetchEarnings(symbol: string, today: string): Promise<Earn | null> {
  const key = process.env.FINNHUB_API_KEY;
  if (key) {
    const to = new Date(Date.parse(`${today}T00:00:00Z`) + 180 * 86400000).toISOString().slice(0, 10);
    const j = await fetchJson(`https://finnhub.io/api/v1/calendar/earnings?symbol=${encodeURIComponent(symbol)}&from=${today}&to=${to}`, { "x-finnhub-token": key });
    const rows = (j?.earningsCalendar ?? []).filter((r: any) => typeof r.date === "string" && r.date >= today).sort((a: any, b: any) => a.date.localeCompare(b.date));
    const r = rows[0];
    if (r) return { symbol, date: r.date, time_et: r.hour === "bmo" ? "Before Open" : r.hour === "amc" ? "After Close" : null,
      description: r.epsEstimate != null ? `EPS est. ${r.epsEstimate}` : null };
    return null;
  }
  const j = await fetchJson(`https://query2.finance.yahoo.com/v10/finance/quoteSummary/${encodeURIComponent(symbol)}?modules=calendarEvents`);
  const ce = j?.quoteSummary?.result?.[0]?.calendarEvents?.earnings;
  const dates: string[] = (ce?.earningsDate ?? []).map((d: any) => (typeof d?.raw === "number" ? todayEt(new Date(d.raw * 1000)) : null)).filter(Boolean);
  const date = dates.filter((d) => d >= today).sort()[0];
  if (!date) return null;
  const eps = ce?.earningsAverage?.raw;
  return { symbol, date, time_et: null, description: typeof eps === "number" ? `EPS est. ${eps}` : null };
}

/** Cached (6h) per-symbol earnings lookup; never throws (falls back to stale cache or null). */
export async function earningsFor(symbol: string, today: string, now = Date.now()): Promise<Earn | null> {
  const hit = cache.get(symbol);
  if (hit && now - hit.at < (hit.failed ? FAIL_TTL : TTL)) return hit.value;
  try {
    const value = await fetchEarnings(symbol, today);
    cache.set(symbol, { at: now, value });
    return value;
  } catch {
    // Back off 15 min on rate limits/errors; keep serving the last good value.
    cache.set(symbol, { at: now, value: hit?.value ?? null, failed: true });
    return hit?.value ?? null;
  }
}

async function customSymbols(): Promise<string[]> {
  try {
    const rows = (await sql()`SELECT symbol FROM watchlist_symbols ORDER BY symbol`) as { symbol: string }[];
    return (rows ?? []).map((r) => String(r.symbol).toUpperCase()).filter((s) => /^[A-Z.]{1,6}$/.test(s) && !["SPY", "QQQ", "VIX"].includes(s));
  } catch { return []; }
}

export async function earningsEvents(today: string, daysAhead: number): Promise<CalendarEvent[]> {
  const symbols = [...new Set([...MEGA_CAPS, ...(await customSymbols())])].slice(0, 40);
  const res = await Promise.all(symbols.map((s) => earningsFor(s, today)));
  return res.filter((e): e is Earn => !!e).map((e) => ({ e, d: daysBetween(today, e.date) })).filter(({ d }) => d >= 0 && d <= daysAhead)
    .map(({ e, d }) => {
      const mega = MEGA_CAPS.includes(e.symbol);
      return { id: `earnings:${e.symbol}:${e.date}`, date: e.date, time_et: e.time_et, title: `${e.symbol} Earnings`, category: "earnings" as const,
        impact: mega ? "high" as const : "medium" as const, symbol: e.symbol, days_until: d, high_volatility_expected: mega, description: e.description };
    });
}

export async function loadCalendar(opts: { days?: number; type?: string; now?: Date } = {}) {
  const now = opts.now ?? new Date();
  const days = Math.min(180, Math.max(1, Math.round(Number.isFinite(opts.days) ? (opts.days as number) : 30)));
  const type = opts.type === "macro" || opts.type === "earnings" ? opts.type : "all";
  const today = todayEt(now);
  const events = [
    ...(type !== "earnings" ? macroEvents(today, days) : []),
    ...(type !== "macro" ? await earningsEvents(today, days).catch(() => []) : []),
  ].sort((a, b) => a.date.localeCompare(b.date) || (a.time_et ?? "").localeCompare(b.time_et ?? "") || a.title.localeCompare(b.title));
  return { generated_at: now.toISOString(), days_ahead: days, events };
}
