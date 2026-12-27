"use client";
import { useMemo, useState } from "react";
import { buildTradeEvents, filterEvents, type FeedFilter } from "@/lib/hub";
import { n, pnlCls, usd, type Row } from "./format";

const KIND = { entry: "Entry", scale_out: "Scale-out", exit: "Exit" } as const;
const fmt = (iso: string | null) => (iso ? new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : "—");

export function TradeFeed({ trades }: { trades: Row[] }) {
  const events = useMemo(() => buildTradeEvents(trades), [trades]);
  const strategies = useMemo(() => [...new Set(events.map((e) => e.strategy).filter(Boolean))] as string[], [events]);
  const [filter, setFilter] = useState<FeedFilter>("all");
  const [strategy, setStrategy] = useState<string | null>(null);
  const shown = filterEvents(events, filter, strategy);
  return (
    <section className="card" id="feed"><h2>Brokerage Manager Trade &amp; Decision Feed</h2>
      <div className="seg">{(["all", "wins", "losses", "open"] as FeedFilter[]).map((f) => (
        <button key={f} className={f === filter ? "on" : ""} onClick={() => setFilter(f)}>{f[0].toUpperCase() + f.slice(1)}</button>))}
        {strategies.map((s) => (<button key={s} className={s === strategy ? "on" : ""} onClick={() => setStrategy(s === strategy ? null : s)}>{s}</button>))}</div>
      {!shown.length ? <div className="banner">{events.length ? "No events match this filter" : "No trades synced from Brokerage Manager yet"}</div> : (
        <ol className="feed">{shown.map((e) => (
          <li key={e.key} className={`ev ${e.kind}`}>
            <div className="row"><b>{KIND[e.kind]} · {e.symbol}</b><span className="dim small">{fmt(e.at)} ET</span></div>
            <div className="chips">{e.strategy && <span className="chip">{e.strategy}</span>}{e.day_type && <span className="chip">{e.day_type}</span>}
              {e.side && <span className="chip">{e.side}{e.qty !== null ? ` · ${n(e.qty, 0)}` : ""}</span>}
              {e.outcome && <span className={`chip out-${e.outcome}`}>{e.outcome}</span>}</div>
            <div className="small">@ {n(e.price)}{e.pnl !== null && <> · <span className={pnlCls(e.pnl)}>{usd(e.pnl)}</span></>}</div>
            {e.notes && <div className="dim small">{e.notes}</div>}
          </li>))}</ol>)}
    </section>
  );
}
