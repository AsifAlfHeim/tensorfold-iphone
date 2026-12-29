import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

let respond: (text: string) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({ sql: () => (s: TemplateStringsArray) => Promise.resolve(respond(s.join("?"))) }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh() {} }) }));

import { DashboardShell } from "@/components/DashboardShell";
import { AmbientMode } from "@/components/AmbientMode";
import { computeSystemHealth, robinhoodSyncPillar } from "@/lib/aiFleet";
import { computeRiskMeters, dailyFiguresAreCurrent } from "@/lib/portfolio";
import { isStalePositionRow, snapshotView } from "@/lib/portfolioData";

const et = (s: string) => new Date(`${s}-05:00`); // All dates below are EST.
const DEC28_SYNC = "2026-12-28T15:16:00";
const callSpread = (underlying: string, short: number, long: number, pnl: number, expiry = "2026-12-31") => ({
  symbol: `${underlying} CALL CREDIT SPREAD`, underlying, strategy_name: "Call Credit Spread", side: "short", qty: 1, net_type: "credit",
  net_debit_credit: 0.4, live_pnl: pnl, unrealized_pnl: pnl, instrument_type: "multi_leg_option",
  legs: [{ strike: short, expiry, option_type: "call", side: "sell", qty: 1 }, { strike: long, expiry, option_type: "call", side: "buy", qty: 1 }],
});
const HOLDS = [callSpread("HOOD", 75, 76, -3), callSpread("MSTR", 67, 67.5, -1)];
const EXPIRED = callSpread("SPY", 690, 691, -40, "2026-12-28");
/** Snapshot 25: session-open equity $404.39, day P&L -$102, cap $101.10. */
const snap = (syncedAt = DEC28_SYNC, over: Record<string, unknown> = {}) => ({
  id: 25, account_mask: "0642", total_equity: "302.39", cash: "302.39", buying_power: "250", day_realized_pnl: "-98", day_unrealized_pnl: "-4",
  open_positions_count: 2, daily_trades_count: 5, daily_trades_limit: 20, max_risk_per_trade_pct: 100, daily_loss_cap_pct: 25,
  updated_at: et(syncedAt).toISOString(), meta: { open_positions: [...HOLDS, EXPIRED] }, ...over,
});
const FULL = { cap_usd: 75.6, drawdown_usd: 0, used_pct: 0, breached: false, session_open_equity: 302.39 };
const BREACHED = { cap_usd: 101.1, drawdown_usd: 102, used_pct: 100, breached: true, session_open_equity: 404.39 };

afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); respond = () => []; });

