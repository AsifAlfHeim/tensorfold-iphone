"use client";
import { useState, useId } from "react";
import { Fleet, Lane, money, pct, tone, useClock, useFleet, when, write } from "./types";

export function LaneGraph({
  lanes,
  select,
  selected,
}: {
  lanes: Lane[];
  select?: (id: string) => void;
  selected?: string;
}) {
  const marker = useId().replace(/:/g, "");
  if (!lanes.length) return <small>No lanes</small>;
  const y = (i: number) => 24 + 44 * i;
  const index = new Map(lanes.map((l, i) => [l.id, i]));
  return (
    <svg
      viewBox={"0 0 440 " + (lanes.length * 44 + 4)}
      width="100%"
      style={select ? { minWidth: 340 } : { height: 70 }}
      aria-label="Lane dependencies"
    >
      <defs>
        <marker id={marker} markerWidth="6" markerHeight="6" refX="5" refY="3" orient="auto">
          <path d="M0 0L6 3L0 6Z" fill="var(--acc)" />
        </marker>
      </defs>
      {lanes.map((l, i) =>
        Array.from(new Set([...l.depends_on, l.parent_id])).map((id) => {
          const j = id ? index.get(id) : undefined;
          if (j === undefined || j === i) return null;
          const bend = 110 - Math.min(106, 22 + 16 * Math.abs(i - j));
          return (
            <path
              key={id}
              d={"M119 " + y(j) + " C" + bend + " " + y(j) + " " + bend + " " + y(i) + " 116 " + y(i)}
              fill="none"
              stroke="var(--acc)"
              strokeWidth="1.6"
              strokeDasharray={id === l.parent_id ? "4 3" : undefined}
              markerEnd={"url(#" + marker + ")"}
            />
          );
        }),
      )}
      {lanes.map((l, i) => (
        <g
          key={l.id}
          role={select ? "button" : undefined}
          tabIndex={select ? 0 : undefined}
          style={{ cursor: select ? "pointer" : "inherit" }}
          onKeyDown={(e) => {
            if (e.key === "Enter" || e.key === " ") {
              e.preventDefault();
              select?.(l.id);
            }
          }}
          onClick={() => select?.(l.id)}
        >
          <title>{l.name + " · " + l.task}</title>
          <rect
            x="119"
            y={y(i) - 17}
            width="314"
            height="34"
            rx="8"
            fill={selected === l.id ? "#183454" : "#13161c"}
            stroke={tone(l.status)}
          />
          <circle cx="133" cy={y(i)} r="4" fill={tone(l.status)} />
          <text x="145" y={y(i) + 5} fill="var(--fg)" fontSize="13">
            {l.name.slice(0, 25)}
          </text>
          <text x="423" y={y(i) + 5} textAnchor="end" fill={tone(l.status)} fontSize="12">
            {l.status}
          </text>
        </g>
      ))}
    </svg>
  );
}
function elapsed(l: Lane, now: number, stamp: string) {
  const t = Math.floor(l.elapsed_sec + (l.status === "running" ? Math.max(0, now - Date.parse(stamp)) / 1000 : 0));
  return [Math.floor(t / 3600), Math.floor(t / 60) % 60, t % 60].map((v) => String(v).padStart(2, "0")).join(":");
}
export function FleetLanesPanel({ data, refresh }: { data: Fleet; refresh: () => void }) {
  const [view, setView] = useState("Lanes"),
    [q, search] = useState(""),
    [filter, setFilter] = useState("all"),
    [group, setGroup] = useState<"machine" | "status" | "engine">("machine"),
    [id, select] = useState(""),
    [busy, setBusy] = useState(false),
    [result, report] = useState("");
  const live = useFleet("lanes", 10, view !== "Lane Feed"),
    feed = useFleet("lane-feed", data.settings.lane_feed_poll_sec, view === "Lane Feed");
  const now = useClock(),
    lanes = live.data?.lanes ?? data.lanes,
    stamp = live.data?.generated_at ?? data.generated_at;
  const lane = lanes.find((l) => l.id === id);
  const matches = lanes.filter(
    (l) =>
      (filter === "all" || filter === l.status) &&
      [l.id, l.name, l.task, l.repo, l.branch, l.machine, l.model, l.engine]
        .join(" ")
        .toLowerCase()
        .includes(q.trim().toLowerCase()),
  );
  async function control(l: Lane, action: "pause" | "resume" | "restart") {
    if (!window.confirm(action.toUpperCase() + " " + l.name + " on " + l.machine + "?")) return;
    setBusy(true);
    report("");
    try {
      const r = await write("control", { lane_id: l.id, action });
      report(
        l.name +
          ": " +
          r.message +
          " · " +
          r.status +
          (r.forwarded_to_relay ? " · forwarded" : " · not forwarded"),
      );
      refresh();
      await live.refresh();
    } catch (e) {
      report(String(e));
    } finally {
      setBusy(false);
    }
  }
  const events = feed.data?.events ?? data.lane_feed;
  return (
    <div className="fm">
      <div className="pills">
        {["Lanes", "Node Graph", "Lane Feed"].map((v) => (
          <button key={v} aria-pressed={v === view} onClick={() => setView(v)}>
            {v}
          </button>
        ))}
      </div>
      {result && <div role="status">{result}</div>}
      {view === "Lane Feed" ? (
        <article>
          <div className="fm-row">
            <h2>
              {feed.data?.source ?? "Lane events"} · every {data.settings.lane_feed_poll_sec}s
            </h2>
            <button onClick={feed.refresh}>Refresh</button>
          </div>
          {feed.error && <p role="alert">{feed.error}</p>}
          {!events.length && "No events yet"}
          {events.map((e) => (
            <div className="pk" key={e.id}>
              <div>
                <b style={{ color: tone(e.event_type) }}>{e.event_type}</b> · {e.lane_name}
                <div>{e.message}</div>
              </div>
              <small>
                {e.machine} · {when(e.timestamp)}
              </small>
            </div>
          ))}
        </article>
      ) : (
        <>
          {live.error && <div role="alert">{live.error}</div>}
          <div className="fm-row">
            <input
              type="search"
              value={q}
              onChange={(e) => search(e.target.value)}
              placeholder="Search lanes, tasks, repos…"
              aria-label="Search lanes"
            />
            {view === "Lanes" && (
              <label>
                Group by{" "}
                <select value={group} onChange={(e) => setGroup(e.target.value as typeof group)}>
                  {["machine", "status", "engine"].map((v) => (
                    <option key={v}>{v}</option>
                  ))}
                </select>
              </label>
            )}
          </div>
          <div className="pills">
            {["all", "running", "idle", "paused", "blocked", "error", "completed"].map((v) => (
              <button className="pill" key={v} aria-pressed={v === filter} onClick={() => setFilter(v)}>
                {v} · {v === "all" ? lanes.length : lanes.filter((l) => l.status === v).length}
              </button>
            ))}
          </div>
          {lane && (
            <article style={{ borderColor: "var(--acc)" }}>
              <div className="fm-row">
                <b>
                  {lane.name} · {elapsed(lane, now, stamp)}
                </b>
                <button onClick={() => select("")}>Close</button>
              </div>
              <p>{lane.task}</p>
              <div>
                {lane.repo} / {lane.branch} · {lane.machine} · {lane.engine} / {lane.model}
              </div>
              <div>
                {lane.status} · {lane.progress_pct}% · {lane.tokens_used.toLocaleString()} tokens ·{" "}
                {money(lane.cost_usd)}
              </div>
              <small>
                Started {when(lane.started_at)} · updated {when(lane.updated_at)}
              </small>
              <p>
                Parent: {lane.parent_id ?? "none"} · Depends on: {lane.depends_on.join(", ") || "none"}
              </p>
              <div className="pills">
                {(["pause", "resume", "restart"] as const).map((action) => (
                  <button
                    key={action}
                    disabled={
                      busy ||
                      !data.settings.controls_enabled ||
                      !lane.can_control ||
                      (action === "pause" && lane.status !== "running") ||
                      (action === "resume" && lane.status !== "paused")
                    }
                    onClick={() => control(lane, action)}
                  >
                    {action[0].toUpperCase() + action.slice(1)}
                  </button>
                ))}
              </div>
              {(!data.settings.controls_enabled || !lane.can_control) && (
                <small>{lane.can_control ? "Controls disabled in Settings" : "Read-only lane"}</small>
              )}
            </article>
          )}
          {view === "Node Graph" ? (
            <article style={{ overflowX: "auto" }}>
              <small>Dependency → lane · dashed lines show parent lanes</small>
              <LaneGraph lanes={matches} selected={id} select={select} />
            </article>
          ) : (
            <>
              {!matches.length && "No matching lanes"}
              {Array.from(new Set(matches.map((l) => l[group]))).map((key) => (
                <section key={key}>
                  <h2>{key}</h2>
                  <div className="fm-grid">
                    {matches
                      .filter((l) => l[group] === key)
                      .map((l) => (
                        <button
                          key={l.id}
                          className="fm-tile"
                          aria-pressed={id === l.id}
                          onClick={() => select(l.id)}
                        >
                          <div className="fm-row">
                            <b>{l.name}</b>
                            <span style={{ color: tone(l.status) }}>{l.status}</span>
                          </div>
                          {l.task}
                          <div className="fm-track">
                            <div style={{ width: pct(l.progress_pct), background: tone(l.status) }} />
                          </div>
                          <small>
                            {elapsed(l, now, stamp)} · {l.progress_pct}% · {l.machine}
                          </small>
                        </button>
                      ))}
                  </div>
                </section>
              ))}
            </>
          )}
        </>
      )}
    </div>
  );
}
