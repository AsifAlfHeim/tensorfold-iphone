"use client";
import { useState } from "react";
import { Fleet, tone, when } from "./types";
type NodeInfo = Fleet["topology"]["nodes"][number];
export function MachineInfo({ node: n }: { node: NodeInfo }) {
  return (
    <>
      <div className="fm-row">
        <b>{n.label}</b>
        <span style={{ color: tone(n.status) }}>{n.status}</span>
      </div>
      <small>
        {n.role.replaceAll("_", " ")} · {n.ip_or_host}
      </small>
      <div className="pills">
        {Array.from(
          new Set([
            ...n.badges,
            ...(/rogster/i.test(n.label)
              ? [n.status === "gaming" ? "Gaming" : n.status === "online" ? "AI" : "Standby"]
              : []),
          ]),
        ).map((b) => (
          <span className="badge" key={b}>
            {b}
          </span>
        ))}
      </div>
      <div className="fm-row">
        {(["cpu_pct", "ram_pct", "gpu_pct"] as const).map((k) => (
          <small key={k}>
            {k.slice(0, 3).toUpperCase()} {n[k] == null ? "N/A" : n[k] + "%"}
          </small>
        ))}
      </div>
    </>
  );
}
function Network({ nodes, links }: Fleet["topology"]) {
  const [id, select] = useState("");
  const selected = nodes.find((n) => n.id === id) ?? nodes.find((n) => n.role === "leader") ?? nodes[0];
  function scale(k: "x" | "y", size: number, n: NodeInfo) {
    const values = nodes.map((node) => node[k]),
      min = Math.min(...values),
      span = Math.max(...values) - min;
    return span ? ((n[k] - min) / span) * size : size / 2;
  }
  const coords = nodes.map((n) => ({ x: 100 + scale("x", 540, n), y: 50 + scale("y", 240, n) }));
  const overlap = coords.some((p, i) =>
    coords.slice(0, i).some((q) => Math.abs(p.x - q.x) < 180 && Math.abs(p.y - q.y) < 86),
  );
  const points = new Map(
    nodes.map((n, i) => [n.id, overlap ? { x: 110 + 520 * (i % 2), y: 52 + 115 * Math.floor(i / 2) } : coords[i]]),
  );
  if (!selected) return <p>No topology reported</p>;
  return (
    <>
      <article
        style={{
          overflowX: "auto",
          background: "radial-gradient(#ffffff15 1px,transparent 1px) 0 0 / 16px 16px, #06090e",
        }}
      >
        <svg
          viewBox={"0 0 740 " + (overlap ? 115 * Math.ceil(nodes.length / 2) : 340)}
          style={{ width: "100%", minWidth: 540 }}
          aria-label="Network topology"
        >
          {links.map((l, i) => {
            const a = points.get(l.from),
              b = points.get(l.to);
            if (!a || !b) return null;
            return (
              <g key={l.id}>
                <title>{l.label + " · " + l.status}</title>
                <line
                  x1={a.x}
                  x2={b.x}
                  y1={a.y}
                  y2={b.y}
                  stroke={tone(l.status)}
                  strokeWidth={l.kind === "tb5_rdma" ? 4 : 2}
                  strokeDasharray={l.status === "active" ? undefined : "6 6"}
                />
                <text
                  x={(a.x + b.x) / 2}
                  y={(a.y + b.y) / 2 + (i % 2 ? 15 : -6)}
                  textAnchor="middle"
                  fill={tone(l.status)}
                  stroke="#06090e"
                  strokeWidth="5"
                  paintOrder="stroke"
                  fontSize="13"
                >
                  {l.kind === "tb5_rdma" ? "TB5 RDMA" : l.label}
                </text>
              </g>
            );
          })}
          {nodes.map((n) => {
            const p = points.get(n.id);
            if (!p) return null;
            return (
              <g
                key={n.id}
                role="button"
                tabIndex={0}
                style={{ cursor: "pointer" }}
                onClick={() => select(n.id)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" || e.key === " ") {
                    e.preventDefault();
                    select(n.id);
                  }
                }}
                transform={"translate(" + p.x + "," + p.y + ")"}
                textAnchor="middle"
              >
                <rect
                  x="-86"
                  y="-37"
                  width="172"
                  height="74"
                  rx="12"
                  fill={selected.id === n.id ? "#112943" : "#10141c"}
                  stroke={tone(n.status)}
                  strokeWidth={selected.id === n.id ? 2 : 1}
                />
                <text y="-12" fill="var(--fg)" fontWeight="600">
                  {n.label}
                </text>
                <text y="7" fill={tone(n.status)} fontSize="12">
                  {n.role.replaceAll("_", " ")}
                </text>
                <text y="24" fill="var(--dim)" fontSize="11">
                  {n.badges.join(" · ").slice(0, 25) || n.status}
                </text>
              </g>
            );
          })}
        </svg>
      </article>
      <div className="fm-grid">
        <article>
          <MachineInfo node={selected} />
        </article>
        {links.map((l) => (
          <article key={l.id}>
            <div className="fm-row">
              <b>{l.label}</b>
              <span style={{ color: tone(l.status) }}>{l.status}</span>
            </div>
            <small>
              {l.from} ↔ {l.to} · {l.kind.replaceAll("_", " ").toUpperCase()}
            </small>
            <div>
              {l.bandwidth_gbps ?? "N/A"} Gbps · {l.latency_ms ?? "N/A"} ms
            </div>
          </article>
        ))}
      </div>
    </>
  );
}
export function FleetInfraPanel({ data }: { data: Fleet }) {
  const [view, set] = useState("Topology");
  return (
    <div className="fm">
      <div className="pills">
        {["Topology", "Services & Routines", "AI Models"].map((v) => (
          <button key={v} aria-pressed={v === view} onClick={() => set(v)}>
            {v}
          </button>
        ))}
      </div>
      {view === "Topology" ? (
        <Network {...data.topology} />
      ) : view === "AI Models" ? (
        <div className="fm-grid">
          {!data.models.length && "No models reported"}
          {data.models.map((m) => (
            <article key={m.id}>
              <div className="fm-row">
                <b>{m.name}</b>
                <span className="badge" style={{ color: tone(m.status) }}>
                  {m.status.replace("_", " ")}
                </span>
              </div>
              <p>
                {m.provider} · {m.location} · {m.host_or_account}
              </p>
              <small>
                {m.vram_gb ?? "N/A"} GB VRAM · {m.context_k ?? "N/A"}k context · {m.quantization ?? "Default"} ·{" "}
                {m.speed_tps ?? "N/A"} tok/s
              </small>
            </article>
          ))}
        </div>
      ) : (
        <div className="fm-grid">
          {!data.services.length && "No services reported"}
          {data.services.map((s) => (
            <article key={s.id}>
              <div className="fm-row">
                <b>{s.name}</b>
                <span style={{ color: tone(s.status) }}>{s.status}</span>
              </div>
              <small>
                {s.kind} · {s.machine}
              </small>
              <div className="fm-row">
                <svg width="76" height="76" viewBox="0 0 80 80" aria-label={s.uptime_pct + "% uptime"}>
                  <circle cx="40" cy="40" r="34" fill="none" stroke="#ffffff15" strokeWidth="5" />
                  <circle
                    cx="40"
                    cy="40"
                    r="34"
                    fill="none"
                    stroke={tone(s.status)}
                    strokeWidth="5"
                    pathLength="100"
                    strokeDasharray={s.uptime_pct + " 100"}
                    transform="rotate(-90 40 40)"
                  />
                  <text x="40" y="44" textAnchor="middle" fill="var(--fg)" fontSize="12">
                    {s.uptime_pct}%
                  </text>
                </svg>
                Uptime
              </div>
              {s.detail}
              <div>
                <small>
                  Last: {when(s.last_run_at)}
                  <br />
                  Next: {when(s.next_run_at)}
                </small>
              </div>
            </article>
          ))}
        </div>
      )}
    </div>
  );
}
