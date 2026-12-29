"use client";
import { useState } from "react";
import { FleetManagerSettings as Settings, write } from "./types";

export function FleetSettingsPanel({
  settings,
  refresh,
  alertsOnly = false,
}: {
  settings: Settings;
  refresh: () => void;
  alertsOnly?: boolean;
}) {
  const [changes, edit] = useState<Partial<Settings>>({}),
    [prefs, setPrefs] = useState<Partial<Settings["alert_prefs"]>>({}),
    [message, report] = useState(""),
    [busy, setBusy] = useState(false);
  const s = { ...settings, ...changes },
    a = { ...settings.alert_prefs, ...prefs };
  function field(
    key: keyof Settings | keyof Settings["alert_prefs"],
    label: string,
    min = 0,
    max?: number,
    step = 1,
  ) {
    const value = key in a ? a[key as keyof typeof a] : s[key as keyof Settings];
    function change(v: number | string | boolean) {
      report("");
      if (key in a) setPrefs({ ...prefs, [key]: v });
      else edit({ ...changes, [key]: v });
    }
    return (
      <label key={key}>
        {label}{" "}
        {typeof value === "boolean" ? (
          <input type="checkbox" checked={value} onChange={(e) => change(e.target.checked)} />
        ) : typeof value === "number" ? (
          <input
            type="number"
            required
            min={min}
            max={max}
            step={step}
            value={Number.isNaN(value) ? "" : value}
            onChange={(e) => change(e.target.valueAsNumber)}
          />
        ) : (
          <input
            type="url"
            placeholder="https://…"
            value={String(value)}
            onChange={(e) => change(e.target.value)}
          />
        )}
      </label>
    );
  }
  return (
    <form
      className="fm"
      onSubmit={async (e) => {
        e.preventDefault();
        setBusy(true);
        report("");
        try {
          const body = { ...changes };
          if (Object.keys(prefs).length) body.alert_prefs = a;
          await write("settings", body);
          await refresh();
          edit({});
          setPrefs({});
          report("Settings saved");
        } catch (err) {
          report(String(err));
        } finally {
          setBusy(false);
        }
      }}
    >
      <fieldset disabled={busy} className="fm">
        {!alertsOnly && (
          <>
            <article>
              <h2>Relay & lane feed</h2>
              <div className="fm-grid">
                {field("relay_url", "Relay URL")}
                {field("controls_enabled", "Enable lane controls")}
                {field("lane_feed_url", "Lane feed URL")}
                {field("lane_feed_poll_sec", "Poll interval (seconds)", 1)}
              </div>
              <small>Relay token {settings.relay_token_set ? "configured" : "not set"}</small>
            </article>
            <article>
              <label>
                Account tap action{" "}
                <select
                  value={s.account_tap_action}
                  onChange={(e) => {
                    edit({ ...changes, account_tap_action: e.target.value as Settings["account_tap_action"] });
                    report("");
                  }}
                >
                  <option value="details">Details</option>
                  <option value="usage_url">Usage URL</option>
                  <option value="prefer_app">Prefer app</option>
                </select>
              </label>
            </article>
            <article>
              <h2>Desk mode · local time</h2>
              <div className="fm-grid">
                {field("desk_night_dimming", "Night dimming")}
                {field("desk_burn_in_shift", "Burn-in pixel shift")}
                {field("desk_dim_start_hour", "Dim from hour", 0, 23)}
                {field("desk_dim_end_hour", "Until hour", 0, 23)}
              </div>
            </article>
          </>
        )}
        <article>
          <h2>Fleet-wide alert preferences</h2>
          <div className="fm-grid">
            {field("low_credit_threshold_usd", "Low credit (USD)", 0, undefined, 0.01)}
            {field("high_pace_threshold_pct", "High pace (%)", 0, undefined, 0.1)}
            {field("mute_optional_standby", "Mute optional standby")}
            {field("snooze_default_minutes", "Default snooze (minutes)", 1)}
          </div>
        </article>
        <div className="pills">
          <button className="fm-primary" type="submit">
            {busy ? "Saving…" : "Save settings"}
          </button>
          <button
            type="button"
            onClick={() => {
              edit({});
              setPrefs({});
              report("");
            }}
          >
            Reset edits
          </button>
          <span role="status">{message}</span>
        </div>
      </fieldset>
    </form>
  );
}
