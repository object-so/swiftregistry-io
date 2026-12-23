"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { ApiError } from "@/lib/api/client";
import type { components, operations } from "@/lib/api/management";
import { operatorRequest, type OperatorAction } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { getDictionary, type Dictionary } from "@/lib/i18n";
import { validOperatorReason } from "./operatorReason";
import { Button } from "./Button";

type Target = operations["lookupOperatorRelease"]["responses"][200]["content"]["application/json"];

export function OperatorReleaseQuarantine({ locale, operatorID, copy, disabled, onBusyChange }: {
  locale: string;
  operatorID: string;
  copy: Dictionary["operatorAuth"]["releaseQuarantine"];
  disabled: boolean;
  onBusyChange: (busy: boolean) => void;
}) {
  const [target, setTarget] = useState<Target | null>(null);
  const [reasonInput, setReason] = useState<string>();
  const reason = reasonInput ?? "";
  const [phase, setPhase] = useState<"lookup" | "action" | null>(null);
  const [notice, setNotice] = useState<"notFound" | "conflict" | "failed" | "unknown" | "saved" | null>(null);
  const active = useRef<AbortController | null>(null);
  useEffect(() => () => {
    if (!active.current) return;
    active.current.abort();
    active.current = null;
    onBusyChange(false);
  }, [onBusyChange]);

  function start(next: NonNullable<typeof phase>) {
    const request = new AbortController();
    active.current = request;
    setNotice(null);
    setPhase(next);
    onBusyChange(true);
    return { signal: request.signal, expectedOperatorID: operatorID };
  }

  function finish(signal: AbortSignal) {
    if (signal.aborted) return;
    active.current = null;
    setPhase(null);
    onBusyChange(false);
  }

  async function lookup(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (active.current || disabled) return;
    const form = new FormData(event.currentTarget);
    const input = { scope: String(form.get("scope")).trim(), name: String(form.get("name")).trim(), version: String(form.get("version")).trim() };
    if (!input.scope || !input.name || !input.version) return;
    setTarget(null);
    setReason(undefined);
    const context = start("lookup");
    try {
      const result = await operatorRequest<Target>(locale, "/api/operator/auth/release", "POST", input, context);
      context.signal.throwIfAborted();
      setTarget(result);
    } catch (error) {
      if (!context.signal.aborted) setNotice(error instanceof ApiError && error.status === 404 ? "notFound" : "failed");
    } finally { finish(context.signal); }
  }

  const normalizedReason = reason.trim();
  const canSubmit = validOperatorReason(reason);

  async function execute() {
    if (!target || !canSubmit || active.current || disabled) return;
    const action: OperatorAction = { kind: target.quarantined ? "restoreRelease" : "quarantineRelease", releaseID: target.releaseID, reason: normalizedReason };
    const context = start("action");
    let submitted = false;
    try {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/action/options", "POST", action, context);
      context.signal.throwIfAborted();
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, context.signal);
      context.signal.throwIfAborted();
      submitted = true;
      const result = await operatorRequest<{ releaseID: string; quarantined: boolean }>(
        locale, "/api/operator/auth/action", "POST", { action, locale, credential }, context);
      context.signal.throwIfAborted();
      if (result.releaseID !== target.releaseID || result.quarantined !== !target.quarantined) throw new Error("Release receipt mismatch");
      setTarget({ ...target, quarantined: result.quarantined });
      setReason(undefined);
      setNotice("saved");
    } catch (error) {
      if (context.signal.aborted) return;
      const rejected = error instanceof ApiError && [400, 401, 403, 404].includes(error.status);
      if (submitted) {
        setTarget(null);
        setReason(undefined);
      }
      if (submitted && error instanceof ApiError && [404, 409].includes(error.status)) {
        setNotice(error.status === 404 ? "notFound" : "conflict");
      } else setNotice(submitted && !rejected ? "unknown" : "failed");
    } finally { finish(context.signal); }
  }

  const inputClass = "sr-control min-h-12 w-full rounded-lg border border-line bg-bg px-3 text-ink";
  return <section id="operator-quarantine" aria-labelledby="operator-quarantine-title" className="space-y-4 rounded-[14px] border border-line bg-panel p-4 sm:p-6">
    <h2 id="operator-quarantine-title" className="text-lg font-bold text-ink">{copy.title}</h2>
    <p className="text-sm text-ink-2">{copy.effect}</p>
    <form onSubmit={lookup} onChange={() => { setTarget(null); setReason(undefined); setNotice(null); }} className="grid gap-3 sm:grid-cols-3">
      {(["scope", "name", "version"] as const).map(field => <label key={field} className="space-y-1 text-sm text-ink">
        <span>{copy[field]}</span><input name={field} required maxLength={256} disabled={disabled || phase !== null} className={inputClass} />
      </label>)}
      <Button type="submit" variant="secondary" className="min-h-12 sm:col-span-3 sm:justify-self-start" disabled={disabled || phase !== null}>
        {phase === "lookup" ? copy.working : copy.lookup}
      </Button>
    </form>
    {target && <div className="space-y-3 border-t border-line pt-4">
      <p className="break-all font-semibold text-ink">{target.scope}.{target.name} · {target.version}</p>
      <p className="text-sm text-ink-2">{target.quarantined ? copy.quarantined : copy.available}</p>
      <label className="block space-y-1 text-sm text-ink"><span>{copy.reason}</span>
        <input value={reason} onChange={event => setReason(event.target.value)} maxLength={500} disabled={disabled || phase !== null} className={inputClass} />
      </label>
      {reasonInput !== undefined && !canSubmit && <p role="alert">{getDictionary(locale).operatorAuth.reasonInvalid}</p>}
      <Button className="min-h-12" disabled={disabled || phase !== null || !canSubmit} onClick={() => { void execute(); }}>
        {phase === "action" ? copy.working : target.quarantined ? copy.restore : copy.quarantine}
      </Button>
    </div>}
    {notice && <p role={notice === "saved" ? "status" : "alert"} className="text-sm text-ink-2">{copy[notice]}</p>}
  </section>;
}
