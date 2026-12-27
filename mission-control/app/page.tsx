import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/auth";
import { sql } from "@/lib/db";
import { CHAIN, LABEL, computeFailover, type MachineId } from "@/lib/failover";
import { leaderboardQuery } from "@/lib/queries";
import { ensurePortfolioSchema, ensureTelemetrySchema } from "@/lib/migrate";
import { loadPortfolio } from "@/lib/portfolioData";
import { CopyButtons } from "@/components/CopyButtons";

export const dynamic = "force-dynamic";

type Row = Record<string, any>;
const n = (v: unknown, d = 2) => (v === null || v === undefined ? "–" : Number(v).toFixed(d));
const ago = (d: string | Date) => {
  const s = Math.max(0, Math.round((Date.now() - new Date(d).getTime()) / 1000));
  return s < 90 ? `${s}s` : s < 5400 ? `${Math.round(s / 60)}m` : `${Math.round(s / 3600)}h`;
};
const usd = (v: unknown) => (v === null || v === undefined ? "–" : `${Number(v) < 0 ? "-" : ""}$${Math.abs(Number(v)).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
const pnlCls = (v: unknown) => (v === null || v === undefined ? "" : Number(v) >= 0 ? "up" : "down");
const uptime = (s: unknown) => {
  if (s === null || s === undefined) return null;
  const t = Number(s), d = Math.floor(t / 86400), h = Math.floor((t % 86400) / 3600), m = Math.floor((t % 3600) / 60);
  return d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`;
};
const power = (b: Row) => {
  const st = (b.power_state ?? b.meta?.power_state) as string | null;
  const bat = b.battery_pct ?? b.meta?.battery_pct;
  if (!st && (bat === null || bat === undefined)) return null;
  if (st && /ac|plug|charg/i.test(st) && !/discharg/i.test(st)) return "AC";
  return `Battery${bat !== null && bat !== undefined ? ` ${Number(bat).toFixed(0)}%` : ""}`;
};
const tv = (b: Row, k: string) => b[k] ?? b.meta?.[k] ?? null;
const Meter = ({ pct, warn }: { pct: number; warn?: boolean }) => (
  <div className="meter"><span className={warn ? "hot" : ""} style={{ width: `${Math.min(100, Math.max(0, pct))}%` }} /></div>);

function Login({ err }: { err: boolean }) {
  return (
    <main><form className="card" method="post" action="/api/login" style={{ display: "grid", gap: 10, maxWidth: 320 }}>
      <h1>Mission Control</h1>
      <input type="password" name="password" placeholder="Password" autoFocus required />
      <button>Unlock</button>{err && <span className="down">Wrong password</span>}
    </form></main>
  );
}

