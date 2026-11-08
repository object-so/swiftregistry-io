"use client";
import { useEffect, useState } from "react";
import { resolveBaseUrl } from "@/lib/api/client";

export function SSOLogin({ label, slugLabel }: { label: string; slugLabel: string }) {
  const [slug, setSlug] = useState("");
  const [expanded, setExpanded] = useState(false);
  const [ready, setReady] = useState(false);
  useEffect(() => { setReady(true); }, []);
  return <div className="border-t border-line pt-4">
    <button type="button" disabled={!ready} aria-expanded={expanded} onClick={() => setExpanded(!expanded)} className="min-h-11 w-full text-sm font-semibold text-ink-2 hover:text-ink">{label}</button>
    {expanded && <form onSubmit={event => {
    event.preventDefault();
    if (!/^[a-z0-9](-?[a-z0-9]){0,62}$/.test(slug)) return;
    const base = resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
    location.assign(`${base}/api/sso/${encodeURIComponent(slug)}/start`);
  }} className="mt-3 flex flex-col gap-3">
    <label className="text-xs text-ink-2">{slugLabel}<input name="orgSlug" autoComplete="organization" required value={slug} onChange={event => setSlug(event.target.value)} pattern="[a-z0-9](-?[a-z0-9]){0,62}" maxLength={63} className="mt-2 h-11 w-full rounded-[10px] border border-line bg-canvas px-3 text-sm text-ink" /></label>
    <button type="submit" className="min-h-11 rounded-[10px] border border-line px-4 py-2 text-sm text-ink hover:bg-surface">{label}</button>
  </form>}
  </div>;
}
