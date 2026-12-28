import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { barSession, fetchLiveQuote, fetchYahooBarsWithFallback, yahooSymbol, yahooUrl } from "../lib/marketBars";
import { snapshotFromQuote } from "../lib/tickerDetail";
import { _resetChainCache, hasNoListedOptions, loadOptionsChain } from "../lib/optionsChain";
import { _resetSparkCache, downsample, inBatches, loadSparklines, parseSparkSymbols, toSparkline } from "../lib/sparklines";
import { ageShort, baseSymbol, diffTradeEvents, freshnessLabel, hardCloseCountdown, POPULAR_SYMBOLS, searchSymbols } from "../lib/round7";
import { DEFAULT_PREFS, moveSection, normalizePrefs, prefsCss, readPrefs, resetLayout, SECTION_IDS, toggleSection, UI_PREFS_KEY, writePrefs } from "../lib/uiPrefs";
import { CHIME_NOTES, playChime } from "../lib/tradeChimes";
import { sessionsPresent } from "../components/MarketChart";
import { TICK_FLASH_MS } from "../components/LiveBits";

const sec = (iso: string) => Date.parse(iso) / 1000;
/** Fake Yahoo v8 chart payload. */
const chart = (times: string[], close: number[], meta: Record<string, unknown> = {}) => ({ chart: { result: [{ meta, timestamp: times.map(sec),
  indicators: { quote: [{ open: close, high: close.map((c) => c + 1), low: close.map((c) => c - 1), close, volume: close.map(() => 100) }] } }] } });
const json = (body: unknown, ok = true) => ({ ok, status: ok ? 200 : 502, json: async () => body }) as Response;

describe("round 7: custom tickers & yahoo mapping", () => {
  it("maps VIX, share classes and crypto", () => {
    expect(yahooSymbol("VIX")).toBe("^VIX"); expect(yahooSymbol("brk.b")).toBe("BRK-B"); expect(yahooSymbol("BTC-USD")).toBe("BTC-USD");
    for (const s of ["NVDA", "TSLA", "AMD", "PLTR", "IWM"]) expect(yahooSymbol(s)).toBe(s);
    expect(yahooUrl("BRK.B", "1d")).toContain("/chart/BRK-B?"); expect(yahooUrl("VIX", "1d")).toContain("%5EVIX");
  });
  it("live quote fallback for NVDA / BTC-USD from chart meta", async () => {
    for (const s of ["NVDA", "TSLA", "AMD", "PLTR", "IWM", "BTC-USD"]) {
      const f = (async () => json(chart(["2026-12-21T15:00:00Z", "2026-12-21T15:05:00Z"], [100, 102], { regularMarketPrice: 102, chartPreviousClose: 100, regularMarketTime: sec("2026-12-21T15:05:00Z") }))) as unknown as typeof fetch;
      const q = await fetchLiveQuote(s, f, new Date("2026-12-21T15:06:00Z"));
      expect(q).toMatchObject({ symbol: s, price: 102, prev_close: 100, day_change: 2, day_change_pct: 2, day_high: 103, day_low: 99 });
      expect(q!.session).toBe("regular");
      const snap = snapshotFromQuote(q!);
      expect(snap.price).toBe(102); expect(snap.prev_close).toBe(100);
    }
    expect(await fetchLiveQuote("ZZZZ", (async () => { throw new Error("down"); }) as unknown as typeof fetch)).toBeNull();
    expect(await fetchLiveQuote("ZZZZ", (async () => json({}, false)) as unknown as typeof fetch)).toBeNull();
  });
});

