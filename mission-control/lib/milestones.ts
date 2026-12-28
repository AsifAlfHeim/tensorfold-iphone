/** Growth milestone ladder + high-water mark. */
export const GROWTH_MILESTONES = [254, 500, 1000, 2500, 5000] as const;
const r2 = (v: number) => Math.round(v * 100) / 100;
export type MilestoneState = {
  equity: number | null; hwm: number | null; drawdownPct: number; drawdownUsd: number;
  reached: number[]; next: number | null; prev: number; toNextUsd: number | null; toNextPct: number | null; progressPct: number;
  rungs: { value: number; reached: boolean; current: boolean }[];
};
export function computeMilestones(equity: number | null | undefined, history: number[] = [], ladder: readonly number[] = GROWTH_MILESTONES): MilestoneState {
  const eq = equity != null && Number.isFinite(equity) ? equity : null;
  const vals = [...history.filter(Number.isFinite), ...(eq == null ? [] : [eq])];
  const hwm = vals.length ? Math.max(...vals) : null;
  const reached = eq == null ? [] : ladder.filter((m) => eq >= m);
  const next = eq == null ? null : ladder.find((m) => eq < m) ?? null;
  const prev = reached.length ? reached[reached.length - 1] : 0;
  return {
    equity: eq, hwm, drawdownUsd: hwm != null && eq != null ? r2(eq - hwm) : 0,
    drawdownPct: hwm && eq != null ? r2(((eq - hwm) / hwm) * 100) : 0, reached: [...reached], next, prev,
    toNextUsd: next != null && eq != null ? r2(next - eq) : null, toNextPct: next != null && eq ? r2(((next - eq) / eq) * 100) : null,
    progressPct: eq == null ? 0 : next == null ? 100 : r2(Math.max(0, Math.min(100, ((eq - prev) / (next - prev)) * 100))),
    rungs: ladder.map((v) => ({ value: v, reached: eq != null && eq >= v, current: v === next })),
  };
}
