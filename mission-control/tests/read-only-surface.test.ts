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

// Everything that ships, so a new directory is scanned without editing this file. Tests are excluded because
// they name the forbidden actions; the lockfile is covered by the manifest check.
const sources = globSync("**/*.{swift,py,ts,tsx,mts,cts,js,jsx,mjs,cjs,sql,sh,plist,entitlements,json,toml,yml,yaml}", {
  cwd: root,
  exclude: ["**/node_modules", "**/.next", "**/.build", "**/build", "**/vendor", "**/*.xcodeproj", "**/__pycache__",
    "**/tests", "Tests", "UITests", "**/package-lock.json", "**/*.tsbuildinfo"],
}).sort();
const read = (file: string) => readFileSync(root + file, "utf8");

/** Drops whole-line and block comments by language, so "#" and glob strings in one language never hide code in another. */
function stripComments(file: string, code: string) {
  if (/\.(?:py|sh|toml|ya?ml)$/.test(file)) return code.replace(/^\s*#.*$/gm, "");
  if (file.endsWith(".sql")) return code.replace(/^\s*--.*$/gm, "");
  if (/\.(?:json|plist|entitlements)$/.test(file)) return code;
  return code.replace(/^\s*\/\/.*$/gm, "").replace(/(^|[\s{(,;])\/\*[\s\S]*?\*\//g, "$1");
}

const qualifier = "(?:all|open|the|an?|new|stocks?|options?|limit|market|crypto|stop|loss|trailing|bracket|oco|spread|multi|leg|buy|sell|equity|equities|broker(?:age)?|robinhood)";
// Catch broker actions inside existing routes, services and UI. Side fields,
// simulated option legs, trade history and SQL ORDER BY are observations.
const forbidden = {
  broker: /robinhood\.com|robinhood:\/\/|robin[_-]?stocks|robinhood[_-]?(?:api|client|sdk|mcp)|(?:from|import)\s+["']?robinhood\b|<string>robinhood<\/string>/i,
  sdk: /\b(?:alpaca[_-]trade[_-]api|alpaca\.trading|TradingClient|ib_insync|ib_async|ibapi|ccxt|pyrh|tastytrade|webull|schwab[_-]?(?:py|api|client)|SnapTrade)\b/i,
  endpoint: /\/(?:orders?|trading|buy|sell|execute[-_]trade)(?:[/?."'`]|$)/i,
  order: new RegExp(`(?:place|submit|send|create|execute|cancel|replace|modify|edit|update|delete|amend|preview|review)[_ -]*(?:${qualifier}[_ -]*){0,4}orders?(?![a-z])`, "i"),
  trade: /(?:execute|submit|place)[_ -]*trades?\b|(?:close|liquidate|flatten)[_ -]*(?:all[_ -]*)?positions?\b|(?:buy|sell)[_ -]*(?:stock|shares?|options?|crypto)\b/i,
  call: /\b(?:buy|sell|order|order_(?:buy|sell)_\w+|trade(?!\(s\)))\s*\(/i,
  button: /\b(?:Button|Label|Link|Text|Menu)\s*\(\s*"(?:buy|sell|trade|flatten|liquidate)(?: now| all)?"|<(?:button|a|Link)\b[^<]*>\s*(?:buy|sell|trade|flatten|liquidate)(?: now| all)?\s*</i,
};

// Every host the code names. A new one needs a read-only review here first.
const hosts = new Set([
  // Alena, its fleet dashboards and notification or planning webhooks.
  "alena-mission-control-asif-alf-heim.vercel.app", "alena-mission-control.vercel.app", "live-minimap-ak.fly.dev",
  "pocket-fleet-suggest.vercel.app", "relay.example.com", "api2.cursor.sh", "api.push.apple.com",
  "api.sandbox.push.apple.com", "api.pushover.net", "www.apple.com", "127.0.0.1", "localhost",
  // Quotes, news and calendars.
  "query1.finance.yahoo.com", "query2.finance.yahoo.com", "finnhub.io", "ws.finnhub.io", "api.benzinga.com",
  "stream.data.alpaca.markets", "api.tradier.com", "ws.tradier.com",
  // AI usage and sign-in pages.
  "claude.ai", "chatgpt.com", "auth.openai.com", "aistudio.google.com", "gemini.google.com", "accounts.google.com",
  "platform.deepseek.com", "api.deepseek.com", "api.anthropic.com", "www.perplexity.ai", "x.com",
]);
// Tradier and Alpaca also trade, so only their market-data paths are allowed.
const marketDataOnly = /(?:tradier\.com(?!\/v1\/markets\/)|alpaca\.markets(?!\/v2\/['"`]))/i;

/** Rule names only: a matched line could contain a private webhook path. */
function violations(file: string, source: string): string[] {
  const code = stripComments(file, source);
  const found: string[] = Object.entries(forbidden).filter(([, re]) => re.test(code)).map(([rule]) => rule);
  for (const [, host] of code.matchAll(/\b(?:https?|wss?):\/\/([a-z0-9.-]+)/gi)) {
    if (!hosts.has(host.toLowerCase())) found.push("unreviewed host " + host);
  }
  if (marketDataOnly.test(code)) found.push("broker path");
  // An additional iOS network client could bypass MissionControlClient. Review hand-off is local Bonjour, device to device.
  if (file.endsWith(".swift")) {
    if (/\b(?:URLSession|URLRequest|NSURLConnection)\b/.test(code) && !/^Sources\/MissionControl\/(?:MissionControl|FleetManager)Client\.swift$/.test(file)) found.push("network client");
    if (/\bNWConnection\b/.test(code) && file !== "Sources/MissionControl/FleetReviewHandoff.swift") found.push("network client");
  }
  return found;
}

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

  it("has no server entry point outside the reviewed API folder", () => {
    const web = sources.filter((f) => f.startsWith("mission-control/"));
    expect(web.filter((f) => /\/(?:route|middleware|proxy)\.[cm]?[jt]sx?$/.test(f) && !f.startsWith("mission-control/app/api/"))).toEqual([]);
    expect(web.filter((f) => /\/pages\/api\//.test(f) || /["']use server["']/.test(read(f)))).toEqual([]);
  });

  it.each([
    ["web routes", "mission-control/app/api/"], ["web pages", "mission-control/app/"], ["web components", "mission-control/components/"],
    ["web services", "mission-control/lib/"], ["database", "mission-control/db/"], ["iOS app", "Sources/"],
    ["iOS settings", "Resources/"], ["Live Activity", "AlenaLiveActivity/"], ["watcher", "watcher/"], ["everything", ""],
  ])("keeps broker integrations and trading actions out of %s", (_, prefix) => {
    const files = sources.filter((f) => f.startsWith(prefix));
    expect(files.length).toBeGreaterThan(0);
    expect(files.flatMap((f) => violations(f, read(f)).map((v) => f + " (" + v + ")"))).toEqual([]);
  });

  it("installs no package beyond the reviewed web and watcher dependencies", () => {
    const web = JSON.parse(read("mission-control/package.json"));
    expect(Object.keys(web.dependencies).sort()).toEqual(["@neondatabase/serverless", "next", "react", "react-dom"]);
    const watcher = read("watcher/pyproject.toml").match(/^dependencies\s*=\s*\[([^\]]*)\]/m)?.[1] ?? "";
    expect([...watcher.matchAll(/["']([\w-]+)/g)].map((m) => m[1]).sort()).toEqual(["httpx", "tzdata", "websockets"]);
    expect(read("Package.swift")).not.toMatch(/\.package\s*\(/);
    expect(read("project.yml")).not.toMatch(/^packages:/m);
  });

  it("lets the iOS app call only reviewed endpoints and never write the brokerage mirror", () => {
    const allowed = new Set(Object.entries(reviewed).flatMap(([methods, paths]) => paths.flatMap((p) => methods.split(" ").map((m) => m + " " + p))));
    const calls = sources.filter((f) => f.endsWith(".swift")).flatMap((f) =>
      [...stripComments(f, read(f)).matchAll(/"\/api\/([^"?]*)[^"]*"(?:,\s*(?:method:\s*)?"([A-Z]+)")?/g)]
        .map(([, path, method = "GET"]) => method + " " + path.replace(/^ticker\/.+/, "ticker/[symbol]")));
    expect(calls).toEqual(expect.arrayContaining(["GET portfolio", "GET positions", "GET portfolio/history"]));
    expect(calls.filter((c) => !allowed.has(c))).toEqual([]);
    expect(calls.filter((c) => / (?:portfolio|positions)$/.test(c) && !c.startsWith("GET "))).toEqual([]);
  });

  // A scanner that never fires proves nothing, so exercise each rule on a sample.
  it.each([
    ["order", "a.ts", "await placeOrder(leg)"], ["order", "a.py", "client.submit_limit_order(x)"],
    ["order", "a.swift", "func cancelAllOpenOrders() {}"], ["order", "a.ts", "tools: ['place_equity_order']"],
    ["order", "a.ts", "const n = 'Modify order'"], ["order", "a.ts", "placeBracketOrder()"],
    ["order", "a.ts", "class A {\n  #placeOrder() {}\n}"], ["order", "a.ts", "const a = '*/*'; cancelOrder(id); const b = '*/*';"],
    ["broker", "a.py", "import robin_stocks.robinhood as r"], ["broker", "Info.plist", "<string>robinhood</string>"],
    ["sdk", "a.py", "from alpaca.trading.client import TradingClient"], ["endpoint", "a.ts", "post(base + '/v2/orders')"],
    ["trade", "a.swift", "liquidateAllPositions(account)"], ["trade", "a.swift", "closePosition(id)"], ["trade", "a.ts", "executeTrade(t)"],
    ["call", "a.py", "r.order_buy_market('SPY', 1)"], ["call", "a.ts", "broker.sell(1)"],
    ["button", "a.swift", 'Button("Buy") {}'], ["button", "a.tsx", '<button className="x">Sell now</button>'],
    ["unreviewed host broker.invalid", "a.ts", "fetch('https://broker.invalid/v1')"],
    ["broker path", "a.py", "post('https://api.tradier.com/v1/accounts/1')"],
    ["broker path", "a.py", "connect('wss://stream.data.alpaca.markets/v1/trade')"],
    ["network client", "Sources/UI/A.swift", "URLSession.shared.data(for: r)"],
    ["network client", "Sources/UI/A.swift", "NWConnection(to: endpoint, using: .tls)"],
  ])("flags %s in %s: %s", (rule, file, code) => {
    expect(violations(file, code)).toContain(rule);
  });

  it.each([
    ["a.ts", "db`SELECT * FROM portfolio_trades ORDER BY opened_at`"], ["a.ts", "legs: [{ side: 'buy', qty: 1 }]"],
    ["a.ts", "// never place orders\nconst x = 1;"], ["a.ts", "/** Cancel order: not supported. */\nconst x = 1;"],
    ["a.py", "# no broker or order code\nx = 1"], ["a.swift", 'Text("Trade Recap")'], ["a.ts", "reorderSections(prefs.order)"],
  ])("allows observations in %s: %s", (file, code) => {
    expect(violations(file, code)).toEqual([]);
  });
});