describe("round 7: extended-hours sessions & bar fallbacks", () => {
  it("tags every session", () => {
    expect(barSession("2026-12-21T12:00:00Z")).toBe("pre"); expect(barSession("2026-12-21T15:00:00Z")).toBe("regular");
    expect(barSession("2026-12-21T22:00:00Z")).toBe("post"); expect(barSession("2026-12-22T03:00:00Z")).toBe("overnight");
    expect(sessionsPresent([{ session: "pre" }, { session: "regular" }, { session: "post" }, {}])).toEqual(["pre", "regular", "post"]);
  });
  it("falls back to 5d (last session) when 1d is empty, and tags sessions", async () => {
    const urls: string[] = [];
    const f = (async (u: string) => { urls.push(u); return u.includes("range=1d") ? json(chart([], [])) :
      json(chart(["2026-12-24T14:00:00Z", "2026-12-26T13:00:00Z", "2026-12-26T15:00:00Z", "2026-12-26T22:00:00Z"], [1, 2, 3, 4])); }) as unknown as typeof fetch;
    const r = await fetchYahooBarsWithFallback("NVDA", "1d", f, "5m");
    expect(r.fallback).toBe("5d"); expect(r.bars.map((b) => b.close)).toEqual([2, 3, 4]);
    expect(r.bars.map((b) => b.session)).toEqual(["pre", "regular", "post"]);
    expect(urls[1]).toContain("range=5d");
  });
  it("tries daily when intraday is empty and throws only when all attempts fail", async () => {
    const f = (async (u: string) => (u.includes("interval=1d") ? json(chart(["2026-12-24T21:00:00Z"], [5])) : json(chart([], [])))) as unknown as typeof fetch;
    const r = await fetchYahooBarsWithFallback("BTC-USD", "1d", f, "5m");
    expect(r.fallback).toBe("1mo-daily"); expect(r.bars[0].session).toBe("regular");
    await expect(fetchYahooBarsWithFallback("X", "1d", (async () => json({}, false)) as unknown as typeof fetch)).rejects.toThrow();
  });
  it("options chain: BTC-USD and no-option tickers return a clean empty state", async () => {
    _resetChainCache();
    expect(hasNoListedOptions("BTC-USD")).toBe(true); expect(hasNoListedOptions("NVDA")).toBe(false);
    const c = await loadOptionsChain("BTC-USD", null, { fetcher: async () => { throw new Error("should not fetch"); } });
    expect(c).toMatchObject({ status: "empty", calls: [], puts: [], error: { code: "no_options" } }); expect(c.note).toMatch(/no listed options/);
    const empty = await loadOptionsChain("ZZZQ", null, { fetcher: async () => json({ optionChain: { result: [{ quote: { regularMarketPrice: 9 }, expirationDates: [], options: [] }] } }) });
    expect(empty.status).toBe("empty"); expect(empty.underlying_price).toBe(9);
    const down = await loadOptionsChain("PLTR", null, { fetcher: async () => json({}, false), spot: null });
    expect(down.status).toBe("unavailable"); expect(down.note).toBeTruthy();
  });
});

describe("round 7: sparklines batching", () => {
  it("normalizes, de-duplicates and caps symbols", () => {
    expect(parseSparkSymbols("spy, QQQ,SPY nvda,,brk.b")).toEqual(["SPY", "QQQ", "NVDA", "BRK.B"]);
    expect(parseSparkSymbols(Array.from({ length: 80 }, (_, i) => `S${i}`).join(","))).toHaveLength(60);
    expect(downsample(Array.from({ length: 200 }, (_, i) => i), 10)).toHaveLength(10);
    expect(downsample(Array.from({ length: 200 }, (_, i) => i), 10).at(-1)).toBe(199);
  });
  it("computes change vs prior close and caches for 60s with batches of 6", async () => {
    _resetSparkCache();
    const s = toSparkline([{ ts: "2026-12-23T20:55:00Z", close: 100 }, { ts: "2026-12-24T15:00:00Z", close: 101 }, { ts: "2026-12-24T15:05:00Z", close: 102 }]);
    expect(s).toMatchObject({ points: [101, 102], price: 102, changePct: 2, session: "regular", updatedAt: "2026-12-24T15:05:00.000Z" });
    let inFlight = 0, peak = 0, calls = 0;
    const loader = async (sym: string) => { calls++; inFlight++; peak = Math.max(peak, inFlight); await new Promise((r) => setTimeout(r, 2)); inFlight--;
      if (sym === "BAD") throw new Error("x"); return [{ ts: "2026-12-24T15:00:00Z", close: 1 }, { ts: "2026-12-24T15:05:00Z", close: 2 }]; };
    const syms = ["SPY", "QQQ", "NVDA", "TSLA", "AMD", "PLTR", "IWM", "BTC-USD", "BAD"];
    const out = await loadSparklines(syms, { loader, now: 1_000_000 });
    expect(Object.keys(out)).toEqual(syms); expect(peak).toBeLessThanOrEqual(6); expect(calls).toBe(9);
    expect(out.BAD.points).toEqual([]); expect(out.NVDA.points).toEqual([1, 2]);
    await loadSparklines(syms, { loader, now: 1_030_000 }); expect(calls).toBe(9);
    await loadSparklines(["SPY"], { loader, now: 1_061_000 }); expect(calls).toBe(10);
    expect(await inBatches([1, 2, 3], 2, async (x) => x * 2)).toEqual([2, 4, 6]);
  });
});

describe("round 7: 3:20 PM ET countdown & freshness", () => {
  it("counts down to the hard flat", () => {
    expect(hardCloseCountdown(new Date("2026-12-21T19:00:00Z"))).toMatchObject({ phase: "counting", seconds: 4800, text: "1:20:00", cutoff: "3:20 PM ET" });
    expect(hardCloseCountdown(new Date("2026-12-21T15:00:00Z")).text).toBe("5:20:00");
    expect(hardCloseCountdown(new Date("2026-12-21T20:25:00Z")).text).toBe("Be flat");
    expect(hardCloseCountdown(new Date("2026-12-26T15:00:00Z")).text).toBe("Weekend");
    expect(hardCloseCountdown(new Date("2026-12-21T19:00:00Z")).etTime).toBe("2:00:00 PM ET");
  });
  it("labels freshness and flashes for 300ms", () => {
    const now = Date.parse("2026-12-21T15:00:10Z");
    expect(freshnessLabel("regular", "2026-12-21T15:00:06Z", now)).toBe("● LIVE · 4s ago");
    expect(freshnessLabel("pre", now - 12000, now)).toBe("EXTENDED · 12s ago");
    expect(freshnessLabel("overnight", now - 90000, now)).toBe("OVERNIGHT · 1m ago");
    expect(freshnessLabel("closed", now, now)).toBe("CLOSED"); expect(ageShort(7200_000)).toBe("2h");
    expect(TICK_FLASH_MS).toBe(300);
  });
});

