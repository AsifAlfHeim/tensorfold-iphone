import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import * as r from "@/lib/round10";
import { computeSystemHealth } from "@/lib/aiFleet";
const src = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

describe("QW1 demo/live identity + no trade cap copy", () => {
  it("demo never shows LIVE", () => {
    const b = r.dataModeBadge(r.dataModeOf({ source: "sample" }), 1000, 9000);
    expect(b.text).toBe("DEMO · Updated 8s ago"); expect(b.cls).toBe("demo");
    expect(r.dataModeOf(null)).toBe("demo");
  });
  it("live freshness + stale", () => {
    expect(r.dataModeBadge("live", 0, 8000).text).toBe("LIVE · Updated 8s ago");
    expect(r.dataModeBadge("live", 0, 120_001).text).toBe("LIVE · Stale 2m");
  });
  it("trades label has no denominator", () => {
    expect(r.tradesTodayLabel(3)).toBe("Trades today: 3");
    for (const f of ["components/PositionsRisk.tsx", "components/SessionRecap.tsx", "components/RiskPreservationLadder.tsx", "components/DashboardShell.tsx"])
      expect(src(f)).not.toMatch(/daily_trades\.limit\}|trades left|\/\{g\.trades\.limit\}/);
    expect(src("components/DashboardShell.tsx")).toContain('data-testid="data-mode"');
  });
});

describe("QW2 position + greeks layout", () => {
  it("ticker/P&L top row and 2x2 greeks with units", () => {
    expect(src("components/PositionsRisk.tsx")).toContain("pos-top");
    expect(src("app/globals.css")).toMatch(/\.pos-top \.sym,\.pos-top \.pnl\{white-space:nowrap;flex-shrink:0\}/);
    const g = src("components/GreeksMeter.tsx");
    expect(g).toContain("greeks-2x2"); expect(g).toContain('"Theta"'); expect(g).toContain("modeled session decay"); expect(g).toContain("daily theta");
    const h = src("components/HouseMoneyTracker.tsx");
    expect(h).toContain("Cost-basis recovery"); expect(h).toContain("Remaining capital at risk"); expect(h).toContain("Proposed trim"); expect(h).toContain("Executed trim");
  });
});

describe("QW3 authoritative risk + 0DTE closeout", () => {
  it("floor and distance are distinct", () => {
    const s = r.riskSummary({ dayStartEquity: 1000, netPnl: -100, openStressLoss: 200 })!;
    expect(s.limitUsd).toBe(250); expect(s.floorUsd).toBe(750); expect(s.distanceToFloor).toBe(150);
    expect(s.stressExceedsBuffer).toBe(true); expect(s.breached).toBe(false);
    expect(r.riskSummary({ dayStartEquity: 1000, netPnl: -250 })!.breached).toBe(true);
    expect(r.riskSummary({ dayStartEquity: null })).toBeNull();
  });
  it("0DTE-only countdown", () => {
    const now = new Date("2026-12-28T17:00:00Z");
    expect(r.zeroDteCloseout([{ dte: 5 }], now).label).toBe("No 0DTE due today");
    const z = r.zeroDteCloseout([{ dte: 0 }, { expiration: "2027-01-15" }], now);
    expect(z.due).toBe(1); expect(z.label).toMatch(/^0DTE Closeout · 1 due by/); expect(z.swingLabel).toBe("1 overnight eligible");
    expect(r.isZeroDte({ expiration: "2026-12-28" }, now)).toBe(true);
    expect(r.RISK_PREF_NOTE).toMatch(/25% daily equity-loss limit stays fixed/);
    expect(src("components/DailyControlPanel.tsx")).toContain("RISK_PREF_NOTE");
  });
});

describe("QW4 portfolio sub-views", () => {
  it("parses/persists views and maps sections", () => {
    expect(r.parsePortfolioView("journal")).toBe("journal");
    expect(r.parsePortfolioView("?view=analytics")).toBe("analytics");
    expect(r.parsePortfolioView("bogus")).toBe("live");
    expect(r.viewForSection("blotter")).toBe("journal");
    expect(r.viewForSection("ladder")).toBe("analytics");
    const p = src("app/page.tsx");
    for (const g of ["live", "analytics", "journal"]) expect(p).toContain(`data-pfgroup="${g}"`);
    expect(p).toContain('data-section="blotter" className="full-width"');
    expect(src("components/DashboardShell.tsx")).toContain("PORTFOLIO_VIEW_KEY");
  });
  it("dedupes lifecycle events and leads with sample size", () => {
    const e = [{ symbol: "SPY", kind: "open", at: "2026-12-28T15:00:00Z" }, { symbol: "spy", kind: "open", at: "2026-12-28T15:00:30Z" }, { symbol: "SPY", kind: "close", at: "2026-12-28T15:00:00Z" }];
    expect(r.dedupeEvents(e)).toHaveLength(2);
    expect(r.scorecardSampleLabel(1, 100)).toBe("1 closed · 100% win (small sample)");
  });
});

