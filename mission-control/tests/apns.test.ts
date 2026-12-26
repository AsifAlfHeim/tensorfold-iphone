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
    expect(normalizeP8(escaped)).toBe("-----BEGIN PRIVATE KEY-----\nABC\n-----END PRIVATE KEY-----\n");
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

  function verifyJwt(jwt: string, publicKey: crypto.KeyObject) {
    const parts = jwt.split(".");
    expect(parts).toHaveLength(3);
    const ok = crypto.verify(
      "sha256",
      Buffer.from(`${parts[0]}.${parts[1]}`),
      { key: publicKey, dsaEncoding: "ieee-p1363" },
      Buffer.from(parts[2], "base64url")
    );
    expect(ok).toBe(true);
  }

  it("signs a JWT from a space-flattened single-line PEM", () => {
    const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
    const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    const flattened = pem.trim().replace(/\s+/g, " ");
    expect(flattened.includes("\n")).toBe(false);
    expect(flattened.startsWith("-----BEGIN PRIVATE KEY----- ")).toBe(true);
    const jwt = signApnsJwt(flattened, "CCWNDUU6UA", "YSAS3BSKVC", 1700000000);
    verifyJwt(jwt, publicKey);
  });

  it("signs a JWT from a double-quoted PEM with literal \\n", () => {
    const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
    const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString().trim();
    const quoted = `"${pem.replace(/\n/g, "\\n")}"`;
    expect(quoted.startsWith('"')).toBe(true);
    expect(quoted.includes("\\n")).toBe(true);
    const jwt = signApnsJwt(quoted, "CCWNDUU6UA", "YSAS3BSKVC", 1700000000);
    verifyJwt(jwt, publicKey);
  });

  it("signs a JWT from raw base64 without PEM headers", () => {
    const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
    const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    const raw = pem
      .replace(/-----BEGIN [^-]+-----/, "")
      .replace(/-----END [^-]+-----/, "")
      .replace(/\s+/g, "");
    expect(raw.includes("BEGIN")).toBe(false);
    const jwt = signApnsJwt(raw, "CCWNDUU6UA", "YSAS3BSKVC", 1700000000);
    verifyJwt(jwt, publicKey);
  });
});
