"use client";
import { useEffect, useState } from "react";
import { AiFleetPanel } from "./AiFleetPanel";
import { FleetOverviewPanel } from "./fleet/FleetOverviewPanel";
import { FleetBurnPacer } from "./fleet/FleetBurnPacer";
import { FleetLanesPanel } from "./fleet/FleetLanesPanel";
import { FleetInfraPanel } from "./fleet/FleetInfraPanel";
import { FleetAlertsPanel } from "./fleet/FleetAlertsPanel";
import { FleetSettingsPanel } from "./fleet/FleetSettingsPanel";
import { FleetDeskMode } from "./fleet/FleetDeskMode";
import { FleetReviewPanel } from "./fleet/FleetReviewPanel";
import { tone, useFleet } from "./fleet/types";
import { CHAIN, LABEL, type MachineId } from "@/lib/failover";
import { isOptionalStandbyMachine } from "@/lib/aiFleet";
import { n, tempC, ago, type Row } from "./format";

const uptime = (s: unknown) => {
  if (s === null || s === undefined) return null;
  const t = Number(s), d = Math.floor(t / 86400), h = Math.floor((t % 86400) / 3600), m = Math.floor((t % 3600) / 60);
  return d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`;
};
const tv = (b: Row, k: string) => b[k] ?? b.meta?.[k] ?? null;
const power = (b: Row) => {
  const st = tv(b, "power_state") as string | null, bat = tv(b, "battery_pct");
  if ((!st || st === "Unknown") && bat === null) return "—";
  const ac = !!st && /ac|plug|charg/i.test(st) && !/discharg/i.test(st);
  return `${ac ? "AC" : st === "Battery" ? "Battery" : "Power"}${bat !== null ? ` · ${Number(bat).toFixed(0)}%` : ""}`;
};
const THERMAL = ["nominal", "fair", "serious", "critical"];

export function MachineCards({ beats, states }: { beats: Row[]; states: Record<string, string> }) {
  const by = new Map(beats.map((b) => [b.machine_id, b]));
  return (
    <div className="fleet">
      {CHAIN.map((id: MachineId, i) => {
        const b = by.get(id), raw = states[id] ?? "offline";
        // Optional standby (PROLED): offline/stale shows a neutral "Standby" instead of an alarming offline badge.
        const restingStandby = raw === "offline" && isOptionalStandbyMachine(id);
        const st = restingStandby ? "standby-optional" : raw;
        const th = b ? String(tv(b, "thermal_state") ?? "").toLowerCase() : "";
        const used = b ? tv(b, "ram_used_gb") : null, tot = b ? tv(b, "ram_total_gb") : null;
        return (
          <div className={`m ${st}`} key={id}>
            <div className="row"><b>#{i + 1} {LABEL[id]}</b><span className="tag">{restingStandby ? "STANDBY" : st.toUpperCase()}</span></div>
            {!b ? <span className="dim">No heartbeat yet</span> : (<>
              <div className="kv">
                <span>CPU</span><b>{n(tv(b, "cpu_pct"), 0)}{tv(b, "cpu_pct") === null ? "" : "%"}</b>
                <span>GPU</span><b>{n(tv(b, "gpu_pct"), 0)}{tv(b, "gpu_pct") === null ? "" : "%"}</b>
                <span>RAM</span><b>{n(tv(b, "ram_pct"), 0)}{tv(b, "ram_pct") === null ? "" : "%"}{used !== null && tot !== null ? ` (${n(used, 1)}/${n(tot, 1)} GB)` : ""}</b>
                <span>Temp</span><b>{tempC(tv(b, "temp_c"))}</b>
                <span>Power</span><b>{power(b)}</b>
                <span>Uptime</span><b>{uptime(tv(b, "uptime_seconds")) ?? "—"}</b>
              </div>
              <div className="chips">
                {THERMAL.includes(th) && <span className={`chip th-${th}`}>Thermal {th}</span>}
                {b.gaming_mode && st !== "gaming" && <span className="chip warn">Paused (gaming)</span>}
                <span className="chip dim">Seen {ago(b.last_seen)}</span>
              </div>
            </>)}
          </div>);
      })}
    </div>
  );
}

const views = {
  overview: "Overview",
  "ai-fleet": "AI Fleet & Burn",
  lanes: "Lanes & Feed",
  machines: "Machines",
  infra: "Topology & Infra",
  alerts: "Alerts",
  review: "Review",
  settings: "Settings",
};
export type FleetSubtab = keyof typeof views;

// The shell owns #fleet. Keep the nested view in the query rather than replacing its anchor.
function route(tab: FleetSubtab) {
  const url = new URL(location.href);
  url.searchParams.set("fleet", tab);
  url.hash = "fleet";
  history.replaceState(history.state, "", url);
}

export function FleetCards({ beats, states }: { beats: Row[]; states: Record<string, string> }) {
  const [sub, setSub] = useState<FleetSubtab>("overview");
  const [desk, setDesk] = useState(false);
  const [reviewOpened, showReview] = useState(false);
  const { data, error, refresh } = useFleet("status", desk ? 5 : 20);
  const settings = useFleet("settings", 0, sub === "settings");
  const currentSettings = settings.data?.settings ?? data?.settings;
  function open(tab: FleetSubtab) {
    setSub(tab);
    route(tab);
    if (tab === "review") showReview(true);
  }
  const [focus, setFocus] = useState<string | null>(null);
  useEffect(() => {
    const restore = () => {
      const value = new URLSearchParams(location.search).get("fleet");
      if (value && Object.prototype.hasOwnProperty.call(views, value)) {
        setSub(value as FleetSubtab);
        if (value === "review") showReview(true);
        if (!location.hash) location.hash = "fleet";
      }
    };
    restore();
    const jump = (e: Event) => {
      const d = (e as CustomEvent<{ tab?: string; subtab?: string; account_id?: string }>).detail;
      if (d?.subtab === "ai-fleet" || d?.subtab === "machines") open(d.subtab);
      setFocus(d?.account_id ?? null);
    };
    window.addEventListener("alena:health-jump", jump);
    window.addEventListener("popstate", restore);
    return () => {
      window.removeEventListener("alena:health-jump", jump);
      window.removeEventListener("popstate", restore);
    };
  }, []);
  return (
    <section className="card" id="fleet">
      <style>{`
      #fleet{min-width:0}
      .fm,.fm-grid{display:grid;gap:12px;min-width:0;grid-template-columns:minmax(0,1fr);font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
      .fm-grid{grid-template-columns:repeat(auto-fit,minmax(min(100%,210px),1fr))}
      .fm-row{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
      .fm-row h2{margin:0}
      #fleet .fleet-seg{display:flex;flex-wrap:wrap;margin:12px 0 16px;border-bottom:1px solid var(--line);padding-bottom:10px}
      #fleet .fleet-seg button,.fm button{font-size:13px;min-height:34px;white-space:normal}
      #fleet .fleet-seg button[aria-pressed=true],.fm button[aria-pressed=true],#fleet .fm-primary{outline:none;color:var(--acc);border-color:var(--acc);background:#60a5fa18}
      .fm button:disabled,#fleet .fm-primary:disabled{opacity:.48;cursor:not-allowed}
      .fm article,.fm .fm-tile{background:linear-gradient(135deg,#ffffff08,#ffffff02);border:1px solid var(--line,#292932);border-radius:12px;padding:14px;min-width:0;text-align:left}
      .fm article>*+*{margin-top:8px}
      .fm strong{font-size:clamp(21px,2vw,32px);letter-spacing:-.04em}
      .fm small,.fm summary{color:var(--dim);font-size:12px}
      .fm summary{cursor:pointer}
      .fm a{color:var(--acc)}
      .fm .badge{font-size:12px;border:1px solid currentColor;border-radius:99px;padding:2px 8px}
      .fm .fm-track{background:#88889235;position:relative;height:6px;border-radius:8px;margin:12px 0}
      .fm-track div{height:100%;border-radius:inherit}
      .fm-track i{position:absolute;top:-3px;height:12px;border-left:2px solid var(--fg)}
      .fm fieldset{padding:0;margin:0;border:0}
      .fm label{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:6px;min-width:0}
      .fm input,.fm select,.fm textarea{max-width:100%;min-width:0;accent-color:var(--acc);background:var(--bg);border:1px solid var(--line,#303038);border-radius:8px;padding:9px;color:var(--fg);font:inherit}
      .fm textarea,.fm input[type=url],.fm input[type=file]{width:100%}
      .fm input[type=number]{width:96px}
      .fm [role=alert]{color:var(--warn)}
      .fm-desk{position:fixed;inset:0;width:100vw;height:100dvh;max-width:none;max-height:none;border:0;margin:0;padding:clamp(16px,2vw,48px);background:radial-gradient(ellipse at top left,#0a2336,transparent 65%),#020508;color:var(--fg);overscroll-behavior:contain}
      .fm-desk article{background:#0b172488;border-color:#7bcfff30;backdrop-filter:blur(12px)}
      .fm-desk .fm{transition:filter 2s,transform 2s}
      @media(orientation:landscape) and (min-width:620px){.fm-desk .fm-grid{grid-template-columns:repeat(auto-fit,minmax(0,1fr))}.fm-desk article{padding:10px}}
      @media(min-aspect-ratio:24/9){.fm-desk .fm{grid-template-columns:1fr 1.3fr}.fm-desk .fm>:not(.fm-grid){grid-column:1/-1}}
      @media(max-width:520px){#fleet .fleet-seg{display:grid;grid-template-columns:1fr 1fr}.fm .pk{flex-wrap:wrap}}
      `}</style>
      <div className="fm-row">
        <h2>Fleet</h2>
        {data && (
          <small style={{ color: tone(data.relay_status) }}>
            Relay · {data.relay_status} · {new Date(data.generated_at).toLocaleTimeString()}
          </small>
        )}
        <button className="fm-primary" disabled={!data} onClick={() => setDesk(true)}>
          Desk Mode ↗
        </button>
      </div>
      <div className="fleet-seg" role="group" aria-label="Fleet view">
        {(Object.keys(views) as FleetSubtab[]).map((k) => (
          <button key={k} type="button" className="hdr-btn" aria-pressed={sub === k} onClick={() => open(k)}>
            {views[k]}
          </button>
        ))}
      </div>
      {sub === "machines" && <MachineCards beats={beats} states={states} />}
      {sub === "ai-fleet" && <AiFleetPanel focusAccount={focus} />}
      {reviewOpened && (
        <div hidden={sub !== "review"}>
          <FleetReviewPanel />
        </div>
      )}
      {sub !== "machines" &&
        sub !== "review" &&
        sub !== "settings" &&
        (error ? (
          <p role="alert">
            {data ? "Showing last snapshot" : "Fleet status unavailable"} · {error}{" "}
            <button onClick={refresh}>Retry</button>
          </p>
        ) : (
          !data && <p>Loading fleet…</p>
        ))}
      {sub === "settings" &&
        (currentSettings ? (
          <FleetSettingsPanel
            settings={currentSettings}
            refresh={() => Promise.all([settings.refresh(), refresh()])}
          />
        ) : settings.error ? (
          <button onClick={settings.refresh}>{settings.error} · Retry</button>
        ) : (
          "Loading settings…"
        ))}
      {data && (
        <>
          {sub === "overview" && <FleetOverviewPanel data={data} desk={() => setDesk(true)} open={open} />}
          {sub === "ai-fleet" && <FleetBurnPacer data={data} />}
          {sub === "lanes" && <FleetLanesPanel data={data} refresh={refresh} />}
          {sub === "infra" && <FleetInfraPanel data={data} />}
          {sub === "alerts" && <FleetAlertsPanel data={data} refresh={refresh} />}
          {desk && <FleetDeskMode data={data} error={error} close={() => setDesk(false)} />}
        </>
      )}
    </section>
  );
}
