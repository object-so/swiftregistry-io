"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { getDictionary, type Dictionary } from "@/lib/i18n";
import { ApiError, createManagementClient } from "@/lib/api/client";
import { NoScriptNotice } from "./NoScriptNotice";
import { Button } from "./Button";

type Mode = "forgot" | "reset" | "verify";
type Labels = Dictionary["recovery"] & { email: string; serverError: string };
type Availability = "loading" | "ready" | "unavailable" | "error";

export function RecoveryLink({ locale, kind, children }: {
  locale: string; kind: "passwordReset" | "emailVerification"; children: React.ReactNode;
}) {
  const [enabled, setEnabled] = useState(false);
  useEffect(() => {
    let active = true;
    setEnabled(false);
    createManagementClient(locale).GET("/api/auth/capabilities", { cache: "no-store" })
      .then(({ data, response }) => { if (active) setEnabled(response.ok && data?.[kind] === true); })
      .catch(() => { if (active) setEnabled(false); });
    return () => { active = false; };
  }, [locale, kind]);
  return enabled ? <Link prefetch={false} href={`/${locale}/${kind === "passwordReset" ? "forgot-password" : "verify-email"}`}
    className="inline-block text-sm font-semibold text-accent-ink hover:underline">{children}</Link> : null;
}

