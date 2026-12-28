import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { THEMES, THEME_KEY, isTheme, themeBootScript } from "../components/ThemeSelector";
import { matchesHistoryFilter, sparkPath, etStamp } from "../components/WatchlistTab";
import { sessionBands, flatIndex } from "../components/MarketChart";
import { sessionAt } from "../components/LiveBits";

describe("round 6 web UI", () => {
  it("defines 5 pro themes persisted under alena.theme", () => {
    expect(THEMES.map((t) => t.id)).toEqual(["oled", "obsidian", "emerald", "amber", "slate"]);
    expect(THEME_KEY).toBe("alena.theme");
    expect(isTheme("amber")).toBe(true); expect(isTheme("x")).toBe(false);
    expect(themeBootScript).toContain("alena.theme");
    const css = readFileSync("app/globals.css", "utf8");
    for (const [id, bg, card, acc] of [["oled", "#000000", "#0B0C0E", "#64D2FF"], ["obsidian", "#090D14", "#111824", "#38BDF8"], ["emerald", "#040F0D", "#0A1C18", "#34D399"], ["amber", "#0C0A07", "#17130D", "#F59E0B"], ["slate", "#0F141D", "#182130", "#818CF8"]])
      expect(css).toMatch(new RegExp(`html\\[data-theme="${id}"\\][^{]*\\{--bg:${bg};--card:${card};[^}]*--acc:${acc}`));
  });
  it("filters history by event and asset class", () => {
    const rows = [{ event_type: "viewed", asset_class: "stock" }, { event_type: "traded", asset_class: "multi_leg" }, { event_type: "viewed", asset_class: "crypto" }, { event_type: "traded", asset_class: "etf" }];
    const c = (f: Parameters<typeof matchesHistoryFilter>[1]) => rows.filter((r) => matchesHistoryFilter(r, f)).length;
    expect([c("all"), c("viewed"), c("traded"), c("options"), c("equities"), c("crypto")]).toEqual([4, 2, 2, 1, 2, 1]);
    expect(etStamp(new Date(Date.now() - 120000).toISOString())).toBe("2m ago");
    expect(sparkPath([1, 2, 3])).toMatch(/^M0\.0,/); expect(sparkPath([1])).toBe("");
  });
  it("builds session bands and the 3:20 PM flat marker", () => {
    const bars = [{ session: "pre" }, { session: "pre" }, { session: "regular" }, { session: "post" }];
    expect(sessionBands(bars)).toEqual([{ session: "pre", from: 0, to: 1 }, { session: "regular", from: 2, to: 2 }, { session: "post", from: 3, to: 3 }]);
    const ts = ["2026-12-21T20:15:00Z", "2026-12-21T20:20:00Z", "2026-12-21T20:25:00Z"].map((t) => ({ ts: t }));
    expect(flatIndex(ts)).toBe(1);
    expect(sessionAt(new Date("2026-12-21T15:00:00Z"))).toBe("regular");
    expect(sessionAt(new Date("2026-12-26T15:00:00Z"))).toBe("closed");
  });
});
