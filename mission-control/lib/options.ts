import { computeHouseMoneyScaleOut, parseHouseMoneyFields, withHouseMoney } from "./houseMoney";
import { daysBetween, etClock, isCalendarDate } from "./marketCalendar";
/** Option / multi-leg option normalization shared by /api/positions and /api/portfolio open_positions. */
export type InstrumentType = "equity" | "option" | "multi_leg_option";
export const INSTRUMENT_TYPES: InstrumentType[] = ["equity", "option", "multi_leg_option"];

export type Leg = {
  option_symbol: string | null; strike: number; expiry: string; option_type: "call" | "put";
  side: "buy" | "sell"; qty: number; entry_price: number | null; mark_price: number | null;
  /** Optional implied volatility (decimal, e.g. 0.18). Null when not supplied; never required. */
  iv?: number | null;
};

type O = Record<string, unknown>;
const isObj = (v: unknown): v is O => typeof v === "object" && v !== null && !Array.isArray(v);
const num = (v: unknown): number | null => {
  // Strict: Number() would turn true, [] and "  " into numbers.
  if (typeof v !== "number" && (typeof v !== "string" || !v.trim())) return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};
const str = (v: unknown): string | null => (typeof v === "string" && v.trim() ? v.trim() : null);
export const first = (b: O, keys: string[]): unknown => {
  for (const k of keys) if (b[k] !== undefined && b[k] !== null && b[k] !== "") return b[k];
  return undefined;
};

/** YYYY-MM-DD from an ISO date / timestamp, else null. Impossible dates (02-30) are rejected, not rolled over. */
function isoDate(v: unknown): string | null {
  if (v instanceof Date) return Number.isFinite(v.getTime()) ? v.toISOString().slice(0, 10) : null;
  const s = str(v);
  if (!s) return null;
  const compact = s.match(/^(\d{4})(\d{2})(\d{2})$/);
  const d = compact ? `${compact[1]}-${compact[2]}-${compact[3]}` : /^\d{4}-\d{2}-\d{2}(?:$|[T ])/.test(s) ? s.slice(0, 10) : null;
  if (d) return isCalendarDate(d) ? d : null;
  const ms = Date.parse(s);
  return Number.isFinite(ms) ? new Date(ms).toISOString().slice(0, 10) : null;
}

const OCC = /^([A-Z.]{1,6})\s*(\d{2})(\d{2})(\d{2})([CP])(\d{8})$/;
const parseOcc = (v: unknown) => {
  const m = str(v)?.toUpperCase().match(OCC);
  return m ? { root: m[1], expiry: isoDate(`20${m[2]}-${m[3]}-${m[4]}`), option_type: m[5] === "C" ? "call" as const : "put" as const, strike: Number(m[6]) / 1000 } : null;
};
const LEG_KEYS = {
  expiry: ["expiry", "expiration", "exp", "expiration_date"], option_type: ["option_type", "type", "right", "kind"],
  side: ["side", "action"], qty: ["qty", "quantity"],
  entry_price: ["entry_price", "entry"], mark_price: ["mark_price", "mark", "current_price", "last"], iv: ["iv", "implied_volatility"],
};
const optionType = (v: unknown): "call" | "put" | null => {
  const s = str(v)?.toLowerCase();
  return s === "c" || s === "call" ? "call" : s === "p" || s === "put" ? "put" : null;
};
const legSide = (v: unknown): "buy" | "sell" | null => {
  const s = str(v)?.toLowerCase().replace(/[\s-]+/g, "_");
  return s && /^(buy|long|bto|buy_to_open)$/.test(s) ? "buy" : s && /^(sell|short|sto|sell_to_open)$/.test(s) ? "sell" : null;
};

