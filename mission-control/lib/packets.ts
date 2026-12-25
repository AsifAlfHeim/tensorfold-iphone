export type CatalystInput = {
  id?: number; symbol?: string | null; headline: string; source?: string | null; url?: string | null;
  published_at?: string; score?: number | null; predicted_move_pct?: number | null;
  confidence?: number | null; scored_by?: string | null; rationale?: string | null;
};

export function buildPacket(c: CatalystInput, market?: Record<string, unknown> | null) {
  return {
    schema: "alena.event_packet.v1",
    symbol: c.symbol ?? null,
    headline: c.headline,
    source: c.source ?? null,
    url: c.url ?? null,
    published_at: c.published_at ?? new Date().toISOString(),
    assessment: {
      score: c.score ?? null,
      predicted_move_pct: c.predicted_move_pct ?? null,
      confidence: c.confidence ?? null,
      scored_by: c.scored_by ?? null,
      rationale: c.rationale ?? null,
    },
    market: market ?? null,
  };
}

export function packetToMarkdown(p: ReturnType<typeof buildPacket>): string {
  const a = p.assessment;
  const f = (v: unknown) => (v === null || v === undefined ? "n/a" : String(v));
  const lines = [
    `# Event Packet: ${p.symbol ?? "MARKET"} — ${p.headline}`,
    "",
    `- **Source:** ${f(p.source)}${p.url ? ` (${p.url})` : ""}`,
    `- **Published:** ${p.published_at}`,
    `- **Score:** ${f(a.score)} · **Predicted move:** ${f(a.predicted_move_pct)}% · **Confidence:** ${f(a.confidence)}`,
    `- **Scored by:** ${f(a.scored_by)}`,
    "",
    "## Rationale",
    a.rationale ?? "_none provided_",
  ];
  if (p.market) {
    lines.push("", "## Market context", "```json", JSON.stringify(p.market, null, 2), "```");
  }
  return lines.join("\n");
}
