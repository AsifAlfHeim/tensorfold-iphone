"use client";
import {Fragment,useState} from "react";
import {formatLabel,isVix,pnlCls,usd,type Row} from "./format";
import {InfoPopover} from "./PlaybookGuide";
import {strategyTopic} from "./playbookData";

export function ShadowLab({board,history=null}:{board:Row[];history?:Row[]|null}){
  const [open,setOpen]=useState<string|null>(null);
  const rows=board.filter(r=>!isVix(r));
  return <section className="card" id="shadow"><h2>Shadow Lab · SPY &amp; QQQ</h2>
    <small className="dim">Paper trades only. Select a strategy to review closed trades.</small>
    <div style={{overflowX:"auto"}}><table><thead><tr><th>Strategy</th><th>Trades</th><th>Win %</th><th>P&amp;L</th><th>Max Drawdown</th></tr></thead><tbody>
      {rows.map(s=>{
        const trades=history?.filter(t=>t.strategy_id===s.id)??[];
        let total=0,peak=0,dd=0;
        for(const t of trades){total+=Number(t.pnl);peak=Math.max(peak,total);dd=Math.max(dd,peak-total)}
        const known=trades.length>0&&trades.every(t=>t.pnl!=null)&&trades.length===Number(s.trades);
        const expanded=open===s.id;
        return <Fragment key={s.id}><tr>
          <td><button aria-expanded={expanded} onClick={()=>setOpen(expanded?null:s.id)}>{expanded?"−":"+"} {formatLabel(s.name)}</button><InfoPopover topicId={strategyTopic(s.name+" "+s.id)}/></td>
          <td>{s.trades}</td><td>{s.trades?(Number(s.win_rate)*100).toFixed(0)+"%":"—"}</td>
          <td className={pnlCls(s.pnl)}>{s.trades?usd(s.pnl):"—"}</td><td className={known&&dd?"down":""}>{known?usd(-dd):"—"}</td>
        </tr>{expanded&&<tr><td colSpan={5}>{!history?"History unavailable":!trades.length?"No closed trades":trades.slice().reverse().map((t,i)=>
          <div className="pk" key={i}><span>{new Date(t.closed_at).toLocaleString("en-US",{timeZone:"America/New_York"})} ET · {t.symbol} · {formatLabel(t.side)} × {t.qty}</span>
          <span>{usd(t.entry_price)} → {usd(t.exit_price)}</span><b className={pnlCls(t.pnl)}>{usd(t.pnl)}</b></div>)}</td></tr>}</Fragment>
      })}
      {!rows.length&&<tr><td colSpan={5}>No shadow strategies yet</td></tr>}
    </tbody></table></div>
  </section>
}
