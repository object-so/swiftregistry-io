"use client";

import { useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import type { Dictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorMe } from "@/lib/api/operator";
import { Button } from "./Button";
import { OperatorInvitations } from "./OperatorInvitations";
import { Select } from "./Select";
import { OperatorAudit } from "./OperatorAudit";
import { OperatorPayment } from "./OperatorPayment";
import { OperatorReleaseQuarantine } from "./OperatorReleaseQuarantine";

export function OperatorIdentity({ locale, labels, overview }: { overview?: OperatorMe["account"] | null; locale: string; labels: Dictionary["operatorAuth"] }) {
  const router = useRouter();
  const [interactive, setInteractive] = useState(false);
  const [section, setSection] = useState("operator-overview");
  const [me, setMe] = useState<OperatorMe | null>(null);
  const [failed, setFailed] = useState(false);
  const [pending, setPending] = useState(false);
  const [actionPending, setActionPending] = useState(false);
  const read = useRef<AbortController | null>(null);
  const write = useRef<AbortController | null>(null);
  const refresh = useRef<() => void>(() => {});

  useEffect(() => {
    setInteractive(true);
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

  useEffect(() => {
    const syncSection = () => setSection(window.location.hash.slice(1));
    syncSection();
    window.addEventListener("hashchange", syncSection);
    return () => window.removeEventListener("hashchange", syncSection);
  }, []);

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

  const canReadAudit = me?.account.roles.some(role => role === "superadmin" || role === "auditor");
  const canCancelPayment = me?.allowedActions?.includes("cancelPayment");
  const canQuarantine = me?.allowedActions?.includes("quarantineRelease") && me.allowedActions.includes("restoreRelease");
  const canManageOperators = me?.allowedActions?.includes("invite");
  const sections = [
    { value: "operator-overview", label: labels.overview, allowed: true },
    { value: "operator-audit", label: labels.audit.title, allowed: canReadAudit },
    { value: "operator-payment", label: labels.payment.title, allowed: canCancelPayment },
    { value: "operator-quarantine", label: labels.releaseQuarantine.title, allowed: canQuarantine },
    { value: "operator-policy", label: labels.policy, allowed: canManageOperators },
  ];
  const requestedSection = sections.find(option => option.value === section);
  const availableSections = sections.filter(option => option.allowed);

  return <main className="mx-auto grid w-full max-w-7xl gap-6 px-4 py-6 md:grid-cols-[12rem_minmax(0,1fr)] md:px-6">
    <nav aria-label={labels.eyebrow} className="min-w-0">
      <div className="md:hidden">
        <Select label={labels.eyebrow} locale={locale} className="w-full"
          value={requestedSection?.allowed ? requestedSection.value : "operator-overview"}
          options={availableSections}
          onValueChange={value => { window.location.hash = value; }} />
      </div>
      <div className="hidden flex-col gap-2 md:flex">
        {availableSections.map(({ value, label }) =>
          <a key={value} href={"#" + value} className="rounded-lg border border-line px-3 py-2 text-sm font-semibold text-ink hover:bg-panel">{label}</a>
        )}
      </div>
    </nav>
    <div className="min-w-0 space-y-6">
      {me && !pending && requestedSection && !requestedSection.allowed &&
        <p role="alert" className="rounded-[14px] border border-line bg-panel p-4 text-sm text-ink">{labels.sectionDenied}</p>}
      <section id="operator-overview" aria-labelledby="operator-identity-title" className="flex flex-col gap-5 rounded-[14px] border border-line bg-panel p-4 sm:p-6">
        <div className="flex flex-col gap-2">
          <h1 id="operator-identity-title" className="text-[22px] font-bold text-ink">{labels.identityTitle}</h1>
          <p className="text-[13px] leading-relaxed text-ink-2">{labels.identityBody}</p>
        </div>
        {!interactive && overview !== undefined ? (overview
          ? <div className="space-y-3"><p className="break-words font-semibold">{overview.name}</p>
              <p className="break-all">{overview.email}</p>
              <ul>{overview.roles.map(role => <li key={role}>{labels.roles[role]}</li>)}</ul></div>
          : <a className="underline" href={`/${locale}/operator-login`}>{labels.back}</a>)
          : failed ? <div role="alert" className="flex flex-col gap-3"><p className="text-sm text-ink-2">{labels.identityFailed}</p><Button variant="secondary" onClick={() => refresh.current()}>{labels.refresh}</Button></div>
          : !me ? <p role="status" className="text-sm text-ink-2">{labels.loading}</p>
            : <div key={me.account.id} className="flex flex-col gap-4">
              <div className="min-w-0"><p className="break-words font-semibold text-ink">{me.account.name}</p><p className="break-all text-sm text-ink-2">{me.account.email}</p></div>
              <ul className="flex flex-wrap gap-2 text-[13px] text-ink-2">{me.account.roles.map(role => <li key={role} className="rounded-md border border-line px-2 py-1">{labels.roles[role]}</li>)}</ul>
              <Button variant="secondary" className="min-h-12 self-start" disabled={pending || actionPending} onClick={logout}>{pending ? labels.logoutPending : labels.logout}</Button>
            </div>}
      </section>
      {me && canReadAudit && section === "operator-audit" && !pending &&
        <OperatorAudit key={me.account.id + "/" + Boolean(me.allowedActions?.includes("exportAudit"))} locale={locale} operatorID={me.account.id} labels={labels.audit}
          canExport={Boolean(me.allowedActions?.includes("exportAudit"))} />}
      {me && canCancelPayment && section === "operator-payment" && !pending &&
        <OperatorPayment key={me.account.id} locale={locale} operatorID={me.account.id}
          canClose={me.allowedActions?.includes("closePaymentCancellation")} copy={labels.payment} disabled={actionPending} onBusyChange={setActionPending} />}
      {me && canQuarantine && section === "operator-quarantine" && !pending &&
        <OperatorReleaseQuarantine key={me.account.id} locale={locale} operatorID={me.account.id}
          copy={labels.releaseQuarantine} disabled={actionPending} onBusyChange={setActionPending} />}
      {me && canManageOperators && !pending && <section id="operator-policy" aria-labelledby="operator-policy-title" className="rounded-[14px] border border-line bg-panel p-4 sm:p-6">
        <h2 id="operator-policy-title" className="mb-5 text-lg font-bold text-ink">{labels.policy}</h2>
        <OperatorInvitations key={me.account.id} locale={locale} operatorID={me.account.id} allowedActions={me.allowedActions} roleTargets={me.roleTargets} labels={labels}
          onBusyChange={setActionPending} onInvalidIdentity={() => { setMe(null); router.replace(`/${locale}/operator-login`); }} />
      </section>}
    </div>
  </main>;
}
