import { formatLabel } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { LADDER_START, strategyStats } from "@/lib/hub";
import { n, pnlCls, usd, type Row } from "./format";

const Meter = ({ pct, warn }: { pct: number; warn?: boolean }) => (
  <div className="meter"><span className={warn ? "hot" : warn===false&&pct>=70?"caution":""} style={{ width: `${Math.min(100, Math.max(0, pct))}%` }} /></div>);

export function SessionRecap({ pf, openCount }: { pf: Row; openCount: number }) {
  const k = pf.risk, rvs = pf.real_vs_shadow, sc = pf.prediction_scorecard;
  const stats = strategyStats(pf.trades ?? []);
  return (
    <section className="card" id="recap"><h2>Daily Session Recap &amp; Rule Adherence</h2>
      {k?.available===false?<div className="banner">Risk unavailable · incomplete or stale account snapshot</div>:!pf.synced || !k ? <div className="banner">Awaiting Brokerage Manager portfolio sync</div> : (<>
        <div className="grid">
          <div><small className="dim">0DTE flat by 3:20 PM ET <InfoPopover topicId="flat"/></small><b className={openCount ? "down" : "up"}>{openCount ? `${openCount} open` : "Flat"}</b></div>
          <div><small className="dim">Trades today <InfoPopover topicId="slots"/></small><b className={!(k.daily_trades.limit <= 0 || k.daily_trades.limit >= 10) && k.daily_trades.exhausted ? "down" : ""}>{k.daily_trades.limit <= 0 || k.daily_trades.limit >= 10 ? `${k.daily_trades.count} · No daily cap` : `${k.daily_trades.count}/${k.daily_trades.limit}`}</b></div>
          <div><small className="dim">Buying power <InfoPopover topicId="risk"/></small><b>{pf.account?.buying_power != null ? usd(pf.account.buying_power) : "—"}</b><small className="dim">No per-trade cap</small></div>
          <div><small className="dim">Loss-cap headroom ({k.daily_loss_cap.pct}%) <InfoPopover topicId="daily"/></small>
            <b className={k.daily_loss_cap.breached ? "down" : ""}>{usd(Math.max(0, k.daily_loss_cap.cap_usd - k.daily_loss_cap.drawdown_usd))}</b>
            <Meter pct={k.daily_loss_cap.used_pct} warn={k.daily_loss_cap.used_pct >= 85} /></div>
        </div>
        <h3>Preservation Ladder</h3>
        <div className="ladder">
          <div className="rung on"><b>{usd(LADDER_START)}</b><small>Start</small></div>
          {k.ladder.steps.map((st: Row) => (<div key={st.target} className={`rung ${st.reached ? "on" : ""}`}><b>{usd(st.target)}</b>
            <small>{formatLabel(st.risk_label)}</small><Meter pct={st.progress_pct} /><small>{st.progress_pct}%</small></div>))}
        </div>
        <small className="dim">Equity {usd(k.ladder.equity)} · {formatLabel(k.ladder.current_tier_name)}</small>
      </>)}
      <h3>Per-strategy</h3>
      <table><thead><tr><th>Strategy</th><th>Closed</th><th>Win%</th><th>Net P&amp;L</th></tr></thead><tbody>
        {stats.map((s) => (<tr key={s.strategy}><td>{formatLabel(s.strategy)}</td><td>{s.trades}</td><td>{s.win_rate_pct === null ? "—" : `${n(s.win_rate_pct, 0)}%`}</td>
          <td className={pnlCls(s.net_pnl)}>{usd(s.net_pnl)}</td></tr>))}
        {!stats.length && <tr><td className="dim" colSpan={4}>No closed trades</td></tr>}</tbody></table>
      <h3>Real vs. Shadow</h3>
      <div className="grid">
        <div><small className="dim">Real · {rvs.real.closed_trades} closed</small><b className={pnlCls(rvs.real.closed_trades ? rvs.real.closed_pnl : null)}>{rvs.real.closed_trades ? usd(rvs.real.closed_pnl) : "—"}</b></div>
        <div><small className="dim">Shadow · {rvs.shadow.closed_trades} closed</small><b className={pnlCls(rvs.shadow.closed_trades ? rvs.shadow.total_pnl : null)}>{rvs.shadow.closed_trades ? usd(rvs.shadow.total_pnl) : "—"}</b></div>
        <div><small className="dim">Real − Shadow</small><b className={pnlCls(rvs.delta_pnl)}>{rvs.real.closed_trades || rvs.shadow.closed_trades ? usd(rvs.delta_pnl) : "—"}</b></div>
      </div>
      <h3>DeepSeek Prediction Scorecard</h3>
      <small className="dim">{sc.summary.graded} graded · {sc.summary.pending} pending{sc.summary.hit_rate_pct !== null ? ` · hit rate ${sc.summary.hit_rate_pct}%` : ""}</small>
      <table><thead><tr><th>Headline</th><th>Sym</th><th>Model</th><th>Pred</th><th>Actual</th><th>Result</th></tr></thead><tbody>
        {sc.rows.map((r: Row) => (<tr key={String(r.id)}><td className="wrap">{r.headline}</td><td>{r.symbol ?? "MKT"}</td><td>{formatLabel(r.scored_by)}</td>
          <td>{r.predicted_move_pct === null ? "—" : `${n(r.predicted_move_pct, 1)}%`}</td><td>{r.actual_move_pct === null ? "—" : `${n(r.actual_move_pct, 1)}%`}</td>
          <td className={r.status === "pending" ? "dim" : r.direction_hit ? "up" : "down"}>{formatLabel(r.label)}</td></tr>))}
        {!sc.rows.length && <tr><td className="dim" colSpan={6}>No catalyst calls yet</td></tr>}</tbody></table>
    </section>
  );
}
