import { Suspense } from "react";
import { DashboardShell } from "@/components/DashboardShell";
import { formatLabel } from "@/components/format";
import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/auth";
import { sql } from "@/lib/db";
import { LABEL, computeFailover } from "@/lib/failover";
import { failoverCopy } from "@/lib/round10";
import { orderFocus, toFocusItem } from "@/lib/focus";
import { leaderboardQuery, orderQuotes } from "@/lib/queries";
import { ensureDecisionsSchema, ensureFocusSchema, ensureMarketBarsSchema, ensureMarketSchema, ensurePortfolioHistorySchema, ensurePortfolioSchema, ensurePositionsSchema, ensureShadowClean, ensureTelemetrySchema } from "@/lib/migrate";
import { normalizePositionRow,mergePositions } from "@/lib/options";
import { watchlistSymbols } from "@/lib/watchlist";
import { loadWatchlist } from "@/lib/watchlistData";
import { etClock } from "@/lib/marketCalendar";
import { withLiveFallback } from "@/lib/marketLive";
import { isStalePositionRow, loadPortfolio, snapshotView } from "@/lib/portfolioData";
import { CopyButtons } from "@/components/CopyButtons";
import { FleetCards } from "@/components/FleetCards";
import { FocusSection } from "@/components/FocusSection";
import { MarketView } from "@/components/MarketView";
import { WatchlistTab } from "@/components/WatchlistTab";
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
import { AnalyticsBreakdown } from "@/components/AnalyticsBreakdown";
import { NewsAccuracyPanel } from "@/components/NewsAccuracyPanel";
import { MultiChartSplitView } from "@/components/MultiChartSplitView";
import { DeskBlotter } from "@/components/DeskBlotter";
import { GrowthMilestoneTracker } from "@/components/GrowthMilestoneTracker";
import { TradeRecapCard } from "@/components/TradeRecapCard";
import { WeeklyScorecard } from "@/components/WeeklyScorecard";
import { PortfolioRiskSummary } from "@/components/PortfolioRiskSummary";
import { GrokBotPnLCard } from "@/components/GrokBotPnLCard";
import { ago, isVix, type Row } from "@/components/format";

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

  // Stream the glance independently of history, scorecard and fleet queries.
  await ensurePortfolioSchema();
  const db=sql();
  const rows=await db`SELECT * FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1` as Row[];
  const {account,risk}=snapshotView(rows[0]);
  return <main><DashboardShell account={plain(account)} risk={plain(risk)}>
    <Suspense fallback={<div className="banner">Loading positions…</div>}><Sections/></Suspense>
  </DashboardShell></main>;
}

