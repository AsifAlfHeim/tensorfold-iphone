import Link from "next/link";

/** Tappable ticker that opens its Ticker Info Page. */
export function TickerLink({ symbol, className = "tlink", children }: { symbol: string; className?: string; children?: React.ReactNode }) {
  return <Link className={className} href={`/ticker/${encodeURIComponent(symbol)}`} prefetch={false}>{children ?? symbol}</Link>;
}
