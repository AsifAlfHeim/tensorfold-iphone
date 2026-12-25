import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/auth";
import { sql } from "@/lib/db";
import { CHAIN, LABEL, computeFailover, type MachineId } from "@/lib/failover";
import { leaderboardQuery } from "@/lib/queries";
import { CopyButtons } from "@/components/CopyButtons";

export const dynamic = "force-dynamic";

type Row = Record<string, any>;
const n = (v: unknown, d = 2) => (v === null || v === undefined ? "–" : Number(v).toFixed(d));
const ago = (d: string | Date) => {
  const s = Math.max(0, Math.round((Date.now() - new Date(d).getTime()) / 1000));
  return s < 90 ? `${s}s` : s < 5400 ? `${Math.round(s / 60)}m` : `${Math.round(s / 3600)}h`;
};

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

  const db = sql();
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
              {b && <div className="dim">CPU {n(b.cpu_pct, 0)}% · GPU {n(b.gpu_pct, 0)}% · RAM {n(b.ram_pct, 0)}% · {n(b.temp_c, 0)}°C</div>}
            </div></>);
        })}</div></section>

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
