"use client";
import { useState } from "react";
import { resolveBaseUrl } from "@/lib/api/client";

export function SSOLogin({ label, slugLabel }: { label: string; slugLabel: string }) {
  const [slug, setSlug] = useState("");
  return <form onSubmit={event => {
    event.preventDefault();
    if (!/^[a-z0-9](-?[a-z0-9]){0,62}$/.test(slug)) return;
    const base = resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
    location.assign(`${base}/api/sso/${encodeURIComponent(slug)}/start`);
  }} className="flex flex-col gap-3 border-t border-line pt-4">
    <label className="text-xs text-ink-2">{slugLabel}<input name="orgSlug" autoComplete="organization" required value={slug} onChange={event => setSlug(event.target.value)} pattern="[a-z0-9](-?[a-z0-9]){0,62}" maxLength={63} className="mt-2 w-full rounded-lg border border-line bg-bg px-3 py-2 text-sm text-ink" /></label>
    <button type="submit" className="rounded-lg border border-line px-4 py-2 text-sm text-ink hover:bg-elevated">{label}</button>
  </form>;
}
