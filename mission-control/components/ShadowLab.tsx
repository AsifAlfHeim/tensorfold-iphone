import { isVix, n, pnlCls, type Row } from "./format";

export function ShadowLab({ board }: { board: Row[] }) {
  const rows = board.filter((r) => !isVix(r));
  return (
    <section className="card" id="shadow"><h2>Shadow Lab · SPY &amp; QQQ</h2>
      <small className="dim">Paper ORB, EMA 9/20 Trend and VWAP Reclaim on SPY and QQQ only.</small>
      <table><thead><tr><th>Strategy</th><th>Trades</th><th>Win%</th><th>P&amp;L</th></tr></thead><tbody>
        {rows.map((s, i) => (<tr key={s.id}><td>{i + 1}. {s.name}</td><td>{s.trades}</td>
          <td>{s.trades ? `${(Number(s.win_rate) * 100).toFixed(0)}%` : "—"}</td><td className={pnlCls(s.pnl)}>{s.trades ? n(s.pnl) : "—"}</td></tr>))}
        {!rows.length && <tr><td className="dim" colSpan={4}>No shadow strategies yet</td></tr>}</tbody></table>
    </section>
  );
}
