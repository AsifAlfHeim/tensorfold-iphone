"use client";
import { useEffect, useState } from "react";
import { AiFleetPanel } from "./AiFleetPanel";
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

export type FleetSubtab = "ai-fleet" | "machines";

export function FleetCards({ beats, states }: { beats: Row[]; states: Record<string, string> }) {
  const [sub, setSub] = useState<FleetSubtab>("ai-fleet");
  const [focus, setFocus] = useState<string | null>(null);
  useEffect(() => {
    const jump = (e: Event) => {
      const d = (e as CustomEvent<{ tab?: string; subtab?: string; account_id?: string }>).detail;
      if (d?.subtab === "ai-fleet" || d?.subtab === "machines") setSub(d.subtab);
      setFocus(d?.account_id ?? null);
    };
    window.addEventListener("alena:health-jump", jump);
    return () => window.removeEventListener("alena:health-jump", jump);
  }, []);
  return (
    <section className="card" id="fleet"><h2>Fleet</h2>
      <div className="fleet-seg" role="group" aria-label="Fleet view">
        {(["ai-fleet", "machines"] as const).map((k) => (
          <button key={k} type="button" className="hdr-btn" aria-pressed={sub === k} onClick={() => setSub(k)}>{k === "ai-fleet" ? "AI Fleet" : "Machines"}</button>
        ))}
      </div>
      {sub === "ai-fleet" ? <AiFleetPanel focusAccount={focus} /> : <MachineCards beats={beats} states={states} />}
    </section>
  );
}
