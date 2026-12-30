import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { POST as loginPost, resetLoginRateLimits } from "@/app/api/login/route";
import { robinhoodSyncPillar, toAccount } from "@/lib/aiFleet";
import { verifySession } from "@/lib/auth";
import { annotatePoints, cashflowPerformance, type Cashflow } from "@/lib/cashflows";
import { barSession, buildStats, currentSession, type Bar } from "@/lib/marketBars";
import { isSnapshotStale } from "@/lib/marketCalendar";
import { isUsMarketHours, shouldForwardToGrok } from "@/lib/marketHours";
import { withLiveFallback } from "@/lib/marketLive";
import { mergePositions } from "@/lib/options";
import { computeRiskMeters, dailyFiguresAreCurrent, type Account } from "@/lib/portfolio";
import { snapshotView } from "@/lib/portfolioData";
import { downsamplePoints } from "@/lib/portfolioHistory";
import { zeroDteCloseout } from "@/lib/round10";
import { sessionPhase } from "@/lib/sessionPhase";

const et = (s: string) => new Date(`${s}-05:00`);

const baseAcct = (updatedAt: string, over: Partial<Account> = {}): Account => ({
  account_mask: "0642",
  total_equity: 850,
  cash: 850,
  buying_power: 850,
  day_realized_pnl: -50,
  day_unrealized_pnl: -10,
  open_positions_count: 1,
  daily_trades_count: 2,
  daily_trades_limit: 20,
  max_risk_per_trade_pct: 100,
  daily_loss_cap_pct: 25,
  updated_at: et(updatedAt).toISOString(),
  ...over,
});

describe("Batch 1: Stale risk/P&L and Robinhood sync health", () => {
  it("marks intraday risk stale past 30m across the entire regular session including 3:20-4:00 PM flatten window", () => {
    // 3:19 PM with 35m-old sync
    expect(computeRiskMeters(baseAcct("2026-12-30T14:44:00"), et("2026-12-30T15:19:00"))).toMatchObject({ available: false, stale: true });
    // 3:21 PM with 35m-old sync (flatten window)
    expect(computeRiskMeters(baseAcct("2026-12-30T14:46:00"), et("2026-12-30T15:21:00"))).toMatchObject({ available: false, stale: true });
    // 3:45 PM with 200m-old sync (Claude M1)
    expect(computeRiskMeters(baseAcct("2026-12-30T12:25:00"), et("2026-12-30T15:45:00"))).toMatchObject({ available: false, stale: true });
    // 3:59 PM with 35m-old sync
    expect(computeRiskMeters(baseAcct("2026-12-30T15:24:00"), et("2026-12-30T15:59:00"))).toMatchObject({ available: false, stale: true });
    // 2:55 PM with 9:31 AM sync (Opus M3)
    expect(computeRiskMeters(baseAcct("2026-12-30T09:31:00"), et("2026-12-30T14:55:00"))).toMatchObject({ available: false, stale: true });
    // Half-day (Dec 24) 12:30 PM with 11:30 AM sync (60m old, inside 12:20-13:00 flatten window)
    expect(computeRiskMeters(baseAcct("2026-12-24T11:30:00"), et("2026-12-24T12:30:00"))).toMatchObject({ available: false, stale: true });
    // Same-session 24m-old sync remains fresh (matches existing adm354-daily-reset behavior)
    expect(computeRiskMeters(baseAcct("2026-12-28T15:16:00"), et("2026-12-28T15:40:00"))).toMatchObject({ available: true, stale: false });
  });

  it("flags sync that died mid-morning as unhealthy after market close, while keeping near-close syncs green", () => {
    // Died at 10:15 AM -> red at 4:30 PM and 7:00 PM (Claude M3)
    const p430 = robinhoodSyncPillar(et("2026-12-30T10:15:00"), et("2026-12-30T16:30:00"));
    expect(p430.level).toBe("red");
    expect(p430.detail).toMatch(/Sync stopped .*before close/i);
    expect(p430.jump_target).not.toBeNull();
    expect(robinhoodSyncPillar(et("2026-12-30T10:15:00"), et("2026-12-30T19:00:00")).level).toBe("red");
    expect(computeRiskMeters(baseAcct("2026-12-30T10:15:00"), et("2026-12-30T16:30:00"))).toMatchObject({ available: false, stale: true });

    // Stopped 90m before close (2:30 PM) -> amber after close
    expect(robinhoodSyncPillar(et("2026-12-30T14:30:00"), et("2026-12-30T16:30:00")).level).toBe("amber");

    // Near-close sync (3:16 PM on full day, 12:15 PM on half-day) -> green after close
    expect(robinhoodSyncPillar(et("2026-12-28T15:16:00"), et("2026-12-28T18:00:00")).level).toBe("green");
    expect(robinhoodSyncPillar(et("2026-12-24T12:15:00"), et("2026-12-24T13:30:00")).level).toBe("green");
    expect(computeRiskMeters(baseAcct("2026-12-28T15:16:00"), et("2026-12-28T18:00:00"))).toMatchObject({ available: true, stale: false });
  });

  it("treats invalid updated_at strings as not current and tolerates invalid dates in aiFleet toAccount", () => {
    expect(dailyFiguresAreCurrent("not-a-date", et("2026-12-30T11:00:00"))).toBe(false);
    const acc = toAccount({ account_id: "x", resets_at: "not-a-date", last_synced_at: "bad" });
    expect(acc.resets_at).toBeNull();
    expect(acc.last_synced_at).toBe(new Date(0).toISOString());
  });

  it("DashboardShell uses isRegularHours + ROBINHOOD_STALE_MINUTES and PortfolioRiskSummary gates on available/stale", () => {
    const shell = readFileSync(new URL("../components/DashboardShell.tsx", import.meta.url), "utf8");
    expect(shell).toContain("isRegularHours(now)");
    expect(shell).toContain("ROBINHOOD_STALE_MINUTES*60000");
    expect(shell).not.toContain('session?.phase==="counting"');

    const summary = readFileSync(new URL("../components/PortfolioRiskSummary.tsx", import.meta.url), "utf8");
    expect(summary).toContain("initialRisk.available === false");
    expect(summary).toContain("initialRisk.stale === true");
  });
});

