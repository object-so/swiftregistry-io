"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { getDictionary, type Locale } from "@/lib/i18n";
import { getPublicIncident, getPublicIncidents, type IncidentReadResult, type PublicIncident } from "@/lib/api/public-incidents";
import { Badge, type BadgeStatus } from "./Badge";
import NotFoundContent from "./NotFoundContent";
import type { IncidentDocumentFailure } from "@/lib/api/incident-document";

const severityStyle: Record<PublicIncident["severity"], BadgeStatus> = { degraded: "warning", "partial-outage": "warning", "major-outage": "error" };
const updateStyle = { identified: "text-ink-3", investigating: "text-warning", monitoring: "text-info", resolved: "text-success" };
const focus = "focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-accent";
type ReadState = { kind: "loading" } | IncidentReadResult<PublicIncident | PublicIncident[]>;

export function PublicIncidentHistory({ locale, initial }: { locale: Locale; initial?: IncidentReadResult<PublicIncident[]> }) {
  return <IncidentPanel key={`history:${locale}`} locale={locale} initial={initial} />;
}
export function PublicIncidentDetail({ locale, id, initialFailure, initialIncident }: { locale: Locale; id: string; initialIncident?: PublicIncident; initialFailure?: IncidentDocumentFailure }) {
  return <IncidentPanel key={`detail:${locale}:${id}`} locale={locale} id={id} initial={initialIncident ? { kind: "found", value: initialIncident } : initialFailure} />;
}
function IncidentPanel({ locale, id, initial }: { locale: Locale; id?: string; initial?: ReadState }) {
  const t = getDictionary(locale), copy = t.status.incident;
  const [state, setState] = useState<ReadState>(initial ?? { kind: "loading" });
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (initial && attempt === 0) { setState(initial); return; }
    const controller = new AbortController(); let active = true;
    setState({ kind: "loading" });
    const load = async () => {
      try {
        const result = id === undefined ? await getPublicIncidents(locale, controller.signal) : await getPublicIncident(id, locale, controller.signal);
        if (active && result.kind !== "aborted") setState(result);
      } catch { if (active) setState({ kind: "unavailable" }); }
    };
    void load();
    return () => { active = false; controller.abort(); };
  }, [locale, id, attempt, initial]);

  if (id !== undefined && state.kind === "notFound") return <NotFoundContent />;
  const value = state.kind === "found" ? state.value : undefined;
  const detail = value && !Array.isArray(value) ? value : undefined;
  let content;
  if (state.kind === "loading" || state.kind === "aborted") {
    content = <p role="status" aria-busy="true" className="mt-4 text-sm text-ink-2">{t.signingUI.loading}</p>;
  } else if (state.kind !== "found") {
    content = <div role="alert" className="mt-4 rounded-xl border border-line bg-surface p-5">
      <p className="text-sm text-ink-2">{state.kind === "rateLimited" ? copy.rateLimited : t.appError.body}</p>
      <button type="button" onClick={() => { setState({ kind: "loading" }); setAttempt(n => n + 1); }}
        className={`mt-4 rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink hover:border-line-strong ${focus}`}>{t.appError.retry}</button>
    </div>;
  } else if (Array.isArray(state.value)) {
    content = state.value.length === 0
      ? <p className="mt-3 rounded-lg border border-line bg-surface px-5 py-4 text-sm text-ink-2">{t.status.noIncidents}</p>
      : <ul className="mt-3 divide-y divide-line rounded-xl border border-line bg-surface">
        {state.value.map(incident => <li key={incident.id} className="flex flex-wrap items-start justify-between gap-3 p-5">
          <div className="min-w-0 flex-1"><Link href={`/${locale}/status/incidents/${encodeURIComponent(incident.id)}`}
            className={`break-words font-semibold text-ink hover:text-accent-ink ${focus}`}>{incident.title[locale]}</Link>
            <time dateTime={incident.startedAt} className="mt-2 block break-all font-mono text-xs text-ink-3">{incident.startedAt}</time></div>
          <Badge status={severityStyle[incident.severity]}>{copy.severities[incident.severity]}</Badge>
        </li>)}
      </ul>;
  } else {
    const incident = state.value;
    content = <>
      <dl className="mt-2.5 flex flex-wrap gap-x-6 gap-y-2 text-[13px] text-ink-3">
        <div><dt className="inline">{copy.started}: </dt><dd className="inline"><time dateTime={incident.startedAt} className="break-all font-mono text-ink-2">{incident.startedAt}</time></dd></div>
        {incident.resolvedAt && <div><dt className="inline">{copy.resolved}: </dt><dd className="inline"><time dateTime={incident.resolvedAt} className="break-all font-mono text-success">{incident.resolvedAt}</time></dd></div>}
      </dl>
      <ul className="mt-[18px] flex flex-wrap gap-2">
        {incident.affected.map(component => <li key={component} className="rounded-lg border border-line-strong px-[11px] py-1 text-xs font-semibold text-ink-2">{copy.components[component]}</li>)}
      </ul>
      <h2 className="mt-7 text-base font-bold text-ink">{copy.timeline}</h2>
      <ol className="mt-3.5">
        {[...incident.updates].reverse().map((update, index) => <li key={`${update.at}:${index}`} className="flex gap-3.5">
          <div aria-hidden="true" className={`flex w-[11px] shrink-0 flex-col items-center ${updateStyle[update.status]}`}><span className="mt-[5px] size-[11px] shrink-0 rounded-full bg-current" /><span className="w-[2px] flex-1 bg-line" /></div>
          <div className="min-w-0 flex-1 pb-5"><div className="flex flex-wrap items-center gap-x-2.5 gap-y-1">
            <span className={`text-[12.5px] font-bold ${updateStyle[update.status]}`}>{update.status === "resolved" ? copy.resolved : copy.updates[update.status]}</span>
            <time dateTime={update.at} className="break-all font-mono text-[11.5px] text-ink-3">{update.at}</time></div>
            <p className="mt-[5px] whitespace-pre-wrap break-words text-[13.5px] leading-[1.6] text-ink-2">{update.text[locale]}</p>
          </div>
        </li>)}
      </ol>
      {(incident.rootCause || incident.prevention) && <div className="mt-2 grid gap-3.5 min-[680px]:grid-cols-2">
        {incident.rootCause && <section className="rounded-xl border border-line bg-elevated p-[18px]"><h2 className="text-[13px] font-bold text-ink-3">{copy.rootCause}</h2><p className="mt-[7px] whitespace-pre-wrap break-words text-[13.5px] leading-[1.6] text-ink-2">{incident.rootCause[locale]}</p></section>}
        {incident.prevention && <section className="rounded-xl border border-line bg-elevated p-[18px]"><h2 className="text-[13px] font-bold text-ink-3">{copy.prevention}</h2><p className="mt-[7px] whitespace-pre-wrap break-words text-[13.5px] leading-[1.6] text-ink-2">{incident.prevention[locale]}</p></section>}
      </div>}
    </>;
  }
  return id === undefined ? content : <main className="mx-auto max-w-[820px] px-6 pb-20 pt-10">
    <Link href={`/${locale}/status`} className={`text-[13px] text-ink-3 hover:text-ink-2 ${focus}`}>← {t.status.title}</Link>
    <div className="mt-3.5 flex flex-wrap items-center gap-3">
      <h1 className="min-w-0 break-words text-[26px] font-extrabold tracking-[-0.03em] text-ink">{detail ? detail.title[locale] : t.status.pastIncidents}</h1>
      {detail && <span className={`rounded-[20px] px-3 py-1 text-[11.5px] font-bold ${detail.severity === "major-outage" ? "bg-error/15 text-error" : "bg-warning/15 text-warning"}`}>{copy.severities[detail.severity]}</span>}
    </div>
    {content}
  </main>;
}
