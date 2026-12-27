"use client";
import { legLabel, type Leg } from "@/lib/options";
import { n, pnlCls, usd, type Row } from "./format";

const BADGE: Record<string, string> = { option: "Option", multi_leg_option: "Multi-leg" };

/** One option contract or multi-leg strategy: underlying, strategy, badge, legs, net, qty, DTE, target/stop, live P&L. */
export function OptionStrategyCard({ p }: { p: Row }) {
  const legs = (Array.isArray(p.legs) ? p.legs : []) as Leg[];
  const net = p.net_debit_credit;
  const target = p.target_price ?? p.profit_target;
  const stop = p.stop_price ?? p.stop_loss;
  const pnl = p.live_pnl ?? p.unrealized_pnl;
  return (
    <div className="pc">
      <div className="row"><b className="sym">{p.underlying ?? p.symbol}</b>
        <span className="chips"><span className="chip ok">{BADGE[p.instrument_type] ?? "Option"}</span>
          {p.source === "brokerage" && <span className="chip src-brokerage_manager">Brokerage</span>}</span></div>
      {p.strategy_name && <small className="dim">{p.strategy_name}</small>}
      <ul className="legs" style={{ margin: 0, paddingLeft: 16, fontSize: 12 }}>
        {legs.map((l, i) => <li key={i} className={l.side === "sell" ? "down" : "up"}>{legLabel(l)}</li>)}
        {!legs.length && <li className="dim">No leg detail synced</li>}
      </ul>
      <div className="kv">
        <span>Net {p.net_type ?? (net !== null && net !== undefined && Number(net) < 0 ? "credit" : "debit")}</span><b>{usd(net === null || net === undefined ? null : Math.abs(Number(net)))}</b>
        <span>Qty</span><b>{n(p.qty, 0)}</b>
        <span>DTE</span><b>{p.dte === null || p.dte === undefined ? "—" : `${p.dte}d`}</b>
        <span>Target / Stop</span><b>{n(target)} / {n(stop)}</b>
        <span>Live P&amp;L</span><b className={pnlCls(pnl)}>{usd(pnl)}</b>
      </div>
    </div>
  );
}

export function OptionStrategies({ items, empty }: { items: Row[]; empty?: string }) {
  if (!items.length) return empty ? <div className="banner">{empty}</div> : null;
  return <div className="pos">{items.map((p, i) => <OptionStrategyCard key={`${p.symbol}:${p.strategy_name ?? ""}:${i}`} p={p} />)}</div>;
}