async function Sections() {
  await Promise.all([ensureTelemetrySchema(),ensureFocusSchema(),ensureShadowClean(),ensureMarketSchema(),
    ensurePositionsSchema(),ensureDecisionsSchema(),ensurePortfolioHistorySchema(),ensureMarketBarsSchema()]);
  const db=sql();
  const [pf,scorecard,watchlist,briefs,control,history,closes]=await Promise.all([
    loadPortfolio({decisions:true}),loadScorecard().catch(()=>null),loadWatchlist().then(load=>watchlistSymbols(load)),
    loadBriefs({limit:30}).catch(()=>null),loadControl().catch(()=>null),
    db`SELECT strategy_id,symbol,side,qty,entry_price,exit_price,pnl,closed_at FROM shadow_trades WHERE UPPER(symbol) IN ('SPY','QQQ') AND closed_at IS NOT NULL ORDER BY closed_at,id`.catch(()=>null),
    db`SELECT DISTINCT ON (symbol) symbol,close,ts FROM market_bars WHERE close>0 ORDER BY symbol,ts DESC`.catch(()=>[])
  ]);
  const [beats, rawMarket, rawPositions, board, packets, catalysts, focus] = (await Promise.all([
    db`SELECT * FROM machine_heartbeats`, db`SELECT * FROM market_snapshots ORDER BY symbol`,
    db`SELECT * FROM position_monitors WHERE status = 'open' ORDER BY symbol`, leaderboardQuery(),
    db`SELECT id, title, symbol, packet_json, packet_md, created_at FROM event_packets ORDER BY created_at DESC LIMIT 10`,
    db`SELECT * FROM news_catalysts ORDER BY published_at DESC LIMIT 12`,
    db`SELECT * FROM focus_items ORDER BY updated_at DESC LIMIT 100`,
  ])) as Row[][];
  const market = await withLiveFallback(rawMarket).catch(() => rawMarket);
  const positions = rawPositions.filter(row=>!isStalePositionRow(row,etClock(new Date()).date)).map(row=>normalizePositionRow(row));
  const fo = computeFailover(beats as never[]);
  const focusItems = orderFocus(focus.map(toFocusItem));

  return (
    <>
      <div data-space="Trade">
      <div data-section="positions"><PositionsRisk lastClose={plain(Object.fromEntries((closes as Row[]).map(r=>[String(r.symbol).toUpperCase(),{price:Number(r.close),ts:r.ts}])))} initialPositions={plain(positions)} initialMarket={plain(orderQuotes(market))} initialRisk={plain(pf.risk)} initialOpenPositions={plain(pf.open_positions)} initialUnderlyingQuotes={plain(pf.underlying_quotes ?? {})} initialAccount={plain(pf.account)} /></div>
      <div data-section="briefs"><DailyBriefs initial={plain(briefs)} /></div>
      <div data-section="control"><DailyControlPanel initial={plain(control)} /></div>
      <div data-section="focus"><FocusSection items={focusItems} market={plain(market)} catalysts={plain(catalysts)} /></div>
      </div>
      <div data-space="Portfolio">
      <div data-pfgroup="live" className="pf-group"><div data-section="pf-live"><GrokBotPnLCard pnl={plain(pf.grok_bot_pnl)} /><PortfolioRiskSummary initialAccount={plain(pf.account)} initialRisk={plain(pf.risk)} initialPositions={plain(mergePositions(positions,pf.open_positions??[]))} />
        <PositionsRisk sectionId="pf-positions" lastClose={plain(Object.fromEntries((closes as Row[]).map(r=>[String(r.symbol).toUpperCase(),{price:Number(r.close),ts:r.ts}])))} initialPositions={plain(positions)} initialMarket={plain(orderQuotes(market))} initialRisk={plain(pf.risk)} initialOpenPositions={plain(pf.open_positions)} initialUnderlyingQuotes={plain(pf.underlying_quotes ?? {})} initialAccount={plain(pf.account)} /></div></div>
      <div data-pfgroup="analytics" className="pf-group">
      <div data-section="portfolio"><section className="card" id="portfolio"><h2>Portfolio · Analytics</h2><EquityCurve /><h3>P&amp;L Calendar</h3><PortfolioCalendar /><AnalyticsBreakdown /></section><GrowthMilestoneTracker equity={pf.account?.total_equity ?? null} /></div>
      <div data-section="ladder"><RiskPreservationLadder initialAccount={plain(pf.account)} /></div>
      <div data-section="analytics"><WeeklyScorecard /></div>
      </div>
      <div data-pfgroup="journal" className="pf-group">
      <div data-section="blotter" className="full-width"><DeskBlotter /></div>
      <div data-section="recap"><details className="card recap-collapse" open><summary>Trade Recap</summary><SessionRecap pf={plain(pf)} openCount={mergePositions(positions,pf.open_positions??[]).length} /><TradeRecapCard trades={plain(pf.trades ?? [])} /></details></div>
      <div data-section="feed"><h2 className="lifecycle-h">Trade Lifecycle / Decisions</h2><TradeFeed trades={plain(pf.trades)} /></div>
      <div data-section="decisions"><DecisionLog initial={plain(pf.decisions ?? [])} /><StrategyScorecard initial={plain(scorecard)} /></div>
      </div>
      </div>
      <div data-space="Lab">
      <div data-section="payoff"><OptionsPayoffVisualizer initialBuyingPower={pf.account?.buying_power ?? null} initialEquity={pf.account?.total_equity} initialPositions={plain(positions)} initialOpenPositions={plain(pf.open_positions)} initialMarket={plain(orderQuotes(market))} /></div>
      <div data-section="scorecard"><WeeklyScorecard /><StrategyScorecard initial={plain(scorecard)} /></div>
      <div data-section="shadow"><ShadowLab history={plain(history as Row[]|null)} board={plain(board.filter((r) => !isVix(r)))} /></div>
      </div>
      <div data-space="Watchlist">
      <div data-section="watchlist"><WatchlistTab rows={plain(orderQuotes(market))} watchlist={watchlist} /></div>
      </div>
      <div data-space="Market">
      <div data-section="market"><MarketView rows={plain(orderQuotes(market))} watchlist={watchlist} positions={plain(positions)} openPositions={plain(pf.open_positions)} /><MultiChartSplitView rows={plain(orderQuotes(market))} watchlist={watchlist} vix={(()=>{const v=market.find((r)=>isVix(r));return v?.price!=null?Number(v.price):null})()} /></div>
      <div data-section="news"><section className="card" id="news"><h2>News &amp; catalysts</h2>
        <NewsAccuracyPanel initial={plain(catalysts)} />
        <h3>Event packets</h3>
        {packets.map((p) => (<div className="pk" key={p.id}><span>{formatLabel(p.title)}<small>{p.symbol ?? "MKT"} · {ago(p.created_at)}</small></span>
          <CopyButtons md={p.packet_md} json={JSON.stringify(p.packet_json, null, 2)} /></div>))}
        {!packets.length && <span className="dim">No packets</span>}</section></div>
      </div>
      <div data-space="Fleet">
      <div data-section="fleet"><div className="hd"><h1>Alena: Trade Companion</h1>
        <span className="dim">{fo.leader ? `Leader: ${LABEL[fo.leader]}` : "No leader"}{fo.degraded && fo.leader ? " (failover)" : ""}</span></div>
      <div className="dim small" data-testid="failover-copy">{failoverCopy(fo.states as never)}</div>
      <FleetCards beats={plain(beats)} states={fo.states as Record<string, string>} /></div>
      </div>
    </>
  );
}