describe("Batch 2: Quote freshness, exchange calendar, and market bars", () => {
  it("isSnapshotStale flags mid-session quotes after close while keeping close-time quotes fresh", () => {
    // 10:15 AM quote on Dec 28 checked at 5:00 PM Dec 28 and 8:00 AM Dec 29 -> stale (Claude M4)
    expect(isSnapshotStale(et("2026-12-28T10:15:00").toISOString(), et("2026-12-28T17:00:00"))).toBe(true);
    expect(isSnapshotStale(et("2026-12-28T10:15:00").toISOString(), et("2026-12-29T08:00:00"))).toBe(true);
    // 3:50 PM quote on Dec 28 checked at 5:00 PM Dec 28 -> fresh
    expect(isSnapshotStale(et("2026-12-28T15:50:00").toISOString(), et("2026-12-28T17:00:00"))).toBe(false);
    // Half-day (Dec 24, 1:00 PM close): 12:50 PM fresh at 2:00 PM, 10:15 AM stale
    expect(isSnapshotStale(et("2026-12-24T12:50:00").toISOString(), et("2026-12-24T14:00:00"))).toBe(false);
    expect(isSnapshotStale(et("2026-12-24T10:15:00").toISOString(), et("2026-12-24T14:00:00"))).toBe(true);
  });

  it("withLiveFallback prefers quote_as_of over recent updated_at and rejects older fallback quotes", async () => {
    const now = et("2026-12-30T11:00:00");
    const yahooRes = (price: number, epochSec: number) =>
      new Response(JSON.stringify({ chart: { result: [{ meta: { regularMarketPrice: price, chartPreviousClose: 100, regularMarketTime: epochSec }, timestamp: [], indicators: { quote: [{}] } }] } }), { status: 200 });
    // Recent updated_at (10s ago) but yesterday's quote_as_of -> triggers fallback (Astra M4)
    const staleByQuote: Record<string, unknown>[] = [{ symbol: "SPY", price: 500, updated_at: new Date(now.getTime() - 10_000).toISOString(), quote_as_of: et("2026-12-29T15:00:00").toISOString() }];
    const [fresh] = await withLiveFallback(staleByQuote, now, (async () => yahooRes(605, Math.floor(now.getTime() / 1000))) as unknown as typeof fetch);
    expect(fresh.price).toBe(605);
    expect(fresh.quote_source).toBe("live_fallback");
    // Older fallback quote must not replace a newer stored quote
    const storedNewer = [{ symbol: "SPY", price: 605, updated_at: et("2026-12-30T10:50:00").toISOString(), quote_as_of: et("2026-12-30T10:50:00").toISOString() }];
    const [kept] = await withLiveFallback(storedNewer, now, (async () => yahooRes(590, Math.floor(et("2026-12-30T10:00:00").getTime() / 1000))) as unknown as typeof fetch);
    expect(kept.price).toBe(605);
  });

  it("isUsMarketHours and sessionPhase honor NYSE holidays and early-close half-days", () => {
    expect(isUsMarketHours(et("2026-12-25T12:00:00"))).toBe(false); // Christmas
    expect(isUsMarketHours(et("2027-01-01T11:00:00"))).toBe(false); // New Year's Day
    expect(shouldForwardToGrok("test", et("2026-12-25T12:00:00")).allowed).toBe(true); // test bypass preserved
    expect(isUsMarketHours(et("2026-11-27T12:25:00"))).toBe(true); // Black Friday before 12:30 cutoff
    expect(isUsMarketHours(et("2026-11-27T12:31:00"))).toBe(false); // Black Friday past 12:30 cutoff
    expect(isUsMarketHours(et("2026-11-27T14:00:00"))).toBe(false); // Black Friday after 1:00 PM close
    expect(sessionPhase(et("2026-11-27T12:30:00"))).toMatchObject({ id: "closeout", label: "12:20 PM Closeout" });
    expect(sessionPhase(et("2026-12-30T15:30:00"))).toMatchObject({ id: "closeout", label: "3:20 PM Closeout" });
  });

  it("barSession and currentSession classify early-close after-hours bars as post, not regular", () => {
    expect(barSession(et("2026-11-27T12:59:00"))).toBe("regular");
    expect(barSession(et("2026-11-27T13:00:00"))).toBe("post");
    expect(barSession(et("2026-11-27T14:00:00"))).toBe("post");
    expect(currentSession(et("2026-11-27T14:00:00"))).toBe("post");
  });

  it("buildStats ignores an older prior-day snapshot in favor of coherent fresh bar stats", () => {
    const bar = (ts: string, close: number): Bar => ({ ts, open: close, high: close, low: close, close, volume: 100, vwap: null, ema9: null, ema20: null, rsi14: null, session: "regular" });
    const bars = [bar(et("2026-12-28T15:55:00").toISOString(), 100), bar(et("2026-12-29T10:00:00").toISOString(), 110)];
    const staleSnap = { price: 90, day_change: -10, day_change_pct: -10, quote_as_of: et("2026-12-28T15:55:00").toISOString(), updated_at: et("2026-12-28T15:55:00").toISOString() };
    const stats = buildStats(bars, staleSnap, "5m");
    expect(stats.price).toBe(110);
    expect(stats.day_change).toBe(10);
    expect(stats.day_change_pct).toBe(10);
  });
});

