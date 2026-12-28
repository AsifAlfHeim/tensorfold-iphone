"use client";
import { useEffect, useRef, useState, type ReactNode } from "react";
import {flatClock} from "@/lib/marketCalendar";
import { useRouter } from "next/navigation";
import { PlaybookGuideModal, InfoPopover } from "./PlaybookGuide";
import { usd, pnlCls, type Row } from "./format";
import { ThemeSelector } from "./ThemeSelector";
import { SessionPill } from "./LiveBits";

const tabs = {
  Trade:["positions","briefs","control","focus"],
  Watchlist:["watchlist","history"],
  Market:["market","chain","news"],
  Portfolio:["portfolio","analytics","ladder","feed","decisions","recap"],
  Lab:["payoff","scorecard","shadow"],
  Fleet:["fleet"]
};
type Tab = keyof typeof tabs;
const names=Object.keys(tabs) as Tab[];
export function flatTime(now:Date) {
  const {phase,seconds:left}=flatClock(now);
  if(left==null)return phase[0].toUpperCase()+phase.slice(1);
  return left===0?"Be flat":[Math.floor(left/3600),Math.floor(left/60)%60,left%60].map(x=>String(x).padStart(2,"0")).join(":");
}

function Glance({account,risk}:{account:Row|null;risk:Row|null}) {
  const [now,setNow]=useState<Date|null>(null);
  const time=now?flatTime(now):"—";
  const session=now?flatClock(now):null;
  useEffect(()=>{const tick=()=>setNow(new Date()); tick();const timer=setInterval(tick,1000);return ()=>clearInterval(timer)},[]);
  const cap=risk?.daily_loss_cap;
  const used=cap?.cap_usd>0 ? Math.max(0,100*cap.drawdown_usd/cap.cap_usd):cap?.breached?100:null;
  const remaining=used==null?null:Math.max(0,cap.cap_usd-cap.drawdown_usd);
  const critical=used!=null&&used>=85;
  const stale=risk?.stale || (now&&session?.phase==="counting"&&account?.updated_at&&now.getTime()-Date.parse(account.updated_at)>300000);
  const unavailable=stale||risk?.available===false||!risk;
  const slots=unavailable?null:risk?.daily_trades?.remaining;
  const pnl=stale||risk?.missing_fields?.includes("day_unrealized_pnl")?null:account?.day_unrealized_pnl;
  return <>
    <div className="brand-bar"><span className="brand"><img src="/icon.png" alt="" width={28} height={28}/><strong>Alena</strong></span><SessionPill/><span className="brand-sp"/><ThemeSelector/></div>
    <div className="glance-title"><strong>Work Glance</strong><small>{account?.updated_at?(stale?"Stale · ":"As of ")+new Date(account.updated_at).toLocaleString("en-US",{timeZone:"America/New_York",month:"short",day:"numeric",hour:"numeric",minute:"2-digit"})+" ET":"No sync time"}</small><PlaybookGuideModal label="Playbook ?"/></div>
    <div className="glance">
      <div><small>Account equity</small><b>{usd(account?.total_equity)}</b></div>
      <div><small>Open P&amp;L</small><b className={pnlCls(pnl)}>{usd(pnl)}</b></div>
      <div className={unavailable?"amber":critical?"down":Number(used)>=70?"amber":""}><small>Daily risk remaining <InfoPopover topicId="daily"/></small><b>{usd(unavailable?null:remaining)} <em>{used==null||unavailable?"":Math.max(0,100-used).toFixed(0)+"%"}</em></b><small>{unavailable?"Risk unavailable":`${cap?.pct??24}% cap · ${slots??"—"} ${slots===1?"trade":"trades"} left`}</small></div>
      <div><small>Hard flat <InfoPopover topicId="flat"/></small><b className={time==="Be flat"?"down":""}>{time}</b><small>{session?.cutoff??"3:20 PM ET"}</small></div>
    </div>
    {!unavailable&&critical&&<div role="alert" className="risk-alert">{cap.breached?"Daily cap breached · No new entries":"Critical · "+used.toFixed(0)+"% of daily loss cap used"}</div>}
  </>;
}
export function DashboardShell({account,risk,children}:{account:Row|null;risk:Row|null;children:ReactNode}) {
  const router=useRouter();
  const search=useRef<HTMLDialogElement>(null);
  const [ticker,setTicker]=useState("");
  useEffect(()=>{
    const key=(event:KeyboardEvent)=>{
      if(document.querySelector("dialog[open]")||(event.target as HTMLElement)?.closest("input,select,textarea,[contenteditable]"))return;
      if(event.key==="/"||((event.ctrlKey||event.metaKey)&&event.key.toLowerCase()==="k")){
        event.preventDefault();search.current?.showModal();
      }
    };
    window.addEventListener("keydown",key);return()=>window.removeEventListener("keydown",key)
  },[]);
  const [active,setActive]=useState<Tab>("Trade");
  const header=useRef<HTMLElement>(null);
  useEffect(()=>{
    const timer=setInterval(()=>{if(!document.hidden)router.refresh()},30000);
    const resize=new ResizeObserver(([e])=>document.documentElement.style.setProperty("--glance-height",e.target.getBoundingClientRect().height+"px"));
    if(header.current)resize.observe(header.current);
    const navigate=()=>{
      const id=location.hash.slice(1);
      setActive(names.find(t=>tabs[t].includes(id))??"Trade");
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
    return ()=>{clearInterval(timer);mount.disconnect();resize.disconnect();window.removeEventListener("hashchange",navigate);window.removeEventListener("alena:payoff-preview",preview)};
  },[router]);
  return <>
    <header className="workspace" ref={header}><Glance account={account} risk={risk}/>
      <nav aria-label="Workspaces">{names.map(t=><a key={t} href={"#"+tabs[t][0]} aria-current={active===t?"page":undefined} onClick={()=>setActive(t)}>{t}</a>)}<PlaybookGuideModal/></nav>
    </header>
    <dialog className="playbook" ref={search} aria-label="Open ticker">
      <form className="guide-body row" onSubmit={event=>{event.preventDefault();if(/^[A-Z][A-Z0-9.-]{0,9}$/.test(ticker))router.push("/ticker/"+encodeURIComponent(ticker))}}>
        <input autoFocus aria-label="Ticker symbol" value={ticker} placeholder="Ticker symbol" onChange={e=>setTicker(e.target.value.toUpperCase())}/>
        <button type="submit">Open ticker</button><button type="button" onClick={()=>search.current?.close()}>Cancel</button>
      </form>
    </dialog>
    <div className="workspace-content" data-active={active}>{children}</div>
  </>;
}
