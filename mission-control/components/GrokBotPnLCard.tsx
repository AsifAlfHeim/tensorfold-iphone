import type { GrokBotPnL } from "@/lib/portfolio";
import { pnlCls, usd } from "./format";

const signed = (v: number) => `${v > 0 ? "+" : ""}${usd(v)}`;

/** Bot trade P&L only: realized closed trades + unrealized open positions. Deposits are excluded. */
export function GrokBotPnLCard({ pnl }: { pnl: GrokBotPnL | null | undefined }) {
  if (!pnl) return null;
  return (
    <section className="card grok-pnl" id="grok-bot-pnl" aria-labelledby="grok-pnl-h">
      <div className="grok-pnl-hd">
        <h2 id="grok-pnl-h">Grok Bot Trade P&amp;L</h2>
        <span className="dim small">Trades only · excludes deposits</span>
      </div>
      <div className={"grok-pnl-total " + pnlCls(pnl.total_pnl)} data-testid="grok-pnl-total">{signed(pnl.total_pnl)}</div>
      <dl className="grok-pnl-grid">
        <div><dt>Realized</dt><dd className={pnlCls(pnl.realized_pnl)}>{signed(pnl.realized_pnl)}</dd>
          <small className="dim">{pnl.closed_trades_count} closed · {pnl.wins}W/{pnl.losses}L</small></div>
        <div><dt>Unrealized</dt><dd className={pnlCls(pnl.unrealized_pnl)}>{signed(pnl.unrealized_pnl)}</dd>
          <small className="dim">{pnl.open_positions_count} open</small></div>
        {pnl.win_rate_pct !== null && <div><dt>Win Rate</dt><dd>{pnl.win_rate_pct.toFixed(pnl.win_rate_pct % 1 ? 1 : 0)}%</dd>
          <small className="dim">of closed trades</small></div>}
      </dl>
    </section>
  );
}
