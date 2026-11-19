"use client";

import { useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import type { Dictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorMe } from "@/lib/api/operator";
import { Button } from "./Button";
import { OperatorInvitations } from "./OperatorInvitations";

export function OperatorIdentity({ locale, labels }: { locale: string; labels: Dictionary["operatorAuth"] }) {
  const router = useRouter();
  const [me, setMe] = useState<OperatorMe | null>(null);
  const [failed, setFailed] = useState(false);
  const [pending, setPending] = useState(false);
  const [actionPending, setActionPending] = useState(false);
  const read = useRef<AbortController | null>(null);
  const write = useRef<AbortController | null>(null);
  const refresh = useRef<() => void>(() => {});

  useEffect(() => {
    setMe(null); setFailed(false); setPending(false);
    async function load() {
      if (write.current) return;
      read.current?.abort(); const controller = new AbortController(); read.current = controller;
      try {
        const value = await operatorRequest<OperatorMe>(locale, "/api/operator/auth/me", "GET", undefined, { signal: controller.signal });
        controller.signal.throwIfAborted();
        if (!value.account?.id || !Array.isArray(value.account.roles) || !value.account.roles.length
          || value.account.roles.some(role => !Object.hasOwn(labels.roles, role))) throw new Error("Invalid operator identity");
        setMe(value); setFailed(false);
      } catch (error) {
        if (controller.signal.aborted) return;
        setMe(null);
        if (error instanceof ApiError && error.status === 401) router.replace(`/${locale}/operator-login`);
        else setFailed(true);
      } finally { if (read.current === controller) read.current = null; }
    }
    refresh.current = () => { void load(); };
    refresh.current();
    const visible = () => { if (document.visibilityState === "visible") refresh.current(); };
    window.addEventListener("focus", refresh.current); document.addEventListener("visibilitychange", visible);
    const timer = window.setInterval(visible, 30_000);
    const focus = refresh.current;
    return () => {
      window.removeEventListener("focus", focus); document.removeEventListener("visibilitychange", visible); window.clearInterval(timer);
      read.current?.abort(); read.current = null; write.current?.abort(); write.current = null; refresh.current = () => {};
    };
  }, [locale, labels.roles, router]);

  async function logout() {
    if (!me || write.current || actionPending) return;
    const expectedOperatorID = me.account.id;
    read.current?.abort(); read.current = null;
    const controller = new AbortController(); write.current = controller; setPending(true);
    try {
      await operatorRequest(locale, "/api/operator/auth/logout", "POST", undefined, { signal: controller.signal, expectedOperatorID });
      controller.signal.throwIfAborted(); setMe(null); router.replace(`/${locale}/operator-login`); router.refresh();
    } catch (error) {
      if (!controller.signal.aborted) {
        setMe(null);
        if (error instanceof ApiError && [401, 403].includes(error.status)) router.replace(`/${locale}/operator-login`);
        else setFailed(true);
      }
    } finally { if (write.current === controller) { write.current = null; if (!controller.signal.aborted) setPending(false); } }
  }

  return <main className="px-4 py-12"><section aria-labelledby="operator-identity-title" className="mx-auto flex max-w-[760px] flex-col gap-5 rounded-[14px] border border-line bg-panel p-6">
    <div className="flex flex-col gap-2"><h1 id="operator-identity-title" className="text-[22px] font-bold text-ink">{labels.identityTitle}</h1><p className="text-[13px] leading-relaxed text-ink-2">{labels.identityBody}</p></div>
    {failed ? <div role="alert" className="flex flex-col gap-3"><p className="text-sm text-ink-2">{labels.identityFailed}</p><Button variant="secondary" onClick={() => refresh.current()}>{labels.refresh}</Button></div>
      : !me ? <p role="status" className="text-sm text-ink-2">{labels.loading}</p>
        : <div key={me.account.id} className="flex flex-col gap-4">
          <div className="min-w-0"><p className="break-words font-semibold text-ink">{me.account.name}</p><p className="break-all text-sm text-ink-2">{me.account.email}</p></div>
          <ul className="flex flex-wrap gap-2 text-[13px] text-ink-2">{me.account.roles.map(role => <li key={role} className="rounded-md border border-line px-2 py-1">{labels.roles[role]}</li>)}</ul>
          <Button variant="secondary" className="min-h-12 self-start" disabled={pending || actionPending} onClick={logout}>{pending ? labels.logoutPending : labels.logout}</Button>
          {!pending && me.allowedActions?.includes("invite") && <OperatorInvitations locale={locale} operatorID={me.account.id} allowedActions={me.allowedActions} roleTargets={me.roleTargets} labels={labels}
            onBusyChange={setActionPending} onInvalidIdentity={() => { setMe(null); router.replace(`/${locale}/operator-login`); }} />}
        </div>}
  </section></main>;
}
