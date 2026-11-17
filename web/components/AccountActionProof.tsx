"use client";

import { useEffect, useId, useRef, useState } from "react";
import { ApiError } from "@/lib/api/client";
import { proveAccountWithPassword, startAccountSocialVerification, startAccountSSOVerification,
  type AccountIntent, type AccountProofReady } from "@/lib/auth/account-proofs";
import { proveAccountWithPasskey } from "@/lib/auth/account-passkeys";
import { clearAccountIntent, saveAccountIntent } from "@/lib/auth/account-pending";
import type { SocialProvider } from "@/lib/auth/social-login";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";

export type AccountProofSource = { label: string } & (
  { kind: "password"; requiresTOTP: boolean; allowRecovery: boolean } |
  { kind: "passkey" } | { kind: "social"; provider: SocialProvider } | { kind: "sso"; id: string }
);
export type AccountProofLabels = {
  verifyRegistered: string; verifyKept: string; currentPassword: string; code: string;
  recoveryCode: string; useRecoveryCode: string; verify: string; verifying: string;
  cancel: string; error: string; sessionExpired: string; noVerification: string;
};
const field = "mt-2 block min-h-11 w-full rounded-lg border border-line bg-canvas px-3 py-2.5 text-sm text-ink";

type Props = {
  locale: string; userID: string; intent: AccountIntent; sources: AccountProofSource[]; title: string;
  labels: AccountProofLabels; onVerified: (ready: AccountProofReady) => void; onCancel: () => void;
};

/** Verification only; account or intent changes discard secrets and abort the previous request. */
export function AccountActionProof(props: Props) {
  return <Proof key={`${props.userID}:${props.intent.id}:${props.intent.kind}:${props.intent.target ?? ""}:${props.intent.locale}`} {...props} />;
}

function Proof({ locale, userID, intent, sources, title, labels: t, onVerified, onCancel }: Props) {
  const id = useId(), panel = useRef<HTMLElement>(null), operation = useRef<AbortController | null>(null), epoch = useRef(0);
  const pending = useRef(false);
  const [busy, setBusy] = useState(false), [error, setError] = useState("");
  const [passwordSource, setPasswordSource] = useState<Extract<AccountProofSource, { kind: "password" }> | null>(null);
  const [password, setPassword] = useState(""), [code, setCode] = useState(""), [recovery, setRecovery] = useState(false);
  useOrganizationDraft(true, false);
  useEffect(() => () => { epoch.current++; operation.current?.abort(); }, []);
  useEffect(() => {
    const input = panel.current?.querySelector<HTMLInputElement>("input");
    if (input) input.focus(); else panel.current?.focus();
  }, [passwordSource]);

  function clearSecrets() { setPassword(""); setCode(""); setRecovery(false); }
  function cancel() {
    epoch.current++; operation.current?.abort(); pending.current = false;
    clearSecrets(); setPasswordSource(null); setBusy(false); setError("");
    try { clearAccountIntent(sessionStorage); } catch { /* Storage may be disabled by the browser. */ }
    onCancel();
  }
  async function perform(action: (signal: AbortSignal) => Promise<void>) {
    if (pending.current) return;
    pending.current = true; const ticket = ++epoch.current, controller = new AbortController(); operation.current = controller;
    setBusy(true); setError("");
    try { await action(controller.signal); }
    catch (failure) {
      if (ticket === epoch.current && !controller.signal.aborted) {
        if (failure instanceof ApiError && failure.status === 401) clearSecrets();
        setError(failure instanceof ApiError && failure.status === 401 ? t.sessionExpired : t.error);
      }
    } finally {
      if (ticket === epoch.current) { pending.current = false; setBusy(false); }
    }
  }
  function verified(ready: AccountProofReady, signal: AbortSignal) {
    signal.throwIfAborted();
    if (Date.parse(ready.expiresAt) <= Date.now()) throw new Error("Expired account proof");
    clearSecrets(); onVerified(ready);
  }
  function choose(source: AccountProofSource) {
    if (pending.current) return;
    if (source.kind === "password") { clearSecrets(); setError(""); setPasswordSource(source); return; }
    clearSecrets(); setPasswordSource(null);
    void perform(async signal => {
      if (source.kind === "passkey") { verified(await proveAccountWithPasskey(locale, userID, intent, signal), signal); return; }
      const result = source.kind === "sso"
        ? await startAccountSSOVerification(locale, userID, source.id, intent, signal)
        : { authorizationURL: await startAccountSocialVerification(locale, userID, source.provider, intent, location.origin, signal), expiresAt: new Date(Date.now() + 300_000).toISOString() };
      signal.throwIfAborted();
      saveAccountIntent(sessionStorage, intent, userID, location.origin, result.expiresAt);
      location.assign(result.authorizationURL);
    });
  }
  const removing = ["unlink", "removePassword", "removePasskey"].includes(intent.kind);
  return <section ref={panel} role="dialog" aria-labelledby={`${id}-title`} aria-describedby={`${id}-help`} aria-busy={busy} tabIndex={-1}
    onKeyDown={event => { if (event.key === "Escape" && !event.defaultPrevented) { event.preventDefault(); event.stopPropagation(); cancel(); } }}
    className="rounded-2xl border border-line-strong bg-surface p-5 focus:outline-none">
    <h3 id={`${id}-title`} className="font-semibold text-ink">{title}</h3>
    <p id={`${id}-help`} className="mt-2 text-sm text-ink-2">{removing ? t.verifyKept : t.verifyRegistered}</p>
    {error && <p role="alert" className="mt-3 text-sm text-error">{error}</p>}
    {busy && <p role="status" className="mt-3 text-sm text-ink-2">{t.verifying}</p>}
    {sources.length === 0 && <p role="status" className="mt-3 text-sm text-ink-2">{t.noVerification}</p>}
    <div className="mt-4 flex flex-wrap gap-3">{sources.map(source => <Button key={source.kind === "sso" ? source.id : source.kind === "social" ? source.provider : source.kind}
      variant="secondary" disabled={busy} onClick={() => choose(source)}>{source.label}</Button>)}</div>
    {passwordSource && <form className="mt-4 space-y-4" onSubmit={event => {
      event.preventDefault();
      void perform(async signal => verified(await proveAccountWithPassword(locale, userID, { intent, currentPassword: password,
        ...(passwordSource.requiresTOTP ? recovery ? { recoveryCode: code } : { code } : {}) }, signal), signal));
    }}>
      <label className="block text-sm text-ink-2">{t.currentPassword}<input type="password" autoComplete="current-password" required disabled={busy}
        value={password} onChange={event => setPassword(event.target.value)} className={field} /></label>
      {passwordSource.requiresTOTP && <>
        <label className="block text-sm text-ink-2">{recovery ? t.recoveryCode : t.code}<input required disabled={busy} autoComplete="one-time-code"
          inputMode={recovery ? "text" : "numeric"} pattern={recovery ? undefined : "[0-9]{6}"} maxLength={recovery ? 256 : 6}
          value={code} onChange={event => setCode(event.target.value)} className={field} /></label>
        {passwordSource.allowRecovery && <label className="flex min-h-11 items-center gap-3 text-sm text-ink-2"><input type="checkbox" checked={recovery} disabled={busy}
          onChange={event => { setRecovery(event.target.checked); setCode(""); }} />{t.useRecoveryCode}</label>}
      </>}
      <Button type="submit" disabled={busy}>{t.verify}</Button>
    </form>}
    <Button variant="ghost" onClick={cancel} className="mt-4">{t.cancel}</Button>
  </section>;
}
