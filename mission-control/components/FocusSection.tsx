import type { FocusItem } from "@/lib/focus";
import { TickerLink } from "./TickerLink";
import { MarketInternalsStrip } from "./MarketInternalsStrip";
import { CatalystCalendar } from "./CatalystCalendar";
import { ConfluenceBadge } from "./ConfluenceBadge";
import { confluenceInputFrom, newsScoreMap } from "./confluenceInput";
import { ago, isVix, n, pct, pnlCls, type Row } from "./format";

const LV: [keyof FocusItem["levels"], string][] = [["vwap", "VWAP"], ["orb_high", "ORB H"], ["orb_low", "ORB L"], ["support", "Support"], ["resistance", "Resistance"]];

export function FocusSection({ items, market = [], catalysts = [] }: { items: FocusItem[]; market?: Row[]; catalysts?: Row[] }) {
  const snap = new Map(market.map((m) => [String(m.symbol).toUpperCase(), m]));
  const vixRow = market.find((m) => isVix(m));
  const vix = vixRow?.price == null ? null : Number(vixRow.price);
  const news = newsScoreMap(catalysts);
  return (
    <section className="card" id="focus"><MarketInternalsStrip /><h2>Focus</h2>
      {!items.length ? <div className="banner">No focus list yet. The watcher publishes SPY, QQQ and catalyst tickers when it holds the lease.</div> : (
        <div className="focus">{items.map((i) => (
          <article className="fc" key={`${i.symbol}:${i.source}`}>
            <div className="row"><b className="sym"><TickerLink symbol={i.symbol} /></b>
              <span className="chips"><ConfluenceBadge align="right" input={confluenceInputFrom(snap.get(i.symbol.toUpperCase()), { price: i.price, vwap: i.levels.vwap ?? null,
                orbHigh: i.levels.orb_high ?? null, orbLow: i.levels.orb_low ?? null, vix, newsScore: news.get(i.symbol.toUpperCase()) ?? null })} />
              <span className={`chip src-${i.source}`}>{i.source === "brokerage_manager" ? "Brokerage Manager" : "Watcher"}</span></span></div>
            <div className="row"><span className="px">{n(i.price)}</span><span className={pnlCls(i.change_pct)}>{pct(i.change_pct)}</span></div>
            <div className="chips">
              <span className={`chip dir-${i.predicted_direction}`}>{i.predicted_direction}{i.confidence === null ? "" : ` · ${n(i.confidence, 0)}%`}</span>
              <span className="chip">{i.day_type_fit}</span>
            </div>
            {i.catalyst && <p className="cat">{i.catalyst}</p>}
            <div className="levels">{LV.map(([k, label]) => (<div key={k}><small>{label}</small><b>{n(i.levels[k] ?? null)}</b></div>))}</div>
            <div className="dim small">Playbook: <b>{i.playbook_strategy || "—"}</b></div>
            {i.notes && <div className="dim small">{i.notes}</div>}
            <div className="dim small">Updated {ago(i.updated_at)}</div>
          </article>))}
        </div>)}
      <CatalystCalendar />
    </section>
  );
}
