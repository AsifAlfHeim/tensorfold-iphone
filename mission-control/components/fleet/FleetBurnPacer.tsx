"use client";
import { Fleet, money, pct, tone, when } from "./types";
export function PaceBar({ p }: { p: Fleet["burn"]["pacers"][number] }) {
  return (
    <div className="fm-track" aria-label={"Used " + p.used_pct + "%, expected " + p.expected_pct + "%"}>
      <div style={{ background: tone(p.status), width: pct(p.used_pct) }} />
      <i style={{ left: pct(p.expected_pct) }} />
    </div>
  );
}
export function FleetBurnPacer({ data }: { data: Fleet }) {
  const days = data.burn.daily.slice(-7),
    cost = Math.max(0.01, ...days.map((d) => d.cost_usd)),
    units = Math.max(1, ...days.map((d) => d.units));
  const x = (i: number) => 45 + 90 * i;
  return (
    <div className="fm">
      <article>
        <div className="fm-row">
          <h2>Burn · last 7 days</h2>
          <b>{money(days.reduce((sum, d) => sum + d.cost_usd, 0))}</b>
        </div>
        <div className="fm-row">
          <small style={{ color: "var(--acc)" }}>Bars · USD</small>
          <small style={{ color: "var(--ok)" }}>Line · units</small>
        </div>
        {days.length ? (
          <div style={{ overflowX: "auto" }}>
            <svg
              viewBox="0 0 630 200"
              style={{ minWidth: 480, width: "100%", maxHeight: 280 }}
              role="img"
              aria-label="Daily cost and usage"
            >
              {[40, 100, 160].map((y) => (
                <path key={y} d={"M0 " + y + "h630"} stroke="#ffffff18" />
              ))}
              {days.map((d, i) => (
                <g key={d.date} textAnchor="middle" fill="var(--fg)" fontSize="13">
                  <title>
                    {d.date +
                      " · " +
                      d.units +
                      " units · " +
                      Object.entries(d.by_account)
                        .map(([k, v]) => k + ": " + v)
                        .join(", ")}
                  </title>
                  <rect
                    x={x(i) - 24}
                    y={160 - (120 * d.cost_usd) / cost}
                    width="48"
                    height={(120 * d.cost_usd) / cost}
                    rx="4"
                    fill="var(--acc)"
                    opacity=".55"
                  />
                  <text x={x(i)} y="17">
                    {money(d.cost_usd)}
                  </text>
                  <text x={x(i)} y="177">
                    {d.date.slice(5, 10)}
                  </text>
                  <text x={x(i)} y="195" fill="var(--ok)">
                    {d.units.toLocaleString()}
                  </text>
                </g>
              ))}
              <polyline
                fill="none"
                stroke="var(--ok)"
                strokeWidth="2"
                points={days.map((d, i) => x(i) + "," + (160 - (120 * d.units) / units)).join(" ")}
              />
              {days.map((d, i) => (
                <circle key={d.date} cx={x(i)} cy={160 - (120 * d.units) / units} r="4" fill="var(--ok)" />
              ))}
            </svg>
          </div>
        ) : (
          "No burn data yet"
        )}
      </article>
      <h2>Weekly usage pacer</h2>
      <div className="fm-grid">
        {!data.burn.pacers.length && "No weekly quotas reported"}
        {data.burn.pacers.map((p) => {
          const href = p.usage_url && /^https?:\/\//i.test(p.usage_url) ? p.usage_url : null;
          const direct = href && data.settings.account_tap_action !== "details";
          return (
            <article key={p.account_id}>
              <div className="fm-row">
                {direct ? (
                  <a
                    href={href}
                    target={data.settings.account_tap_action === "prefer_app" ? "_self" : "_blank"}
                    rel="noreferrer"
                  >
                    {p.display_name} ↗
                  </a>
                ) : (
                  <button
                    onClick={(e) => {
                      const details = e.currentTarget.closest("article")?.querySelector("details");
                      if (details) details.open = !details.open;
                    }}
                  >
                    {p.display_name}
                  </button>
                )}
                <span className="badge" style={{ color: tone(p.status) }}>
                  {p.status.replace("_", " ")}
                </span>
              </div>
              <b>{p.used_pct}%</b> used · {p.expected_pct}% expected
              <PaceBar p={p} />
              <small>
                Reset {p.reset_at ? when(p.reset_at) : "unknown"}{" "}
                {p.hours_until_reset != null && " · " + p.hours_until_reset.toFixed(1) + "h left"}
              </small>
              <details>
                <summary>{p.provider} · Details</summary>Delta {p.delta_pct} pp · projected {p.projected_end_pct}%
              </details>
              {href && (
                <a href={href} target="_blank" rel="noreferrer">
                  Open usage ↗
                </a>
              )}
            </article>
          );
        })}
      </div>
    </div>
  );
}