describe("round 7: ⌘K search", () => {
  it("ranks watched > history > popular and offers typed tickers/contracts", () => {
    expect(POPULAR_SYMBOLS).toContain("BTC-USD");
    const r = searchSymbols("N", { watched: ["NFLX"], history: ["NVDA"] });
    expect(r.slice(0, 2).map((x) => x.symbol)).toEqual(["NFLX", "NVDA"]); expect(r[0].kind).toBe("watch");
    expect(searchSymbols("PLTR")[0]).toMatchObject({ symbol: "PLTR", kind: "popular" });
    expect(searchSymbols("BRK.B")[0]).toMatchObject({ symbol: "BRK.B", kind: "typed" });
    expect(searchSymbols("SPY 600C")[0]).toMatchObject({ kind: "option", base: "SPY" });
    expect(baseSymbol("SPY261231C00600000")).toBe("SPY");
    expect(searchSymbols("BTC")[0].symbol).toBe("BTC-USD");
    expect(searchSymbols("", { watched: ["SPY"] }).length).toBe(12);
    expect(searchSymbols("ZZZZZ!!").length).toBe(0);
    const src = readFileSync("components/DashboardShell.tsx", "utf8");
    expect(src).toContain("CommandSearch"); expect(src).toMatch(/metaKey/);
  });
});

describe("round 7: UI prefs", () => {
  it("reorders within a space, hides, resets, persists and renders CSS", () => {
    const p = moveSection(DEFAULT_PREFS, "briefs", -1);
    expect(p.order.slice(0, 2)).toEqual(["briefs", "positions"]);
    expect(moveSection(DEFAULT_PREFS, "positions", -1)).toBe(DEFAULT_PREFS);
    expect(moveSection(DEFAULT_PREFS, "focus", 1)).toBe(DEFAULT_PREFS); // last in Trade space
    const h = toggleSection(p, "news"); expect(h.hidden).toEqual(["news"]); expect(toggleSection(h, "news").hidden).toEqual([]);
    expect(prefsCss(h)).toContain('[data-section="news"]{order:14;display:none}');
    expect(resetLayout(h)).toMatchObject({ order: SECTION_IDS, hidden: [] });
    expect(normalizePrefs({ density: "compact", order: ["fleet", "nope"], hidden: ["x"] })).toMatchObject({ density: "compact", hidden: [], chimes: false });
    expect(normalizePrefs({ order: ["fleet"] }).order[0]).toBe("fleet"); expect(normalizePrefs(null).order).toHaveLength(SECTION_IDS.length);
    const mem = new Map<string, string>(), store = { getItem: (k: string) => mem.get(k) ?? null, setItem: (k: string, v: string) => void mem.set(k, v) };
    writePrefs({ ...h, density: "compact", chimes: true }, store);
    expect(UI_PREFS_KEY).toBe("alena.uiPrefs.v1"); expect(readPrefs(store)).toMatchObject({ density: "compact", chimes: true, hidden: ["news"] });
    const css = readFileSync("app/globals.css", "utf8");
    expect(css).toContain('html[data-density="compact"] .card'); expect(css).toContain("@keyframes oled-drift");
    expect(readFileSync("app/page.tsx", "utf8").match(/data-section=/g)!.length).toBe(SECTION_IDS.length);
  });
});

describe("round 7: trade chimes", () => {
  it("diffs open / trim / close and never chimes on first load", () => {
    const a = [{ id: 1 }, { id: 2, notes: "scale out", exit_price: null }];
    expect(diffTradeEvents(null, a)).toEqual([]);
    expect(diffTradeEvents(a, a)).toEqual([]);
    const b = [{ id: 1, closed_at: "2026-12-21T16:00:00Z" }, { id: 2, notes: "trim 1/2", exit_price: 1.5, qty: 2 }, { id: 3 }];
    expect(diffTradeEvents(a, b)).toEqual([{ id: "1", kind: "close" }, { id: "2", kind: "trim" }, { id: "3", kind: "open" }]);
    expect(Object.keys(CHIME_NOTES)).toEqual(["open", "trim", "close"]);
    expect(playChime("open")).toBe(false); // no AudioContext in node: graceful no-op
  });
});
