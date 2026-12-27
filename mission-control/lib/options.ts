import { computeHouseMoneyScaleOut, parseHouseMoneyFields, withHouseMoney } from "./houseMoney";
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
  if (v === null || v === undefined || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};
const str = (v: unknown): string | null => (typeof v === "string" && v.trim() ? v.trim() : null);
export const first = (b: O, keys: string[]): unknown => {
  for (const k of keys) if (b[k] !== undefined && b[k] !== null) return b[k];
  return undefined;
};

/** YYYY-MM-DD from an ISO date / timestamp, else null. */
function isoDate(v: unknown): string | null {
  const s = str(v);
  if (!s) return null;
  if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return Number.isFinite(Date.parse(`${s}T00:00:00Z`)) ? s : null;
  const ms = Date.parse(s);
  return Number.isFinite(ms) ? new Date(ms).toISOString().slice(0, 10) : null;
}

export function parseLeg(l: unknown, i: number): Leg | string {
  if (!isObj(l)) return `legs[${i}] must be an object`;
  const strike = num(l.strike);
  if (strike === null || strike <= 0) return `legs[${i}].strike must be a positive number`;
  const expiry = isoDate(first(l, ["expiry", "expiration", "exp"]));
  if (!expiry) return `legs[${i}].expiry must be a date (YYYY-MM-DD)`;
  const ot = str(first(l, ["option_type", "type", "right"]))?.toLowerCase();
  const option_type = ot === "c" || ot === "call" ? "call" : ot === "p" || ot === "put" ? "put" : null;
  if (!option_type) return `legs[${i}].option_type must be call|put`;
  const sd = str(l.side)?.toLowerCase();
  const side = sd === "buy" || sd === "long" ? "buy" : sd === "sell" || sd === "short" ? "sell" : null;
  if (!side) return `legs[${i}].side must be buy|sell`;
  const qty = num(first(l, ["qty", "quantity"]) ?? 1);
  if (qty === null || qty <= 0) return `legs[${i}].qty must be a positive number`;
  for (const k of ["entry_price", "mark_price"])
    if (l[k] !== undefined && l[k] !== null && l[k] !== "" && num(l[k]) === null) return `legs[${i}].${k} must be a number`;
  const iv = parseIv(first(l, ["iv", "implied_volatility"]));
  if (iv === undefined) return `legs[${i}].iv must be a non-negative number`;
  return { iv, option_symbol: str(l.option_symbol)?.toUpperCase() ?? null, strike, expiry, option_type, side, qty,
    entry_price: num(l.entry_price), mark_price: num(l.mark_price) };
}

/** IV as a decimal: accepts 0.18 or 18 (percent). null when absent, undefined when invalid. */
export function parseIv(v: unknown): number | null | undefined {
  if (v === undefined || v === null || v === "") return null;
  const x = num(v);
  if (x === null || x < 0) return undefined;
  return x > 3 ? x / 100 : x;
}

/** Whole days from `now` (UTC date) to the earliest leg expiry, floored at 0. */
export function computeDte(legs: Pick<Leg, "expiry">[], now = new Date()): number | null {
  if (!legs.length) return null;
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const min = Math.min(...legs.map((l) => Date.parse(`${l.expiry}T00:00:00Z`)));
  return Math.max(0, Math.round((min - today) / 86400000));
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
  const occ = (legs.find((l) => l.option_symbol)?.option_symbol ?? str(b.symbol)?.toUpperCase())?.match(/^([A-Z.]{1,6})\d{6}[CP]\d{8}$/);
  const underlying = str(b.underlying)?.toUpperCase() ?? (instrument_type !== "equity" && occ ? occ[1] : null);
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

/** Normalizes a DB row (NUMERIC strings, JSONB legs) for API/UI consumption. */
export function normalizePositionRow(r: O): O {
  const legs = parsedLegs(r.legs).map((l) => (isObj(l) ? { ...l, strike: n(l.strike), qty: n(l.qty), entry_price: n(l.entry_price), mark_price: n(l.mark_price), iv: n(l.iv ?? l.implied_volatility) } : l));
  const out = withHouseMoney({ ...r, instrument_type: str(r.instrument_type) ?? (legs.length > 1 ? "multi_leg_option" : legs.length === 1 ? "option" : "equity"),
    legs, qty: n(r.qty), avg_entry: n(r.avg_entry), target_price: n(r.target_price), stop_price: n(r.stop_price),
    trailing_stop: n(r.trailing_stop), net_debit_credit: n(r.net_debit_credit), live_pnl: n(r.live_pnl),
    dte: r.dte === null || r.dte === undefined ? null : n(r.dte), iv: n(r.iv ?? r.implied_volatility) });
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
  return { ...out, house_money: houseMoneyFor(out) };
}

export const isOptionPosition = (p: O) => p.instrument_type === "option" || p.instrument_type === "multi_leg_option"
  || (Array.isArray(p.legs) && p.legs.length > 0);

/** Active option/multi-leg strategies from /api/positions rows + portfolio open_positions, de-duplicated. */
export function activeOptionStrategies(positions: O[] = [], openPositions: O[] = []): O[] {
  const out: O[] = [];
  const seen = new Set<string>();
  for (const [src, list] of [["monitor", positions], ["brokerage", openPositions]] as const) {
    for (const raw of list ?? []) {
      const p = src === "monitor" ? normalizePositionRow(raw) : raw;
      if (!isOptionPosition(p) || (p.status && p.status !== "open")) continue;
      const key = `${String(p.symbol ?? "").toUpperCase()}|${String(p.strategy_name ?? "")}`;
      if (seen.has(key)) continue;
      seen.add(key);
      out.push({ ...p, source: src });
    }
  }
  return out;
}

/** Underlying for filtering: explicit field, else first token of the symbol. */
export const underlyingOf = (p: O) => String(p.underlying ?? String(p.symbol ?? "").split(/[\s\d]/)[0] ?? "").toUpperCase();

/** "BUY 1 600C 2026-12-31 @ 2.50 → 3.10" style leg label. */
export function legLabel(l: Partial<Leg>): string {
  const px = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—" : Number(v).toFixed(2));
  const cp = l.option_type === "put" ? "P" : "C";
  return `${String(l.side ?? "").toUpperCase()} ${l.qty ?? 1} ${l.strike}${cp} ${l.expiry} @ ${px(l.entry_price)} → ${px(l.mark_price)}`;
}

const isOpt = (p: O) => p.instrument_type === "option" || p.instrument_type === "multi_leg_option" || (Array.isArray(p.legs) && p.legs.length > 0);
/** Computed house-money scale-out plan for a normalized position. */
export function houseMoneyFor(p: O) {
  const entry = n(p.avg_entry ?? p.avg_price ?? p.entry_price ?? p.net_debit_credit);
  return computeHouseMoneyScaleOut({ qty: n(p.qty), avg_entry: entry, is_option: isOpt(p),
    scaled_out: p.scaled_out === true, initial_cost_recovered: p.initial_cost_recovered === true });
}
