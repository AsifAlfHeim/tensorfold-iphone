import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { POST as login, resetLoginRateLimits } from "@/app/api/login/route";
import { robinhoodSyncPillar } from "@/lib/aiFleet";
import { buildStats, type Bar } from "@/lib/marketBars";

const bar = (ts: string, close: number, over: Partial<Bar> = {}): Bar => ({ ts, open: close, high: close + 1, low: close - 1, close, volume: 100,
  vwap: close, ema9: close, ema20: close, rsi14: 50, session: "regular", ...over });

describe("stats from a stored quote newer than the newest bar", () => {
  // Regular bars from Monday Dec 28 and Tuesday Dec 29, 2026. The next session is Wednesday Dec 30.
  const intraday = [bar("2026-12-28T20:55:00Z", 100), bar("2026-12-29T20:55:00Z", 110)];
  const daily = [bar("2026-12-28T14:30:00Z", 100), bar("2026-12-29T14:30:00Z", 110)];

  it("uses a pre-market quote and measures its change from the last close", () => {
    // Before the open the watcher still counts day_change from the session before last.
    const snap = { price: 120, day_change: 20, day_change_pct: 20, rvol: 1.4, quote_as_of: "2026-12-30T13:00:00Z" };
    expect(buildStats(intraday, snap, "5m")).toMatchObject({ price: 120, day_change: 10, day_change_pct: 9.09, rvol: 1.4,
      day_high: null, day_low: null, vwap: null, ema9: 110 });
  });

  it("uses a pre-market quote dated only by when it was stored, as the watcher sends today", () => {
    const snap = { price: 120, quote_as_of: null, updated_at: new Date("2026-12-30T13:00:00Z") };
    expect(buildStats(intraday, snap, "5m")).toMatchObject({ price: 120, day_change: 10 });
  });

  it("uses an in-session quote while today's daily bar is missing", () => {
    const snap = { price: 120, day_change: 10, day_change_pct: 9.091, day_high: 121, day_low: 111, rvol: 0.8, quote_as_of: "2026-12-30T16:00:00Z" };
    expect(buildStats(daily, snap, "1d")).toMatchObject({ price: 120, day_change: 10, day_change_pct: 9.09, day_high: 121, day_low: 111, rvol: 0.8 });
  });

  it("keeps the stored change, or none, when whole sessions of bars are missing", () => {
    const at = "2026-12-31T16:00:00Z";
    expect(buildStats(daily, { price: 120, day_change: 3, day_change_pct: 2.5, quote_as_of: at }, "1d")).toMatchObject({ price: 120, day_change: 3, day_change_pct: 2.5 });
    expect(buildStats(daily, { price: 120, quote_as_of: at }, "1d")).toMatchObject({ price: 120, day_change: null, day_change_pct: null });
  });

  it("a quote stored over the weekend still belongs to Friday", () => {
    const week = [bar("2026-12-17T20:55:00Z", 100), bar("2026-12-18T20:55:00Z", 110)];
    expect(buildStats(week, { price: 110, updated_at: "2026-12-19T15:00:00Z" }, "5m")).toMatchObject({ price: 110, day_change: 10, day_high: 111 });
  });

  it("still ignores a quote older than the newest bar, on the same day or an earlier one", () => {
    const bars = [...intraday, bar("2026-12-30T15:00:00Z", 115)];
    for (const quote_as_of of ["2026-12-30T14:58:59Z", "2026-12-30T13:00:00Z", "2026-12-29T20:59:00Z"])
      expect(buildStats(bars, { price: 90, day_change: -20, rvol: 9, quote_as_of }, "5m")).toMatchObject({ price: 115, day_change: 5, rvol: null });
    expect(buildStats(bars, { price: 116, quote_as_of: "2026-12-30T14:59:00Z" }, "5m")).toMatchObject({ price: 116, day_change: 6 });
  });
});

