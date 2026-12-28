import {activeOptionStrategies,contractKey,normalizePositionRow} from "@/lib/options";
import {legsFromPosition} from "@/lib/optionsPayoff";
import type {Row} from "./format";

// Use the ingest aliases and expiry calendar, but never value only part of a spread.
export function normalizeUiPosition(position:Row):Row {
  const p:Row=normalizePositionRow(position);
  const legs=p.legs.map((leg:Row)=>({...leg,qty:leg.qty??p.qty,
    entry_price:leg.entry_price??(p.legs.length===1?p.avg_entry??p.entry_price:null),
    iv:Number(leg.iv)>.01?leg.iv:null}));
  return {...p,legs,qty:p.qty??legs[0]?.qty};
}
export const activeUiOptions=(monitors:Row[]=[],broker:Row[]=[])=>activeOptionStrategies(monitors,broker).map(normalizeUiPosition);
export const optionKey=(p:Row)=>contractKey(p)??[p.symbol,p.strategy_name,p.side].join("|");
export function completeLegs(p:Row){
  const legs=legsFromPosition(p);
  if(p.expired||!legs.length||legs.length!==p.legs?.length||Number(p.dte)<0||
    legs.some(l=>!(l.strike>0)||!Number.isFinite(l.strike)||!Number.isInteger(l.qty)||l.qty<1||(!l.expiry&&p.dte==null)))return [];
  return legs;
}
