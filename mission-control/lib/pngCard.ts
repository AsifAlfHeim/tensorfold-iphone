/** Renders a simple dark recap card to a PNG data URL via HTML5 Canvas (browser only). */
export type CardLine = { label: string; value: string; tone?: "up" | "down" | "dim" };
export function renderCardPng(title: string, subtitle: string, lines: CardLine[], doc: Document = document): string | null {
  const c = doc.createElement("canvas"); const W = 640, H = 120 + lines.length * 44;
  c.width = W * 2; c.height = H * 2; const g = c.getContext("2d"); if (!g) return null;
  g.scale(2, 2); g.fillStyle = "#0b0b0d"; g.fillRect(0, 0, W, H);
  g.strokeStyle = "#26262c"; g.strokeRect(0.5, 0.5, W - 1, H - 1);
  g.fillStyle = "#e8e8ec"; g.font = "700 24px system-ui, sans-serif"; g.fillText(title, 28, 48);
  g.fillStyle = "#8a8a94"; g.font = "14px system-ui, sans-serif"; g.fillText(subtitle, 28, 74);
  lines.forEach((l, i) => { const y = 120 + i * 44;
    g.fillStyle = "#8a8a94"; g.font = "15px system-ui, sans-serif"; g.fillText(l.label, 28, y);
    g.fillStyle = l.tone === "up" ? "#34d399" : l.tone === "down" ? "#f87171" : l.tone === "dim" ? "#8a8a94" : "#e8e8ec";
    g.font = "600 18px system-ui, sans-serif"; g.textAlign = "right"; g.fillText(l.value, W - 28, y); g.textAlign = "left"; });
  g.fillStyle = "#60a5fa"; g.font = "12px system-ui, sans-serif"; g.fillText("Alena · Trade Companion", 28, H - 16);
  return c.toDataURL("image/png");
}
export function downloadPng(dataUrl: string | null, name: string) {
  if (!dataUrl) return false; const a = document.createElement("a"); a.href = dataUrl; a.download = name; document.body.appendChild(a); a.click(); a.remove(); return true;
}
export const maskUsd = (s: string, masked: boolean) => (masked ? "$•••" : s);
