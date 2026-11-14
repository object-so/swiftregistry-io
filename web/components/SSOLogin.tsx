"use client";
import { useEffect, useRef, useState } from "react";
import { resolveBaseUrl } from "@/lib/api/client";
import { accountRequest } from "@/lib/api/account";
import { loginReturnPath } from "@/lib/auth/passkeys";
import { configuredHostMigration, legacyLoginURL } from "@/lib/host-migration";

export function SSOLogin({ locale, label, slugLabel, errorLabel, disabled = false, onPending }: { locale: string; label: string; slugLabel: string; errorLabel: string; disabled?: boolean; onPending?: (value: boolean) => void }) {
  const [slug, setSlug] = useState("");
  const [expanded, setExpanded] = useState(false);
  const [ready, setReady] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState(false);
  const generation = useRef(0);
  useEffect(() => { generation.current++; setReady(true); return () => { generation.current++; }; }, []);
  return <div className="border-t border-line pt-4">
    <button type="button" disabled={!ready || pending || disabled} aria-expanded={expanded} onClick={() => setExpanded(!expanded)} className="min-h-11 w-full text-sm font-semibold text-ink-2 hover:text-ink">{label}</button>
    {expanded && <form method="post" aria-busy={pending} onSubmit={async event => {
    event.preventDefault();
    if (pending || disabled || !/^[a-z0-9](-?[a-z0-9]){0,62}$/.test(slug)) return;
    const ticket = generation.current;
    setPending(true); onPending?.(true); setError(false);
    try {
      const returnTo = loginReturnPath(locale, new URLSearchParams(location.search).get("next"), location.hash);
      if (returnTo.startsWith(`/${locale}/invite#token=`)) {
        const primary = legacyLoginURL(configuredHostMigration(), location.host, locale, returnTo);
        if (primary) {
          history.replaceState(null, "", location.pathname);
          location.assign(primary);
          return;
        }
        const response = await accountRequest<{ authorizationURL: string }>(locale, `/api/sso/${encodeURIComponent(slug)}/start`, "POST", { returnTo });
        if (ticket !== generation.current) return;
        const target = new URL(response.authorizationURL);
        if (target.protocol !== "https:" || target.username || target.password || target.hash) throw new Error("Invalid SSO authorization URL");
        history.replaceState(null, "", location.pathname);
        location.assign(target.href);
      } else {
        const base = resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
        const query = locale === "ko" ? "" : `?${new URLSearchParams({ locale })}`;
        history.replaceState(null, "", location.pathname);
        location.assign(`${base}/api/sso/${encodeURIComponent(slug)}/start${query}`);
      }
    } catch { if (ticket === generation.current) setError(true); }
    finally { if (ticket === generation.current) { setPending(false); onPending?.(false); } }
  }} className="mt-3 flex flex-col gap-3">
    <label className="text-xs text-ink-2">{slugLabel}<input name="orgSlug" autoComplete="organization" required disabled={pending || disabled} value={slug} onChange={event => setSlug(event.target.value)} pattern="[a-z0-9](-?[a-z0-9]){0,62}" maxLength={63} className="mt-2 h-11 w-full rounded-[10px] border border-line bg-canvas px-3 text-sm text-ink" /></label>
    {error && <p role="alert" className="text-sm text-error">{errorLabel}</p>}
    <button type="submit" disabled={!ready || pending || disabled} className="min-h-11 rounded-[10px] border border-line px-4 py-2 text-sm text-ink hover:bg-surface">{label}</button>
  </form>}
  </div>;
}
