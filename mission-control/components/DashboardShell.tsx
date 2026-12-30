"use client";
import { useEffect, useRef, useState, type ReactNode } from "react";
import {FIRST_SYNC_GRACE_MINUTES,OPEN_SECS,etClock,flatClock,isRegularHours} from "@/lib/marketCalendar";
import {ROBINHOOD_STALE_MINUTES,robinhoodSyncPillar} from "@/lib/aiFleet";
import { useRouter } from "next/navigation";
import { PlaybookGuideModal, InfoPopover } from "./PlaybookGuide";
import { usd, pnlCls, type Row } from "./format";
import { ThemeSelector } from "./ThemeSelector";
import { SessionPill } from "./LiveBits";
import { SessionPhaseBar } from "./SessionPhaseBar";
import { CommandSearch, MARKET_SYMBOL_EVENT, WATCHLIST_EVENT } from "./CommandSearch";
import { AmbientMode } from "./AmbientMode";
import { SystemHealthDot, HEALTH_JUMP_EVENT } from "./SystemHealthDot";
import { DisplayPrefs, SectionLayoutStyle, useUiPrefs } from "./DisplayPrefs";
import { diffTradeEvents } from "@/lib/round7";
import { playChime } from "@/lib/tradeChimes";
import { CORE_SYMBOLS } from "@/lib/watchlist";
import { dataModeBadge, dataModeOf, tradesTodayLabel, PORTFOLIO_VIEWS, PORTFOLIO_VIEW_KEY, parsePortfolioView, viewForSection, type PortfolioView } from "@/lib/round10";

export const AMBIENT_EVENT = "alena:ambient";

const tabs = {
  Trade:["positions","briefs","control","focus"],
  Watchlist:["watchlist","history"],
  Market:["market","split","chain","news"],
  Portfolio:["pf-live","portfolio","milestones","blotter","analytics","ladder","feed","decisions","recap"],
  Lab:["payoff","weekly","scorecard","shadow"],
  Fleet:["fleet"]
};
type Tab = keyof typeof tabs;
const names=Object.keys(tabs) as Tab[];
export function flatTime(now:Date) {
  const {phase,seconds:left}=flatClock(now);
  if(left==null)return phase[0].toUpperCase()+phase.slice(1);
  return left===0?"Be flat":[Math.floor(left/3600),Math.floor(left/60)%60,left%60].map(x=>String(x).padStart(2,"0")).join(":");
}

