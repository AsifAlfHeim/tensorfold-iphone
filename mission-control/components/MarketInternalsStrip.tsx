"use client";
import { InfoPopover } from "./PlaybookGuide";
import { useEffect, useState } from "react";
import { n, pct } from "./format";
import { C, pillStyle } from "./ui";

type Item = { symbol: string; label: string; group: "macro" | "sector"; price: number | null; change: number | null; change_pct: number | null; updated_at: string | null };
type Payload = { updated_at: string | null; regime: "Risk-On" | "Mixed" | "Risk-Off"; source: "live" | "cache" | "watcher"; items: Item[] };
const REG = { "Risk-On": C.up, Mixed: C.amber, "Risk-Off": C.down } as const;
const FALLBACK: Item[] = [["^VIX", "VIX", "macro"], ["^TNX", "10Y", "macro"], ["DX-Y.NYB", "DXY", "macro"], ["XLK", "XLK", "sector"], ["SMH", "SMH", "sector"], ["XLF", "XLF", "sector"], ["XLE", "XLE", "sector"]]
  .map(([symbol, label, group]) => ({ symbol, label, group: group as Item["group"], price: null, change: null, change_pct: null, updated_at: null }));
/** VIX / yields / dollar rising is risk-off, so invert their color. */
const inverse = (s: string) => s === "^VIX" || s === "^TNX" || s === "DX-Y.NYB";

let shared:Promise<Payload|null>|null=null;
let fetched=0;
function internals(){
  if(!shared||Date.now()-fetched>30000){
    fetched=Date.now();
    shared=fetch("/api/market/internals",{cache:"no-store",credentials:"same-origin"}).then(r=>r.ok?r.json():null).catch(()=>null);
  }
  return shared;
}

/** Compact market-internals pulse bar: regime pill + macro & sector tape. Refreshes every 60s. */
export function MarketInternalsStrip() {
  const [d, setD] = useState<Payload | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      const j=await internals();if(live&&j?.items)setD(j);
    };
    void load(); const t = setInterval(load, 60000);
    return () => { live = false; clearInterval(t); };
  }, []);
  const items = d?.items?.length ? d.items : FALLBACK;
  const reg = d?.regime ?? null;
  return (
    <div className="internals" tabIndex={0} role="status" aria-label="Market internals" style={{ display: "flex", alignItems: "center", gap: 8, overflowX: "auto", padding: "6px 8px", margin: "0 0 10px",
      background: C.bg, border: `1px solid ${C.line}`, borderRadius: 10, fontSize: 12, scrollbarWidth: "thin" }}>
      <span>Internals <InfoPopover topicId="internals"/></span><span style={pillStyle(reg ? REG[reg] : C.mute)} title={d?.updated_at ? `Updated ${new Date(d.updated_at).toLocaleTimeString()} · ${d.source}` : "Waiting for internals"}>
        <i style={{ width: 6, height: 6, borderRadius: 6, background: reg ? REG[reg] : C.mute }} />{reg ?? "—"}</span>
      {items.map((it, i) => {
        const v = it.change_pct; const good = !v ? null : inverse(it.symbol) ? v <= 0 : v >= 0;
        const col = good == null ? C.mute : good ? C.up : C.down;
        return (<span key={it.symbol} style={{ display: "inline-flex", alignItems: "center", gap: 5, whiteSpace: "nowrap",
          paddingLeft: i === 3 ? 8 : 0, borderLeft: i === 3 ? `1px solid ${C.line}` : undefined }}>
          <b style={{ color: C.dim, fontWeight: 600 }}>{it.label}<InfoPopover topicId={it.label==="VIX"?"vix":"internals"}/></b>
          <span style={{ color: C.text, fontVariantNumeric: "tabular-nums" }}>{n(it.price)}</span>
          <span style={{ ...pillStyle(col), padding: "0 5px", fontVariantNumeric: "tabular-nums" }}>{pct(v)}</span></span>);
      })}
    </div>
  );
}
