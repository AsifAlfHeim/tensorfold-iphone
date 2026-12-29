"use client";
import { Fleet, money, tone } from "./types";
import { LaneGraph } from "./FleetLanesPanel";
function Trend({ values, label, color }: { values: number[]; label: string; color: string }) {
  const max = Math.max(...values, 1);
  return (
    <article>
      <h2>{label} · 7d</h2>
      <strong>
        {label === "Cost"
          ? money(values.reduce((a, b) => a + b, 0))
          : values.reduce((a, b) => a + b, 0).toLocaleString()}
      </strong>
      {values.length ? (
        <svg
          viewBox="0 0 210 44"
          width="100%"
          height="52"
          role="img"
          aria-label={label + ": " + values.join(", ")}
        >
          <polyline
            fill="none"
            stroke={color}
            strokeWidth="2"
            points={values
              .map((v, i) => [4 + (i * 202) / Math.max(1, values.length - 1), 40 - (36 * v) / max].join(","))
              .join(" ")}
          />
          {values.map((v, i) => (
            <circle
              key={i}
              cx={4 + (i * 202) / Math.max(1, values.length - 1)}
              cy={40 - (36 * v) / max}
              r="3"
              fill={color}
            >
              <title>{v}</title>
            </circle>
          ))}
        </svg>
      ) : (
        <p>No usage samples</p>
      )}
    </article>
  );
}
export function FleetOverviewPanel({
  data,
  desk,
  open,
}: {
  data: Fleet;
  desk: () => void;
  open: (tab: "lanes" | "infra" | "alerts") => void;
}) {
  const o = data.overview,
    points = o.sparkline_7d.slice(-7);
  return (
    <div className="fm">
      <div className="fm-row">
        <h2>Fleet overview</h2>
        <button className="fm-primary" onClick={desk}>
          Launch Desk Mode ↗
        </button>
      </div>
      <div className="fm-grid">
        {(
          [
            ["Active lanes", o.active_lanes + " / " + o.total_lanes, "lanes", "running"],
            ["Blocked", o.blocked_lanes, "lanes", o.blocked_lanes ? "blocked" : "idle"],
            ["Services healthy", o.healthy_services + " / " + o.total_services, "infra", "healthy"],
            ["Active alerts", o.active_alerts, "alerts", o.active_alerts ? "warning" : "idle"],
          ] as const
        ).map(([title, value, target, state]) => (
          <button className="fm-tile" key={title} onClick={() => open(target)}>
            <h2>{title}</h2>
            <strong style={{ color: tone(state) }}>{value}</strong>
          </button>
        ))}
      </div>
      <div className="fm-grid">
        <Trend values={points.map((p) => p.total_cost_usd)} label="Cost" color="var(--acc)" />
        <Trend values={points.map((p) => p.total_units)} label="Units" color="var(--ok)" />
        <button className="fm-tile" onClick={() => open("lanes")}>
          <h2>Best lane · dependencies</h2>
          <b>{data.lanes.find((l) => l.id === o.best_lane)?.name ?? o.best_lane ?? "Not ranked"}</b>
          <LaneGraph lanes={data.lanes} />
        </button>
      </div>
      <article>
        <div className="fm-row">
          <h2>Active alerts</h2>
          <button onClick={() => open("alerts")}>Triage →</button>
        </div>
        {!o.active_alerts && "No active alerts"}
        {data.alerts
          .filter((a) => a.state === "active")
          .slice(0, 4)
          .map((a) => (
            <div key={a.key} className="pk">
              <b style={{ color: tone(a.severity) }}>{a.severity}</b>
              {a.title}
              <small>{a.source}</small>
            </div>
          ))}
      </article>
    </div>
  );
}