export function AccountRecovery({ locale, mode, labels: t }: { locale: string; mode: Mode; labels: Labels }) {
  const router = useRouter();
  const [interactive, setInteractive] = useState(false);
  const [availability, setAvailability] = useState<Availability>("loading");
  const [capabilityAttempt, setCapabilityAttempt] = useState(0);
  const availabilityRef = useRef<Availability>("loading");
  const [fragment, setFragment] = useState<"none" | "ready" | "invalid">("none");
  const [email, setEmail] = useState<{ address: string; verified: boolean } | null>(null);
  const [outcome, setOutcome] = useState<"accepted" | "confirmed" | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const token = useRef<string | null>(null);
  const invalidFragment = useRef(false);
  const path = useRef<string | null>(null);
  const generation = useRef(0), mounted = useRef(false), busy = useRef(false);

  const loadStatus = useCallback(async () => {
    const version = generation.current;
    try {
      const { data, response } = await createManagementClient(locale).GET("/api/auth/email-verification", { cache: "no-store" });
      if (!mounted.current || version !== generation.current) return;
      if (response.status === 503) {
        token.current = null; availabilityRef.current = "unavailable"; setAvailability("unavailable"); return;
      }
      if (response.status === 401) { router.replace(`/${locale}/login`); return; }
      const date = data?.verifiedAt;
      if (!response.ok || !data || typeof data.email !== "string" || !data.email || data.email.length > 254
          || (date != null && (typeof date !== "string" || !Number.isFinite(Date.parse(date))))) throw new Error();
      setEmail({ address: data.email, verified: date != null });
    } catch { if (mounted.current && version === generation.current) setError(t.serverError); }
  }, [locale, router, t.serverError]);

  useEffect(() => {
    let active = true;
    mounted.current = true;
    setInteractive(true);
    availabilityRef.current = "loading";
    setAvailability("loading");
    function capture() {
      const { pathname, hash, search } = window.location;
      // StrictMode setup repeats after the address has been cleaned; retain only this mounted page's memory.
      if (path.current === pathname && !hash && !search) return;
      path.current = pathname;
      generation.current += 1;
      token.current = null;
      setOutcome(null); setEmail(null); setError(null);
      window.history.replaceState(null, "", pathname);
      const params = new URLSearchParams(hash.slice(1));
      const value = params.get("token");
      const valid = mode !== "forgot" && Array.from(params).length === 1
        && value !== null && value.length >= 1 && value.length <= 256 && !/[^A-Za-z0-9_-]/.test(value);
      if (valid) token.current = value;
      invalidFragment.current = Boolean(hash && mode !== "forgot" && !valid);
      setFragment(valid ? "ready" : hash && mode !== "forgot" ? "invalid" : "none");
    }
    capture();
    window.addEventListener("hashchange", capture);
    createManagementClient(locale).GET("/api/auth/capabilities", { cache: "no-store" }).then(({ data, response }) => {
      if (!active || !mounted.current) return;
      const enabled = mode === "verify" ? data?.emailVerification
        : mode === "reset" ? (data?.passwordResetConfirmation ?? data?.passwordReset) : data?.passwordReset;
      if (!response.ok || typeof enabled !== "boolean") throw new Error();
      availabilityRef.current = enabled ? "ready" : "unavailable";
      setAvailability(availabilityRef.current);
      if (!enabled) token.current = null;
      if (enabled && mode === "verify" && !token.current && !invalidFragment.current) void loadStatus();
    }).catch(() => { if (active && mounted.current) { availabilityRef.current = "error"; setAvailability("error"); } });
    return () => {
      active = false;
      mounted.current = false;
      window.removeEventListener("hashchange", capture);
      queueMicrotask(() => { if (!mounted.current) token.current = null; });
    };
  }, [locale, mode, loadStatus, capabilityAttempt]);

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy.current || availabilityRef.current !== "ready") return;
    const form = event.currentTarget, fields = new FormData(form);
    const secret = token.current, version = generation.current;
    if (mode === "reset" && !secret) return;
    if (mode === "verify" && !secret && (!email || email.verified)) return;
    const password = String(fields.get("newPassword") ?? "");
    if (mode === "reset" && password !== fields.get("confirmPassword")) { setError(t.mismatch); return; }
    const address = String(fields.get("email") ?? "");
    form.reset(); busy.current = true; setPending(true); setError(null);
    try {
      const client = createManagementClient(locale);
      const result = mode === "forgot" ? await client.POST("/api/auth/password-reset/request", { body: { email: address } })
        : mode === "reset" ? await client.POST("/api/auth/password-reset/confirm", { body: { token: secret!, newPassword: password } })
          : secret ? await client.POST("/api/auth/email-verification/confirm", { body: { token: secret } })
            : await client.POST("/api/auth/email-verification/request", { body: {} });
      const expected = mode === "forgot" || (mode === "verify" && !secret) ? 202 : 204;
      if (result.response.status !== expected) throw new ApiError(result.response.status, undefined);
      if (!mounted.current || version !== generation.current) return;
      if (expected === 204) token.current = null;
      setOutcome(expected === 202 ? "accepted" : "confirmed");
    } catch (failure) {
      if (!mounted.current || version !== generation.current) return;
      if (failure instanceof ApiError && failure.status === 503) {
        token.current = null; availabilityRef.current = "unavailable"; setAvailability("unavailable");
      } else if (failure instanceof ApiError && failure.status === 401 && mode === "verify" && !secret) {
        router.replace(`/${locale}/login`);
      } else setError(failure instanceof ApiError && failure.status === 422
        ? mode === "forgot" ? t.invalidEmail : mode === "reset" ? t.invalidReset : t.invalidLink : t.serverError);
    } finally {
      busy.current = false;
      if (mounted.current) setPending(false);
    }
  }

  function requestAnother() {
    token.current = null; invalidFragment.current = false; generation.current += 1;
    setFragment("none"); setOutcome(null); setEmail(null); setError(null);
    void loadStatus();
  }
  const title = mode === "forgot" ? t.forgotTitle : mode === "reset" ? t.resetTitle : t.verifyTitle;
  const invalid = fragment === "invalid" || (mode === "reset" && fragment !== "ready");
  const confirmed = outcome === "confirmed" || (mode === "verify" && email?.verified === true && fragment === "none");
  const fieldClass = "mt-2 h-11 w-full rounded-[10px] border border-line bg-surface px-3.5 text-sm text-ink focus:border-line-strong focus:outline-none";

  return <main className={`mx-auto px-6 pb-20 pt-16 ${mode === "verify" ? "max-w-[440px] text-center" : "max-w-[420px]"}`}>
    {mode === "verify" && <span className="mx-auto mb-5 grid h-16 w-16 place-items-center rounded-2xl bg-accent-soft text-accent-ink" aria-hidden="true">
      <svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/></svg>
    </span>}
    <h1 className={`text-center font-extrabold tracking-tight text-ink ${mode === "verify" ? "text-2xl" : "text-[26px]"}`}>{title}</h1>
    <p className="mt-3 text-center text-sm leading-relaxed text-ink-2">{mode === "forgot" ? t.forgotBody : mode === "reset" ? t.resetBody : t.verifyBody}</p>
    {!interactive ? <NoScriptNotice locale={locale} /> : availability === "loading" ? <p role="status" className="mt-6 text-sm text-ink-2">{t.loading}</p>
      : availability !== "ready" ? <div className="mt-6"><p role="status" className="text-sm text-ink-2">{availability === "error" ? t.serverError : t.unavailable}</p>
        {availability === "error" && <Button className="mt-4" onClick={() => setCapabilityAttempt((value) => value + 1)}>{getDictionary(locale).appError.retry}</Button>}</div>
        : confirmed ? <p role="status" className="mt-6 text-sm text-ink-2">{mode === "reset" ? t.resetDone : t.verificationDone}</p>
          : invalid ? <div className="mt-6"><p role="alert" className="text-sm text-error">{t.invalidLink}</p>
            {mode === "verify" ? <Button className="mt-4 w-full" disabled={pending} onClick={requestAnother}>{t.requestAnother}</Button>
              : <Link prefetch={false} className="mt-4 inline-block text-sm font-semibold text-accent-ink underline" href={`/${locale}/forgot-password`}>{t.sendReset}</Link>}
          </div> : <>
            {outcome === "accepted" && <p role="status" className="mt-6 text-sm text-ink-2">{t.accepted}</p>}
            {error && <p role="alert" className="mt-4 text-sm text-error">{error}</p>}
            {mode === "verify" && fragment === "none" && !email && !error ? <p role="status" className="mt-6 text-sm text-ink-2">{t.loading}</p>
              : (mode !== "verify" || fragment === "ready" || email) && !(outcome === "accepted" && mode === "forgot") && <form method="post" onSubmit={submit} className="mt-6 flex flex-col gap-4">
                {mode === "forgot" && <label className="text-sm font-semibold text-ink-2">{t.email}<input className={fieldClass} name="email" type="email" autoComplete="email" required /></label>}
                {mode === "reset" && <>
                  <label className="text-sm font-semibold text-ink-2">{t.newPassword}<input className={fieldClass} name="newPassword" type="password" autoComplete="new-password" minLength={12} required /></label>
                  <label className="text-sm font-semibold text-ink-2">{t.confirmPassword}<input className={fieldClass} name="confirmPassword" type="password" autoComplete="new-password" minLength={12} required /></label>
                </>}
                {mode === "verify" && fragment === "none" && email && outcome !== "accepted" && <p className="break-all rounded-lg border border-line bg-surface px-3 py-3 font-mono text-sm text-ink">{email.address}</p>}
                <Button type="submit" disabled={pending} className="h-[46px] w-full rounded-[11px] text-[15px]">{mode === "forgot" ? t.sendReset : mode === "reset" ? t.resetSubmit : fragment === "ready" ? t.verifySubmit : t.sendVerification}</Button>
              </form>}
          </>}
    <div className="mt-5 flex flex-col items-center gap-3 text-sm">
      <Link prefetch={false} href={`/${locale}/login`} className="font-semibold text-accent-ink hover:underline">{t.backLogin}</Link>
      {mode === "verify" && <Link prefetch={false} href={`/${locale}/dashboard`} className="font-semibold text-accent-ink hover:underline">{t.continue}</Link>}
    </div>
  </main>;
}
