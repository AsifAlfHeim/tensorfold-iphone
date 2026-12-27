import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/auth";
import { sql } from "@/lib/db";
import { LABEL, computeFailover } from "@/lib/failover";
import { orderFocus, toFocusItem } from "@/lib/focus";
import { leaderboardQuery, orderQuotes } from "@/lib/queries";
import { ensureDecisionsSchema, ensureFocusSchema, ensureMarketBarsSchema, ensureMarketSchema, ensurePortfolioHistorySchema, ensurePortfolioSchema, ensurePositionsSchema, ensureShadowClean, ensureTelemetrySchema } from "@/lib/migrate";
import { normalizePositionRow } from "@/lib/options";
import { watchlistSymbols } from "@/lib/watchlist";
import { loadWatchlist } from "@/lib/watchlistData";
import { loadPortfolio } from "@/lib/portfolioData";
import { TickerLink } from "@/components/TickerLink";
import { CopyButtons } from "@/components/CopyButtons";
import { FleetCards } from "@/components/FleetCards";
import { FocusSection } from "@/components/FocusSection";
import { MarketView } from "@/components/MarketView";
import { ShadowLab } from "@/components/ShadowLab";
import { PositionsRisk } from "@/components/PositionsRisk";
import { TradeFeed } from "@/components/TradeFeed";
import { EquityCurve } from "@/components/EquityCurve";
import { PortfolioCalendar } from "@/components/PortfolioCalendar";
import { DecisionLog } from "@/components/DecisionLog";
import { SessionRecap } from "@/components/SessionRecap";
import { OptionsPayoffVisualizer } from "@/components/OptionsPayoffVisualizer";
import { RiskPreservationLadder } from "@/components/RiskPreservationLadder";
import { StrategyScorecard } from "@/components/StrategyScorecard";
import { loadScorecard } from "@/lib/scorecard";
import { loadBriefs } from "@/lib/briefs";
import { loadControl } from "@/lib/control";
import { DailyBriefs } from "@/components/DailyBriefs";
import { DailyControlPanel } from "@/components/DailyControlPanel";
import { ago, isVix, n, type Row } from "@/components/format";

export const dynamic = "force-dynamic";

function Login({ err }: { err: boolean }) {
  return (
    <main><form className="card" method="post" action="/api/login" style={{ display: "grid", gap: 10, maxWidth: 320 }}>
      <h1>Alena: Trade Companion</h1>
      <input type="password" name="password" placeholder="Password" autoFocus required />
      <button>Unlock</button>{err && <span className="down">Wrong password</span>}
    </form></main>
  );
}

const plain = <T,>(v: T): T => JSON.parse(JSON.stringify(v));

export default async function Page({ searchParams }: { searchParams: Promise<{ err?: string }> }) {
  const jar = await cookies();
  if (!verifySession(jar.get(SESSION_COOKIE)?.value)) return <Login err={!!(await searchParams).err} />;

  await Promise.all([ensureTelemetrySchema(), ensurePortfolioSchema(), ensureFocusSchema(), ensureShadowClean(),
    ensureMarketSchema(), ensurePositionsSchema(), ensureDecisionsSchema(), ensurePortfolioHistorySchema(), ensureMarketBarsSchema()]);
  const db = sql();
  const pf = await loadPortfolio({ decisions: true });
  const scorecard = await loadScorecard().catch(() => null);
  const watchlist = watchlistSymbols(await loadWatchlist());
  const [briefs, control] = await Promise.all([loadBriefs({ limit: 30 }).catch(() => null), loadControl().catch(() => null)]);
  const [beats, market, rawPositions, board, packets, catalysts, focus] = (await Promise.all([
    db`SELECT * FROM machine_heartbeats`, db`SELECT * FROM market_snapshots ORDER BY symbol`,
    db`SELECT * FROM position_monitors WHERE status = 'open' ORDER BY symbol`, leaderboardQuery(),
    db`SELECT id, title, symbol, packet_json, packet_md, created_at FROM event_packets ORDER BY created_at DESC LIMIT 10`,
    db`SELECT * FROM news_catalysts ORDER BY published_at DESC LIMIT 8`,
    db`SELECT * FROM focus_items ORDER BY updated_at DESC LIMIT 100`,
  ])) as Row[][];
  const positions = rawPositions.map(normalizePositionRow);
  const fo = computeFailover(beats as never[]);
  const focusItems = orderFocus(focus.map(toFocusItem));

  return (
    <main>
      <div className="hd"><h1>Alena: Trade Companion</h1>
        <span className="dim">{fo.leader ? `Leader: ${LABEL[fo.leader]}` : "No leader"}{fo.degraded && fo.leader ? " (failover)" : ""}</span></div>
      <nav className="tabs">{[["fleet", "Fleet"], ["focus", "Focus"], ["briefs", "Game Plan"], ["control", "Control"], ["portfolio", "Portfolio"], ["ladder", "Ladder"], ["payoff", "Payoff"], ["positions", "Positions"], ["feed", "Trades"], ["decisions", "Decisions"], ["recap", "Recap"],
        ["market", "Market"], ["scorecard", "Scorecard"], ["shadow", "Shadow Lab"], ["news", "News"]].map(([id, l]) => <a key={id} href={`#${id}`}>{l}</a>)}</nav>
      <FleetCards beats={plain(beats)} states={fo.states as Record<string, string>} />
      <FocusSection items={focusItems} />
      <DailyBriefs initial={plain(briefs)} />
      <DailyControlPanel initial={plain(control)} />
      <section className="card" id="portfolio"><h2>Portfolio</h2><EquityCurve /><h3>P&amp;L Calendar</h3><PortfolioCalendar /></section>
      <RiskPreservationLadder initialAccount={plain(pf.account)} />
      <OptionsPayoffVisualizer initialPositions={plain(positions)} initialOpenPositions={plain(pf.open_positions)} initialMarket={plain(orderQuotes(market))} />
      <PositionsRisk initialPositions={plain(positions)} initialMarket={plain(orderQuotes(market))} initialRisk={plain(pf.risk)} initialOpenPositions={plain(pf.open_positions)} />
      <TradeFeed trades={plain(pf.trades)} />
      <DecisionLog initial={plain(pf.decisions ?? [])} />
      <SessionRecap pf={plain(pf)} openCount={positions.length} />
      <MarketView rows={plain(orderQuotes(market))} watchlist={watchlist} positions={plain(positions)} openPositions={plain(pf.open_positions)} />
      <StrategyScorecard initial={plain(scorecard)} />
      <ShadowLab board={plain(board.filter((r) => !isVix(r)))} />
      <section className="card" id="news"><h2>News &amp; catalysts</h2>
        {catalysts.map((c) => (<div className="pk" key={c.id}><span>{c.symbol ? <TickerLink symbol={c.symbol} /> : "MKT"} · {c.headline}
          <small>{c.scored_by ?? "unscored"} · score {n(c.score)} · move {c.predicted_move_pct === null ? "—" : `${n(c.predicted_move_pct, 1)}%`} · {ago(c.published_at)}</small></span></div>))}
        {!catalysts.length && <span className="dim">No headlines</span>}
        <h3>Event packets</h3>
        {packets.map((p) => (<div className="pk" key={p.id}><span>{p.title}<small>{p.symbol ?? "MKT"} · {ago(p.created_at)}</small></span>
          <CopyButtons md={p.packet_md} json={JSON.stringify(p.packet_json, null, 2)} /></div>))}
        {!packets.length && <span className="dim">No packets</span>}</section>
    </main>
  );
}
