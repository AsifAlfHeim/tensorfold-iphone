import { beforeEach, describe, expect, it, vi } from "vitest";
import { collectorOf, shouldAcceptAccountRow } from "@/lib/aiFleet";

const calls: { text: string; values: unknown[] }[] = [];
let stored: Record<string, unknown> | undefined;
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    return Promise.resolve(text.startsWith("SELECT balance_usd") && stored ? [stored] : []);
  },
}));

const now = new Date("2026-12-28T15:00:00Z");
const ago = (min: number, from = now) => new Date(from.getTime() - min * 60000).toISOString();
const row = (collector_machine: string | null, min: number, from = now) => ({ collector_machine, last_synced_at: ago(min, from), updated_at: ago(min, from) });
const accept = (id: string, machine: string | null, prev?: ReturnType<typeof row>, synced = now.toISOString()) => shouldAcceptAccountRow(id, machine, synced, prev, now);

describe("AI fleet row ownership", () => {
  it("lets only the box write box accounts, however old the row is", () => {
    for (const id of ["claude", "codex_biz2", "xultra"]) {
      expect(accept(id, "box", row("rogster", 1))).toBe(true);
      for (const m of ["studio", "rogster", "proled", null]) {
        expect(accept(id, m, row("box", 600))).toBe(false);
        expect(accept(id, m)).toBe(false);
      }
    }
  });
  it("protects fresh Studio rows and fails over after 20 minutes", () => {
    expect(accept("agy", "rogster", row("studio", 5))).toBe(false);
    expect(accept("agy", null, row("studio", 5))).toBe(false);
    expect(accept("agy", "rogster", row("studio", 21))).toBe(true);
    expect(accept("agy", "rogster", row("rogster", 1))).toBe(true);
    expect(accept("agy", "proled", row(null, 1))).toBe(true);
    expect(accept("agy", "studio", row("rogster", 0))).toBe(true);
  });
  it("does not let an owner replace its row with an older observation", () => {
    expect(accept("codex_plus", "studio", row("studio", 10), ago(60))).toBe(false);
    expect(accept("codex_plus", "studio", row("studio", 10), ago(10))).toBe(true);
    expect(accept("codex_plus", "studio", row("rogster", 1), ago(60))).toBe(true);
  });
  it("reads collector identity from legacy payloads", () => {
    expect(collectorOf({}, { machine_id: "ROGSTER" })).toBe("rogster");
    expect(collectorOf({ collector_machine: "box" }, { machine_id: "studio" })).toBe("box");
    expect(collectorOf({}, {})).toBeNull();
  });
});

describe("POST /api/ai-fleet", () => {
  beforeEach(() => { calls.length = 0; stored = undefined; process.env.INGEST_API_KEY = "k"; delete process.env.INGEST_HMAC_SECRET; });
  const post = async (body: unknown) => {
    const { POST } = await import("@/app/api/ai-fleet/route");
    const res = await POST(new Request("https://alena.example.com/api/ai-fleet", { method: "POST", headers: { authorization: "Bearer k" }, body: JSON.stringify(body) }));
    return res.json();
  };
  const writes = () => calls.filter((c) => /^\s*(INSERT|UPDATE)/.test(c.text));

  it("skips a legacy ROGSTER push over a fresh Studio row without any write", async () => {
    stored = row("studio", 1, new Date());
    expect(await post({ machine_id: "rogster", accounts: [{ account_id: "agy", name: "agy", status: "unknown" }, { account_id: "claude" }] }))
      .toMatchObject({ ok: true, upserted: 0, skipped: 2 });
    expect(writes()).toHaveLength(0);
  });
  it("stores the legacy machine_id as collector and clamps future clocks", async () => {
    expect(await post({ machine_id: "studio", accounts: [{ account_id: "agy", last_synced_at: "2999-01-01T00:00:00Z" }] })).toMatchObject({ upserted: 1, skipped: 0 });
    const insert = writes().find((c) => c.text.includes("INSERT INTO ai_fleet_accounts"))!;
    expect(insert.values).toContain("studio");
    expect(insert.values.some((v) => String(v).startsWith("2999"))).toBe(false);
  });
});
