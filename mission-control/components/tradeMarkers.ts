"use client";
import { useEffect, useState } from "react";
import { buildTradeEvents } from "@/lib/hub";
import type { Row } from "./format";

export type TradeMarker = { id: string; kind: "entry" | "trim" | "exit"; timestamp: string; price: number; pnl?: number | null; label?: string };

export const etDate = (iso: string) => new Date(iso).toLocaleDateString("en-CA", { timeZone: "America/New_York" });

/** Convert portfolio_trades rows into chart markers (optionally filtered by symbol / ET date). */
export function markersFromTrades(trades: Row[], opts: { symbol?: string; date?: string } = {}): TradeMarker[] {
  return buildTradeEvents(trades)
    .filter((e) => e.at && e.price !== null && (!opts.symbol || e.symbol.toUpperCase() === opts.symbol.toUpperCase()) && (!opts.date || etDate(e.at) === opts.date))
    .map((e) => ({ id: e.key, kind: e.kind === "scale_out" ? "trim" : e.kind, timestamp: e.at as string, price: e.price as number, pnl: e.pnl,
      label: [e.kind === "scale_out" ? "House-money trim" : e.kind === "entry" ? "Entry" : "Exit", e.strategy, e.side && e.qty !== null ? `${e.side} ${e.qty}` : e.side].filter(Boolean).join(" · ") }));
}

/** Polls /api/portfolio trades and returns markers for one symbol (today's session by default handled by chart range). */
export function useTradeMarkers(symbol: string): TradeMarker[] {
  const [trades, setTrades] = useState<Row[]>([]);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const r = await fetch("/api/portfolio", { cache: "no-store", credentials: "same-origin" });
        const j = r.ok ? await r.json() : null;
        if (live && Array.isArray(j?.trades)) setTrades(j.trades);
      } catch { /* keep last good */ }
    };
    void load(); const t = setInterval(load, 60000);
    return () => { live = false; clearInterval(t); };
  }, []);
  return markersFromTrades(trades, { symbol });
}
