import { describe, expect, it } from "vitest";
import { robinhoodSyncPillar } from "@/lib/aiFleet";
import { etInstant, flatClock, isRegularHours, isSnapshotStale, latestSession } from "@/lib/marketCalendar";
import { isUsMarketHours } from "@/lib/marketHours";
import { dataModeBadge } from "@/lib/round10";
import { sessionPhase } from "@/lib/sessionPhase";

describe("New York session boundaries", () => {
  // Fixed UTC instants on opposite sides of the DST weekends. The host's
  // timezone and the offset at Friday's close must not determine Monday's open.
  it.each([
    ["2026-03-06T20:59:00Z", "2026-03-09T13:30:00Z", "2026-03-09T20:00:00Z"],
    ["2026-10-30T19:59:00Z", "2026-11-02T14:30:00Z", "2026-11-02T21:00:00Z"],
  ])("rolls the session and sync badge forward at %s's next open", (friday, open, close) => {
    const before = new Date(Date.parse(open) - 1);
    const atOpen = new Date(open);
    expect(etInstant(open.slice(0, 10), 9 * 3600 + 30 * 60)).toBe(atOpen.getTime());
    expect(latestSession(before)).toBe(friday.slice(0, 10));
    expect(latestSession(atOpen)).toBe(open.slice(0, 10));
    expect(isRegularHours(before)).toBe(false);
    expect(isRegularHours(atOpen)).toBe(true);
    expect(isRegularHours(new Date(Date.parse(close) - 1))).toBe(true);
    expect(isRegularHours(new Date(close))).toBe(false);
    expect(robinhoodSyncPillar(friday, before)).toMatchObject({ level: "green", detail: expect.stringContaining("market closed") });
    expect(robinhoodSyncPillar(friday, atOpen)).toMatchObject({ level: "green", detail: expect.stringContaining("awaiting today's first sync") });
  });

  it("keeps the minute-based forwarding window separate from the regular session", () => {
    const beforeOpen = new Date("2026-03-09T13:25:00Z");
    expect(isUsMarketHours(new Date(beforeOpen.getTime() - 1))).toBe(false);
    expect(isUsMarketHours(beforeOpen)).toBe(true);
    expect(isRegularHours(beforeOpen)).toBe(false);
    const afterGate = new Date("2026-03-09T19:31:00Z");
    expect(isUsMarketHours(new Date(afterGate.getTime() - 1))).toBe(true);
    expect(isUsMarketHours(afterGate)).toBe(false);
    expect(isRegularHours(afterGate)).toBe(true);
  });

  it("stops counting down 40 minutes before a half-day close but still checks quotes until the close", () => {
    const cutoff = Date.parse("2026-11-27T17:20:00Z");
    expect(flatClock(new Date(cutoff - 1000))).toMatchObject({ phase: "counting", seconds: 1, cutoff: "12:20 PM ET" });
    expect(flatClock(new Date(cutoff))).toMatchObject({ phase: "flatten", seconds: 0 });
    const close = Date.parse("2026-11-27T18:00:00Z");
    expect(isSnapshotStale("bad timestamp", new Date(close - 1))).toBe(true);
    expect(isSnapshotStale(new Date(close - 61_001).toISOString(), new Date(close - 1000))).toBe(true);
    // The final minute's quote is the close, so the bell alone must not make it stale.
    expect(isSnapshotStale(new Date(close - 1000).toISOString(), new Date(close))).toBe(false);
    expect(flatClock(new Date(close)).phase).toBe("closed");
  });

  it.each([
    ["holiday", "2027-01-01T16:00:00Z", "holiday", "2026-12-31"],
    ["Saturday", "2027-01-02T16:00:00Z", "weekend", "2026-12-31"],
    ["Monday premarket", "2027-01-04T14:29:59Z", "premarket", "2026-12-31"],
    ["Monday open", "2027-01-04T14:30:00Z", "counting", "2027-01-04"],
  ])("runs no closeout countdown on a closed day: %s", (_, at, phase, session) => {
    const now = new Date(at);
    expect(flatClock(now).phase).toBe(phase);
    expect(flatClock(now).seconds === null).toBe(phase !== "counting");
    expect(isRegularHours(now)).toBe(phase === "counting");
    expect(latestSession(now)).toBe(session);
  });

  it("accepts the last push before a holiday until the next open, then expects a new one", () => {
    const last = "2026-12-31T20:58:00Z";
    expect(robinhoodSyncPillar(last, new Date("2027-01-01T16:00:00Z")).level).toBe("green");
    expect(robinhoodSyncPillar(last, new Date("2027-01-04T14:29:59Z")).level).toBe("green");
    expect(robinhoodSyncPillar(last, new Date("2027-01-04T15:30:00Z")).level).toBe("amber");
    expect(robinhoodSyncPillar(last, new Date("2027-01-04T17:00:00Z")).level).toBe("red");
  });

  it.each([
    ["full day", "2026-11-30T20:20:00Z", "2026-11-30T21:00:00Z"],
    ["half-day", "2026-11-27T17:20:00Z", "2026-11-27T18:00:00Z"],
  ])("switches phases on the same instants as the closeout clock on a %s", (_, flat, close) => {
    const phase = (iso: string, offset = 0) => sessionPhase(new Date(Date.parse(iso) + offset)).id;
    expect([phase(flat, -1000), phase(flat), phase(close, -1000), phase(close)]).toEqual(["midday", "closeout", "closeout", "after"]);
    expect(flatClock(new Date(flat)).phase).toBe("flatten");
    expect(flatClock(new Date(close)).phase).toBe("closed");
  });
});

describe("data-mode badge", () => {
  it("measures elapsed time through the repeated 1 AM hour and keeps demo styling even when stale", () => {
    const updated = "2026-11-01T01:59:00-04:00";
    const now = Date.parse("2026-11-01T01:01:00-05:00");
    expect(dataModeBadge("live", updated, now)).toMatchObject({ text: "LIVE · Updated 2m ago", cls: "live", stale: false });
    expect(dataModeBadge("live", updated, now + 1)).toMatchObject({ text: "LIVE · Stale 2m", cls: "stale", stale: true });
    expect(dataModeBadge("demo", updated, now + 1)).toMatchObject({ text: "DEMO · Stale 2m", cls: "demo", stale: true });
  });

  it("avoids invented or negative ages for invalid timestamps and clock skew", () => {
    expect(dataModeBadge("live", "invalid", 1000).text).toBe("LIVE · No sync time");
    expect(dataModeBadge("demo", null, 1000).text).toBe("DEMO · No sync time");
    expect(dataModeBadge("live", 2000, 1000).text).toBe("LIVE · Updated 0s ago");
  });
});