/** A leg read back from storage: unresolved fields are null (never guessed), original keys are kept. */
export type NormalizedLeg = {
  option_symbol: string | null; strike: number | null; expiry: string | null; option_type: "call" | "put" | null;
  side: "buy" | "sell" | null; qty: number | null; entry_price: number | null; mark_price: number | null; iv: number | null;
};
/** Shared alias-aware leg reader used by the API, payoff and Greeks. Falls back to the OCC symbol for contract terms. */
export function normalizeLeg(l: unknown): NormalizedLeg & O {
  const o = isObj(l) ? l : {};
  const occ = parseOcc(o.option_symbol ?? o.symbol);
  const strike = num(o.strike) ?? occ?.strike ?? null;
  return { ...o, option_symbol: str(o.option_symbol)?.toUpperCase() ?? null, strike: strike !== null && strike > 0 ? strike : null,
    expiry: isoDate(first(o, LEG_KEYS.expiry)) ?? occ?.expiry ?? null,
    option_type: optionType(first(o, LEG_KEYS.option_type)) ?? occ?.option_type ?? null,
    side: legSide(first(o, LEG_KEYS.side)), qty: num(first(o, LEG_KEYS.qty)),
    entry_price: num(first(o, LEG_KEYS.entry_price)), mark_price: num(first(o, LEG_KEYS.mark_price)),
    iv: parseIv(first(o, LEG_KEYS.iv)) ?? null };
}

/** Strict leg validation for ingest. */
export function parseLeg(l: unknown, i: number): Leg | string {
  if (!isObj(l)) return `legs[${i}] must be an object`;
  const n = normalizeLeg(l);
  if (n.strike === null) return `legs[${i}].strike must be a positive number`;
  if (!n.expiry || (first(l, LEG_KEYS.expiry) !== undefined && !isoDate(first(l, LEG_KEYS.expiry)))) return `legs[${i}].expiry must be a date (YYYY-MM-DD)`;
  if (!n.option_type || (first(l, LEG_KEYS.option_type) !== undefined && !optionType(first(l, LEG_KEYS.option_type)))) return `legs[${i}].option_type must be call|put`;
  if (!n.side) return `legs[${i}].side must be buy|sell`;
  const qty = num(first(l, LEG_KEYS.qty) ?? 1);
  if (qty === null || qty <= 0 || !Number.isInteger(qty)) return `legs[${i}].qty must be a positive number of whole contracts`;
  for (const k of ["entry_price", "mark_price"] as const) {
    const raw = first(l, LEG_KEYS[k]);
    if (raw === undefined || raw === "") continue;
    if (n[k] === null) return `legs[${i}].${k} must be a number`;
    if (n[k] < 0) return `legs[${i}].${k} must not be negative`;
  }
  const iv = parseIv(first(l, LEG_KEYS.iv));
  if (iv === undefined) return `legs[${i}].iv must be a non-negative number`;
  return { iv, option_symbol: n.option_symbol, strike: n.strike, expiry: n.expiry, option_type: n.option_type, side: n.side, qty,
    entry_price: n.entry_price, mark_price: n.mark_price };
}

/** IV as a decimal: accepts 0.18 or 18 (percent). null when absent, undefined when invalid. */
export function parseIv(v: unknown): number | null | undefined {
  if (v === undefined || v === null || v === "") return null;
  const x = num(v);
  if (x === null || x < 0) return undefined;
  return x > 3 ? x / 100 : x;
}

const frontExpiry = (legs: { expiry?: unknown }[]) => legs.map((l) => isoDate(l.expiry)).filter((e): e is string => e !== null).sort()[0] ?? null;

/** New York calendar days from `now` to the earliest leg expiry, floored at 0. */
export function computeDte(legs: { expiry?: unknown }[], now = new Date()): number | null {
  const e = frontExpiry(legs);
  return e === null ? null : Math.max(0, daysBetween(etClock(now).date, e));
}

export type OptionFields = {
  instrument_type: InstrumentType; underlying: string | null; strategy_name: string | null; legs: Leg[];
  net_debit_credit: number | null; net_type: "debit" | "credit" | null; live_pnl: number | null; dte: number | null; iv: number | null;
};

