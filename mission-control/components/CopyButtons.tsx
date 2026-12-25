"use client";
import { useState } from "react";

export function CopyButtons({ md, json }: { md: string; json: string }) {
  const [done, setDone] = useState("");
  const copy = async (label: string, text: string) => {
    await navigator.clipboard.writeText(text);
    setDone(label);
    setTimeout(() => setDone(""), 1500);
  };
  return (
    <span className="btns">
      <button onClick={() => copy("md", md)}>{done === "md" ? "Copied" : "Copy MD"}</button>
      <button onClick={() => copy("json", json)}>{done === "json" ? "Copied" : "Copy JSON"}</button>
    </span>
  );
}