function Glance({account,risk,tools}:{account:Row|null;risk:Row|null;tools?:ReactNode}) {
  const [now,setNow]=useState<Date|null>(null);
  const time=now?flatTime(now):"—";
  const session=now?flatClock(now):null;
  useEffect(()=>{const tick=()=>setNow(new Date()); tick();const timer=setInterval(tick,1000);return ()=>clearInterval(timer)},[]);
  const cap=risk?.daily_loss_cap;
  const used=cap?.cap_usd>0 ? Math.max(0,100*cap.drawdown_usd/cap.cap_usd):cap?.breached?100:null;
  const remaining=used==null?null:Math.max(0,cap.cap_usd-cap.drawdown_usd);
  const critical=used!=null&&used>=85;
  // Until the first sync of the day, the prior session's snapshot stays usable for the same 30-minute grace as the health check.
  const inFirstSyncGrace=!!(now&&account?.daily_reset&&!risk?.stale&&etClock(now).secs<=OPEN_SECS+FIRST_SYNC_GRACE_MINUTES*60);
  const stale=risk?.stale || (!inFirstSyncGrace&&now&&isRegularHours(now)&&account?.updated_at&&now.getTime()-Date.parse(account.updated_at)>ROBINHOOD_STALE_MINUTES*60000);
  const unavailable=stale||risk?.available===false||!risk;
  const trades=unavailable?null:risk?.daily_trades?.count;
  const baseMode=dataModeBadge(dataModeOf(account),account?.updated_at,now?.getTime()??Date.now());
  const clock=now??new Date();
  const awaitingSession=!isRegularHours(clock)||(!!account?.updated_at&&etClock(new Date(account.updated_at)).date!==etClock(clock).date);
  const healthyOffHours=baseMode.mode==="LIVE"&&baseMode.stale&&awaitingSession&&!!account?.updated_at&&robinhoodSyncPillar(new Date(account.updated_at),clock).level==="green";
  const offHoursText=!healthyOffHours?"":isRegularHours(clock)?"LIVE · Awaiting today's first sync":"LIVE · Market closed";
  const mode=healthyOffHours?{...baseMode,freshness:offHoursText.replace("LIVE · ",""),text:offHoursText,cls:"live",stale:false}:baseMode;
  // Unrealized P&L of the positions actually held (overnight holds included), not the daily figure that resets each day.
  const pnl=stale?null:risk?.open_pnl;
  return <>
    <div className="brand-bar"><span className="brand"><img src="/icon.png" alt="" width={28} height={28}/><strong>Alena</strong></span><span className={`mode-badge ${mode.cls}`} data-testid="data-mode" aria-label={`Data mode ${mode.text}`}>{mode.text}</span><SessionPill/><span className="brand-sp"/>{tools}<ThemeSelector/></div>
    <div className="glance-title"><strong>Work Glance</strong><small>{account?.updated_at?(stale?"Stale · ":"As of ")+new Date(account.updated_at).toLocaleString("en-US",{timeZone:"America/New_York",month:"short",day:"numeric",hour:"numeric",minute:"2-digit"})+" ET":"No sync time"}</small><PlaybookGuideModal label="Playbook ?"/></div>
    <div className="glance">
      <div><small>Account equity</small><b>{usd(account?.total_equity)}</b></div>
      <div><small>Open P&amp;L</small><b className={pnlCls(pnl)}>{usd(pnl)}</b></div>
      <div className={unavailable?"amber":critical?"down":Number(used)>=70?"amber":""}><small>Daily risk remaining <InfoPopover topicId="daily"/></small><b>{usd(unavailable?null:remaining)} <em>{used==null||unavailable?"":Math.max(0,100-used).toFixed(0)+"%"}</em></b><small>{unavailable?"Risk unavailable":`${cap?.pct??25}% daily equity cap · ${trades==null?"Trades today: —":tradesTodayLabel(trades)}`}</small></div>
      <div><small>0DTE Closeout <InfoPopover topicId="flat"/></small><b className={time==="Be flat"?"down":""}>{time}</b><small>0DTE only · {session?.cutoff??"3:20 PM ET"} · swings overnight eligible</small></div>
    </div>
    <SessionPhaseBar/>
    {!unavailable&&critical&&<div role="alert" className="risk-alert">{cap.breached?"Daily cap breached · No new entries":"Critical · "+used.toFixed(0)+"% of daily loss cap used"}</div>}
  </>;
}
export function DashboardShell({account,risk,children}:{account:Row|null;risk:Row|null;children:ReactNode}) {
  const router=useRouter();
  const [searchOpen,setSearchOpen]=useState(false);
  const [ambient,setAmbient]=useState<string|null>(null);
  const [watched,setWatched]=useState<string[]>([...CORE_SYMBOLS]);
  const [prefs]=useUiPrefs();
  useEffect(()=>{
    const key=(event:KeyboardEvent)=>{
      const cmdK=(event.ctrlKey||event.metaKey)&&event.key.toLowerCase()==="k";
      if(cmdK){event.preventDefault();setSearchOpen(o=>!o);return}
      if(document.querySelector("dialog[open]")||(event.target as HTMLElement)?.closest("input,select,textarea,[contenteditable]"))return;
      if(event.key==="/"){event.preventDefault();setSearchOpen(true)}
    };
    const list=(e:Event)=>{const s=(e as CustomEvent<{symbols?:string[]}>).detail?.symbols;if(Array.isArray(s))setWatched(s)};
    const amb=(e:Event)=>setAmbient((e as CustomEvent<{symbol?:string}>).detail?.symbol??"SPY");
    fetch("/api/watchlist",{cache:"no-store"}).then(r=>r.ok?r.json():null).then(j=>{if(Array.isArray(j?.symbols))setWatched(j.symbols)}).catch(()=>{});
    window.addEventListener("keydown",key);window.addEventListener(WATCHLIST_EVENT,list);window.addEventListener(AMBIENT_EVENT,amb);
    return()=>{window.removeEventListener("keydown",key);window.removeEventListener(WATCHLIST_EVENT,list);window.removeEventListener(AMBIENT_EVENT,amb)}
  },[]);
  // Trade chimes: diff live trade snapshots; the first load only seeds state.
  const lastTrades=useRef<Row[]|null>(null);
  useEffect(()=>{
    if(!prefs.chimes){lastTrades.current=null;return}
    let live=true;
    const poll=()=>fetch("/api/portfolio",{cache:"no-store"}).then(r=>r.ok?r.json():null).then(j=>{
      if(!live||!Array.isArray(j?.trades))return;
      const events=diffTradeEvents(lastTrades.current,j.trades);lastTrades.current=j.trades;
      events.slice(0,3).forEach((e,i)=>setTimeout(()=>playChime(e.kind),i*450));
    }).catch(()=>{});
    void poll();const id=setInterval(()=>{if(!document.hidden)void poll()},15000);
    return()=>{live=false;clearInterval(id)};
  },[prefs.chimes]);
  const [active,setActive]=useState<Tab>("Trade");
  const [pfView,setPfViewState]=useState<PortfolioView>("live");
  const setPfView=(v:PortfolioView)=>{setPfViewState(v);try{localStorage.setItem(PORTFOLIO_VIEW_KEY,v)}catch{}};
  useEffect(()=>{try{const q=new URLSearchParams(location.search).get("view");setPfViewState(parsePortfolioView(q??localStorage.getItem(PORTFOLIO_VIEW_KEY)))}catch{}},[]);
  const header=useRef<HTMLElement>(null);
  useEffect(()=>{
    const timer=setInterval(()=>{if(!document.hidden)router.refresh()},30000);
    const resize=new ResizeObserver(([e])=>document.documentElement.style.setProperty("--glance-height",e.target.getBoundingClientRect().height+"px"));
    if(header.current)resize.observe(header.current);
    const navigate=()=>{
      const id=location.hash.slice(1);
      setActive(names.find(t=>tabs[t].includes(id))??"Trade");
      const pv=viewForSection(id);if(pv){setPfViewState(pv);try{localStorage.setItem(PORTFOLIO_VIEW_KEY,pv)}catch{}}
      if(id)requestAnimationFrame(()=>document.getElementById(id)?.scrollIntoView());
    };
    const preview=()=>{location.hash="payoff";navigate()};
    navigate();
    const mount=new MutationObserver(()=>{
      const target=document.getElementById(location.hash.slice(1));
      if(target){target.scrollIntoView();mount.disconnect()}
    });
    if(location.hash&&!document.getElementById(location.hash.slice(1)))mount.observe(document.body,{childList:true,subtree:true});
    window.addEventListener("hashchange",navigate);
    window.addEventListener("alena:payoff-preview",preview);
    const healthJump=(e:Event)=>{
      const tab=(e as CustomEvent<{tab?:string}>).detail?.tab;
      if(tab!=="Fleet"&&tab!=="Portfolio")return;
      setActive(tab);
      const id=tabs[tab][0];
      if(location.hash!=="#"+id)history.replaceState(null,"","#"+id);
      requestAnimationFrame(()=>document.getElementById(id)?.scrollIntoView());
    };
    window.addEventListener(HEALTH_JUMP_EVENT,healthJump);
    return ()=>{window.removeEventListener(HEALTH_JUMP_EVENT,healthJump);clearInterval(timer);mount.disconnect();resize.disconnect();window.removeEventListener("hashchange",navigate);window.removeEventListener("alena:payoff-preview",preview)};
  },[router]);
  return <>
    <SectionLayoutStyle prefs={prefs}/>
    <header className="workspace" ref={header}><Glance account={account} risk={risk} tools={<span className="hdr-tools">
      <SystemHealthDot/>
      <button type="button" className="hdr-btn" aria-label="Search symbols (⌘K)" title="Search symbols (⌘K / Ctrl+K)" onClick={()=>setSearchOpen(true)}>⌘K</button>
      <button type="button" className="hdr-btn" aria-label="Ambient desk mode" onClick={()=>setAmbient("SPY")}>Ambient</button>
      <DisplayPrefs/></span>}/>
      <nav aria-label="Workspaces">{names.map(t=><a key={t} href={"#"+tabs[t][0]} aria-current={active===t?"page":undefined} onClick={()=>setActive(t)}>{t}</a>)}<PlaybookGuideModal/></nav>
    </header>
    <CommandSearch open={searchOpen} onClose={()=>setSearchOpen(false)} watched={watched}/>
    <AmbientMode open={ambient!=null} initial={ambient??"SPY"} onClose={()=>setAmbient(null)} symbols={watched} account={account} openPnl={risk?.open_pnl??null}/>
    <div className="workspace-content" data-active={active} data-pfview={pfView}>
      {active==="Portfolio"&&<div className="seg pf-views" role="tablist" aria-label="Portfolio views">{PORTFOLIO_VIEWS.map(v=><button key={v} type="button" role="tab" aria-selected={pfView===v} className={pfView===v?"on":""} onClick={()=>setPfView(v)}>{v[0].toUpperCase()+v.slice(1)}</button>)}</div>}
      {children}</div>
  </>;
}
