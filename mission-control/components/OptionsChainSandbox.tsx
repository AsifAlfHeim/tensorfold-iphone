"use client";
import { useEffect, useMemo, useState } from "react";
import type { OptionChain, OptionChainRow } from "@/lib/optionsChain";
import type { PayoffLeg } from "@/lib/optionsPayoff";
import { n,formatLabel } from "./format";
import { C, pillStyle } from "./ui";

const cache=new Map<string,OptionChain>();
const keyOf=(symbol:string,expiry:string)=>symbol.toUpperCase()+":"+expiry;
export function premium(row:OptionChainRow & {mark?:number|null;mark_price?:number|null}){
  const {bid,ask}=row;
  if(bid!=null&&ask!=null&&(ask<bid||ask<=0||bid<0))return null;
  const mark=row.mark??row.mark_price;
  if(mark!=null&&Number.isFinite(mark)&&mark>0)return mark;
  if(row.mid!=null&&row.mid>0&&Number.isFinite(row.mid)&&!(row.mid===row.last&&(bid==null||ask==null)))return row.mid;
  return bid!=null&&ask!=null&&Number.isFinite(bid+ask)&&ask>=bid&&ask>0?(bid+ask)/2:null;
}
export const PREVIEW_EVENT = "alena:payoff-preview";
export type PayoffPreviewDetail = { underlying: string; title: string; legs: PayoffLeg[]; dte: number; iv: number | null; spot: number | null; source?:string; updated?:string };

/** Broadcast legs to every mounted OptionsPayoffVisualizer and scroll it into view. */
export function previewInPayoff(detail: PayoffPreviewDetail) {
  window.dispatchEvent(new CustomEvent<PayoffPreviewDetail>(PREVIEW_EVENT, { detail }));
  requestAnimationFrame(() => document.getElementById("payoff")?.scrollIntoView({ behavior: "smooth", block: "start" }));
}

const dteOf = (expiry: string) => Math.max(0, Math.round((Date.parse(`${expiry}T20:00:00Z`) - Date.now()) / 86400000));
const big = (v: number | null) => (v === null ? "—" : v >= 1e6 ? `${(v / 1e6).toFixed(1)}M` : v >= 1e3 ? `${(v / 1e3).toFixed(1)}K` : String(v));
const expLabel = (d: string) => new Date(`${d}T12:00:00Z`).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
type Sel = { row: OptionChainRow; side: "buy" | "sell" };

