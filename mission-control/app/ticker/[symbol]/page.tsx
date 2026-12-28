import Link from "next/link";
import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/auth";
import { loadTickerDetail, tickerSymbol } from "@/lib/tickerDetail";
import { TickerDetailClient } from "@/components/TickerDetailClient";

export const dynamic = "force-dynamic";

export default async function TickerPage({ params }: { params: Promise<{ symbol: string }> }) {
  const jar = await cookies();
  if (!verifySession(jar.get(SESSION_COOKIE)?.value))
    return <main><section className="card"><Link href="/" className="back">← Mission Control</Link><div className="banner">Sign in on the dashboard to view ticker details.</div></section></main>;
  const symbol = tickerSymbol((await params).symbol);
  if (!symbol) return <main><Link href="/" className="back">← Mission Control</Link><div className="banner">Invalid ticker symbol.</div></main>;
  const detail = JSON.parse(JSON.stringify(await loadTickerDetail(symbol)));
  return <TickerDetailClient key={symbol} initial={detail} />;
}