describe("QW5 market chart clarity", () => {
  it("labels and layers", () => {
    expect(r.confidenceLabel(58.2)).toBe("Confidence 58");
    expect(r.priceLabels(600.1, 599.9).map((x) => x.label)).toEqual(["Last quote", "Last candle close"]);
    expect(r.priceLabels(600, 600)).toHaveLength(1);
    expect(r.DEFAULT_LAYERS).not.toContain("orb");
    expect(r.expectedMoveLabel({ price: 600, move: 4.1, pct: 0.68, upper: 604.1, lower: 595.9, source: "Est. HV", iv: null }))
      .toBe("Expected move · To close · HV estimate · ±$4.10 (0.68%) · 1σ");
    expect(r.SPLIT_LAYOUTS.map(r.splitLayoutLabel)).toEqual(["1-up", "2-up", "4-up"]);
    expect(r.optionsHeading("spy")).toBe("SPY options"); expect(r.optionsHeading(null)).toBe("All open positions");
    const mc = src("components/MarketChart.tsx");
    expect(mc).toMatch(/orb: false, sr: false, em: false, alerts: false/);
    expect(src("components/ConfluenceBadge.tsx")).toContain("confidenceLabel(r.score)");
    expect(src("components/MultiChartSplitView.tsx")).not.toContain("Single chart");
  });
});

describe("QW6 bottom clearance + lone card", () => {
  it("odd trailing card spans", () => {
    expect(r.loneCardSpan(2, 3)).toBe(true); expect(r.loneCardSpan(1, 2)).toBe(false);
    const css = src("app/globals.css");
    expect(css).toMatch(/:last-child:nth-child\(odd\)/); expect(css).toMatch(/padding-bottom:calc\(120px/);
  });
});

describe("QW7 equity auto-scale", () => {
  it("domain ignores distant milestones", () => {
    const [lo, hi] = r.equityDomain([900, 1000])!;
    expect(hi).toBeLessThan(1100); expect(lo).toBeGreaterThan(800);
    expect(r.milestoneStrip(1000, [5000, 2000]).next).toBe(2000);
    expect(src("components/EquityCurve.tsx")).not.toMatch(/vals\.push\(Number\(m\.value\)\)/);
  });
});

describe("QW8 severity, fleet, watchlist, search, news", () => {
  it("severity by operational impact", () => {
    expect(r.healthSeverity({ tradingCritical: true })).toBe("red");
    expect(r.healthSeverity({ reauth: true })).toBe("amber");
    expect(r.healthSeverity(null)).toBe("green");
    expect(src("lib/aiFleet.ts")).not.toMatch(/name: "AI Accounts", level: "red"/);
    expect(src("app/globals.css")).toMatch(/\.health-jump\{background:#22d3ee!important;color:#05050a/);
  });
  it("clean failover copy", () => {
    expect(r.failoverCopy({ studio: "leader", rogster: "gaming", proled: "offline" })).toBe("Active: Studio · Backup: PROLED (optional standby) · ROGSTER paused (gaming)");
    expect(src("components/FleetCards.tsx")).not.toContain("GAMING.flag");
    expect(src("components/AiFleetPanel.tsx")).toContain("Net After AI · 30d");
  });
  it("watchlist/search/news polish", () => {
    expect(r.addToggleLabel(true)).toBe("Cancel"); expect(r.addToggleLabel(false)).toBe("+ Add");
    expect(r.historyPriceLabel({ legs: [{}, {}], net_type: "credit" })).toBe("Credit");
    expect(r.historyPriceLabel({ instrument_type: "option" })).toBe("Mark");
    expect(r.newsMoveLabel("15m", -0.64, 12)).toBe("15m · Underlying −0.64% · n=12");
    expect(src("components/CommandSearch.tsx")).not.toContain("Preview in Payoff Lab");
    expect(src("components/WatchlistTab.tsx")).toContain("1D / Today");
  });
  it("PROLED stays optional", () => { expect(typeof computeSystemHealth).toBe("function"); expect(src("lib/aiFleet.ts")).toMatch(/optional/); });
});
