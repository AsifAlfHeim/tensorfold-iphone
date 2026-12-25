export type MachineId = "studio" | "rogster" | "proled";
export const CHAIN: MachineId[] = ["studio", "rogster", "proled"];
export const LABEL: Record<MachineId, string> = { studio: "Studio", rogster: "ROGSTER", proled: "PROLED" };
export const STALE_AFTER_S = 90;

export type Beat = { machine_id: MachineId; gaming_mode: boolean; last_seen: string | Date };
export type MachineState = "leader" | "standby" | "gaming" | "offline";

const fresh = (b: Beat | undefined, now: number) =>
  !!b && (now - new Date(b.last_seen).getTime()) / 1000 <= STALE_AFTER_S;

/** First fresh, non-gaming machine in Studio -> ROGSTER -> PROLED order leads. */
export function computeFailover(beats: Beat[], now = Date.now()) {
  const by = new Map(beats.map((b) => [b.machine_id, b]));
  const states = {} as Record<MachineId, MachineState>;
  let leader: MachineId | null = null;
  for (const id of CHAIN) {
    const b = by.get(id);
    if (!fresh(b, now)) states[id] = "offline";
    else if (b!.gaming_mode) states[id] = "gaming";
    else if (!leader) { leader = id; states[id] = "leader"; }
    else states[id] = "standby";
  }
  return { leader, states, degraded: leader !== "studio" };
}