/** Parses option/multi-leg fields from a payload. Equity payloads yield instrument_type "equity" and empty legs. */
export function parseOptionFields(b: O, now = new Date()): OptionFields | string {
  const rawLegs = b.legs ?? [];
  if (!Array.isArray(rawLegs)) return "legs must be an array";
  const legs: Leg[] = [];
  for (let i = 0; i < rawLegs.length; i++) {
    const l = parseLeg(rawLegs[i], i);
    if (typeof l === "string") return l;
    legs.push(l);
  }
  const given = str(b.instrument_type)?.toLowerCase();
  if (given && !INSTRUMENT_TYPES.includes(given as InstrumentType)) return "instrument_type must be equity|option|multi_leg_option";
  const instrument_type = (given as InstrumentType | undefined)
    ?? (legs.length > 1 ? "multi_leg_option" : legs.length === 1 ? "option" : "equity");
  if (instrument_type !== "equity" && !legs.length && !str(b.symbol) && !str(b.underlying))
    return "option positions require legs, symbol or underlying";
  const nt = str(b.net_type)?.toLowerCase() ?? null;
  if (nt && nt !== "debit" && nt !== "credit") return "net_type must be debit|credit";
  const ndcRaw = first(b, ["net_debit_credit", "net_price"]);
  const net_debit_credit = num(ndcRaw);
  if (ndcRaw !== undefined && ndcRaw !== "" && net_debit_credit === null) return "net_debit_credit must be a number";
  const pnlRaw = first(b, ["live_pnl", "unrealized_pnl"]);
  const live_pnl = num(pnlRaw);
  if (pnlRaw !== undefined && pnlRaw !== "" && live_pnl === null) return "live_pnl must be a number";
  const iv = parseIv(first(b, ["iv", "implied_volatility"]));
  if (iv === undefined) return "iv must be a non-negative number";
  let dte: number | null = null;
  if (b.dte !== undefined && b.dte !== null && b.dte !== "") {
    const d = num(b.dte);
    if (d === null || !Number.isInteger(d) || d < 0) return "dte must be a non-negative integer";
    dte = d;
  } else dte = computeDte(legs, now);
  // Underlying: explicit, else the OCC root of the first leg / symbol (e.g. SPY261231C00600000 -> SPY).
  const occ = parseOcc(legs.find((l) => l.option_symbol)?.option_symbol ?? b.symbol);
  const underlying = str(b.underlying)?.toUpperCase() ?? (instrument_type !== "equity" && occ ? occ.root : null);
  return { instrument_type, underlying, strategy_name: str(first(b, ["strategy_name", "strategy"])), legs,
    net_debit_credit, net_type: nt as OptionFields["net_type"], live_pnl, dte, iv };
}

/** Symbol to key the position by when the payload omits one. */
export function deriveSymbol(o: OptionFields): string | null {
  if (o.underlying && o.strategy_name) return `${o.underlying} ${o.strategy_name}`.toUpperCase();
  if (o.legs[0]?.option_symbol) return o.legs[0].option_symbol;
  if (o.underlying && o.legs.length) {
    const l = o.legs[0];
    return `${o.underlying} ${l.expiry} ${l.strike}${l.option_type === "call" ? "C" : "P"}`;
  }
  return o.underlying;
}

const parsedLegs = (v: unknown): unknown[] => {
  if (Array.isArray(v)) return v;
  if (typeof v === "string") { try { const p = JSON.parse(v); return Array.isArray(p) ? p : []; } catch { return []; } }
  return [];
};
const n = (v: unknown) => num(v);

const r2 = (x: number) => Math.round(x * 100) / 100;
/** Per-contract net mark: reported, else from every leg mark, else implied by entry net and live P&L. Null when none is known. */
export function netMark(p: O, legs: Pick<NormalizedLeg, "mark_price" | "side" | "qty">[]): { mark: number | null; source: "reported" | "legs" | "implied_pnl" | null } {
  const reported = num(first(p, ["current_price", "mark_price", "mark"]));
  if (reported !== null) return { mark: Math.abs(reported), source: "reported" };
  if (legs.length && legs.every((l) => l.mark_price !== null && l.side !== null)) {
    const unit = Math.min(...legs.map((l) => l.qty ?? 1));
    return { mark: r2(Math.abs(legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * (l.mark_price ?? 0) * ((l.qty ?? 1) / unit), 0))), source: "legs" };
  }
  const entry = num(p.net_debit_credit) ?? (num(p.avg_entry) || null), pnl = num(first(p, ["live_pnl", "unrealized_pnl"])), qty = num(p.qty) ?? legs[0]?.qty ?? null;
  if (entry === null || pnl === null || !qty) return { mark: null, source: null };
  const mark = Math.abs(entry) + ((isCreditPosition(p) ? -1 : 1) * pnl) / (100 * Math.abs(qty));
  return { mark: mark >= 0 ? r2(mark) : null, source: mark >= 0 ? "implied_pnl" : null };
}
export const isCreditPosition = (p: O) => p.net_type === "credit" || (p.net_type !== "debit" && p.side === "short");

