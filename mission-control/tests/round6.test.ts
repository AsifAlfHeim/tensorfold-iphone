import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?"); calls.push({ text, values }); return Promise.resolve(respond(text, values));
  },
}));
vi.mock("@/lib/apns", () => ({ sendApnsAlert: async () => null }));

import { barSession, currentSession, extendedHoursSummary, withIndicators, yahooUrl, type Bar } from "@/lib/marketBars";
import { TICKER_HISTORY_DDL } from "@/lib/migrate";
import { assetFilterClasses, inferAssetClass, listTickerHistory, recordTickerHistory } from "@/lib/tickerHistory";
import * as history from "@/app/api/history/route";

const BEARER = { authorization: "Bearer ingest-key", "content-type": "application/json" };
beforeEach(() => { calls.length = 0; respond = () => []; process.env.INGEST_API_KEY = "ingest-key"; });
// 2026-12-28 is a Monday; EST = UTC-5.
const et = (hhmm: string, day = "2026-12-28") => new Date(`${day}T${hhmm}:00-05:00`).toISOString();
const bar = (ts: string, close: number): Omit<Bar, "vwap" | "ema9" | "ema20" | "rsi14"> => ({ ts, open: close, high: close, low: close, close, volume: 100 });

describe("market bars sessions", () => {
  it("tags pre/regular/post/overnight by ET clock", () => {
    expect(barSession(et("04:00"))).toBe("pre");
    expect(barSession(et("09:29"))).toBe("pre");
    expect(barSession(et("09:30"))).toBe("regular");
    expect(barSession(et("15:59"))).toBe("regular");
    expect(barSession(et("16:00"))).toBe("post");
    expect(barSession(et("19:59"))).toBe("post");
    expect(barSession(et("20:00"))).toBe("overnight");
    expect(barSession(et("03:59"))).toBe("overnight");
    expect(barSession(et("20:30"), "1d")).toBe("regular");
  });
  it("adds includePrePost for intraday ranges only", () => {
    expect(yahooUrl("SPY", "1d")).toContain("&includePrePost=true");
    expect(yahooUrl("SPY", "5d")).toContain("&includePrePost=true");
    expect(yahooUrl("SPY", "1m")).not.toContain("includePrePost");
    expect(yahooUrl("SPY", "1m", "5m", "2026-12-22")).toContain("&includePrePost=true");
  });
  it("withIndicators populates session; vwap is null outside regular hours", () => {
    const b = withIndicators([bar(et("08:00"), 100), bar(et("10:00"), 101), bar(et("17:00"), 102), bar(et("21:00"), 103)], "5m");
    expect(b.map((x) => x.session)).toEqual(["pre", "regular", "post", "overnight"]);
    expect(b[0].vwap).toBeNull(); expect(b[1].vwap).not.toBeNull(); expect(b[2].vwap).toBeNull();
  });
  it("summarizes extended hours", () => {
    const b = withIndicators([bar(et("08:00"), 99), bar(et("15:55"), 100), bar(et("17:00"), 102)], "5m");
    expect(extendedHoursSummary(b, "5m")).toEqual({ hasPreMarket: true, hasAfterHours: true, hasOvernight: false, regularClose: 100, extendedLast: 102, extendedChangePct: 2 });
  });
  it("currentSession is closed on weekends", () => {
    expect(currentSession(new Date(et("12:00", "2026-12-26")))).toBe("closed");
    expect(currentSession(new Date(et("12:00")))).toBe("regular");
    expect(currentSession(new Date(et("21:00", "2026-12-27")))).toBe("overnight"); // Sunday night into Monday
  });
});

describe("ticker history", () => {
  it("DDL matches spec", () => {
    expect(TICKER_HISTORY_DDL[0]).toMatch(/ticker_history[\s\S]*legs JSONB[\s\S]*source TEXT NOT NULL DEFAULT 'web'/);
    expect(TICKER_HISTORY_DDL.length).toBe(4);
  });
  it("infers asset classes", () => {
    expect(inferAssetClass("SPY")).toBe("etf");
    expect(inferAssetClass("TQQQ")).toBe("etf");
    expect(inferAssetClass("BTC-USD")).toBe("crypto");
    expect(inferAssetClass("ETHUSD")).toBe("crypto");
    expect(inferAssetClass("SOL")).toBe("crypto");
    expect(inferAssetClass("SPY", { legs: [{}, {}] })).toBe("multi_leg");
    expect(inferAssetClass("SPY261231C00600000")).toBe("option");
    expect(inferAssetClass("NVDA", { isOption: true })).toBe("option");
    expect(inferAssetClass("NVDA")).toBe("stock");
  });
  it("maps filters", () => {
    expect(assetFilterClasses("options")).toEqual(["option", "multi_leg"]);
    expect(assetFilterClasses("equities")).toEqual(["stock", "etf"]);
    expect(assetFilterClasses("all")).toBeNull();
  });
  it("inserts and prunes to latest 100", async () => {
    respond = (t) => (t.startsWith("INSERT") ? [{ id: 7, symbol: "NVDA", asset_class: "stock", event_type: "traded", display_label: "NVDA", source: "web", created_at: "2026-12-28T15:00:00Z" }] : []);
    const e = await recordTickerHistory({ symbol: "nvda", event_type: "traded" });
    expect(e).toMatchObject({ id: 7, deduped: false });
    const prune = calls.find((c) => c.text.startsWith("DELETE"))!;
    expect(prune.text).toContain("WHERE id NOT IN (SELECT id FROM ticker_history ORDER BY created_at DESC, id DESC LIMIT");
    expect(prune.values).toEqual([100]);
  });
  it("dedupes within 5 minutes without inserting", async () => {
    respond = (t) => (t.startsWith("SELECT") || t.startsWith("UPDATE") ? [{ id: 3, symbol: "SPY", asset_class: "etf", event_type: "viewed", display_label: "SPY", created_at: "2026-12-28T15:00:00Z" }] : []);
    const e = await recordTickerHistory({ symbol: "SPY" });
    expect(e.deduped).toBe(true);
    expect(calls.some((c) => c.text.startsWith("INSERT"))).toBe(false);
  });
  it("lists with filters", async () => {
    respond = (t) => (t.includes("COUNT") ? [{ total: 2 }] : [{ id: 1, symbol: "SPY", asset_class: "multi_leg" }]);
    const r = await listTickerHistory({ eventType: "traded", assetClass: "options", limit: 500 });
    expect(r.total).toBe(2); expect(r.items[0].symbol).toBe("SPY");
    expect(calls[0].values).toEqual(["traded", "traded", ["option", "multi_leg"], ["option", "multi_leg"], 100]);
  });
  it("route: auth, validation, 201", async () => {
    expect((await history.GET(new Request("https://x.test/api/history"))).status).toBe(401);
    expect((await history.GET(new Request("https://x.test/api/history?asset_class=bogus", { headers: BEARER }))).status).toBe(400);
    expect((await history.POST(new Request("https://x.test/api/history", { method: "POST", headers: BEARER, body: "{}" }))).status).toBe(400);
    respond = (t) => (t.startsWith("INSERT") ? [{ id: 9, symbol: "QQQ", asset_class: "etf" }] : []);
    const res = await history.POST(new Request("https://x.test/api/history", { method: "POST", headers: BEARER, body: JSON.stringify({ symbol: "QQQ" }) }));
    expect(res.status).toBe(201);
    expect((await res.json()).entry.id).toBe(9);
  });
});
