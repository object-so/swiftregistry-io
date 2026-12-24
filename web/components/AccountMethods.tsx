"use client";

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { Dictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { accountRequest, type AccountStatus } from "@/lib/api/account";
import { changeAccountPassword, finishAccountSocialMFA, readAccountProof, removeAccountPasskey, startAccountConnection,
  type AccountIntent, type AccountProofReady } from "@/lib/auth/account-proofs";
import { registerAccountPasskey } from "@/lib/auth/account-passkeys";
import { clearAccountIntent, resumeAccountIntent, saveAccountIntent } from "@/lib/auth/account-pending";
import { AccountActionProof, type AccountProofSource } from "./AccountActionProof";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";

type Props = { locale: string; status: AccountStatus; labels: Dictionary["accountMethods"]; common: Dictionary["account"]; onRefresh: () => Promise<AccountStatus> };
type Flow = { intent: AccountIntent; step: "verify" | "mfa" | "confirm"; ready?: AccountProofReady };
type Return = { intent: AccountIntent | null; channel: "reauth" | "connection"; result: string };
const sameID = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();
const providerAccess = {
  github: { name: "GitHub", href: "https://github.com/settings/applications" },
  google: { name: "Google", href: "https://support.google.com/accounts/answer/13533235" },
} as const;
const field = "mt-2 block min-h-11 w-full rounded-lg border border-line bg-canvas px-3 py-2.5 text-sm text-ink";

export function AccountMethods(props: Props) {
  return <Methods key={`${props.status.userID}:${props.locale}`} {...props} />;
}

function Methods({ locale, status, labels: t, common: c, onRefresh }: Props) {
  const [flow, setFlow] = useState<Flow | null>(null), [busy, setBusy] = useState(false), [booted, setBooted] = useState(false);
  const [message, setMessage] = useState(""), [failed, setFailed] = useState(false);
  const [unlinkedProvider, setUnlinkedProvider] = useState<keyof typeof providerAccess | null>(null);
  const [password, setPassword] = useState(""), [name, setName] = useState(""), [code, setCode] = useState(""), [recovery, setRecovery] = useState(false);
  const draftPassword = useRef(""), pending = useRef(false), epoch = useRef(0), operation = useRef<AbortController | null>(null);
  const navigating = useRef(false);
  const trigger = useRef<HTMLElement | null>(null), panel = useRef<HTMLElement>(null), feedback = useRef<HTMLParagraphElement>(null);
  const returned = useRef<Return | null | undefined>(undefined), latest = useRef({ onRefresh, t });
  useOrganizationDraft(!!flow || busy, !!(password || name || code));
  useEffect(() => { latest.current = { onRefresh, t }; }, [onRefresh, t]);
  useEffect(() => () => { epoch.current++; operation.current?.abort(); }, []);
  const step = flow?.step, intentID = flow?.intent.id;
  // Move focus in the same commit that shows a panel or its feedback.
  useLayoutEffect(() => { if (step === "confirm" || step === "mfa") panel.current?.focus(); }, [step, intentID]);
  useLayoutEffect(() => {
    if (message && (!step || (step === "confirm" && failed))) feedback.current?.focus();
  }, [step, message, failed]);
  useEffect(() => {
    if (!flow?.ready) return;
    const id = flow.intent.id;
    const timer = window.setTimeout(() => setFlow(current => current && current.intent.id === id ? { ...current, ready: undefined } : current),
      Math.min(300_000, Math.max(0, Date.parse(flow.ready.expiresAt) - Date.now())));
    return () => window.clearTimeout(timer);
  }, [flow]);
  useEffect(() => {
    function restored(event: PageTransitionEvent) {
      if (!event.persisted || !navigating.current) return;
      navigating.current = false; pending.current = false; setBusy(false);
      setFlow(current => current ? { ...current, ready: undefined } : current);
      setFailed(true); setMessage(latest.current.t.unconfirmed);
    }
    window.addEventListener("pageshow", restored);
    return () => window.removeEventListener("pageshow", restored);
  }, []);

  useEffect(() => {
    if (returned.current === undefined) {
      const url = new URL(location.href), q = url.searchParams;
      const hasReturn = q.has("reauth") || q.has("connection");
      returned.current = null;
      if (hasReturn) {
        const channel = q.has("reauth") ? "reauth" : "connection";
        const valid = !(q.has("reauth") && q.has("connection")) && q.getAll(channel).length === 1 && q.getAll("intent").length === 1;
        let intent: AccountIntent | null = null;
        try { intent = resumeAccountIntent(sessionStorage, q.get("intent") ?? "", status.userID, location.origin); } catch { /* Browser storage can be disabled. */ }
        returned.current = { intent: valid && intent?.locale === locale ? intent : null, channel, result: q.get(channel) ?? "" };
        for (const key of ["reauth", "connection", "intent"]) q.delete(key);
        history.replaceState(history.state, "", url.pathname + url.search + url.hash);
      }
    }
    const result = returned.current, controller = new AbortController(), ticket = ++epoch.current;
    const active = () => ticket === epoch.current && !controller.signal.aborted;
    void (async () => {
      await Promise.resolve(); if (!active()) return;
      setBooted(true); if (!result) return;
      setBusy(true); pending.current = true;
      try {
        const returnedIntent = result.intent;
        if (!returnedIntent) throw new Error("Missing account intent");
        if (result.channel === "reauth" && result.result === "ready") {
          const ready = await readAccountProof(locale, status.userID, returnedIntent, controller.signal);
          if (active()) setFlow({ intent: returnedIntent, step: "confirm", ready });
        } else if (result.channel === "reauth" && result.result === "mfa") {
          if (active()) setFlow({ intent: returnedIntent, step: "mfa" });
        } else if (result.channel === "connection" && result.result === "linked" && returnedIntent.kind === "link") {
          const current = await latest.current.onRefresh();
          if (active()) {
            const linked = current.connections.some(item => item.provider === returnedIntent.target);
            setFailed(!linked); setMessage(linked ? latest.current.t.connectedSaved : latest.current.t.unconfirmed);
          }
        } else if (active()) {
          setFailed(result.result !== "canceled");
          setMessage(result.result === "canceled" ? latest.current.t.canceled : result.result === "conflict" ? latest.current.t.conflict : latest.current.t.expired);
        }
      } catch { if (active()) { setFailed(true); setMessage(latest.current.t.expired); } }
      finally { if (active()) { pending.current = false; setBusy(false); } }
    })();
    return () => { controller.abort(); epoch.current++; };
  }, [locale, status.userID]);

  function intent(kind: AccountIntent["kind"], target?: string): AccountIntent {
    return { id: crypto.randomUUID(), kind, target: target ?? null, locale } as AccountIntent;
  }
  function sources(action: Pick<AccountIntent, "kind" | "target">): AccountProofSource[] {
    const result: AccountProofSource[] = [];
    if (status.passwordReauthenticationAllowed && action.kind !== "removePassword") result.push({ kind: "password", label: t.verifyPassword, requiresTOTP: status.totpEnabled, allowRecovery: !status.emergencyMethodsRequired });
    if (status.passkeys.some(key => key.reauthenticationAllowed && !(action.kind === "removePasskey" && sameID(key.id, action.target ?? "")))) {
      result.push({ kind: "passkey", label: action.kind === "removePasskey" ? t.verifyOtherPasskey : t.verifyPasskey });
    }
    for (const connection of status.connections) if (connection.reauthenticationAllowed && !(action.kind === "unlink" && sameID(connection.id, action.target ?? ""))) {
      result.push({ kind: "social", provider: connection.provider, label: connection.provider === "github" ? "GitHub" : "Google" });
    }
    for (const connection of status.ssoConnections) if (connection.reauthenticationAllowed) result.push({ kind: "sso", id: connection.id, label: `${t.verifySSO}${connection.organizationName ? ` · ${connection.organizationName}` : ""}` });
    return result;
  }
  function title(action: AccountIntent): string {
    switch (action.kind) {
      case "setPassword": return status.hasPassword ? c.changePassword : t.setPassword;
      case "removePassword": return t.removePassword;
      case "registerPasskey": return t.addPasskey;
      case "removePasskey": return `${c.remove} · ${status.passkeys.find(item => sameID(item.id, action.target ?? ""))?.name ?? c.passkeys}`;
      case "link": return `${t.connect} · ${action.target === "github" ? "GitHub" : "Google"}`;
      case "unlink": {
        const connection = status.connections.find(item => sameID(item.id, action.target ?? ""));
        return connection ? `${t.disconnect} · ${connection.provider === "github" ? "GitHub" : "Google"}` : t.disconnect;
      }
    }
  }
  function targetAvailable(action: AccountIntent): boolean {
    if (action.kind === "unlink") return status.connections.some(item => sameID(item.id, action.target ?? ""));
    if (action.kind === "removePasskey") return status.passkeys.some(item => sameID(item.id, action.target ?? ""));
    if (action.kind === "removePassword") return status.hasPassword && !status.emergencyMethodsRequired;
    if (action.kind === "link") return (action.target === "github" || action.target === "google") && status.availableProviders.includes(action.target) && !status.connections.some(item => item.provider === action.target);
    return true;
  }
  function clear() { draftPassword.current = ""; setPassword(""); setName(""); setCode(""); setRecovery(false); }
  function close() {
    if (pending.current) return;
    epoch.current++; operation.current?.abort(); clear(); setFlow(null);
    try { clearAccountIntent(sessionStorage); } catch { /* Browser storage can be disabled. */ }
    queueMicrotask(() => { if (trigger.current?.isConnected) trigger.current.focus(); });
  }
  function begin(kind: AccountIntent["kind"], target: string | undefined, button: HTMLElement) {
    if (pending.current) return;
    epoch.current++; operation.current?.abort(); clear(); setMessage(""); setFailed(false); setUnlinkedProvider(null); trigger.current = button;
    try { clearAccountIntent(sessionStorage); } catch { /* Browser storage can be disabled. */ }
    setFlow({ intent: intent(kind, target), step: "verify" });
  }
  async function run(action: (signal: AbortSignal) => Promise<void>) {
    if (pending.current) return;
    const ticket = ++epoch.current, controller = new AbortController(); operation.current = controller;
    pending.current = true; setBusy(true); setMessage(""); setFailed(false); setUnlinkedProvider(null);
    try { await action(controller.signal); }
    catch (failure) {
      if (ticket === epoch.current && !controller.signal.aborted) {
        if (failure instanceof ApiError && failure.status === 401) {
          clear();
          try { await onRefresh(); } catch { /* The parent discards an unverified account snapshot. */ }
          if (ticket !== epoch.current || controller.signal.aborted) return;
        }
        navigating.current = false;
        const removing = flow && ["unlink", "removePassword", "removePasskey"].includes(flow.intent.kind);
        let notice = t.unconfirmed;
        if (failure instanceof ApiError) {
          const problem = failure.body;
          const type = problem && typeof problem === "object" && "type" in problem ? problem.type : undefined;
          if (failure.status === 401) notice = t.sessionExpired;
          else if (failure.status === 409) notice = removing ? t.lastMethod : t.conflict;
          else if (failure.status === 403 && type === "https://swiftregistry.io/problems/reauthentication-required") notice = t.proofRequired;
          else if (failure.status === 403 && type === "https://swiftregistry.io/problems/emergency-sign-in-required") notice = t.ownerPolicy;
          else notice = t.error;
        }
        setFailed(true); setMessage(notice);
        setFlow(current => current ? { ...current, ready: undefined } : current);
      }
    } finally { if (ticket === epoch.current && !navigating.current) { pending.current = false; setBusy(false); } }
  }
  function verified(ready: AccountProofReady) { setCode(""); setRecovery(false); setFlow(current => current ? { ...current, step: "confirm", ready } : current); }
  async function confirm(signal: AbortSignal) {
    if (!flow?.ready || Date.parse(flow.ready.expiresAt) <= Date.now()) throw new Error("Expired account proof");
    if (!targetAvailable(flow.intent)) throw new ApiError(403, undefined);
    const action = flow.intent, submittedPassword = password;
    const provider = action.kind === "unlink" ? status.connections.find(item => sameID(item.id, action.target ?? ""))?.provider : undefined;
    if (action.kind === "link") {
      const url = await startAccountConnection(locale, status.userID, action, location.origin, signal); signal.throwIfAborted();
      saveAccountIntent(sessionStorage, action, status.userID, location.origin, flow.ready.expiresAt);
      navigating.current = true; setMessage(t.redirecting);
      location.assign(url); return;
    }
    if (action.kind === "setPassword") await changeAccountPassword(locale, status.userID, { intentID: action.id, new: submittedPassword }, signal);
    else if (action.kind === "registerPasskey") await registerAccountPasskey(locale, status.userID, action, name, signal);
    else if (action.kind === "removePasskey") await removeAccountPasskey(locale, status.userID, action, signal);
    else await accountRequest(locale, action.kind === "removePassword" ? "/api/account/password" : `/api/account/connections/${encodeURIComponent(action.target ?? "")}`, "DELETE", { intentID: action.id }, { signal, expectedUserID: status.userID });
    signal.throwIfAborted();
    const refreshed = await onRefresh();
    signal.throwIfAborted();
    if (provider && refreshed.connections.some(item => sameID(item.id, action.target ?? ""))) {
      throw new Error("Disconnected account is still linked");
    }
    if (action.kind === "setPassword" && draftPassword.current !== submittedPassword) {
      setFlow({ intent: action, step: "confirm" }); setMessage(t.changedDuringRequest);
    } else {
      clear();
      setFlow(null);
      setUnlinkedProvider(provider ?? null);
      setMessage(provider ? t.connectionRemoved : action.kind === "setPassword" ? c.passwordSaved : c.saved);
    }
  }
  const providerLink = unlinkedProvider ? providerAccess[unlinkedProvider] : null;
  const disabled = !booted || busy || !!flow;
  const proofLabels = { ...t, currentPassword: c.currentPassword, code: c.code, cancel: c.cancel };
  return <section data-account-methods className="rounded-2xl border border-line bg-surface p-6 sm:p-7">
    <h2 className="font-semibold text-ink">{t.methodsTitle}</h2><p className="mt-2 text-sm text-ink-2">{t.methodsHelp}</p>
    {status.ssoEnforced && <p className="mt-3 text-sm text-ink-2">{t.ssoPolicy}</p>}
    {status.emergencyMethodsRequired && <p className="mt-3 text-sm text-ink-2">{t.ownerPolicy}</p>}
    {sources({ kind: "setPassword" }).length === 0 && <p className="mt-3 text-sm text-ink-2">{t.noVerification} <a className="text-accent-ink underline" href={`/${locale}/login`}>{c.login}</a></p>}
    {message && <p ref={feedback} tabIndex={-1} role={failed ? "alert" : "status"} className={`mt-4 text-sm ${failed ? "text-error" : "text-ink-2"}`}>{message}{providerLink && <> <a className="text-accent-ink underline" href={providerLink.href} referrerPolicy="no-referrer">{t.manageProviderAccess.replace("{provider}", providerLink.name)}</a></>}</p>}
    <div className="mt-5 divide-y divide-line overflow-hidden rounded-xl border border-line bg-canvas">
      <section className="flex flex-col gap-4 p-4 sm:flex-row sm:items-center sm:justify-between sm:p-5"><div className="flex min-w-0 flex-wrap items-center gap-3"><h3 className="font-medium text-ink">{c.password}</h3><span className="rounded-full border border-line bg-surface px-2.5 py-1 text-xs font-medium text-ink-2">{status.hasPassword ? c.enabled : c.disabled}</span></div>
        <div className="flex shrink-0 flex-wrap gap-3"><Button variant="secondary" disabled={disabled || sources({ kind: "setPassword" }).length === 0} onClick={event => begin("setPassword", undefined, event.currentTarget)}>{status.hasPassword ? c.changePassword : t.setPassword}</Button>
          {status.hasPassword && <Button variant="ghost" disabled={disabled || status.emergencyMethodsRequired || sources({ kind: "removePassword" }).length === 0} onClick={event => begin("removePassword", undefined, event.currentTarget)}>{t.removePassword}</Button>}</div>
      </section>
      <section className="p-4 sm:p-5"><div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between"><div className="min-w-0"><h3 className="font-medium text-ink">{c.passkeys}</h3><p className="mt-2 text-sm text-ink-2">{t.passkeyHelp}</p></div>
        <Button variant="secondary" className="shrink-0 self-start whitespace-nowrap" disabled={disabled || sources({ kind: "registerPasskey" }).length === 0} onClick={event => begin("registerPasskey", undefined, event.currentTarget)}>{t.addPasskey}</Button></div>
        <ul className="mt-4 space-y-3">{status.passkeys.map(key => <li key={key.id} className="flex items-center justify-between gap-4 rounded-lg border border-line bg-surface p-3 text-sm">
          <div className="min-w-0 break-words text-ink-2">{key.name}{!key.reauthenticationAllowed && <p className="mt-1 text-xs text-ink-3">{t.notAvailable}</p>}</div>
          <Button variant="ghost" className="shrink-0 whitespace-nowrap" disabled={disabled || sources({ kind: "removePasskey", target: key.id }).length === 0} onClick={event => begin("removePasskey", key.id, event.currentTarget)}>{c.remove}</Button></li>)}</ul>
        {status.passkeys.length === 0 && <p className="mt-3 text-sm text-ink-2">{c.noPasskeys}</p>}
      </section>
      {(["github", "google"] as const).map(provider => {
        const connection = status.connections.find(item => item.provider === provider), enabled = status.availableProviders.includes(provider);
        return <section key={provider} className="flex items-center justify-between gap-4 p-4 sm:p-5"><div className="min-w-0"><div className="flex flex-wrap items-center gap-3"><h3 className="font-medium text-ink">{provider === "github" ? "GitHub" : "Google"}</h3><span className="rounded-full border border-line bg-surface px-2.5 py-1 text-xs font-medium text-ink-2">{connection ? t.connected : c.disabled}</span></div>
          {!enabled && <p className="mt-2 break-keep text-sm text-ink-2">{t.notAvailable}</p>}</div>
          <Button variant="secondary" className="shrink-0 whitespace-nowrap" disabled={disabled || (!connection && !enabled) || sources({ kind: connection ? "unlink" : "link", target: connection?.id ?? provider }).length === 0} onClick={event => begin(connection ? "unlink" : "link", connection?.id ?? provider, event.currentTarget)}>{connection ? t.disconnect : t.connect}</Button></section>;
      })}
      {status.ssoConnections.length > 0 && <section className="p-4 sm:p-5"><h3 className="font-medium text-ink">{t.organizationSSO}</h3><ul className="mt-2 space-y-2 text-sm text-ink-2">{status.ssoConnections.map(connection => <li key={connection.id} className="break-words">{connection.organizationName ?? t.organizationSSO} · {connection.reauthenticationAllowed ? t.connected : t.notAvailable}</li>)}</ul></section>}
    </div>
    {flow?.step === "verify" && <div className="mt-5"><AccountActionProof locale={locale} userID={status.userID} intent={flow.intent} sources={sources(flow.intent)} title={title(flow.intent)} labels={proofLabels} onVerified={verified} onCancel={close} /></div>}
    {flow && flow.step !== "verify" && <section ref={panel} role="dialog" tabIndex={-1} aria-label={title(flow.intent)} aria-busy={busy}
      onKeyDown={event => { if (event.key === "Escape" && !busy) { event.preventDefault(); event.stopPropagation(); close(); } }} className="mt-5 rounded-xl border border-line-strong bg-canvas p-5 focus:outline-none">
      <h3 className="break-words font-semibold text-ink">{title(flow.intent)}</h3>
      {!targetAvailable(flow.intent) && <p role="alert" className="mt-3 text-sm text-error">{t.targetChanged}</p>}
      {flow.step === "mfa" ? <form className="mt-4 space-y-4" onSubmit={event => { event.preventDefault(); void run(async signal => verified(await finishAccountSocialMFA(locale, status.userID, { intentID: flow.intent.id, ...(recovery ? { recoveryCode: code } : { code }) }, signal))); }}>
        <p className="text-sm text-ink-2">{t.mfaHelp}</p><label className="block text-sm text-ink-2">{recovery ? t.recoveryCode : c.code}<input required value={code} disabled={busy} autoComplete="one-time-code" inputMode={recovery ? "text" : "numeric"} pattern={recovery ? undefined : "[0-9]{6}"} maxLength={recovery ? 256 : 6} onChange={event => setCode(event.target.value)} className={field} /></label>
        {!status.emergencyMethodsRequired && <label className="flex min-h-11 items-center gap-3 text-sm text-ink-2"><input type="checkbox" checked={recovery} disabled={busy} onChange={event => { setRecovery(event.target.checked); setCode(""); }} />{t.useRecoveryCode}</label>}
        <Button type="submit" className="mr-3" disabled={busy}>{t.verify}</Button>
        <Button variant="secondary" disabled={busy} onClick={() => { setCode(""); setRecovery(false); setFlow({ intent: intent(flow.intent.kind, flow.intent.target ?? undefined), step: "verify" }); }}>{t.verifyAgain}</Button>
      </form> : <form className="mt-4 space-y-4" onSubmit={event => { event.preventDefault(); void run(confirm); }}>
        <p className="text-sm text-ink-2">{t.confirmAction}</p>
        {flow.intent.kind === "setPassword" && <label className="block text-sm text-ink-2">{c.newPassword}<input type="password" autoComplete="new-password" minLength={12} required value={password} onChange={event => { draftPassword.current = event.target.value; setPassword(event.target.value); }} className={field} /></label>}
        {flow.intent.kind === "registerPasskey" && <label className="block text-sm text-ink-2">{c.passkeyName}<input required maxLength={100} disabled={busy} value={name} onChange={event => setName(event.target.value)} className={field} /></label>}
        {!flow.ready && <Button variant="secondary" className="mr-3" disabled={busy} onClick={() => setFlow({ intent: intent(flow.intent.kind, flow.intent.target ?? undefined), step: "verify" })}>{t.verifyAgain}</Button>}
        <Button type="submit" disabled={busy || !flow.ready || !targetAvailable(flow.intent)}>{flow.intent.kind === "setPassword" ? c.changePassword : flow.intent.kind === "registerPasskey" ? t.addPasskey : flow.intent.kind === "link" ? t.confirmConnect : t.confirmRemove}</Button>
      </form>}
      <Button variant="ghost" className="mt-4" disabled={busy} onClick={close}>{c.cancel}</Button>
    </section>}
    <Button variant="ghost" className="mt-5" disabled={busy || !!flow} onClick={() => void run(async signal => { await onRefresh(); signal.throwIfAborted(); setMessage(c.saved); })}>{t.refresh}</Button>
  </section>;
}
