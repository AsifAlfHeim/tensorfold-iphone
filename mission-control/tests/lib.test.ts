import { describe, expect, it, beforeEach } from "vitest";
import { authorize, makeSession, parseSignatureHeader, signBody, verifySession, verifySignature } from "@/lib/auth";
import { buildForward, DEFAULT_GROK_WEBHOOK } from "@/lib/forward";
import { computeFailover } from "@/lib/failover";
import { buildPacket, packetToMarkdown } from "@/lib/packets";

const req = (headers: Record<string, string>) => new Request("https://x.test/api", { method: "POST", headers });

describe("signatures", () => {
  it("round-trips and rejects tampering / stale timestamps", () => {
    const h = signBody("s", '{"a":1}', 1000);
    expect(parseSignatureHeader(h)).toMatchObject({ t: 1000 });
    expect(verifySignature("s", h, '{"a":1}', 1000)).toBe(true);
    expect(verifySignature("s", h, '{"a":2}', 1000)).toBe(false);
    expect(verifySignature("other", h, '{"a":1}', 1000)).toBe(false);
    expect(verifySignature("s", h, '{"a":1}', 1000 + 301)).toBe(false);
    expect(parseSignatureHeader("garbage")).toBeNull();
  });
});

describe("authorize", () => {
  beforeEach(() => {
    process.env.INGEST_API_KEY = "key123";
    process.env.INGEST_HMAC_SECRET = "hsec";
    process.env.SESSION_SECRET = "sess";
  });
  it("accepts bearer, hmac; rejects missing/wrong", () => {
    expect(authorize(req({ authorization: "Bearer key123" }), "", { ingest: true })).toBe(true);
    expect(authorize(req({ authorization: "Bearer nope" }), "", { ingest: true })).toBe(false);
    expect(authorize(req({}), "", { ingest: true })).toBe(false);
    expect(authorize(req({ "x-signature": signBody("hsec", "{}") }), "{}", { ingest: true })).toBe(true);
    expect(authorize(req({ "x-signature": signBody("hsec", "{}") }), "{x}", { ingest: true })).toBe(false);
  });
  it("session cookie works for reads only", () => {
    const c = { cookie: `mc_session=${makeSession()}` };
    expect(authorize(req(c))).toBe(true);
    expect(authorize(req(c), "", { ingest: true })).toBe(false);
    expect(verifySession(makeSession(1), 10 ** 10)).toBe(false);
    expect(verifySession("1.bad")).toBe(false);
  });
});

describe("grok forward", () => {
  it("builds the test event with bearer and stripe-style signature", () => {
    const f = buildForward("test", undefined, { GROK_WEBHOOK_TOKEN: "tok", GROK_WEBHOOK_SECRET: "sec" } as never, 42);
    expect(f.url).toBe(DEFAULT_GROK_WEBHOOK);
    expect(JSON.parse(f.body)).toEqual({ event_type: "test" });
    expect(f.headers.authorization).toBe("Bearer tok");
    expect(f.headers["x-signature"]).toBe(signBody("sec", f.body, 42));
    expect(f.headers["x-signature"]).toMatch(/^t=42,v1=[0-9a-f]{64}$/);
  });
  it("bearer only", () => {
    const f = buildForward("test", undefined, { GROK_WEBHOOK_TOKEN: "t" } as never);
    expect(f.mode).toBe("bearer");
    expect(f.headers["x-signature"]).toBeUndefined();
  });
});

describe("failover", () => {
  const now = Date.now();
  const beat = (machine_id: any, ageS: number, gaming_mode = false) => ({
    machine_id, gaming_mode, last_seen: new Date(now - ageS * 1000),
  });
  it("studio leads when fresh", () => {
    const r = computeFailover([beat("studio", 5), beat("rogster", 5), beat("proled", 5)], now);
    expect(r.leader).toBe("studio");
    expect(r.states).toEqual({ studio: "leader", rogster: "standby", proled: "standby" });
  });
  it("rogster in gaming mode is skipped; proled takes over", () => {
    const r = computeFailover([beat("studio", 300), beat("rogster", 5, true), beat("proled", 5)], now);
    expect(r.leader).toBe("proled");
    expect(r.states.rogster).toBe("gaming");
    expect(r.states.studio).toBe("offline");
  });
  it("no leader when all down", () => {
    expect(computeFailover([], now).leader).toBeNull();
  });
});

describe("packets", () => {
  it("renders markdown and json", () => {
    const p = buildPacket({ symbol: "NVDA", headline: "Beats", score: 0.8, predicted_move_pct: 3, scored_by: "deepseek" }, { price: 1 });
    expect(p.schema).toBe("alena.event_packet.v1");
    const md = packetToMarkdown(p);
    expect(md).toContain("# Event Packet: NVDA — Beats");
    expect(md).toContain("deepseek");
    expect(md).toContain("## Market context");
  });
});
