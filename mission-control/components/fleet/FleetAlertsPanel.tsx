"use client";
import { useState } from "react";
import { Fleet, tone, when, write, useFleet } from "./types";
import { FleetSettingsPanel } from "./FleetSettingsPanel";
export function FleetAlertsPanel({ data, refresh }: { data: Fleet; refresh: () => void }) {
  const live = useFleet("alerts", 15);
  const [filter, set] = useState("all"),
    [busy, lock] = useState(false),
    [message, report] = useState(""),
    [editing, edit] = useState("");
  const alerts = (live.data?.alerts ?? data.alerts).filter((a) => filter === "all" || a.severity === filter);
  async function act(key: string, action: "acknowledge" | "snooze_1h" | "unsnooze") {
    lock(true);
    report("");
    try {
      const r = await write("alerts", { key, action });
      report(r.key + " · " + r.state);
      refresh();
      await live.refresh();
    } catch (e) {
      report(String(e));
    } finally {
      lock(false);
    }
  }
  return (
    <div className="fm">
      <div className="pills">
        {["all", "critical", "warning", "info"].map((f) => (
          <button className="pill" key={f} aria-pressed={filter === f} onClick={() => set(f)}>
            {f}
          </button>
        ))}
      </div>
      <div role="status">{message || live.error}</div>
      {!alerts.length && "No matching alerts"}
      {alerts.map((a) => (
        <article key={a.key} style={{ borderLeft: "3px solid " + tone(a.severity) }}>
          <div className="fm-row">
            <b>
              <span style={{ color: tone(a.severity) }}>{a.severity} · </span>
              {a.title}
            </b>
            <small>
              {a.source} · {when(a.created_at)}
            </small>
          </div>
          <p>{a.message}</p>
          <div className="fm-row">
            <span className="badge">
              {a.state}
              {a.snoozed_until && " until " + when(a.snoozed_until)}
            </span>
            <div className="pills">
              <button disabled={busy || a.state === "acknowledged"} onClick={() => act(a.key, "acknowledge")}>
                Acknowledge
              </button>
              {a.state === "snoozed" ? (
                <button disabled={busy} onClick={() => act(a.key, "unsnooze")}>
                  Unsnooze
                </button>
              ) : (
                <button disabled={busy} onClick={() => act(a.key, "snooze_1h")}>
                  Snooze 1 hour
                </button>
              )}
              <button aria-expanded={editing === a.key} onClick={() => edit(editing === a.key ? "" : a.key)}>
                Thresholds & mute
              </button>
            </div>
          </div>
          {editing === a.key && <FleetSettingsPanel alertsOnly settings={data.settings} refresh={refresh} />}
        </article>
      ))}
    </div>
  );
}