export default async function Page({ searchParams }: { searchParams: Promise<{ err?: string }> }) {
  const jar = await cookies();
  if (!verifySession(jar.get(SESSION_COOKIE)?.value)) return <Login err={!!(await searchParams).err} />;

  await Promise.all([ensureTelemetrySchema(), ensurePortfolioSchema()]);
  const db = sql();
  const pf = await loadPortfolio();
  const [beats, market, positions, board, packets] = (await Promise.all([
    db`SELECT * FROM machine_heartbeats`, db`SELECT * FROM market_snapshots ORDER BY symbol`,
    db`SELECT * FROM position_monitors WHERE status = 'open' ORDER BY symbol`, leaderboardQuery(),
    db`SELECT id, title, symbol, packet_json, packet_md, created_at FROM event_packets ORDER BY created_at DESC LIMIT 10`,
  ])) as Row[][];
  const catalysts = (await db`SELECT * FROM news_catalysts ORDER BY published_at DESC LIMIT 8`) as Row[];
  const fo = computeFailover(beats as never[]);
  const by = new Map(beats.map((b) => [b.machine_id, b]));
  const px = new Map(market.map((m) => [m.symbol, Number(m.price)]));

  return (
    <main>
      <div className="hd"><h1>Mission Control</h1>
        <span className="dim">{fo.leader ? `Leader: ${LABEL[fo.leader]}` : "NO LEADER"}{fo.degraded && fo.leader ? " (failover)" : ""}</span></div>

      <section className="card"><h2>Failover</h2><div className="chain">
        {CHAIN.map((id: MachineId, i) => {
          const b = by.get(id), st = fo.states[id];
          return (<>
            {i > 0 && <span className="arrow" key={`a${id}`}>→</span>}
            <div className={`m ${st}`} key={id}><b>#{i + 1} {LABEL[id]}</b>
              <span className="tag">{st.toUpperCase()}{b ? ` · ${ago(b.last_seen)} ago` : ""}</span>
              {b && b.gaming_mode && <span className="badge">GAMING.flag</span>}
              {b && (() => {
                const used = tv(b, "ram_used_gb"), tot = tv(b, "ram_total_gb"), temp = tv(b, "temp_c"), up = uptime(tv(b, "uptime_seconds")), pw = power(b);
                return (<div className="dim tele">
                  <span>CPU {n(tv(b, "cpu_pct"), 0)}%</span><span>GPU {n(tv(b, "gpu_pct"), 0)}%</span>
                  <span>RAM {n(tv(b, "ram_pct"), 0)}%{used !== null && tot !== null ? ` (${n(used, 1)}/${n(tot, 1)} GB)` : ""}</span>
                  {temp !== null && <span>{n(temp, 0)}°C</span>}
                  {up && <span>Up {up}</span>}{pw && <span>{pw}</span>}
                </div>);
              })()}
            </div></>);
        })}</div></section>


      <section className="card"><h2>Robinhood MCP Portfolio &amp; Trade Hub</h2>
        {!pf.synced || !pf.account || !pf.risk ? (
          <div className="banner">Awaiting live Robinhood MCP sync</div>
        ) : (() => {
          const a = pf.account, k = pf.risk;
          return (<>
            <div className="grid">
              <div><small className="dim">Account</small><b>{a.account_mask}</b></div>
              <div><small className="dim">Equity</small><b>{usd(a.total_equity)}</b></div>
              <div><small className="dim">Cash</small><b>{usd(a.cash)}</b></div>
              <div><small className="dim">Buying power</small><b>{usd(a.buying_power)}</b></div>
              <div><small className="dim">Today realized</small><b className={pnlCls(a.day_realized_pnl)}>{usd(a.day_realized_pnl)}</b></div>
              <div><small className="dim">Today unrealized</small><b className={pnlCls(a.day_unrealized_pnl)}>{usd(a.day_unrealized_pnl)}</b></div>
              <div><small className="dim">Open positions</small><b>{a.open_positions_count}</b></div>
            </div>
            <small className="dim">Synced {a.updated_at ? `${ago(a.updated_at)} ago` : "–"}</small>
            <h2 style={{ marginTop: 16 }}>Risk &amp; Preservation Meters</h2>
            <div className="grid">
              <div><small className="dim">Max risk per trade ({k.max_risk_per_trade.pct}%)</small><b>{usd(k.max_risk_per_trade.usd)}</b></div>
              <div><small className="dim">Daily loss cap (~{k.daily_loss_cap.pct}%) · {usd(k.daily_loss_cap.drawdown_usd)} / {usd(k.daily_loss_cap.cap_usd)}</small>
                <Meter pct={k.daily_loss_cap.used_pct} warn={k.daily_loss_cap.used_pct >= 75} /><small className="dim">{k.daily_loss_cap.used_pct}% used</small></div>
              <div><small className="dim">Daily trades</small><b className={k.daily_trades.exhausted ? "down" : ""}>{k.daily_trades.count}/{k.daily_trades.limit}</b></div>
            </div>
            <div className="ladder">
              <div className="rung on"><b>{usd(k.ladder.equity)}</b><small>{k.ladder.current_tier_name}</small></div>
              {k.ladder.steps.map((st) => (<div key={st.target} className={`rung ${st.reached ? "on" : ""}`}><b>{usd(st.target)}</b>
                <small>{st.risk_label}</small><Meter pct={st.progress_pct} /><small>{st.progress_pct}%</small></div>))}
            </div>
          </>);
        })()}
      </section>

      <section className="card"><h2>Trade log</h2><table><thead><tr>
        <th>Symbol</th><th>Strategy</th><th>Day type</th><th>Side</th><th>Qty</th><th>Entry</th><th>Exit</th><th>P&amp;L</th><th>Outcome</th><th>Closed</th><th>Notes</th></tr></thead><tbody>
        {pf.trades.map((t: Row) => (<tr key={t.id}><td>{t.symbol}</td><td>{t.strategy ?? "–"}</td><td>{t.day_type ?? "–"}</td><td>{t.side ?? "–"}</td>
          <td>{n(t.qty, 0)}</td><td>{n(t.entry_price)}</td><td>{n(t.exit_price)}</td><td className={pnlCls(t.pnl)}>{usd(t.pnl)}</td>
          <td>{t.outcome ?? "–"}</td><td>{t.closed_at ? `${ago(t.closed_at)} ago` : "–"}</td><td className="dim">{t.notes ?? ""}</td></tr>))}
        {!pf.trades.length && <tr><td className="dim">No trades synced</td></tr>}</tbody></table></section>

      <section className="card"><h2>Strategy catalog</h2><table><thead><tr><th>Strategy</th><th>Rating</th><th>Weight</th><th>Active</th><th>Notes</th></tr></thead><tbody>
        {pf.strategies.map((s: Row) => (<tr key={s.name}><td>{s.name}</td><td>{s.rating ? "★".repeat(s.rating) + "☆".repeat(5 - s.rating) : "–"}</td>
          <td>{s.weight_pct === null ? "–" : `${n(s.weight_pct, 0)}%`}</td><td>{s.active ? "yes" : "no"}</td><td className="dim">{s.notes ?? ""}</td></tr>))}
        {!pf.strategies.length && <tr><td className="dim">No strategies synced</td></tr>}</tbody></table></section>

      <section className="card"><h2>Real vs. Shadow P&amp;L</h2><div className="grid">
        <div><small className="dim">Real · {pf.real_vs_shadow.real.closed_trades} closed trades</small>
          <b className={pnlCls(pf.real_vs_shadow.real.closed_pnl)}>{pf.real_vs_shadow.real.closed_trades ? usd(pf.real_vs_shadow.real.closed_pnl) : "–"}</b>
          <small className="dim">{pf.real_vs_shadow.real.win_rate_pct === null ? "" : `Win ${pf.real_vs_shadow.real.win_rate_pct}%`}</small></div>
        <div><small className="dim">Shadow · {pf.real_vs_shadow.shadow.closed_trades} closed trades</small>
          <b className={pnlCls(pf.real_vs_shadow.shadow.total_pnl)}>{pf.real_vs_shadow.shadow.closed_trades ? usd(pf.real_vs_shadow.shadow.total_pnl) : "–"}</b></div>
        <div><small className="dim">Real − Shadow</small><b className={pnlCls(pf.real_vs_shadow.delta_pnl)}>
          {pf.real_vs_shadow.real.closed_trades || pf.real_vs_shadow.shadow.closed_trades ? usd(pf.real_vs_shadow.delta_pnl) : "–"}</b></div>
      </div></section>

      <section className="card"><h2>Prediction scorecard</h2>
        <small className="dim">{pf.prediction_scorecard.summary.graded} graded · {pf.prediction_scorecard.summary.pending} pending
          {pf.prediction_scorecard.summary.hit_rate_pct !== null ? ` · hit rate ${pf.prediction_scorecard.summary.hit_rate_pct}%` : ""}</small>
        <table><thead><tr><th>Headline</th><th>Sym</th><th>Model</th><th>Pred</th><th>Actual</th><th>Result</th></tr></thead><tbody>
        {pf.prediction_scorecard.rows.map((r) => (<tr key={String(r.id)}><td>{r.headline}</td><td>{r.symbol ?? "MKT"}</td><td>{r.scored_by ?? "–"}</td>
          <td>{r.predicted_move_pct === null ? "–" : `${n(r.predicted_move_pct, 1)}%`}</td>
          <td>{r.actual_move_pct === null ? "–" : `${n(r.actual_move_pct, 1)}%`}</td>
          <td className={r.status === "pending" ? "dim" : r.direction_hit ? "up" : "down"}>{r.label}</td></tr>))}
        {!pf.prediction_scorecard.rows.length && <tr><td className="dim">No catalyst calls yet</td></tr>}</tbody></table></section>

      <section className="card"><h2>Market</h2><table><thead><tr>
        <th>Sym</th><th>Price</th><th>VWAP</th><th>ORB H/L</th><th>EMA9</th><th>EMA20</th><th>RVOL</th><th>ATR</th><th>Regime</th><th>Age</th></tr></thead><tbody>
        {market.map((m) => (<tr key={m.symbol}><td>{m.symbol}</td>
          <td className={Number(m.price) >= Number(m.vwap) ? "up" : "down"}>{n(m.price)}</td><td>{n(m.vwap)}</td>
          <td>{n(m.orb_high)} / {n(m.orb_low)}</td><td>{n(m.ema9)}</td><td>{n(m.ema20)}</td>
          <td>{n(m.rvol, 1)}x</td><td>{n(m.atr)}</td><td>{m.regime ?? "–"}</td><td>{ago(m.updated_at)}</td></tr>))}
        {!market.length && <tr><td className="dim">No data</td></tr>}</tbody></table></section>

      <section className="card"><h2>Position radar (read-only)</h2><table><thead><tr>
        <th>Sym</th><th>Side</th><th>Qty</th><th>Entry</th><th>Stop</th><th>Last</th><th>Target</th><th>Stop → Target</th></tr></thead><tbody>
        {positions.map((p) => {
          const last = px.get(p.symbol), lo = Number(p.stop_price), hi = Number(p.target_price);
          const pos = last !== undefined && hi !== lo ? Math.min(100, Math.max(0, ((last - lo) / (hi - lo)) * 100)) : null;
          return (<tr key={p.id}><td>{p.symbol}</td><td>{p.side}</td><td>{n(p.qty, 0)}</td><td>{n(p.avg_entry)}</td>
            <td className="down">{n(p.stop_price)}</td><td>{last !== undefined ? n(last) : "–"}</td><td className="up">{n(p.target_price)}</td>
            <td>{pos === null ? "–" : <div className="bar"><u /><i style={{ left: `${pos}%` }} /></div>}</td></tr>);
        })}
        {!positions.length && <tr><td className="dim">No open positions</td></tr>}</tbody></table></section>

      <section className="card"><h2>Shadow strategies (what-if)</h2><table><thead><tr>
        <th>Strategy</th><th>Trades</th><th>Win%</th><th>P&amp;L</th></tr></thead><tbody>
        {board.map((s, i) => (<tr key={s.id}><td>{i + 1}. {s.name}</td><td>{s.trades}</td>
          <td>{(s.win_rate * 100).toFixed(0)}%</td><td className={s.pnl >= 0 ? "up" : "down"}>{n(s.pnl)}</td></tr>))}
        {!board.length && <tr><td className="dim">No strategies</td></tr>}</tbody></table></section>

      <section className="card"><h2>News &amp; catalysts</h2>
        {catalysts.map((c) => (<div className="pk" key={c.id}><span>{c.symbol ?? "MKT"} · {c.headline}
          <small>{c.scored_by ?? "unscored"} · score {n(c.score)} · move {n(c.predicted_move_pct, 1)}% · {ago(c.published_at)} ago</small></span></div>))}
        {!catalysts.length && <span className="dim">No headlines</span>}
        <h2 style={{ marginTop: 16 }}>Event packets</h2>
        {packets.map((p) => (<div className="pk" key={p.id}><span>{p.title}<small>{p.symbol ?? "MKT"} · {ago(p.created_at)} ago</small></span>
          <CopyButtons md={p.packet_md} json={JSON.stringify(p.packet_json, null, 2)} /></div>))}
        {!packets.length && <span className="dim">No packets</span>}</section>
    </main>
  );
}
