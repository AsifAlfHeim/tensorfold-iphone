import "./globals.css";
import { themeBootScript } from "@/components/ThemeSelector";
export const metadata = {
  title: "Alena: Trade Companion",
  description: "Alena: Trade Companion — live market charts, portfolio equity curve, positions, risk and trade decision journal.",
  icons: { icon: "/icon.png", apple: "/apple-icon.png" },
  robots: { index: false, follow: false } };
export default function Root({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" data-theme="oled" suppressHydrationWarning><head><meta name="viewport" content="width=device-width, initial-scale=1" />
      <script dangerouslySetInnerHTML={{ __html: themeBootScript }} /></head>
      <body>{children}</body></html>
  );
}