describe("Batch 3: Position exposure, completeness, and mirror identity", () => {
  it("marks positions incomplete when open_positions_count > 0 but open_positions is omitted", () => {
    const now = et("2026-12-30T11:00:00");
    const v = snapshotView({
      account_mask: "0642", total_equity: 1000, cash: 500, buying_power: 500,
      day_realized_pnl: 0, day_unrealized_pnl: 0, open_positions_count: 2,
      daily_trades_count: 1, daily_trades_limit: 20, max_risk_per_trade_pct: 100, daily_loss_cap_pct: 25,
      updated_at: now.toISOString(), meta: {},
    }, now);
    expect(v.positions_complete).toBe(false);
    expect(v.risk?.positions_complete).toBe(false);
    expect(v.risk?.open_pnl).toBeNull();
    const zd = zeroDteCloseout([], now, { complete: v.positions_complete, expectedCount: 2 });
    expect(zd.label).toContain("Position details unavailable");
    expect(zd.label).not.toContain("No 0DTE due today");
  });

  it("mergePositions prefers newer brokerage quantities while preserving monitor stop/target fields", () => {
    const monitor = [{ id: 1, symbol: "XYZ", side: "long", qty: 10, avg_entry: 50, stop_price: 45, target_price: 60, updated_at: "2026-12-30T15:00:00Z" }];
    const brokerage = [{ symbol: "XYZ", side: "long", qty: 2, avg_entry: 51, live_pnl: 14, updated_at: "2026-12-30T16:00:00Z" }];
    const merged = mergePositions(monitor, brokerage);
    expect(merged).toHaveLength(1);
    expect(merged[0]).toMatchObject({ qty: 2, avg_entry: 51, live_pnl: 14, stop_price: 45, target_price: 60 });

    // Reverse: if monitor is newer than brokerage, keep monitor qty
    const newerMonitor = [{ id: 1, symbol: "XYZ", side: "long", qty: 8, avg_entry: 52, stop_price: 45, updated_at: "2026-12-30T17:00:00Z" }];
    expect(mergePositions(newerMonitor, brokerage)[0].qty).toBe(8);
  });

  it("PositionsRisk and /api/positions enforce completeness, quote recency, visibility polling, and asset-class isolation", () => {
    const pr = readFileSync(new URL("../components/PositionsRisk.tsx", import.meta.url), "utf8");
    expect(pr).toContain("positionsIncomplete");
    expect(pr).toContain("do not assume flat");
    expect(pr).toContain("!document.hidden");
    expect(pr).toContain("if (!live) return;");
    expect(pr).toContain("m.quote_as_of ?? m.updated_at");

    const posRoute = readFileSync(new URL("../app/api/positions/route.ts", import.meta.url), "utf8");
    expect(posRoute).toContain("RETURNING id");
    expect(posRoute).toContain("COALESCE(instrument_type, 'equity') = 'equity'");
    expect(posRoute).toContain("return taken ? `${base} · ${contractLabel(p)}` : base;");
  });
});

