"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import type { components } from "@/lib/api/management";
import type { Dictionary } from "@/lib/i18n";
import { operatorRequest } from "@/lib/api/operator";
import { requestPasskeyCreation } from "@/lib/auth/passkeys";
import { Button } from "./Button";
import { Logo } from "./Logo";

type Enrollment = components["schemas"]["OperatorEnrollmentOptions"];

export function OperatorEnrollment({ locale, labels }: { locale: string; labels: Dictionary["operatorAuth"] }) {
  const token = useRef<string | null>(null);
  const active = useRef<AbortController | null>(null);
  const initializedLocale = useRef<string | null>(null);
  const [ready, setReady] = useState(false);
  const [pending, setPending] = useState(false);
  const [enrollment, setEnrollment] = useState<Enrollment | null>(null);
  const [name, setName] = useState("");
  const [complete, setComplete] = useState(false);
  const [notice, setNotice] = useState<"invalid" | "failed" | "canceled" | "unsupported" | null>(null);
  const copy = labels.enrollment;

  useEffect(() => {
    if (initializedLocale.current !== locale) {
      const fragment = new URLSearchParams(window.location.hash.slice(1));
      const values = fragment.getAll("token");
      token.current = values.length === 1 && /^[A-Za-z0-9_-]{32,256}$/.test(values[0]) ? values[0] : null;
      initializedLocale.current = locale;
    }
    // Keep the invitation out of history, referrers and subsequent navigation.
    if (window.location.hash) window.history.replaceState(window.history.state, "", window.location.pathname + window.location.search);
    const supported = window.isSecureContext && typeof PublicKeyCredential !== "undefined" && Boolean(navigator.credentials?.create);
    setReady(supported); setPending(false); setEnrollment(null); setComplete(false); setName("");
    setNotice(!token.current ? "invalid" : supported ? null : "unsupported");
    return () => { active.current?.abort(); active.current = null; };
  }, [locale]);

  function cancel() {
    active.current?.abort(); active.current = null;
    setPending(false); setEnrollment(null); setNotice("canceled");
  }

  async function proceed() {
    if (!ready || !token.current || active.current || complete) return;
    const controller = new AbortController(); active.current = controller;
    const { signal } = controller;
    setPending(true); setNotice(null);
    try {
      if (!enrollment) {
        const result = await operatorRequest<Enrollment>(locale, "/api/operator/auth/invitation/verify", "POST", { token: token.current }, { signal });
        signal.throwIfAborted();
        if (!result.accountID || !result.options.user.name || result.options.authenticatorSelection?.userVerification !== "required"
          || result.options.authenticatorSelection.residentKey !== "required") throw new Error("Invalid operator enrollment");
        setEnrollment(result);
      } else {
        const displayName = name.trim();
        if (!displayName) return;
        const credential = await requestPasskeyCreation(enrollment.options, signal);
        signal.throwIfAborted();
        await operatorRequest(locale, "/api/operator/auth/invitation/complete", "POST", {
          accountID: enrollment.accountID, name: displayName, credential,
        }, { signal });
        signal.throwIfAborted();
        token.current = null; setEnrollment(null); setName(""); setComplete(true);
      }
    } catch (error) {
      if (!signal.aborted) {
        setEnrollment(null);
        setNotice(error instanceof DOMException && error.name === "NotAllowedError" ? "canceled" : "failed");
      }
    } finally {
      if (active.current === controller) { active.current = null; if (!signal.aborted) setPending(false); }
    }
  }

  return <main className="px-4 pb-20 pt-12">
    <section aria-labelledby="operator-enrollment-title" aria-busy={pending}
      className="mx-auto flex w-full max-w-[480px] flex-col gap-5 rounded-[14px] border border-line bg-panel px-6 py-8">
      <Logo iconOnly size={52} />
      <div className="flex flex-col gap-3">
        <p className="text-[11px] font-bold uppercase tracking-[.08em] text-ink-3">{labels.eyebrow}</p>
        <h1 id="operator-enrollment-title" className="text-[22px] font-bold leading-[1.35] text-ink">{complete ? copy.completeTitle : copy.title}</h1>
        <p className="text-[13px] leading-[1.8] text-ink-2">{complete ? copy.completeBody : copy.body}</p>
      </div>
      {notice && <p role="alert" className="rounded-[10px] border border-line bg-panel-2 p-4 text-[13px] leading-[1.7] text-ink-2">
        {notice === "unsupported" ? labels.unsupported : notice === "canceled" ? labels.canceled : copy[notice]}
      </p>}
      {enrollment && <div className="flex flex-col gap-4">
        <p className="break-all text-[13px] text-ink-2">{enrollment.options.user.name}</p>
        <label className="flex flex-col gap-2 text-[13px] font-semibold text-ink" htmlFor="operator-name">{copy.name}
          <input id="operator-name" autoComplete="name" maxLength={100} value={name} disabled={pending} onChange={event => setName(event.target.value)}
            className="min-h-12 rounded-[10px] border border-line bg-bg px-4 text-ink focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent" />
        </label>
      </div>}
      {!complete && <Button className="min-h-12 w-full rounded-[10px] text-[15px] font-bold"
        disabled={!ready || notice === "invalid" || pending || Boolean(enrollment && !name.trim())} onClick={proceed}>
        {pending ? copy.pending : enrollment ? copy.register : copy.verify}
      </Button>}
      {pending && <Button variant="secondary" className="min-h-12 w-full rounded-[10px]" onClick={cancel}>{labels.cancel}</Button>}
      <Link href={`/${locale}/operator-login`} className="inline-flex min-h-11 items-center justify-center text-[13px] font-semibold text-accent-ink hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent">{labels.back}</Link>
    </section>
  </main>;
}
