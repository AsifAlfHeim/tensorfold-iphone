"use client";
import { useEffect, useState } from "react";
import {InfoPopover} from "./PlaybookGuide";
import {strategyTopic} from "./playbookData";
import {formatLabel} from "./format";
import {TickerLink} from "./TickerLink";
import { positionRisk } from "@/lib/hub";
import { activeUiOptions as activeOptionStrategies, completeLegs } from "./positionDisplay";
import { mergePositions,isOptionPosition, underlyingOf } from "@/lib/options";
import { OptionStrategies } from "./OptionStrategies";
import { GreeksMeter } from "./GreeksMeter";
import { analyzeStrategy,legIssues,defaultIv, flatCloseoutCountdown, computePositionGreeks } from "@/lib/optionsPayoff";
import { PreFlightBadge } from "./PreFlightBadge";
import { WhatIfSlider } from "./WhatIfSlider";
import { HouseMoneyTracker, houseMoneyEligible } from "./HouseMoneyTracker";
import { n, pct, pnlCls, usd, type Row } from "./format";
import { tradesTodayLabel, zeroDteCloseout } from "@/lib/round10";

/** Live Open Positions & Risk Bar, polling /api/positions + /api/portfolio + /api/market (session cookie auth). */
export function PositionsRisk({ initialPositions, initialMarket, initialRisk, initialOpenPositions = [], lastClose={}, initialUnderlyingQuotes = {}, initialAccount = null, sectionId = "positions" }: { sectionId?: string; initialPositions: Row[]; initialMarket: Row[]; initialRisk: Row | null; initialOpenPositions?: Row[];lastClose?:Record<string,{price:number;ts:string}>; initialUnderlyingQuotes?: Record<string,Row>; initialAccount?: Row | null }) {
  const [positions, setPositions] = useState(initialPositions);
  const [market, setMarket] = useState(initialMarket);
  const [risk, setRisk] = useState(initialRisk);
  const [openPositions, setOpenPositions] = useState(initialOpenPositions);
  const [delayed,setDelayed]=useState(false);
  const [account,setAccount]=useState<Row|null>(initialAccount);
  // Spot quotes for open-position underlyings outside the watchlist (e.g. SOXL), returned by /api/positions and /api/portfolio.
  const [uq,setUq]=useState<Record<string,Row>>(initialUnderlyingQuotes);
  const [now, setNow] = useState<Date | null>(null);
  useEffect(() => {
    let live = true;
    setNow(new Date());
    const tick = setInterval(() => setNow(new Date()), 1000);
    const load = async () => {
      try {
        const [p, pf, m] = await Promise.all(["/api/positions", "/api/portfolio", "/api/market"].map((u) => fetch(u, { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).catch(()=>null)));
        if (!live) return;
        setDelayed(!p||!pf||!m);
        if (p?.positions) setPositions(p.positions);
        if (pf && "risk" in pf) setRisk(pf.risk);
        if (pf?.account) setAccount(pf.account);
        if (Array.isArray(pf?.open_positions)) setOpenPositions(pf.open_positions);
        if (m?.snapshots) setMarket(m.snapshots);
        if (p?.underlying_quotes || pf?.underlying_quotes) setUq((prev) => ({ ...prev, ...(p?.underlying_quotes ?? {}), ...(pf?.underlying_quotes ?? {}) }));
      } catch { /* keep last good data */ }
    };
    void load();
    const poll = setInterval(() => { if (!document.hidden) void load(); }, 15000);
    return () => { live = false; clearInterval(tick); clearInterval(poll); };
  }, []);
  const px = new Map<string, number | null>();
  const pxAt = new Map<string, number>();
  const setPx = (sym: string, val: number, rawAt: unknown) => {
    if (!(val > 0)) return;
    const t = rawAt ? Date.parse(String(rawAt)) : NaN;
    const prevAt = pxAt.get(sym);
    if (!px.has(sym) || (Number.isFinite(t) && (prevAt === undefined || t >= prevAt))) {
      px.set(sym, val);
      if (Number.isFinite(t)) pxAt.set(sym, t);
    }
  };
  for (const m of market) setPx(String(m.symbol).toUpperCase(), Number(m.price), m.quote_as_of); // ingest time is not a quote time
  // Server-fetched underlying quotes fill missing tickers or beat an older market snapshot; per-row underlying_price is the last resort.
  for (const [sym, q] of Object.entries(uq)) setPx(sym.toUpperCase(), Number(q?.price), q?.at);
  for (const row of [...positions, ...openPositions] as Row[]) {
    const k = underlyingOf(row), v = Number(row?.underlying_price);
    if (k && v > 0 && !(Number(px.get(k)) > 0)) px.set(k, v);
  }
  const uqSource = (u: string) => (uq[u]?.source as string | undefined) ?? ([...positions, ...openPositions] as Row[]).find((r) => underlyingOf(r) === u)?.underlying_price_source ?? null;
  const cd = now ? flatCloseoutCountdown(now) : null;
  const merged = mergePositions(positions, openPositions);
  const equities:Row[] = merged.filter((p) => !isOptionPosition(p));
  const options = activeOptionStrategies(positions, openPositions);
  const expectedCount = Number(account?.open_positions_count ?? 0);
  const positionsIncomplete = risk?.positions_complete === false || (equities.length === 0 && options.length === 0 && expectedCount > 0);
  const zd = now ? zeroDteCloseout(merged as never[], now, { complete: !positionsIncomplete, expectedCount }) : null; void cd;
  return (
    <section className="card" id={sectionId}><h2>Live Open Positions &amp; Risk</h2>
      {delayed&&<div className="amber" role="status">Refresh delayed · showing last available positions and quotes</div>}
      <div className={`countdown ${cd?.flat ? "flatten" : ""}`}>{zd ? zd.label : "0DTE Closeout · 3:20 PM ET"}{zd?.swingLabel ? ` · ${zd.swingLabel}` : ""} <InfoPopover topicId="flat"/></div>
      {risk?.available===false ? <div className="banner">Risk unavailable · refresh the account snapshot</div> : risk && (<div className="grid">
        <div><small className="dim">Buying power <InfoPopover topicId="risk"/></small><b>{account?.buying_power != null ? usd(account.buying_power) : "—"}</b><small className="dim">No per-trade cap</small></div>
        <div><small className="dim">Daily equity loss (25% cap) <InfoPopover topicId="daily"/></small><b className={risk.daily_loss_cap.breached ? "down" : ""}>{usd(risk.daily_loss_cap.drawdown_usd)} / {usd(risk.daily_loss_cap.cap_usd)}</b></div>
        <div><small className="dim">Trades today <InfoPopover topicId="slots"/></small><b>{tradesTodayLabel(risk.daily_trades.count)}</b></div>
      </div>)}
      {!equities.length && !options.length ? (
        positionsIncomplete ? <div className="banner amber">{expectedCount} open position{expectedCount === 1 ? "" : "s"} reported, but position details are unavailable — do not assume flat.</div>
          : !account ? <div className="banner">Account not synced — position status unknown.</div>
          : <div className="banner">No open positions. Flat.</div>
      ) : (
        <div className="pos">{equities.map((p) => {
          const r = positionRisk(p, px.get(String(p.symbol).toUpperCase()) ?? null);
          return (<div className="pc" key={p.id ?? `${p.symbol}:${formatLabel(p.side)}`}>
            <div className="pos-top"><b className="sym"><TickerLink symbol={p.symbol}/></b><b className={`pnl ${pnlCls(r.pnl_usd)}`}>{usd(r.pnl_usd)} ({pct(r.pnl_pct)})</b></div>
            <div className="pos-sub"><span className="chip">{p.side} · {n(p.qty, 0)}</span>{p.initial_cost_recovered===true&&<span className="badge-subdued">Cost basis recovered · House Money</span>}</div>
            <PreFlightBadge item={p} account={account} />
            <div className="kv"><span>Entry</span><b>{usd(p.avg_entry)}</b><span>Current</span><b>{usd(r.price)}</b>
              <span>Unrealized</span><b className={pnlCls(r.pnl_usd)}>{usd(r.pnl_usd)} ({pct(r.pnl_pct)})</b></div>
            <div className="sbar"><span className="down">{usd(p.trailing_stop ?? p.stop_price)}</span>
              {r.progress_pct === null ? <span className="dim">Stop/target not set</span> : <div className="bar"><u /><i style={{ left: `${r.progress_pct}%` }} /></div>}
              <span className="up">{usd(p.target_price)}</span></div>
            <div className="chips">{houseMoneyEligible(p) && r.house_money === "ready" && <span className="chip ok">House money: scale out half</span>}
              {houseMoneyEligible(p) && r.house_money === "armed" && <span className="chip">House-money scale-out armed{p.scale_out_price ? ` @ ${n(p.scale_out_price)}` : ""}</span>}</div>
            {houseMoneyEligible(p) && <HouseMoneyTracker compact qty={Number(p.qty)} avgEntry={p.avg_entry == null ? null : Number(p.avg_entry)} mark={r.price} isOption={false}
              scaledOut={!!p.scaled_out} costRecovered={p.initial_cost_recovered===true} contractsTrimmed={p.contracts_trimmed ?? null} />}
          </div>);
        })}</div>)}
      {options.length > 0 && (<><h3>Options &amp; multi-leg strategies</h3><OptionStrategies items={options} />
        <h3>Greeks &amp; theta decay <InfoPopover topicId="greeks"/></h3><div className="pos">{(options as Row[]).map((p, i) => {
          const legs = completeLegs(p); const u = underlyingOf(p);
          const snapshot=market.find(m=>String(m.symbol).toUpperCase()===u);
          const loss=legs.length?analyzeStrategy(legs,{spot:px.get(u)??lastClose[u]?.price,net:p.net_debit_credit,netType:p.net_type,dte:p.dte,steps:8}):null;
          const over=!!loss?.valid && loss.maxLoss!==null && account?.buying_power!=null && Math.abs(loss.maxLoss)>Number(account.buying_power);
          return (<div className="pc" key={`gk:${p.symbol}:${i}`}><div className="row"><b className="sym">{formatLabel(p.strategy_name ?? p.symbol)}<InfoPopover topicId={strategyTopic(p.strategy_name)}/></b><span className="chip">{u}</span></div>
            <PreFlightBadge item={{...p,max_loss:loss?.valid&&loss.maxLoss!=null?Math.abs(loss.maxLoss):p.max_loss,instrument_type:p.instrument_type??"option"}} account={account} />
            {(()=>{const spot=px.get(u)??lastClose[u]?.price??null;const g=spot&&legs.length?computePositionGreeks(legs,spot,legs.find((l)=>l.iv)?.iv??(Number(p.iv)>.01?Number(p.iv):defaultIv(px.get("VIX")))):null;
              return <WhatIfSlider input={{spot,delta:g?.delta??null,gamma:g?.gamma??null,multiplier:1,qty:1,cost:p.net_debit_credit!=null?Math.abs(Number(p.net_debit_credit))*100*Math.abs(Number(p.qty??1)):null,marketValue:p.market_value!=null?Number(p.market_value):null,equity:account?.total_equity??null}}/>})()}
            {loss?.valid&&<small className={over?"down":"dim"}>Max loss {loss.maxLoss==null?"Unlimited":usd(Math.abs(loss.maxLoss))}{over?" · Exceeds buying power":""}<InfoPopover topicId="risk"/></small>}
            {!legs.length&&<small className="amber">{p.expired?"Contract expired":legIssues(p).join(" · ")||"Check contract expiry and quantity"}</small>}
            {px.get(u)&&snapshot?.updated_at&&<small className="dim">Quote · {new Date(snapshot.updated_at).toLocaleString("en-US",{timeZone:"America/New_York"})} ET</small>}
            {px.get(u)&&!snapshot&&<small className="dim">{uqSource(u) === "last_close" ? "Last close" : "Live quote"} · {u} {usd(px.get(u))}</small>}
            {!px.get(u)&&lastClose[u]&&<small>Last close · {usd(lastClose[u].price)} · {new Date(lastClose[u].ts).toLocaleString("en-US",{timeZone:"America/New_York"})} ET</small>}<GreeksMeter breach={over||risk?.daily_loss_cap?.breached} compact legs={legs} underlying={px.get(u) ?? lastClose[u]?.price ?? null} iv={legs.find((l) => l.iv)?.iv ?? (Number(p.iv)>.01 ? Number(p.iv) : defaultIv(px.get("VIX") ?? null))} dte={p.dte == null ? null : Number(p.dte)} /></div>);
        })}</div>
        {(options as Row[]).filter(houseMoneyEligible).length > 0 && (<><h3>House-money scale-out <InfoPopover topicId="momentum"/></h3><div className="pos">{(options as Row[]).filter(houseMoneyEligible).map((p, i) => {
          const entry = p.avg_entry ?? p.entry_price ?? p.net_debit_credit ?? p.legs?.[0]?.entry_price; const mark = p.current_price ?? p.mark_price ?? p.legs?.[0]?.mark_price ?? null;
          return (<div className="pc" key={`hm:${p.symbol}:${i}`}><div className="row"><b className="sym">{formatLabel(p.strategy_name ?? p.symbol)}<InfoPopover topicId={strategyTopic(p.strategy_name)}/></b><span className="chip">{n(p.qty, 0)} contracts</span></div>
            <HouseMoneyTracker compact qty={Number(p.qty)} avgEntry={entry == null ? null : Number(entry)} mark={mark == null ? null : Number(mark)} isOption
              scaledOut={!!p.scaled_out} costRecovered={p.initial_cost_recovered===true} contractsTrimmed={p.contracts_trimmed ?? null} /></div>);
        })}</div></>)}</>)}
    </section>
  );
}