/** Normalizes a DB row (NUMERIC strings, JSONB legs, legacy leg aliases) for API/UI consumption. Idempotent. */
export function normalizePositionRow(r: O, at?: unknown): O {
  const now = at instanceof Date ? at : new Date(); // `rows.map(normalizePositionRow)` passes an index here.
  const legs = parsedLegs(r.legs).map((l) => normalizeLeg(l));
  // Contract count and direction on a lone leg can only be the position's own.
  if (legs.length === 1) {
    legs[0].qty ??= n(r.qty) !== null ? Math.abs(n(r.qty) as number) : null;
    legs[0].side ??= r.side === "long" ? "buy" : r.side === "short" ? "sell" : null;
  }
  const instrument_type = str(r.instrument_type) ?? (legs.length > 1 ? "multi_leg_option" : legs.length === 1 ? "option" : "equity");
  // Expiry is authoritative; a stored dte goes stale at midnight.
  const e = frontExpiry(legs), stored = n(r.dte);
  const base: O = { ...r, instrument_type,
    legs, qty: n(r.qty), avg_entry: n(r.avg_entry), target_price: n(r.target_price), stop_price: n(r.stop_price),
    trailing_stop: n(r.trailing_stop), net_debit_credit: n(r.net_debit_credit), live_pnl: n(r.live_pnl),
    dte: e ? computeDte(legs, now) : stored, iv: parseIv(r.iv ?? r.implied_volatility) ?? null };
  if (isOpt(base)) {
    const m = netMark(base, legs);
    base.mark_price = m.mark;
    base.mark_source = m.source;
    if (e) base.expired = e < etClock(now).date;
  }
  const out = withHouseMoney(base);
  return { ...out, house_money: houseMoneyFor(out) };
}

/** Normalizes one Brokerage Manager open_positions item, preserving all original keys. */
export function normalizeOpenPosition(p: unknown, i: number, now = new Date()): O | string {
  if (!isObj(p)) return `open_positions[${i}] must be an object`;
  const o = parseOptionFields(p, now);
  if (typeof o === "string") return `open_positions[${i}]: ${o}`;
  const symbol = str(p.symbol)?.toUpperCase() ?? deriveSymbol(o);
  if (!symbol) return `open_positions[${i}].symbol required`;
  const target = n(first(p, ["target_price", "profit_target", "target", "profitTarget"]));
  const stop = n(first(p, ["stop_loss", "stop_price", "stop"]));
  const hm = parseHouseMoneyFields(p);
  if (typeof hm === "string") return `open_positions[${i}]: ${hm}`;
  const out = withHouseMoney({ ...p, symbol, ...o, qty: n(first(p, ["qty", "quantity"])),
    target_price: target, profit_target: target, stop_loss: stop, stop_price: stop,
    unrealized_pnl: o.live_pnl, ...hm });
  if (!isOpt(out)) return { ...out, house_money: houseMoneyFor(out) };
  const m = netMark(out, o.legs), e = frontExpiry(o.legs);
  return { ...out, dte: e ? computeDte(o.legs, now) : o.dte, mark_price: m.mark, mark_source: m.source, house_money: houseMoneyFor(out) };
}

export const isOptionPosition = (p: O) => p.instrument_type === "option" || p.instrument_type === "multi_leg_option"
  || (Array.isArray(p.legs) && p.legs.length > 0);