/** Live options chain with 1-leg / 2-leg vertical spread picker and one-tap payoff preview. */
export function OptionsChainSandbox({ symbol }: { symbol: string }) {
  return <Chain key={symbol} symbol={symbol}/>;
}
function Chain({symbol}:{symbol:string}) {
  const [expiry, setExpiry] = useState<string | null>(null);
  const [d, setD] = useState<OptionChain | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [kind, setKind] = useState<"call" | "put">("call");
  const [sel, setSel] = useState<Sel[]>([]);
  const [width, setWidth] = useState<"near" | "all">("near");
  useEffect(() => { setExpiry(null); setSel([]); }, [symbol]);
  useEffect(() => {
    let live = true; setLoading(true);setErr(null);
    const load = async () => {
      try {
        const r = await fetch(`/api/options/chain?symbol=${encodeURIComponent(symbol)}${expiry ? `&expiry=${expiry}` : ""}`, { cache: "no-store", credentials: "same-origin" });
        const j = await r.json().catch(() => null);
        if (!live) return;
        if (!r.ok || !j || j.symbol!==symbol || !j.expiry || (expiry&&j.expiry!==expiry) || !Array.isArray(j.calls)||!Array.isArray(j.puts)||[...j.calls,...j.puts].some(row=>row.expiry!==j.expiry)){
          setErr(formatLabel(j?.error??"Chain unavailable for this expiry"));return;
        }
        const next:OptionChain=j;
        cache.set(keyOf(symbol,j.expiry),next);
        if(cache.size>32)cache.delete(Array.from(cache.keys())[0]);
        setD(next);setErr(null);
        const byId=new Map([...next.calls,...next.puts].map(row=>[row.contract_symbol,row]));
        setSel(old=>old.map(s=>({...s,row:byId.get(s.row.contract_symbol)??{...s.row,mid:null,mark:null,mark_price:null,bid:null,ask:null,last:null}})));
      } catch { if (live) setErr("Network error"); } finally { if (live) setLoading(false); }
    };
    void load(); const t = setInterval(load, 60000);
    return () => { live = false; clearInterval(t); };
  }, [symbol, expiry]);

  const chain = d?.symbol === symbol && (!expiry||d.expiry===expiry) ? d : null;
  const spot = chain?.underlying_price ?? null;
  const rows = useMemo(() => {
    const xs = (kind === "call" ? chain?.calls : chain?.puts) ?? [];
    if (width === "all" || spot === null || xs.length <= 16) return xs;
    const idx = xs.reduce((b, r, i) => (Math.abs(r.strike - spot) < Math.abs(xs[b].strike - spot) ? i : b), 0);
    return xs.slice(Math.max(0, idx - 8), idx + 8);
  }, [chain, kind, width, spot]);

  const toggle = (row: OptionChainRow) => setSel((cur) => {
    if (cur.some((s) => s.row.contract_symbol === row.contract_symbol)) return cur.filter((s) => s.row.contract_symbol !== row.contract_symbol);
    if (cur.length >= 2 || (cur.length === 1 && (cur[0].row.kind !== row.kind || cur[0].row.expiry !== row.expiry))) return [{ row, side: "buy" }];
    return [...cur, { row, side: cur.length ? (cur[0].side === "buy" ? "sell" : "buy") : "buy" }];
  });
  const flip = (i: number) => setSel((cur) => cur.map((s, j) => (j === i ? { ...s, side: s.side === "buy" ? "sell" : "buy" } : cur.length === 2 ? { ...s, side: cur[i].side } : s)));
  const priced=!!chain && !loading && !err && Number(spot)>0 && sel.length>0 && sel.every(s=>s.row.expiry===chain.expiry&&premium(s.row)!=null);
  const net = priced ? sel.reduce((t,s)=>t+(s.side==="buy"?1:-1)*Number(premium(s.row)),0):null;
  const title = sel.length === 2 ? `${symbol} ${sel.map((s) => String(s.row.strike)).join("/")} ${sel[0].row.kind === "call" ? "Call" : "Put"} ${net==null?"Unpriced":net >= 0 ? "Debit" : "Credit"} Spread`
    : sel.length === 1 ? `${sel[0].side === "buy" ? "Long" : "Short"} ${symbol} ${String(sel[0].row.strike)} ${sel[0].row.kind === "call" ? "Call" : "Put"}` : "";
  const preview = () => {
    if (!priced) return;
    const legs: PayoffLeg[] = sel.map((s) => ({ strike: s.row.strike, option_type: s.row.kind, side: s.side, qty: 1, entry_price: premium(s.row), mark_price: premium(s.row), iv: Number(s.row.iv)>.01?s.row.iv:null, expiry: s.row.expiry, dte: dteOf(s.row.expiry) }));
    previewInPayoff({ underlying: symbol, title: `${title} · Chain preview`, legs, dte: dteOf(sel[0].row.expiry), iv: sel.find((s) => Number(s.row.iv)>.01)?.row.iv ?? null, spot,source:chain?.source,updated:chain?.updated_at });
  };
  const isSel = (r: OptionChainRow) => sel.find((s) => s.row.contract_symbol === r.contract_symbol);

  return (
    <div style={{ marginTop: 12 }} id="chain">
      <div className="row" style={{ flexWrap: "wrap", gap: 8 }}><h3 style={{ margin: 0 }}>Options Chain · {symbol}</h3>
        <span style={{ color: C.dim, fontSize: 12 }}>{spot !== null ? `Underlying ${n(spot)}` : ""}{chain ? ` · ${formatLabel(chain.source)}` : ""}</span></div>
      {d && d.expirations.length > 0 && <div className="pills" style={{ overflowX: "auto", flexWrap: "nowrap" }}>{d.expirations.slice(0, 14).map((e) => (
        <button key={e} className={`pill ${e === (expiry ?? d.expiry) ? "on" : ""}`} onClick={() => { if(e===expiry)return;setLoading(true);setErr(null);setD(cache.get(keyOf(symbol,e))??d);setExpiry(e); setSel([]); }}>{expLabel(e)} <span className="cnt">{dteOf(e)}d</span></button>))}</div>}
      <div className="row" style={{ flexWrap: "wrap", gap: 8 }}>
        <div className="seg compact" style={{ margin: 0 }}><button className={kind === "call" ? "on" : ""} onClick={() => {setKind("call");if(kind!=="call")setSel([])}}>Calls</button><button className={kind === "put" ? "on" : ""} onClick={() => {setKind("put");if(kind!=="put")setSel([])}}>Puts</button></div>
        <div className="seg compact" style={{ margin: 0 }}><button className={width === "near" ? "on" : ""} onClick={() => setWidth("near")}>Near ATM</button><button className={width === "all" ? "on" : ""} onClick={() => setWidth("all")}>All strikes</button></div>
      </div>
      {err ? <div className="banner">{err}</div> : loading ? <div className="banner">Loading {symbol} chain…</div> : !(Number(spot)>0)?<div className="banner">Chain unavailable · missing underlying price</div>: !rows.length ? <div className="banner">No {kind}s listed for this expiry.</div> : (
        <div style={{ overflowX: "auto", maxHeight: 360, overflowY: "auto", marginTop: 6 }}>
          <table style={{ fontVariantNumeric: "tabular-nums", fontSize: 12, width: "100%" }}>
            <thead><tr><th>Strike</th><th>Bid / Ask</th><th>Spread %</th><th>IV</th><th>Δ</th><th>Vol / OI</th></tr></thead>
            <tbody>{rows.map((r) => { const s = isSel(r);
              return (<tr key={r.contract_symbol} onClick={() => toggle(r)} style={{ cursor: "pointer", background: s ? (s.side === "buy" ? "rgba(52,211,153,.14)" : "rgba(251,113,133,.14)") : r.in_the_money ? "rgba(96,165,250,.06)" : undefined }}
                aria-selected={!!s}>
                <td><b>{String(r.strike)}</b>{s && <span style={{ ...pillStyle(s.side === "buy" ? C.up : C.down), marginLeft: 6 }}>{s.side}</span>}</td>
                <td>{n(r.bid)} / {n(r.ask)}</td>
                <td style={{ color: r.spread_pct === null ? C.mute : r.spread_pct > 10 ? C.down : r.spread_pct > 5 ? C.amber : C.up }}>{r.spread_pct === null ? "—" : `${r.spread_pct.toFixed(1)}%`}</td>
                <td>{r.iv === null ? "—" : `${(r.iv * 100).toFixed(1)}%`}</td><td>{n(r.delta)}</td><td>{big(r.volume||null)} / {big(r.open_interest)}</td></tr>); })}</tbody>
          </table></div>)}
      <div style={{ display: "flex", gap: 8, alignItems: "center", flexWrap: "wrap", marginTop: 8 }}>
        {!sel.length ? <span className="dim small">Tap 1 strike for a single option or 2 strikes for a vertical spread.</span> : (<>
          {sel.map((s, i) => <button key={s.row.contract_symbol} className="pill on" onClick={() => flip(i)} title="Tap to flip buy / sell"
            style={{ borderColor: s.side === "buy" ? C.up : C.down, color: s.side === "buy" ? C.up : C.down }}>{s.side.toUpperCase()} {String(s.row.strike)} {s.row.kind[0].toUpperCase()} @ {n(premium(s.row))}</button>)}
          <span style={{ color: C.dim, fontSize: 12 }}>{title} · net {net==null?"— · mid or mark required":(net>=0?"debit ":"credit ")+n(Math.abs(net))}</span>
          <button disabled={!priced} onClick={preview} style={{ borderColor: C.up, color: C.up }}>Preview in OptionStrat</button>
          <button className="pill" onClick={() => setSel([])}>Clear</button></>)}
      </div>
    </div>
  );
}
