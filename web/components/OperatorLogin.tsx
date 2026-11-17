"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import type { components } from "@/lib/api/management";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorMe } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { Button } from "./Button";
import { Logo } from "./Logo";

export interface OperatorLoginLabels {
  eyebrow: string; title: string; body: string; submit: string; pending: string; cancel: string;
  recovery: string; invitation: string; unsupported: string; canceled: string; denied: string; failed: string;
}

export function OperatorLogin({ locale, labels }: { locale: string; labels: OperatorLoginLabels }) {
  const router = useRouter();
  const active = useRef<AbortController | null>(null);
  const [ready, setReady] = useState(false);
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState<"unsupported" | "canceled" | "denied" | "failed" | null>(null);

  useEffect(() => {
    const supported = window.isSecureContext && typeof PublicKeyCredential !== "undefined" && Boolean(navigator.credentials?.get);
    setReady(supported); setPending(false); setNotice(supported ? null : "unsupported");
    return () => { active.current?.abort(); active.current = null; };
  }, [locale]);

  function cancel() {
    active.current?.abort(); active.current = null;
    setPending(false); setNotice("canceled");
  }

  async function signIn() {
    if (!ready || active.current) return;
    const controller = new AbortController(); active.current = controller;
    const { signal } = controller;
    setPending(true); setNotice(null);
    try {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/passkey/options", "POST", {}, { signal });
      signal.throwIfAborted();
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, signal);
      signal.throwIfAborted();
      const result = await operatorRequest<OperatorMe>(locale, "/api/operator/auth/passkey", "POST", { credential }, { signal });
      signal.throwIfAborted();
      if (!result.account?.id || !Array.isArray(result.account.roles) || result.account.roles.length === 0) throw new Error("Invalid operator identity");
      router.replace(`/${locale}/operator`); router.refresh();
    } catch (error) {
      if (!signal.aborted) setNotice(error instanceof ApiError && [401, 403].includes(error.status) ? "denied"
        : error instanceof DOMException && error.name === "NotAllowedError" ? "canceled" : "failed");
    } finally {
      if (active.current === controller) { active.current = null; if (!signal.aborted) setPending(false); }
    }
  }

  return <main className="px-4 pb-20 pt-12">
    <section aria-labelledby="operator-login-title" aria-busy={pending}
      className="mx-auto flex w-full max-w-[480px] flex-col gap-5 rounded-[14px] border border-line bg-panel px-6 py-8">
      <Logo iconOnly size={52} />
      <div className="flex flex-col gap-3">
        <p className="text-[11px] font-bold uppercase tracking-[.08em] text-ink-3">{labels.eyebrow}</p>
        <h1 id="operator-login-title" className="text-[22px] font-bold leading-[1.35] text-ink">{labels.title}</h1>
        <p className="text-[13px] leading-[1.8] text-ink-2">{labels.body}</p>
      </div>
      {notice && <p role="alert" className="rounded-[10px] border border-line bg-panel-2 p-4 text-[13px] leading-[1.7] text-ink-2">{labels[notice]}</p>}
      <div className="flex flex-col gap-3">
        <Button className="min-h-12 w-full rounded-[10px] px-[18px] text-[15px] font-bold"
          disabled={!ready || pending} onClick={signIn}>{pending ? labels.pending : labels.submit}</Button>
        {pending && <Button variant="secondary" className="min-h-12 w-full rounded-[10px]" onClick={cancel}>{labels.cancel}</Button>}
        <Link href={`/${locale}/operator-recovery`} className="inline-flex min-h-11 items-center justify-center text-center text-[13px] font-semibold text-accent-ink hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent">{labels.recovery}</Link>
      </div>
      <p className="border-t border-line pt-4 text-[12px] leading-[1.7] text-ink-3">{labels.invitation}</p>
    </section>
  </main>;
}