/** Contract identity: underlying + sorted legs (strike, right, side, expiry). Null when any leg is incomplete. Quantity is excluded so a trim keeps its identity. */
export function contractKey(p: O): string | null {
  const legs = parsedLegs(p.legs).map((l) => normalizeLeg(l));
  if (!legs.length || legs.some((l) => l.strike === null || !l.option_type || !l.side || !l.expiry)) return null;
  return `${underlyingOf(p)}|${legs.map((l) => `${l.side}:${l.strike}${l.option_type}:${l.expiry}`).sort().join(",")}`;
}
/** Compact contract text, e.g. "595P/590P 2027-01-15". */
export function contractLabel(p: O): string {
  const legs = parsedLegs(p.legs).map((l) => normalizeLeg(l));
  const strikes = legs.map((l) => `${l.strike}${l.option_type === "put" ? "P" : "C"}`).join("/");
  return `${strikes} ${[...new Set(legs.map((l) => l.expiry))].join("/")}`;
}
const nameKey = (p: O) => `${String(p.symbol ?? "").toUpperCase()}|${String(p.strategy_name ?? "")}|${String(p.side ?? "")}`;
const samePosition = (a: O, b: O) => {
  const ka = contractKey(a), kb = contractKey(b);
  if (ka && kb) return ka === kb;
  const [sa, na, da] = nameKey(a).split("|"), [sb, nb, db] = nameKey(b).split("|");
  return sa === sb && na === nb && (!da || !db || da === db);
};
const HOLDING_FIELDS = new Set(["qty", "quantity", "avg_entry", "avg_price", "entry_price", "mark_price", "current_price", "live_pnl", "unrealized_pnl", "market_value", "net_debit_credit", "legs", "dte", "iv"]);
const rowTimeMs = (p: O): number | null => {
  const raw = p.updated_at ?? p.synced_at ?? p.as_of;
  const t = raw ? Date.parse(String(raw)) : NaN;
  return Number.isFinite(t) ? t : null;
};
/** Merges monitor + brokerage rows. Preserves monitor-only targets/stops while preferring the fresher (or authoritative brokerage) holdings snapshot for quantity, basis, and marks. */
export function mergePositions(monitors: O[], brokerage: O[]): O[] {
  const out: O[] = [];
  const add = (p: O, source: "monitor" | "brokerage") => {
    const twin = out.find((x) => samePosition(x, p) && !(x.source === source && x.id != null && p.id != null && x.id !== p.id));
    if (!twin) { out.push({ ...p, source }); return; }
    if (twin.source === source) return;
    const twinMs = rowTimeMs(twin), nextMs = rowTimeMs(p);
    const preferBrokerageHoldings = source === "brokerage" && (twinMs === null || nextMs === null || nextMs >= twinMs);
    for (const [k, v] of Object.entries(p)) {
      if (v === null || v === undefined) continue;
      if (twin[k] === null || twin[k] === undefined || (preferBrokerageHoldings && HOLDING_FIELDS.has(k))) twin[k] = v;
    }
    if (preferBrokerageHoldings && nextMs !== null) twin.updated_at = p.updated_at ?? twin.updated_at;
  };
  for (const p of monitors) add(p, "monitor");
  for (const p of brokerage) add(p, "brokerage");
  return out;
}

/** Active option/multi-leg strategies from /api/positions rows + portfolio open_positions, de-duplicated by contract. */
export function activeOptionStrategies(positions: O[] = [], openPositions: O[] = []): O[] {
  const live = (xs: O[]) => (xs ?? []).map((p) => normalizePositionRow(p)).filter((p) => isOptionPosition(p) && (!p.status || p.status === "open"));
  return mergePositions(live(positions), live(openPositions));
}

/** Underlying for filtering: explicit field, else first token of the symbol. */
export const underlyingOf = (p: O) => String(p.underlying ?? String(p.symbol ?? "").split(/[\s\d]/)[0] ?? "").toUpperCase();

/** "BUY 1 600C 2026-12-31 @ 2.50 → 3.10" style leg label. Missing parts are omitted; an unknown right is never shown as a call. */
export function legLabel(l: Partial<Leg> | NormalizedLeg | O): string {
  const g = normalizeLeg(l);
  const px = (v: number | null) => (v === null ? "—" : v.toFixed(2));
  const cp = g.option_type === "put" ? "P" : g.option_type === "call" ? "C" : "";
  return [g.side?.toUpperCase(), g.qty, g.strike === null ? "Strike —" : `${g.strike}${cp}`, g.expiry, `@ ${px(g.entry_price)} → ${px(g.mark_price)}`]
    .filter((x) => x !== null && x !== undefined && x !== "").join(" ");
}

const isOpt = (p: O) => p.instrument_type === "option" || p.instrument_type === "multi_leg_option" || (Array.isArray(p.legs) && p.legs.length > 0);
/** Computed house-money scale-out plan for a normalized position. */
export function houseMoneyFor(p: O) {
  // A stored avg_entry of 0 means "unknown" for options, so fall through to the net premium.
  const entry = [p.avg_entry, p.avg_price, p.entry_price, p.net_debit_credit].map(num).find((v) => v !== null && v !== 0) ?? null;
  return computeHouseMoneyScaleOut({ qty: n(p.qty), avg_entry: entry, is_option: isOpt(p), is_credit: isCreditPosition(p),
    scaled_out: p.scaled_out === true, initial_cost_recovered: p.initial_cost_recovered === true });
}
