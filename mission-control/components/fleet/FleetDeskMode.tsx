"use client";
import { useEffect, useRef } from "react";
import { Fleet, pct, tone, useClock } from "./types";
import { MachineInfo } from "./FleetInfraPanel";
import { PaceBar } from "./FleetBurnPacer";
export function FleetDeskMode({ data, close, error }: { data: Fleet; close: () => void; error: string }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  const now = useClock(),
    date = new Date(now),
    h = date.getHours(),
    s = data.settings,
    start = s.desk_dim_start_hour,
    end = s.desk_dim_end_hour;
  const dim = s.desk_night_dimming && (start > end ? h >= start || h < end : h >= start && h < end);
  const tick = Math.floor(now / 60000),
    offset = [1, 3, 4, 2, -1, -3, -4, -2];
  const active = data.lanes.filter((l) => l.status === "running" || l.status === "blocked");
  return (
    <dialog ref={ref} className="fm-desk" aria-label="Starship Desk Mode" onCancel={close}>
      <div
        className="fm"
        style={{
          filter: dim ? "brightness(.52)" : "none",
          transform: s.desk_burn_in_shift
            ? "translate(" + offset[tick % 8] + "px," + offset[(tick + 2) % 8] + "px)"
            : undefined,
        }}
      >
        <div className="fm-row">
          <h2>Alena / Starship · {data.relay_status}</h2>
          <strong>{date.toLocaleTimeString()}</strong>
          <button onClick={close}>Exit Desk Mode</button>
        </div>
        {error && <div role="alert">Snapshot stale · {error}</div>}
        <div className="fm-grid">
          {data.topology.nodes.map((n) => (
            <article key={n.id}>
              <MachineInfo node={n} />
            </article>
          ))}
        </div>
        <div className="fm-grid">
          <article>
            <h2>Active lanes · {active.length}</h2>
            {!active.length && "No active lanes"}
            {active.map((l) => (
              <div key={l.id}>
                <div className="fm-row">
                  <b>{l.name}</b>
                  <small>
                    {l.status} · {l.progress_pct}%
                  </small>
                </div>
                <div className="fm-track">
                  <div style={{ width: pct(l.progress_pct), background: tone(l.status) }} />
                </div>
                <small>{l.task}</small>
              </div>
            ))}
          </article>
          <article>
            <h2>Weekly pace</h2>
            {!data.burn.pacers.length && "No quotas reported"}
            {data.burn.pacers.map((p) => (
              <div key={p.account_id}>
                <div className="fm-row">
                  {p.display_name}
                  <b style={{ color: tone(p.status) }}>
                    {p.used_pct}% · {p.status.replace("_", " ")}
                  </b>
                </div>
                <PaceBar p={p} />
              </div>
            ))}
          </article>
        </div>
        <h2>Timeline · updated {new Date(data.generated_at).toLocaleTimeString()}</h2>
        <div style={{ display: "flex", overflowX: "auto", gap: 10 }}>
          {!data.lane_feed.length && "No events yet"}
          {data.lane_feed.slice(0, 12).map((e) => (
            <article key={e.id} style={{ minWidth: 220, flex: 1, borderTop: "2px solid " + tone(e.event_type) }}>
              <small>
                {new Date(e.timestamp).toLocaleTimeString()} · {e.lane_name}
              </small>
              <div>{e.message}</div>
            </article>
          ))}
        </div>
      </div>
    </dialog>
  );
}
