"use client";
import { useState } from "react";

export function CopyButtons({ md, json }: { md: string; json: string }) {
  const [done, setDone] = useState("");
  const copy = async (label: string, text: string) => {
    try {await navigator.clipboard.writeText(text);setDone(label)} catch {setDone("error")}
    setTimeout(() => setDone(""), 1500);
  };
  return (
    <span className="btns" aria-live="polite">{done==="error"&&<span role="alert">Copy failed</span>}
      <button onClick={() => copy("md", md)}>{done === "md" ? "Copied" : "Copy MD"}</button>
      <button onClick={() => copy("json", json)}>{done === "json" ? "Copied" : "Copy JSON"}</button>
    </span>
  );
}
