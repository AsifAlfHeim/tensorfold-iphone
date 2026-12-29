"use client";
import { useEffect, useRef, useState, type PointerEvent } from "react";
import { deleteReview, FleetReviewItem, useFleet, write } from "./types";
const tools = ["pen", "highlight", "rectangle", "arrow"] as const;
type Tool = (typeof tools)[number];
type Side = "image_a" | "image_b";
type Point = [number, number];
type Mark = { side: Side; tool: Tool; points: Point[] };
type Draft = {
  id?: string;
  title: string;
  notes: string;
  status: NonNullable<FleetReviewItem["status"]>;
  image_a: string | null;
  image_b: string | null;
  annotations: Mark[];
};
const empty: Draft = { title: "", notes: "", status: "open", image_a: null, image_b: null, annotations: [] };
function validate(image: unknown) {
  if (image == null) return null;
  if (typeof image !== "string" || !/^data:image\/(png|jpeg|webp);base64,/i.test(image))
    throw Error("Use a PNG, JPEG or WebP screenshot.");
  return image;
}
function parseReview(r: FleetReviewItem): Draft {
  if (
    typeof r?.title !== "string" ||
    typeof r.notes !== "string" ||
    !["open", "approved", "needs_fix"].includes(r.status ?? "open")
  )
    throw Error("Invalid review metadata");
  const annotations = (r.annotations ?? []).map((raw) => {
    const m = raw as Mark;
    if (
      !m ||
      !tools.includes(m.tool) ||
      !["image_a", "image_b"].includes(m.side) ||
      !Array.isArray(m.points) ||
      !m.points.length ||
      !m.points.every(
        (p) => Array.isArray(p) && p.length === 2 && p.every((n) => Number.isFinite(n) && n >= 0 && n <= 1),
      )
    )
      throw Error("Unsupported annotation");
    return m;
  });
  return {
    id: r.id,
    title: r.title,
    notes: r.notes,
    status: r.status ?? "open",
    image_a: validate(r.image_a),
    image_b: validate(r.image_b),
    annotations,
  };
}
// Normalized points survive responsive resizes and split-view changes.
function paint(c: HTMLCanvasElement, marks: Mark[], side: Side) {
  const ctx = c.getContext("2d");
  if (!ctx) return;
  const w = c.width,
    h = c.height;
  ctx.clearRect(0, 0, w, h);
  for (const m of marks) {
    if (m.side !== side) continue;
    const [x, y] = m.points[0],
      last = m.points[m.points.length - 1],
      a = x * w,
      b = y * h,
      u = last[0] * w,
      v = last[1] * h;
    ctx.beginPath();
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    const size = Math.max(2, w / 350);
    ctx.strokeStyle = m.tool === "highlight" ? "rgba(255,224,35,.4)" : "#ff425c";
    ctx.lineWidth = m.tool === "highlight" ? size * 8 : size;
    ctx.moveTo(a, b);
    if (m.tool === "rectangle") ctx.rect(a, b, u - a, v - b);
    else if (m.tool === "arrow") {
      ctx.lineTo(u, v);
      const angle = Math.atan2(v - b, u - a);
      for (const d of [-0.5, 0.5]) {
        ctx.moveTo(u, v);
        ctx.lineTo(u - size * 6 * Math.cos(angle + d), v - size * 6 * Math.sin(angle + d));
      }
    } else for (const [px, py] of m.points) ctx.lineTo(px * w, py * h);
    ctx.stroke();
  }
}
function Shot({
  side,
  src,
  marks,
  tool,
  append,
  overlay = false,
}: {
  side: Side;
  src: string;
  marks: Mark[];
  tool?: Tool;
  append: (m: Mark) => void;
  overlay?: boolean;
}) {
  const canvas = useRef<HTMLCanvasElement>(null),
    stroke = useRef<Mark | null>(null);
  useEffect(() => {
    if (canvas.current) paint(canvas.current, marks, side);
  }, [marks, side]);
  function point(e: PointerEvent<HTMLCanvasElement>): Point {
    const r = e.currentTarget.getBoundingClientRect(),
      limit = (n: number) => Math.max(0, Math.min(1, n));
    return [limit((e.clientX - r.left) / r.width), limit((e.clientY - r.top) / r.height)];
  }
  return (
    <div style={{ position: "relative", height: overlay ? "100%" : undefined }}>
      <img
        alt={side === "image_a" ? "Screenshot A" : "Screenshot B"}
        src={src}
        style={{ display: "block", width: "100%", height: overlay ? "100%" : "auto" }}
        onLoad={(e) => {
          const c = canvas.current;
          if (!c) return;
          const img = e.currentTarget,
            scale = Math.min(1, 4096 / Math.max(img.naturalWidth, img.naturalHeight));
          c.width = img.naturalWidth * scale;
          c.height = img.naturalHeight * scale;
          paint(c, marks, side);
        }}
      />
      <canvas
        ref={canvas}
        style={{
          position: "absolute",
          inset: 0,
          width: "100%",
          height: "100%",
          touchAction: tool ? "none" : "auto",
          cursor: tool ? "crosshair" : "default",
        }}
        onPointerDown={(e) => {
          if (!tool || !e.isPrimary || e.button !== 0) return;
          e.currentTarget.setPointerCapture(e.pointerId);
          stroke.current = { side, tool, points: [point(e)] };
        }}
        onPointerMove={(e) => {
          const m = stroke.current;
          if (!m || !e.isPrimary) return;
          m.points.push(point(e));
          paint(e.currentTarget, [...marks, m], side);
        }}
        onPointerUp={(e) => {
          const m = stroke.current;
          if (!m || !e.isPrimary) return;
          m.points.push(point(e));
          stroke.current = null;
          append(m);
        }}
        onPointerCancel={(e) => {
          stroke.current = null;
          paint(e.currentTarget, marks, side);
        }}
      />
    </div>
  );
}
function reviewURL(id?: string) {
  const url = new URL(location.href);
  url.searchParams.set("fleet", "review");
  if (id) url.searchParams.set("reviewId", id);
  else url.searchParams.delete("reviewId");
  history.replaceState(history.state, "", url);
}
export function FleetReviewPanel() {
  const list = useFleet("reviews");
  const [draft, set] = useState<Draft>(empty),
    [tool, choose] = useState<Tool>("pen"),
    [mode, view] = useState("Markup A"),
    [split, slide] = useState(50),
    [message, report] = useState(""),
    [busy, lock] = useState(false),
    [dirty, mark] = useState(false);
  const initial = useRef(true);
  const side: Side = mode === "Markup B" ? "image_b" : "image_a";
  function moveDivider(e: PointerEvent<HTMLDivElement>) {
    const bounds = e.currentTarget.getBoundingClientRect();
    const percent = Math.round((100 * (e.clientX - bounds.left)) / bounds.width);
    slide(Math.max(0, Math.min(100, percent)));
  }
  function change(p: Partial<Draft>) {
    mark(true);
    report("");
    set((d) => ({ ...d, ...p }));
  }
  function load(r?: FleetReviewItem, importing = false) {
    try {
      const d = r ? parseReview(r) : empty;
      if (importing) delete d.id;
      set(d);
      view(d.image_a || !d.image_b ? "Markup A" : "Markup B");
      report(importing ? "Imported as a new draft" : "");
      mark(importing);
      reviewURL(d.id);
    } catch (e) {
      report(String(e));
    }
  }
  useEffect(() => {
    if (!list.data || !initial.current) return;
    initial.current = false;
    if (new URLSearchParams(location.search).get("fleet") !== "review") return;
    const id = new URLSearchParams(location.search).get("reviewId");
    if (!id || dirty) return;
    const r = list.data.reviews.find((r) => r.id === id);
    if (r) load(r);
    else report("Review not found");
  }, [list.data, dirty]);
  async function upload(file: File, target?: Side) {
    lock(true);
    try {
      if (!target) {
        load(JSON.parse(await file.text()), true);
        return;
      }
      const src = validate(
        await new Promise<string>((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => resolve(String(reader.result));
          reader.onerror = () => reject(reader.error);
          reader.readAsDataURL(file);
        }),
      );
      if (!src) return;
      const image = new Image();
      image.src = src;
      await image.decode();
      change({ [target]: src, annotations: draft.annotations.filter((m) => m.side !== target) });
      view(target === "image_a" ? "Markup A" : "Markup B");
    } catch (e) {
      report(String(e));
    } finally {
      lock(false);
    }
  }
  function download() {
    const url = URL.createObjectURL(new Blob([JSON.stringify(draft)], { type: "application/json" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = (draft.title.trim() || "review") + ".pfreview";
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
  async function save(remove = false) {
    lock(true);
    report("");
    try {
      if (remove && draft.id) {
        await deleteReview(draft.id);
        load();
        report("Deleted");
      } else {
        const result = await write("reviews", draft);
        set({ ...draft, id: result.review.id });
        reviewURL(result.review.id);
        mark(false);
        report("Saved");
      }
      await list.refresh();
    } catch (e) {
      report(String(e));
    } finally {
      lock(false);
    }
  }
  function shot(k: Side, overlay = false) {
    const src = draft[k];
    return src ? (
      <Shot
        key={k + src.length}
        side={k}
        src={src}
        overlay={overlay}
        marks={draft.annotations}
        tool={!busy && mode.startsWith("Markup") ? tool : undefined}
        append={(m) => change({ annotations: [...draft.annotations, m] })}
      />
    ) : (
      <p>Load screenshot {k === "image_a" ? "A" : "B"} to begin.</p>
    );
  }
  const discard = () => !dirty || confirm("Discard unsaved review changes?");
  return (
    <div className="fm">
      <fieldset disabled={busy} className="fm">
        <div className="fm-row">
          <h2>Screenshot review {dirty ? "· unsaved" : ""}</h2>
          <select
            aria-label="Saved reviews"
            value={draft.id ?? ""}
            onChange={(e) => {
              if (discard()) load(list.data?.reviews.find((r) => r.id === e.target.value));
            }}
          >
            <option value="">New review</option>
            {list.data?.reviews.map((r) => (
              <option key={r.id} value={r.id}>
                {r.title}
              </option>
            ))}
          </select>
          <button
            onClick={() => {
              if (discard()) load();
            }}
          >
            New
          </button>
        </div>
        {list.error && (
          <div role="alert">
            {list.error} <button onClick={list.refresh}>Retry</button>
          </div>
        )}
        <div className="fm-grid">
          <input
            placeholder="Review title"
            aria-label="Review title"
            value={draft.title}
            onChange={(e) => change({ title: e.target.value })}
          />
          <select
            aria-label="Review status"
            value={draft.status}
            onChange={(e) => change({ status: e.target.value as Draft["status"] })}
          >
            <option value="open">Open</option>
            <option value="needs_fix">Needs fix</option>
            <option value="approved">Approved</option>
          </select>
        </div>
        <div className="fm-grid">
          {(["image_a", "image_b"] as const).map((k) => (
            <label key={k}>
              Screenshot {k === "image_a" ? "A" : "B"}
              <input
                type="file"
                accept="image/png,image/jpeg,image/webp"
                onChange={(e) => {
                  const f = e.target.files?.[0];
                  if (f && (!draft[k] || confirm("Replace screenshot and clear its markup?"))) void upload(f, k);
                  e.target.value = "";
                }}
              />
            </label>
          ))}
        </div>
        <div className="pills">
          {["Markup A", "Markup B", "Side by side", "Split diff"].map((m) => (
            <button key={m} aria-pressed={mode === m} onClick={() => view(m)}>
              {m}
            </button>
          ))}
        </div>
        {mode.startsWith("Markup") ? (
          <>
            <div className="pills">
              {tools.map((t) => (
                <button key={t} aria-pressed={tool === t} onClick={() => choose(t)}>
                  {t}
                </button>
              ))}
              <button
                disabled={!draft.annotations.some((m) => m.side === side)}
                onClick={() => {
                  const i = draft.annotations.map((m) => m.side).lastIndexOf(side);
                  change({ annotations: draft.annotations.filter((_, j) => i !== j) });
                }}
              >
                Undo
              </button>
              <button onClick={() => change({ annotations: draft.annotations.filter((m) => m.side !== side) })}>
                Clear markup
              </button>
            </div>
            {shot(side)}
          </>
        ) : mode === "Side by side" ? (
          <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 8 }}>
            <div>A{shot("image_a")}</div>
            <div>B{shot("image_b")}</div>
          </div>
        ) : draft.image_a && draft.image_b ? (
          <>
            <div
              style={{ position: "relative", overflow: "hidden" }}
              onPointerDown={(e) => {
                if (!e.isPrimary || e.button !== 0) return;
                e.currentTarget.setPointerCapture(e.pointerId);
                moveDivider(e);
              }}
              onPointerMove={(e) => {
                if (e.currentTarget.hasPointerCapture(e.pointerId)) moveDivider(e);
              }}
            >
              {shot("image_b")}
              <div style={{ position: "absolute", inset: 0, clipPath: "inset(0 " + (100 - split) + "% 0 0)" }}>
                {shot("image_a", true)}
              </div>
              <div
                style={{
                  position: "absolute",
                  top: 0,
                  bottom: 0,
                  left: split + "%",
                  borderLeft: "2px solid white",
                }}
              />
              <div
                aria-hidden="true"
                style={{ position: "absolute", inset: 0, touchAction: "pan-y", cursor: "ew-resize" }}
              >
                <span
                  style={{
                    position: "absolute",
                    left: split + "%",
                    top: "50%",
                    transform: "translate(-50%, -50%)",
                    background: "#06090ee6",
                    color: "white",
                    border: "1px solid white",
                    borderRadius: 20,
                    padding: "4px 9px",
                  }}
                >
                  ↔
                </span>
              </div>
            </div>
            <label>
              A · Before / After · B
              <input
                style={{ width: "100%" }}
                type="range"
                min="0"
                max="100"
                value={split}
                onChange={(e) => slide(Number(e.target.value))}
              />
            </label>
          </>
        ) : (
          <p>Load both screenshots to compare.</p>
        )}
        <label>
          Fix notes
          <textarea rows={4} value={draft.notes} onChange={(e) => change({ notes: e.target.value })} />
        </label>
        <div className="pills">
          <button className="fm-primary" disabled={!draft.title.trim()} onClick={() => save()}>
            Save review
          </button>
          <button onClick={download}>Export .pfreview</button>
          {draft.id && (
            <button
              onClick={() => {
                if (confirm("Delete this saved review?")) void save(true);
              }}
            >
              Delete
            </button>
          )}
        </div>
        <label>
          Import .pfreview
          <input
            type="file"
            accept=".pfreview,application/json"
            onChange={(e) => {
              const f = e.target.files?.[0];
              if (f && discard()) void upload(f);
              e.target.value = "";
            }}
          />
        </label>
        <div role="status">{message}</div>
      </fieldset>
    </div>
  );
}
