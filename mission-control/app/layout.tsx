import "./globals.css";
export const metadata = {
  title: "Alena: Trade Companion",
  description: "Alena: Trade Companion — live market charts, portfolio equity curve, positions, risk and trade decision journal.",
  robots: { index: false, follow: false } };
export default function Root({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en"><head><meta name="viewport" content="width=device-width, initial-scale=1" /></head>
      <body>{children}</body></html>
  );
}
