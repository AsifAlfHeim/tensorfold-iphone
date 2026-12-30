/// <reference types="vite/client" />
import { globSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

// Review new endpoints (including GET) and new verbs explicitly. Ingest, paper
// monitors, alerts and journal entries are legitimate writes to Alena.
const reviewed = {
  GET: [
    "analytics/breakdown", "blotter", "calendar", "fleet/lane-feed", "fleet/lanes", "fleet/status",
    "health-summary", "market/sparklines", "options/chain", "portfolio/calendar", "portfolio/history",
    "strategies/scorecard", "ticker/[symbol]",
  ],
  POST: ["ai-fleet/sync", "alerts", "alerts/test", "fleet/control", "login"],
  "GET POST": [
    "ai-fleet", "ai-fleet/reauth", "briefs", "catalysts", "control", "decisions", "devices", "fleet/alerts",
    "focus", "heartbeat", "history", "market", "market/bars", "market/internals", "news/accuracy", "packets",
    "portfolio", "scorecard/weekly", "shadow",
  ],
  "GET PUT": ["fleet/settings"],
  "GET POST PATCH": ["feedback", "positions"],
  "GET POST DELETE": ["fleet/reviews", "portfolio/cashflows", "watchlist"],
  "GET POST PATCH DELETE": ["price-alerts"],
};
const verbs = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"];
const routes = import.meta.glob<Record<string, unknown>>("../app/api/**/route.{ts,tsx,js,jsx}");
const root = fileURLToPath(new URL("../../", import.meta.url));

// Catch broker actions inside existing routes, services and UI. Side fields,
// simulated option legs, trade history and SQL ORDER BY are observations.
const forbidden = {
  broker: /robinhood\.com|robinhood:\/\/|robin[_-]?stocks|robinhood[_-]?(?:api|client|sdk|mcp)|(?:from|import)\s+["']?robinhood\b/i,
  endpoint: /\/(?:orders?|trading|buy|sell|execute[-_]trade)(?:[/?."'`]|$)/i,
  order: /(?:place|submit|send|create|execute|cancel|replace|modify|edit|update|delete|amend)[_ -]*(?:all[_ -]*)?(?:open|stock|option|limit|market|crypto|stop|equity)?[_ -]*order/i,
  trade: /(?:execute|submit|place)[_ -]*trade\b|(?:close|liquidate|flatten)[_ -]*positions?\b|(?:buy|sell)[_ -]*(?:stock|shares?|options?|crypto)\b/i,
  call: /\b(?:buy|sell|order|order_(?:buy|sell)_\w+|trade(?!\(s\)))\s*\(/i,
  button: /\b(?:Button|Label|Link|Text|Menu)\s*\(\s*"(?:buy|sell|trade|flatten|liquidate)(?: now| all)?"/i,
};

describe("read-only brokerage surface", () => {
  it("exposes only reviewed API paths and methods, including re-exports", async () => {
    const expected = Object.entries(reviewed).flatMap(([methods, paths]) => paths.map((p) => methods + " " + p));
    const actual = await Promise.all(Object.entries(routes).map(async ([file, load]) => {
      const exports = await load();
      const methods = verbs.filter((v) => v in exports);
      return methods.join(" ") + " " + file.slice("../app/api/".length, file.lastIndexOf("/"));
    }));
    expect(actual.sort()).toEqual(expected.sort());
  });

  it.each([
    ["web", "mission-control/{app/api,lib}/**/*.{ts,tsx,js,jsx}"],
    ["iOS", "{Sources,AlenaLiveActivity}/**/*.swift"],
    ["watcher", "watcher/*.py"],
  ])("keeps broker integrations and trading actions out of %s", (_, pattern) => {
    const files = globSync(pattern, { cwd: root });
    expect(files.length).toBeGreaterThan(0);
    const violations: string[] = [];
    for (const file of files) {
      const code = readFileSync(root + file, "utf8").replace(/\/\*[\s\S]*?\*\/|^\s*(?:\/\/|#).*$/gm, "");
      for (const [rule, re] of Object.entries(forbidden)) {
        if (re.test(code)) violations.push(file + " (" + rule + ")");
      }
      // An additional iOS network client could bypass MissionControlClient.
      if (file.endsWith(".swift") && !/^Sources\/MissionControl\/(?:MissionControl|FleetManager)Client\.swift$/.test(file)
          && /\b(?:URLSession|URLRequest|NSURLConnection)\b/.test(code)) violations.push(file + " (network client)");
    }
    expect(violations).toEqual([]);
  });
});