describe("Robinhood sync pillar by ET session", () => {
  it.each([
    // label, last sync, now, level, detail
    ["same session, fresh", DEC28_SYNC, "2026-12-28T15:40:00", "green", /^Synced recently$/],
    ["same session, 31m old", "2026-12-28T12:00:00", "2026-12-28T12:31:00", "amber", /^Last sync/],
    ["same session, over 2h old", "2026-12-28T10:00:00", "2026-12-28T12:01:00", "red", /^Last sync/],
    ["after close", DEC28_SYNC, "2026-12-28T18:00:00", "green", /^Last sync Mon, Dec 28, 3:16 PM ET \(market closed\)$/],
    ["11:59 PM ET", DEC28_SYNC, "2026-12-28T23:59:59", "green", /market closed/],
    ["midnight ET", DEC28_SYNC, "2026-12-29T00:00:00", "green", /market closed/],
    ["pre-open 9:29:59", DEC28_SYNC, "2026-12-29T09:29:59", "green", /market closed/],
    ["9:30 open", DEC28_SYNC, "2026-12-29T09:30:00", "green", /awaiting today's first sync/],
    ["last minute of grace", DEC28_SYNC, "2026-12-29T10:00:00", "green", /awaiting today's first sync/],
    ["past grace", DEC28_SYNC, "2026-12-29T10:01:00", "amber", /no sync yet today/],
    ["two hours into session", DEC28_SYNC, "2026-12-29T11:31:00", "red", /no sync yet today/],
    ["after close, session missed", DEC28_SYNC, "2026-12-29T17:00:00", "amber", /missed the 2026-12-29 session/],
    ["two sessions missed", "2026-12-24T12:00:00", "2026-12-29T17:00:00", "red", /missed/],
    ["Saturday", "2026-12-18T15:16:00", "2026-12-19T12:00:00", "green", /market closed/],
    ["Sunday", "2026-12-18T15:16:00", "2026-12-20T12:00:00", "green", /market closed/],
    ["Monday pre-open after weekend", "2026-12-18T15:16:00", "2026-12-21T09:00:00", "green", /market closed/],
    ["Christmas", "2026-12-24T12:15:00", "2026-12-25T12:00:00", "green", /market closed/],
    ["half-day after 1 PM close", "2026-12-24T12:15:00", "2026-12-24T13:30:00", "green", /market closed/],
  ])("%s", (_l, synced, now, level, detail) => {
    const p = robinhoodSyncPillar(et(synced), et(now));
    expect(p.level).toBe(level);
    expect(p.detail).toMatch(detail);
    expect(p.jump_target === null).toBe(level === "green");
  });
  it("never synced is red, and the pillar is what system health reports", () => {
    expect(robinhoodSyncPillar(null, et("2026-12-29T08:00:00"))).toMatchObject({ level: "red", detail: "Never synced" });
    const h = computeSystemHealth({ heartbeats: [], portfolioSyncedAt: et(DEC28_SYNC), aiAccounts: [], now: et("2026-12-29T08:00:00") });
    expect(h.pillars.find((p) => p.name === "Robinhood Sync")).toEqual(robinhoodSyncPillar(et(DEC28_SYNC), et("2026-12-29T08:00:00")));
  });
});

describe("daily loss cap by ET session", () => {
  it.each([
    ["during the same session", DEC28_SYNC, "2026-12-28T15:40:00", BREACHED],
    ["after close, same day", DEC28_SYNC, "2026-12-28T18:00:00", BREACHED],
    ["11:59:59 PM ET", DEC28_SYNC, "2026-12-28T23:59:59", BREACHED],
    ["midnight ET", DEC28_SYNC, "2026-12-29T00:00:00", FULL],
    ["pre-open", DEC28_SYNC, "2026-12-29T09:29:59", FULL],
    ["at the open, before today's first sync", DEC28_SYNC, "2026-12-29T09:30:00", FULL],
    ["synced pre-open today", "2026-12-29T09:15:00", "2026-12-29T09:31:00", FULL],
    ["today's own loss counts", "2026-12-29T09:45:00", "2026-12-29T09:46:00", BREACHED],
    ["Saturday", "2026-12-18T15:16:00", "2026-12-19T12:00:00", FULL],
    ["Sunday", "2026-12-18T15:16:00", "2026-12-20T12:00:00", FULL],
    ["Christmas", "2026-12-24T12:15:00", "2026-12-25T12:00:00", FULL],
    ["half-day after close keeps the day's loss", "2026-12-24T12:15:00", "2026-12-24T15:00:00", BREACHED],
  ])("%s", (_l, synced, now, cap) => {
    const { risk } = snapshotView(snap(synced), et(now));
    expect(risk!.daily_loss_cap).toMatchObject(cap);
    expect(risk!.daily_trades.count).toBe(cap === FULL ? 0 : 5);
    expect(risk).toMatchObject({ available: true, stale: false });
  });
  it("uses the ET date, not the UTC date", () => {
    // 7:30 PM ET on Dec 28 is already Dec 29 in UTC.
    expect(dailyFiguresAreCurrent(et(DEC28_SYNC).toISOString(), new Date("2026-12-29T00:30:00Z"))).toBe(true);
    expect(dailyFiguresAreCurrent(et(DEC28_SYNC).toISOString(), new Date("2026-12-29T05:00:00Z"))).toBe(false);
  });
  it("does not present a full cap as fact once today's first sync is overdue", () => {
    const at = (t: string) => snapshotView(snap(), et(t)).risk!;
    expect(at("2026-12-29T10:00:00")).toMatchObject({ available: true, stale: false });
    expect(at("2026-12-29T10:01:00")).toMatchObject({ available: false, stale: true });
    expect(at("2026-12-29T17:00:00")).toMatchObject({ available: false, stale: true });
    expect(at("2026-12-30T08:00:00")).toMatchObject({ available: true, stale: false });
  });
  it("omitted risk inputs block the same session only", () => {
    const s = snap(DEC28_SYNC, { meta: { missing_risk_fields: ["day_realized_pnl"], open_positions: HOLDS } });
    expect(snapshotView(s, et("2026-12-28T15:40:00")).risk).toMatchObject({ available: false, missing_fields: ["day_realized_pnl"] });
    expect(snapshotView(s, et("2026-12-29T08:00:00")).risk).toMatchObject({ available: true, missing_fields: [] });
  });
  it("does not mutate the input account", () => {
    const a = { ...snapshotView(snap(), et("2026-12-28T15:40:00")).account! };
    computeRiskMeters(a, et("2026-12-29T08:00:00"));
    expect(a.day_realized_pnl).toBe(-98);
  });
});

describe("open positions and Open P&L", () => {
  const PRE = et("2026-12-29T08:00:00");
  it("keeps overnight holds, drops the expired spread, and sums their P&L", () => {
    const v = snapshotView(snap(), PRE);
    expect(v.open_positions.map((p) => p.underlying)).toEqual(["HOOD", "MSTR"]);
    expect(v.risk!.open_pnl).toBe(-4);
    expect(v.account).toMatchObject({ day_realized_pnl: 0, day_unrealized_pnl: 0 });
    expect(v.risk!.open_pnl).toBe(snapshotView(snap(), et("2026-12-28T15:40:00")).open_positions.slice(0, 2).reduce((s, p) => s + Number(p.live_pnl), 0));
  });
  it("Open P&L is 0 when flat, unknown when positions are unlisted or unpriced", () => {
    expect(snapshotView(snap(DEC28_SYNC, { meta: { open_positions: [] }, open_positions_count: 0 }), PRE).risk!.open_pnl).toBe(0);
    expect(snapshotView(snap(DEC28_SYNC, { meta: {} }), PRE).risk!.open_pnl).toBeNull();
    const unpriced = { ...HOLDS[0], live_pnl: null, unrealized_pnl: null };
    expect(snapshotView(snap(DEC28_SYNC, { meta: { open_positions: [unpriced] } }), PRE).risk!.open_pnl).toBeNull();
  });
  it("only drops rows known to be closed or expired", () => {
    const t = "2026-12-29", leg = (expiry?: string) => ({ strike: 1, option_type: "call", side: "buy", ...(expiry ? { expiry } : {}) });
    for (const status of ["closed", "stopped", "target_hit", "expired", "Closed"]) expect(isStalePositionRow({ ...HOLDS[0], status }, t)).toBe(true);
    expect(isStalePositionRow({ legs: JSON.stringify([leg("2026-12-28")]) }, t)).toBe(true);
    expect(isStalePositionRow({ legs: [{ expiration_date: "2026-12-28" }] }, t)).toBe(true);
    expect(isStalePositionRow({ symbol: "SPY261228C00690000", instrument_type: "option", legs: [] }, t)).toBe(true);
    // Kept: expires today, one live leg, unknown leg expiry, unrecognized status, equity.
    for (const row of [{ legs: [leg("2026-12-29")] }, { legs: [leg("2026-12-28"), leg("2027-01-15")] }, { legs: [leg("2026-12-28"), leg()] },
      { ...HOLDS[0], status: "active" }, { symbol: "AAPL", qty: 1, legs: [] }]) expect(isStalePositionRow(row, t)).toBe(false);
  });
});

describe("Work Glance and API", () => {
  const PRE = et("2026-12-29T08:00:00");
  const text = (html: string) => html.replace(/<[^>]+>/g, " ").replace(/&#x27;|&#39;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, "&").replace(/\s+/g, " ");
  const glance = (now: Date) => { const { account, risk } = snapshotView(snap(), now); return text(renderToStaticMarkup(createElement(DashboardShell, { account, risk, children: null }))); };
  beforeEach(() => { vi.useFakeTimers({ toFake: ["Date"], now: PRE }); process.env.INGEST_API_KEY = "k"; });

  it("pre-open shows the -$4 holds and the full cap", () => {
    const g = glance(PRE);
    expect(g).toMatch(/Open P&L -\$4\.00/);
    expect(g).toMatch(/Daily risk remaining .*?\$75\.60 100%/);
    expect(g).not.toMatch(/cap breached|Risk unavailable/);
    expect(g).toContain("LIVE · Market closed");
    expect(g).not.toContain("LIVE · Stale");
  });
  it.each([
    ["pre-open", DEC28_SYNC, "2026-12-29T08:00:00", "LIVE · Market closed"],
    ["after close", DEC28_SYNC, "2026-12-28T18:00:00", "LIVE · Market closed"],
    ["weekend", "2026-12-18T15:16:00", "2026-12-19T12:00:00", "LIVE · Market closed"],
    ["holiday", "2026-12-24T12:15:00", "2026-12-25T12:00:00", "LIVE · Market closed"],
    ["opening grace", DEC28_SYNC, "2026-12-29T09:45:00", "LIVE · Awaiting today's first sync"],
    ["past grace", DEC28_SYNC, "2026-12-29T10:01:00", "LIVE · Stale 18h"],
    ["during session, fresh", "2026-12-28T12:00:00", "2026-12-28T12:00:30", "LIVE · Updated 30s ago"],
    ["during session, stale", "2026-12-28T10:00:00", "2026-12-28T12:00:00", "LIVE · Stale 2h"],
    ["weekend after a missed session", "2026-12-17T15:16:00", "2026-12-19T12:00:00", "LIVE · Stale 44h"],
  ])("header badge: %s", (_label, synced, now, expected) => {
    vi.setSystemTime(et(now));
    const { account, risk } = snapshotView(snap(synced), et(now));
    const html = text(renderToStaticMarkup(createElement(DashboardShell, { account, risk, children: null })));
    expect(html).toContain(expected);
  });
  it("header badge never labels demo data as live", () => {
    const { account, risk } = snapshotView(snap(), PRE);
    const html = text(renderToStaticMarkup(createElement(DashboardShell, { account: { ...account!, demo: true }, risk, children: null })));
    expect(html).toContain("DEMO · Stale 16h");
    expect(html).not.toContain("LIVE · Market closed");
  });
  it("still alerts on a breach in the same session and hides risk when the first sync is overdue", () => {
    expect(glance(et("2026-12-28T15:40:00"))).toMatch(/Daily cap breached/);
    expect(glance(et("2026-12-29T10:30:00"))).toMatch(/Risk unavailable/);
  });
  it("Ambient mode uses the same Open P&L", () => {
    const { account, risk } = snapshotView(snap(), PRE);
    const h = text(renderToStaticMarkup(createElement(AmbientMode, { open: true, onClose() {}, symbols: ["SPY"], account, openPnl: risk!.open_pnl })));
    expect(h).toMatch(/Open P&L -\$4\.00/);
  });

  const get = async (path: "portfolio" | "positions", query = "") => {
    vi.stubGlobal("fetch", async () => { throw new Error("offline"); });
    const { GET } = path === "portfolio" ? await import("@/app/api/portfolio/route") : await import("@/app/api/positions/route");
    return (await GET(new Request(`https://x.test/api/${path}${query}`, { headers: { authorization: "Bearer k" } }))).json();
  };
  it("/api/portfolio returns the same view", async () => {
    respond = (t) => (/FROM portfolio_snapshots/.test(t) ? [snap()] : []);
    const j = await get("portfolio");
    expect(j.risk).toMatchObject({ open_pnl: -4, available: true, daily_loss_cap: FULL });
    expect(j.open_positions.map((p: { underlying: string }) => p.underlying)).toEqual(["HOOD", "MSTR"]);
  });
  it("/api/positions keeps the holds, drops expired rows, and leaves history queries unfiltered", async () => {
    respond = (t) => (/FROM position_monitors/.test(t) ? [...HOLDS, EXPIRED].map((p, id) => ({ ...p, id, status: "open" })) : []);
    const names = async (q = "") => (await get("positions", q)).positions.map((p: { underlying: string }) => p.underlying);
    expect(await names()).toEqual(["HOOD", "MSTR"]);
    expect(await names("?status=all")).toEqual(["HOOD", "MSTR", "SPY"]);
  });
});
