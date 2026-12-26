"use client";
import { Select } from "./Select";
import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import type { OrgMembership } from "@/lib/api/orgs";
import { observationEvents, observationRequest, type AnalyticsData, type SecurityData, type Webhook, type WebhookDelivery, type NotificationSetting, type ObservationEvent } from "@/lib/api/observation";
import { Card } from "./Card";
import { Button } from "./Button";
import { MetricCard } from "./MetricCard";
import { useOrganizationDraft } from "./OrganizationDraft";

type Labels = Dictionary["dash"]["observation"];
export type ObservationScreen = "analytics" | "security" | "webhooks" | "notifications";
const field = "w-full rounded-lg border border-line bg-surface px-3 py-2 text-ink";
type Initial = AnalyticsData | SecurityData | Webhook[] | NotificationSetting[] | null;
export function ObservationDashboard({ screen, locale, orgs, initialOrg, initial, t }: {
  screen: ObservationScreen; locale: string; orgs: OrgMembership[]; initialOrg?: string; initial?: Initial; t: Labels;
}) {
  const [orgID, setOrgID] = useState(orgs.find(org => org.id === initialOrg)?.id ?? orgs[0]?.id ?? "");
  const org = orgs.find(org => org.id === orgID);
  return <div className="mt-3 space-y-6">
    <p className="text-sm text-ink-3">{t.descriptions[screen]}</p>
    <label className="block text-sm text-ink-2">{t.organization}<Select locale={locale} label={t.organization} className={`${field} mt-2 max-w-sm block`} value={orgID} onValueChange={setOrgID} options={orgs.map(org => ({ value: org.id, label: org.name }))} /></label>
    {!org ? <p>{t.empty}</p> : (screen === "security" || screen === "webhooks") && org.role !== "owner" ? <Card>{t.ownerOnly}</Card> :
      <Workspace key={`${orgID}/${screen}`} screen={screen} initial={initialOrg === orgID ? initial : undefined} orgID={orgID} locale={locale} t={t} />}
  </div>;
}
function Workspace({ screen, orgID, locale, t, initial }: { initial?: Initial; screen: ObservationScreen; orgID: string; locale: string; t: Labels }) {
  const [data, setData] = useState<Initial>(initial ?? null);
  const [error, setError] = useState(initial === null ? t.error : "");
  const path = `/api/orgs/${encodeURIComponent(orgID)}/${screen}`;
  useEffect(() => {
    if (initial !== undefined) { setData(initial); setError(initial === null ? t.error : ""); return; }
    let active = true;
    observationRequest<NonNullable<typeof data>>(locale, screen === "analytics" ? `${path}?days=30` : path)
      .then(value => { if (active) setData(value); }).catch(() => { if (active) setError(t.error); });
    return () => { active = false; };
  }, [locale, path, screen, t.error, initial]);
  if (error) return <p role="alert" className="text-error">{error}</p>;
  if (!data) return <p role="status">{t.loading}</p>;
  switch (screen) {
    case "analytics": return <Analytics data={data as AnalyticsData} t={t} locale={locale} />;
    case "security": return <Security data={data as SecurityData} t={t} locale={locale} orgID={orgID} />;
    case "webhooks": return <Webhooks initial={data as Webhook[]} t={t} locale={locale} path={path} />;
    case "notifications": return <Notifications initial={data as NotificationSetting[]} t={t} locale={locale} path={path} />;
  }
}
function Analytics({ data, t, locale }: { data: AnalyticsData; t: Labels; locale: string }) {
  const number = new Intl.NumberFormat(locale);
  const total = data.days.reduce((sum, day) => sum + day.downloads, 0);
  const bytes = data.days.reduce((sum, day) => sum + day.bytes, 0);
  const max = Math.max(1, ...data.days.map(day => day.downloads));
  return <div className="space-y-5">
    <div className="grid gap-4 sm:grid-cols-2"><MetricCard label={t.downloads} value={number.format(total)} /><MetricCard label={t.bytes} value={number.format(bytes)} unit="B" /></div>
    <Card><h2 className="font-bold">{t.daily}</h2><p className="mt-2 text-xs text-ink-3">{t.utc}</p>
      <svg className="mt-5 h-52 w-full text-accent" viewBox={`0 0 ${Math.max(1, data.days.length) * 24} 180`} role="img" aria-label={t.daily} preserveAspectRatio="none">
        {data.days.map((day, index) => <rect key={day.date} x={index * 24 + 2} y={170 - day.downloads / max * 160} width="19" height={day.downloads / max * 160} rx="2" fill="currentColor"><title>{`${day.date}: ${day.downloads} · ${day.bytes} B`}</title></rect>)}
      </svg><div className="flex justify-between text-xs text-ink-3"><span>{data.days[0]?.date}</span><span>{data.days.at(-1)?.date}</span></div>
      <details className="mt-4 text-sm"><summary>{t.dailyData}</summary><ul>{data.days.map(day => <li key={day.date}>{day.date}: {number.format(day.downloads)} · {number.format(day.bytes)} B</li>)}</ul></details>
    </Card>
    <Card><h2 className="mb-4 font-bold">{t.top}</h2>{!data.top.length ? <p>{t.empty}</p> : <ul className="divide-y divide-line">{data.top.map(row => <li key={`${row.scope}/${row.name}/${row.version}`} className="flex flex-wrap items-center justify-between gap-3 py-3 text-sm"><span className="break-all font-mono">{row.scope}.{row.name} <span className="text-ink-3">{row.version}</span></span><span>{number.format(row.downloads)} · {number.format(row.bytes)} B</span></li>)}</ul>}</Card>
  </div>;
}
function Security({ data, t, locale, orgID }: { data: SecurityData; t: Labels; locale: string; orgID: string }) {
  return <div className="space-y-5">
    <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4"><MetricCard label={t.sessions} value={String(data.activeSessions)} /><MetricCard label={t.tokens} value={String(data.tokens.length)} /><MetricCard label={t.unsigned} value={`${Math.round(data.unsignedReleaseRatio * 100)}%`} /><MetricCard label={t.vulnerabilities} value={String(data.vulnerabilities.length)} /></div>
    <Card><h2 className="font-bold">{t.vulnerabilities}</h2>{data.vulnerabilities.length ? <ul className="mt-4 divide-y divide-line">{data.vulnerabilities.map(row => <li key={`${row.releaseID}/${row.osvID}`} className="space-y-1 py-3 text-sm"><p className="break-all font-mono">{row.package}@{row.version} · {row.osvID}</p><p>{row.summary}</p><p className="break-all text-ink-3">{row.severity}</p></li>)}</ul> : <p className="mt-3 text-sm text-ink-3">{t.noFindings}</p>}
      <ul className="mt-4 space-y-2 text-xs text-ink-3">{data.scans.map(scan => <li className="break-all" key={scan.releaseID}>{scan.releaseID}: {t.scanStatuses[scan.status as keyof Labels["scanStatuses"]] ?? scan.status}</li>)}</ul>
    </Card>
    <div className="grid gap-5 lg:grid-cols-2"><Card><h2 className="font-bold">{t.tokens}</h2><ul className="my-3 divide-y divide-line">{data.tokens.map(token => <li key={token.id} className="py-3 text-sm"><p className="break-all font-semibold">{token.name}</p><p className="break-all text-xs text-ink-3">{token.scopes.join(", ")}</p>{token.expiresAt && <p className="mt-1 text-xs text-ink-3">{token.expiresAt}</p>}</li>)}</ul><Link className="text-sm text-accent-ink hover:underline" href={`/${locale}/tokens?org=${encodeURIComponent(orgID)}`}>{t.manageTokens}</Link></Card>
      <Card><h2 className="mb-3 font-bold">{t.sessions}</h2><p className="text-sm">{t.sessionHelp}</p><Link className="mt-4 inline-block text-sm text-accent-ink hover:underline" href={`/${locale}/account`}>{t.manageSessions}</Link></Card></div>
    <Card><h2 className="mb-4 font-bold">{t.audit}</h2><ul className="divide-y divide-line">{data.audit.map(event => <li key={event.id} className="space-y-1 py-3 text-sm"><p className="break-all font-semibold">{event.action}</p><p className="break-all text-ink-3">{event.subject}</p><time className="text-xs text-ink-3">{event.createdAt}</time></li>)}</ul>{!data.audit.length && <p>{t.empty}</p>}</Card>
  </div>;
}
function Notifications({ initial, path, locale, t }: { initial: NotificationSetting[]; path: string; locale: string; t: Labels }) {
  const [settings, setSettings] = useState(initial), [pending, setPending] = useState(false), [status, setStatus] = useState(""), [error, setError] = useState("");
  const [savedSettings, setSavedSettings] = useState(initial);
  const availableEvents = initial.map(row => row.event);
  useOrganizationDraft(pending || availableEvents.some(event => (settings.find(row => row.event === event)?.email ?? false) !== (savedSettings.find(row => row.event === event)?.email ?? false)));
  async function save() {
    setPending(true); setStatus(""); setError("");
    try { const saved = await observationRequest<NotificationSetting[]>(locale, path, "PUT", { preferences: settings }); setSettings(saved); setSavedSettings(saved); setStatus(t.saved); }
    catch { setError(t.error); } finally { setPending(false); }
  }
  return <Card><h2 className="font-bold">{t.email}</h2><p className="mt-2 text-sm text-ink-3">{t.emailHelp}</p><div className="my-5 divide-y divide-line">{availableEvents.map(event => <label key={event} className="flex items-center justify-between gap-4 py-4 text-sm"><span>{t.events[event]}</span><input type="checkbox" className="size-5 shrink-0 accent-accent" disabled={pending} checked={settings.find(row => row.event === event)?.email ?? false} onChange={e => { setStatus(""); setSettings(rows => [...rows.filter(row => row.event !== event), { event, email: e.target.checked }]); }} /></label>)}</div>
    {error && <p role="alert" className="mb-3 text-error">{error}</p>}{status && <p role="status" className="mb-3 text-success">{status}</p>}<Button disabled={pending} onClick={save}>{t.save}</Button></Card>;
}
function WebhookDialog({ initial, onClose, onSave, pending, error, t }: { initial?: Webhook; onClose: () => void; onSave: (body: { url: string; events: ObservationEvent[]; enabled: boolean }) => void; pending: boolean; error: string; t: Labels }) {
  const ref = useRef<HTMLDialogElement>(null);
  const [url, setURL] = useState(initial?.url ?? ""), [events, setEvents] = useState<ObservationEvent[]>(initial?.events ?? [...observationEvents]);
  const initialEvents = initial?.events ?? observationEvents;
  useOrganizationDraft(pending || url !== (initial?.url ?? "") || events.length !== initialEvents.length || initialEvents.some(event => !events.includes(event)));
  useEffect(() => { ref.current?.showModal(); }, []);
  return <dialog ref={ref} aria-label={initial ? t.edit : t.create} onCancel={event => { event.preventDefault(); if (!pending) onClose(); }} className="m-auto w-[calc(100%-2rem)] max-w-lg rounded-xl border border-line bg-surface p-6 text-ink backdrop:bg-black/60">
    <h2 className="mb-5 text-lg font-bold">{initial ? t.edit : t.create}</h2><form className="space-y-4" onSubmit={event => { event.preventDefault(); onSave({ url, events, enabled: initial?.enabled ?? true }); }}>
      <label className="block text-sm">{t.url}<input autoFocus required type="url" pattern="https://.*" className={`${field} mt-2`} value={url} onChange={event => setURL(event.target.value)} disabled={pending} /></label>
      <fieldset className="space-y-3"><legend className="mb-3 text-sm font-semibold">{t.eventLabel}</legend>{observationEvents.map(event => <label key={event} className="flex items-center gap-3 text-sm"><input type="checkbox" disabled={pending} checked={events.includes(event)} onChange={e => setEvents(rows => e.target.checked ? [...rows, event] : rows.filter(row => row !== event))} />{t.events[event]}</label>)}</fieldset>
      {error && <p role="alert" className="text-sm text-error">{error}</p>}<div className="flex flex-wrap gap-3"><Button disabled={pending || !events.length} type="submit">{t.save}</Button><Button disabled={pending} variant="secondary" onClick={onClose}>{t.cancel}</Button></div>
    </form></dialog>;
}
function Webhooks({ initial, path, locale, t }: { initial: Webhook[]; path: string; locale: string; t: Labels }) {
  const [hooks, setHooks] = useState(initial), [dialog, setDialog] = useState<Webhook | "new" | null>(null);
  const [secret, setSecret] = useState(""), [pending, setPending] = useState(false), [error, setError] = useState(""), [status, setStatus] = useState("");
  const [deliveries, setDeliveries] = useState<{ hookID: string; url: string; rows: WebhookDelivery[] } | null>(null);
  const deliveryRequest = useRef(0);
  const [loadingDeliveries, setLoadingDeliveries] = useState(false);
  useOrganizationDraft(pending || secret !== "");
  async function save(body: { url: string; events: ObservationEvent[]; enabled: boolean }) {
    setPending(true); setError(""); setStatus("");
    try {
      const editing = dialog !== "new" && dialog !== null ? dialog : null;
      const row = await observationRequest<Webhook>(locale, editing ? `${path}/${encodeURIComponent(editing.id)}` : path, editing ? "PATCH" : "POST", body);
      // Secret stays only in this component's memory and is stripped from the list state.
      setSecret(row.secret ?? ""); const { secret: _secret, ...safe } = row; void _secret;
      setHooks(rows => editing ? rows.map(hook => hook.id === safe.id ? safe : hook) : [...rows, safe]);
      setDialog(null); setStatus(t.saved);
    } catch { setError(t.error); } finally { setPending(false); }
  }
  async function action(hook: Webhook, operation: "test" | "delete" | "toggle" | "deliveries") {
    setError(""); setStatus("");
    const target = `${path}/${encodeURIComponent(hook.id)}`;
    if (operation === "deliveries") {
      const request = ++deliveryRequest.current;
      setDeliveries(null);
      setLoadingDeliveries(true);
      setPending(true);
      try {
        const rows = await observationRequest<WebhookDelivery[]>(locale, `${target}/deliveries`);
        if (request === deliveryRequest.current) setDeliveries({ hookID: hook.id, url: hook.url, rows });
      } catch {
        if (request === deliveryRequest.current) setError(t.error);
      } finally {
        if (request === deliveryRequest.current) { setLoadingDeliveries(false); setPending(false); }
      }
      return;
    }
    setPending(true);
    try {
      if (operation === "test") { await observationRequest(locale, `${target}/test`, "POST"); setStatus(t.queued); }
      if (operation === "delete") {
        await observationRequest(locale, target, "DELETE");
        setHooks(rows => rows.filter(row => row.id !== hook.id));
        setDeliveries(current => current?.hookID === hook.id ? null : current);
      }
      if (operation === "toggle") {
        const updated = await observationRequest<Webhook>(locale, target, "PATCH", { url: hook.url, events: hook.events, enabled: !hook.enabled });
        setHooks(rows => rows.map(row => row.id === hook.id ? updated : row));
      }
    } catch { setError(t.error); } finally { setPending(false); }
  }
  return <div className="space-y-5">
    <div className="flex justify-end"><Button disabled={pending} onClick={() => { setError(""); setSecret(""); setDialog("new"); }}>{t.create}</Button></div>
    {secret && <Card role="status"><h2 className="font-bold">{t.secretOnce}</h2><p className="my-3 text-sm text-ink-3">{t.secretHelp}</p><code data-testid="webhook-secret" className="block break-all rounded-lg bg-elevated p-3 font-mono text-sm">{secret}</code><Button className="mt-4" variant="secondary" onClick={() => setSecret("")}>{t.dismiss}</Button></Card>}
    {error && !dialog && <p role="alert" className="text-error">{error}</p>}{status && <p role="status" className="text-sm text-success">{status}</p>}
    <Card>{hooks.length ? <ul className="divide-y divide-line">{hooks.map(hook => <li key={hook.id} className="space-y-3 py-4"><div className="flex flex-wrap items-center justify-between gap-2"><p className="min-w-0 break-all font-mono text-sm">{hook.url}</p><span className={hook.enabled ? "text-success text-xs" : "text-ink-3 text-xs"}>{hook.enabled ? t.enabled : t.disabled} · {t.failures}: {hook.failureCount}</span></div><p className="break-all text-xs text-ink-3">{hook.events.join(" · ")}</p><div className="flex flex-wrap gap-2"><Button variant="secondary" disabled={pending} onClick={() => { setError(""); setDialog(hook); }}>{t.edit}</Button><Button variant="secondary" disabled={pending || !hook.enabled} onClick={() => action(hook, "test")}>{t.test}</Button><Button variant="secondary" disabled={pending} onClick={() => action(hook, "toggle")}>{hook.enabled ? t.disable : t.enable}</Button><Button variant="secondary" disabled={pending && !loadingDeliveries} onClick={() => action(hook, "deliveries")}>{t.deliveries}</Button><Button variant="secondary" disabled={pending} onClick={() => action(hook, "delete")}>{t.remove}</Button></div></li>)}</ul> : <p>{t.empty}</p>}</Card>
    <Card><h2 className="font-bold">{t.eventLabel}</h2><ul className="mt-3 flex flex-wrap gap-2">{observationEvents.map(event => <li className="rounded-full border border-line px-3 py-1 font-mono text-xs" key={event}>{event}</li>)}</ul></Card>
    {deliveries && <Card><h2 className="font-bold">{t.deliveries} <span className="break-all font-mono text-sm font-normal">{deliveries.url}</span></h2>{deliveries.rows.length ? <ul>{deliveries.rows.map(row => <li key={row.id} className="break-all py-3 text-sm">{row.event} · {t.deliveryStatuses[row.status as keyof Labels["deliveryStatuses"]] ?? row.status} · {row.attempts}/6 · HTTP {row.responseCode ?? "—"}</li>)}</ul> : <p className="mt-3 text-sm">{t.empty}</p>}</Card>}
    {dialog && <WebhookDialog initial={dialog === "new" ? undefined : dialog} onClose={() => setDialog(null)} onSave={save} pending={pending} error={error} t={t} />}
  </div>;
}
