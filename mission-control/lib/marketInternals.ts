import { sql } from "./db";
import { etClock } from "./marketCalendar";
import { ensureMarketInternalsSchema } from "./migrate";

export type InternalItem = { symbol: string; label: string; group: "macro" | "sector"; price: number | null; change: number | null; change_pct: number | null; updated_at: string | null };
export type Regime = "Risk-On" | "Mixed" | "Risk-Off";
export const INTERNALS: { symbol: string; label: string; group: "macro" | "sector" }[] = [
  { symbol: "^VIX", label: "VIX", group: "macro" }, { symbol: "^TNX", label: "10Y", group: "macro" },
  { symbol: "DX-Y.NYB", label: "DXY", group: "macro" }, { symbol: "XLK", label: "XLK", group: "sector" },
  { symbol: "SMH", label: "SMH", group: "sector" }, { symbol: "XLF", label: "XLF", group: "sector" }, { symbol: "XLE", label: "XLE", group: "sector" },
];
const SECTORS = ["XLK", "SMH", "XLF", "XLE"];
export const STALE_MS = 60_000;
const n = (v: unknown) => (v === null || v === undefined || v === "" ? null : Number.isFinite(Number(v)) ? Number(v) : null);
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };

export function computeRegime(items: InternalItem[]): Regime {
  const vix = items.find((i) => i.symbol === "^VIX")?.price ?? null;
  const sec = items.filter((i) => SECTORS.includes(i.symbol) && i.change_pct !== null);
  const green = sec.filter((i) => (i.change_pct as number) > 0).length, red = sec.filter((i) => (i.change_pct as number) < 0).length;
  if ((vix !== null && vix >= 22) || red >= 3) return "Risk-Off";
  if (vix !== null && vix <= 18 && green >= 3) return "Risk-On";
  return "Mixed";
}

/** Always returns the 7 contract symbols in order; missing values are null. */
export function orderItems(rows: Record<string, unknown>[]): InternalItem[] {
  const by = new Map(rows.map((r) => [String(r.symbol).toUpperCase(), r]));
  return INTERNALS.map((d) => {
    const r = by.get(d.symbol);
    return { ...d, price: n(r?.price), change: n(r?.change), change_pct: n(r?.change_pct), updated_at: iso(r?.updated_at) };
  });
}

export function parseIngestItems(v: unknown): InternalItem[] | string {
  if (!Array.isArray(v) || !v.length) return "items must be a non-empty array";
  const out: InternalItem[] = [];
  for (const [i, x] of v.entries()) {
    if (!x || typeof x !== "object") return `items[${i}] must be an object`;
    const o = x as Record<string, unknown>;
    const sym = typeof o.symbol === "string" ? o.symbol.trim().toUpperCase() : "";
    const def = INTERNALS.find((d) => d.symbol === sym);
    if (!def) return `items[${i}].symbol must be one of ${INTERNALS.map((d) => d.symbol).join(", ")}`;
    const price = n(o.price);
    if (o.price != null && price === null) return `items[${i}].price must be a number`;
    out.push({ ...def, price, change: n(o.change), change_pct: n(o.change_pct), updated_at: iso(o.updated_at) });
  }
  return out;
}

export function parseYahooChart(j: any, symbol: string): InternalItem | null {
  const res = j?.chart?.result?.[0], meta = res?.meta;
  const def = INTERNALS.find((d) => d.symbol === symbol);
  const price = n(meta?.regularMarketPrice);
  if (!def || price === null) return null;
  const at = n(meta?.regularMarketTime);
  const quotedAt = at !== null ? new Date(at * 1000) : null;
  // With range=5d, chartPreviousClose is the close before the whole window. Use the last daily close before the quote's own session.
  const stamps: unknown[] = res?.timestamp ?? [], closes: unknown[] = res?.indicators?.quote?.[0]?.close ?? [];
  const today = quotedAt ? etClock(quotedAt).date : null;
  const prior = stamps.map((t, i) => ({ d: etClock(new Date(Number(t) * 1000)).date, c: n(closes[i]) })).filter((x) => x.c !== null && today !== null && x.d < today).at(-1)?.c ?? null;
  const prev = prior ?? n(meta?.previousClose ?? (stamps.length ? null : meta?.chartPreviousClose));
  const change = prev ? Math.round((price - prev) * 10000) / 10000 : null;
  return { ...def, price, change, change_pct: prev ? Math.round(((price - prev) / prev) * 10000) / 100 : null, updated_at: (quotedAt ?? new Date()).toISOString() };
}

async function fetchYahoo(symbol: string): Promise<InternalItem | null> {
  try {
    const r = await fetch(`https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(symbol)}?range=5d&interval=1d`,
      { headers: { "user-agent": "Mozilla/5.0" }, signal: AbortSignal.timeout(4000) });
    return r.ok ? parseYahooChart(await r.json(), symbol) : null;
  } catch { return null; }
}

export async function upsertInternals(items: InternalItem[]) {
  const db = sql();
  for (const i of items)
    await db`INSERT INTO market_internals (symbol, label, grp, price, change, change_pct, updated_at)
      VALUES (${i.symbol}, ${i.label}, ${i.group}, ${i.price}, ${i.change}, ${i.change_pct}, COALESCE(${i.updated_at}::timestamptz, now()))
      ON CONFLICT (symbol) DO UPDATE SET label = EXCLUDED.label, grp = EXCLUDED.grp,
        price = COALESCE(EXCLUDED.price, market_internals.price), change = COALESCE(EXCLUDED.change, market_internals.change),
        change_pct = COALESCE(EXCLUDED.change_pct, market_internals.change_pct), updated_at = EXCLUDED.updated_at`;
}

const respond = (items: InternalItem[], source: "live" | "cache" | "watcher") => {
  const ts = items.map((i) => i.updated_at).filter(Boolean).sort() as string[];
  return { updated_at: ts.at(-1) ?? null, regime: computeRegime(items), source, items };
};

/** Quote times stop at the close, so freshness off-hours is judged by when we last asked, not by the quote stamp. */
let lastFetch = -Infinity;
export const _resetInternals = () => { lastFetch = -Infinity; };

export async function loadInternals(now = Date.now()) {
  await ensureMarketInternalsSchema();
  const rows = ((await sql()`SELECT * FROM market_internals`.catch(() => [])) ?? []) as Record<string, unknown>[];
  const cached = orderItems(rows);
  const fresh = cached.every((i) => i.price !== null && i.updated_at && now - Date.parse(i.updated_at) <= STALE_MS);
  if (rows.length && (fresh || (now - lastFetch < STALE_MS && cached.every((i) => i.price !== null)))) return respond(cached, "cache");
  const live = (await Promise.all(INTERNALS.map((d) => fetchYahoo(d.symbol)))).filter((x): x is InternalItem => !!x);
  if (!live.length) return respond(cached, "cache");
  lastFetch = now;
  await upsertInternals(live).catch(() => null);
  const merged = orderItems([...rows, ...live.map((l) => ({ ...l }))].reduce((acc: Record<string, unknown>[], r) => [...acc.filter((a) => a.symbol !== r.symbol), r], []));
  return respond(merged, "live");
}

export function watcherResponse(items: InternalItem[]) { return respond(orderItems(items as unknown as Record<string, unknown>[]), "watcher"); }