describe("Batch 4: Portfolio history, cashflows, account partitioning, and EquityCurve", () => {
  it("cashflowPerformance and annotatePoints agree at the endpoint (no hover jump)", () => {
    const pts = [
      { recorded_at: "2026-12-10T00:00:00Z", total_equity: 100 },
      { recorded_at: "2026-12-11T00:00:00Z", total_equity: 110 },
      { recorded_at: "2026-12-12T00:00:00Z", total_equity: 210 },
    ];
    const flows: Cashflow[] = [{ id: 1, occurred_at: "2026-12-11T12:00:00Z", amount: 100, flow_type: "deposit", note: "", created_at: "2026-12-11T12:00:00Z" }];
    const summary = cashflowPerformance(pts, flows);
    const annotated = annotatePoints(pts, flows);
    expect(summary.trading_pnl_usd).toBe(10);
    expect(summary.trading_return_pct).toBe(10);
    expect(annotated[annotated.length - 1].trading_return_pct).toBe(summary.trading_return_pct);
  });

  it("downsamplePoints retains both first and last points for >5,000 samples", () => {
    const rows = Array.from({ length: 5001 }, (_, i) => ({ id: i + 1, total_equity: i === 5000 ? 80 : 100 }));
    const ds = downsamplePoints(rows, 5000);
    expect(ds).toHaveLength(5000);
    expect(ds[0].total_equity).toBe(100);
    expect(ds[ds.length - 1].total_equity).toBe(80);
  });

  it("portfolioHistory is read-only on GET, partitions by account_mask, has no 5000-row SQL truncation, and handles failed cashflows", () => {
    const ph = readFileSync(new URL("../lib/portfolioHistory.ts", import.meta.url), "utf8");
    expect(ph).not.toContain("LIMIT 5000");
    expect(ph).not.toContain("if (empty) await appendHistory");
    expect(ph).toContain("activeMask");
    expect(ph).toContain("scopeAccountToTradingDay");
    expect(ph).toContain("cashflows_available: false");

    const ec = readFileSync(new URL("../components/EquityCurve.tsx", import.meta.url), "utf8");
    expect(ec).toContain("data?.range === range");
    expect(ec).toContain("!document.hidden");
    expect(ec).toContain("cashflows_available === false");
  });
});

describe("Batch 5: Login rate limiting, malformed body handling, and auth hardening", () => {
  it("rate-limits repeated failed login attempts and returns 400 on malformed non-form bodies", async () => {
    resetLoginRateLimits();
    process.env.DASHBOARD_PASSWORD = "correct-horse-battery";
    process.env.SESSION_SECRET = "test-session-secret";
    const badForm = () => {
      const fd = new FormData();
      fd.set("password", "wrong");
      return new Request("https://alena.test/api/login", { method: "POST", body: fd, headers: { "x-forwarded-for": "203.0.113.10" } });
    };
    for (let i = 0; i < 5; i++) {
      const res = await loginPost(badForm());
      expect(res.status).toBe(303);
    }
    const blocked = await loginPost(badForm());
    expect(blocked.status).toBe(429);
    expect(blocked.headers.get("retry-after")).toBe("60");

    // Non-form JSON body returns 400 instead of throwing
    resetLoginRateLimits();
    const jsonReq = new Request("https://alena.test/api/login", {
      method: "POST",
      body: JSON.stringify({ password: "wrong" }),
      headers: { "content-type": "application/json", "x-forwarded-for": "203.0.113.11" },
    });
    const badRes = await loginPost(jsonReq);
    expect(badRes.status).toBe(400);
    resetLoginRateLimits();
  });

  it("verifySession rejects non-numeric expiry values", () => {
    process.env.SESSION_SECRET = "test-session-secret";
    expect(verifySession("NaN.deadbeef")).toBe(false);
    expect(verifySession("Infinity.deadbeef")).toBe(false);
  });
});
