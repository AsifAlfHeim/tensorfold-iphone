"use client";
import {InfoPopover} from "./PlaybookGuide";
import {strategyTopic} from "./playbookData";
import {formatLabel} from "./format";
import {normalizeUiPosition} from "./positionDisplay";
import { n, pnlCls, usd, type Row } from "./format";

const BADGE: Record<string, string> = { option: "Option", multi_leg_option: "Multi-leg" };

/** One option contract or multi-leg strategy: underlying, strategy, badge, legs, net, qty, DTE, target/stop, live P&L. */
export function OptionStrategyCard({ p }: { p: Row }) {
  p=normalizeUiPosition(p);
  const legs:Row[]=p.legs;
  const net = p.net_debit_credit??(legs.length===1?legs[0].entry_price:null);
  const target = p.target_price ?? p.profit_target;
  const stop = p.stop_price ?? p.stop_loss;
  const pnl = p.live_pnl ?? p.unrealized_pnl;
  return (
    <div className="pc">
      <div className="row"><b className="sym">{p.underlying ?? p.symbol}</b>
        <span className="chips"><span className="chip ok">{BADGE[p.instrument_type] ?? "Option"}</span>
          {p.source === "brokerage" && <span className="chip src-brokerage_manager">Brokerage</span>}</span></div>
      {p.strategy_name && <small className="dim">{formatLabel(p.strategy_name)}<InfoPopover topicId={strategyTopic(p.strategy_name)}/></small>}
      <ul className="legs" style={{ margin: 0, paddingLeft: 16, fontSize: 12 }}>
        {legs.map((l, i) => <li key={i} className={l.side === "sell" ? "down" : "up"}>{l.side?.toUpperCase()??"—"} {n(l.qty,0)} {l.strike>0?l.strike:"—"}{l.option_type==="put"?"P":l.option_type==="call"?"C":"?"} {l.expiry??""} @ {usd(l.entry_price)} → {usd(l.mark_price)}</li>)}
        {!legs.length && <li className="dim">No leg detail synced</li>}
      </ul>
      <div className="kv">
        <span>Net {p.net_type ?? ((Number(net)<0||(legs.length===1&&legs[0].side==="sell")) ? "credit" : "debit")}</span><b>{usd(net === null || net === undefined ? null : Math.abs(Number(net)))}</b>
        {p.mark_price!=null&&<><span>{p.mark_source==="implied_pnl"?"Implied ":""}{legs.length>1?"Spread mark":"Mark"}</span><b>{usd(p.mark_price)}</b></>}
        <span>Qty</span><b>{n(p.qty, 0)}</b>
        <span>DTE</span><b>{p.dte === null || p.dte === undefined ? "—" : `${p.dte}d`}</b>
        <span>Target / Stop</span><b>{usd(target)} / {usd(stop)}</b>
        <span>Live P&amp;L</span><b className={pnlCls(pnl)}>{usd(pnl)}</b>
      </div>
    </div>
  );
}

export function OptionStrategies({ items, empty }: { items: Row[]; empty?: string }) {
  if (!items.length) return empty ? <div className="banner">{empty}</div> : null;
  return <div className="pos">{items.map((p, i) => <OptionStrategyCard key={`${p.symbol}:${p.strategy_name ?? ""}:${i}`} p={p} />)}</div>;
}
