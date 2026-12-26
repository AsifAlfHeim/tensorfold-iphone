import crypto from "node:crypto";
import { describe, expect, it } from "vitest";
import {
  buildApnsPayload,
  isApnsConfigured,
  isValidDeviceToken,
  normalizeP8,
  sendApnsAlert,
  signApnsJwt,
} from "@/lib/apns";

describe("apns helpers", () => {
  it("normalizes escaped newlines in PEM strings", () => {
    const escaped = "-----BEGIN PRIVATE KEY-----\\nABC\\n-----END PRIVATE KEY-----";
    expect(normalizeP8(escaped)).toBe("-----BEGIN PRIVATE KEY-----\nABC\n-----END PRIVATE KEY-----");
  });

  it("validates hex APNs device tokens", () => {
    expect(isValidDeviceToken("a".repeat(64))).toBe(true);
    expect(isValidDeviceToken("0123456789abcdefABCDEF".repeat(4))).toBe(true);
    expect(isValidDeviceToken("short")).toBe(false);
    expect(isValidDeviceToken("g".repeat(64))).toBe(false);
  });

  it("signs a verifiable ES256 JWT", () => {
    const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
    const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    const jwt = signApnsJwt(pem, "CCWNDUU6UA", "YSAS3BSKVC", 1700000000);
    const parts = jwt.split(".");
    expect(parts).toHaveLength(3);
    const header = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
    const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
    expect(header).toEqual({ alg: "ES256", kid: "CCWNDUU6UA" });
    expect(payload).toEqual({ iss: "YSAS3BSKVC", iat: 1700000000 });
    const ok = crypto.verify(
      "sha256",
      Buffer.from(`${parts[0]}.${parts[1]}`),
      { key: publicKey, dsaEncoding: "ieee-p1363" },
      Buffer.from(parts[2], "base64url")
    );
    expect(ok).toBe(true);
  });

  it("builds APNs alert payload with custom data", () => {
    const parsed = JSON.parse(
      buildApnsPayload({ title: "Alena", body: "Hello", badge: 1, sound: "default", data: { event_type: "test" } })
    );
    expect(parsed.aps).toEqual({ alert: { title: "Alena", body: "Hello" }, badge: 1, sound: "default" });
    expect(parsed.event_type).toBe("test");
  });

  it("returns unconfigured gracefully when env vars are missing", async () => {
    expect(isApnsConfigured({})).toBe(false);
    const res = await sendApnsAlert({ title: "T", body: "B" }, {});
    expect(res.configured).toBe(false);
    expect(res.sent).toBe(0);
    expect(res.error).toContain("APNs not configured");
  });
});