describe("login limit with simultaneous requests", () => {
  const before = { password: process.env.DASHBOARD_PASSWORD, secret: process.env.SESSION_SECRET };
  beforeEach(() => { resetLoginRateLimits(); process.env.DASHBOARD_PASSWORD = "correct-horse-battery"; process.env.SESSION_SECRET = "test-session-secret"; });
  afterEach(() => {
    resetLoginRateLimits();
    for (const [key, value] of [["DASHBOARD_PASSWORD", before.password], ["SESSION_SECRET", before.secret]] as const)
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
  });

  /** Starts every login with its body held open, so all of them are in flight before any password can be read. */
  async function together(attempts: { ip: string; password: string }[]) {
    const release: (() => void)[] = [];
    const pending = attempts.map(({ ip, password }) => {
      const body = new ReadableStream<Uint8Array>({ start(c) { release.push(() => { c.enqueue(new TextEncoder().encode(`password=${password}`)); c.close(); }); } });
      return login(new Request("https://alena.test/api/login", { method: "POST", body, duplex: "half",
        headers: { "content-type": "application/x-www-form-urlencoded", "x-forwarded-for": ip } } as RequestInit));
    });
    await new Promise((resolve) => setTimeout(resolve, 0));
    release.forEach((go) => go());
    return (await Promise.all(pending)).map((res) => res.status);
  }
  const count = (statuses: number[], status: number) => statuses.filter((s) => s === status).length;

  it("evaluates only five wrong passwords from one address", async () => {
    const statuses = await together(Array.from({ length: 200 }, () => ({ ip: "203.0.113.20", password: "wrong" })));
    expect([count(statuses, 303), count(statuses, 429)]).toEqual([5, 195]);
  });

  it("evaluates only twenty wrong passwords across addresses", async () => {
    const statuses = await together(Array.from({ length: 60 }, (_, i) => ({ ip: `203.0.113.${i + 1}`, password: "wrong" })));
    expect([count(statuses, 303), count(statuses, 429)]).toEqual([20, 40]);
  });

  it("does not let a correct guess through after the limit is used up", async () => {
    const wrong = Array.from({ length: 5 }, () => ({ ip: "203.0.113.20", password: "wrong" }));
    expect((await together([...wrong, { ip: "203.0.113.20", password: "correct-horse-battery" }])).at(-1)).toBe(429);
  });

  it("does not count successful logins", async () => {
    const right = Array.from({ length: 8 }, () => ({ ip: "203.0.113.20", password: "correct-horse-battery" }));
    expect(count(await together(right), 303)).toBe(8);
    expect(await together([{ ip: "203.0.113.20", password: "correct-horse-battery" }])).toEqual([303]);
  });
});

/** Same fixtures as testSyncHealthMatchesWebForPreviousSessionSyncs in Tests/MissionControlTests/ExchangeSessionTests.swift. */
describe("sync health for previous-session syncs", () => {
  it.each([
    ["2026-12-28T15:15:00Z", "2026-12-29T14:29:59Z", "red"],
    ["2026-12-28T15:15:00Z", "2026-12-29T14:45:00Z", "green"],
    ["2026-12-28T15:15:00Z", "2026-12-29T15:01:00Z", "amber"],
    ["2026-12-28T15:15:00Z", "2026-12-29T16:30:00Z", "amber"],
    ["2026-12-28T15:15:00Z", "2026-12-29T16:31:00Z", "red"],
    ["2026-12-28T20:16:00Z", "2026-12-29T22:00:00Z", "amber"],
    ["2026-12-28T20:16:00Z", "2026-12-30T14:29:59Z", "amber"],
    ["2026-12-28T20:16:00Z", "2026-12-30T14:30:00Z", "red"],
    ["2026-12-28T14:30:00Z", "2026-12-29T22:00:00Z", "amber"],
    ["2026-12-28T14:29:59Z", "2026-12-29T22:00:00Z", "red"],
    ["2026-12-24T17:15:00Z", "2026-12-28T15:01:00Z", "amber"],
    ["2026-12-23T20:16:00Z", "2026-12-26T17:00:00Z", "amber"],
  ])("%s at %s is %s", (stamp, now, level) => {
    expect(robinhoodSyncPillar(new Date(stamp), new Date(now)).level).toBe(level);
  });
});
