"use client";
import type { IntegrationPreview } from "@/lib/api/initial-dashboard";
import { Select } from "./Select";

import { useEffect, useRef, useState } from "react";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import type { OrgMembership } from "@/lib/api/orgs";
import { createManagementClient } from "@/lib/api/client";
import { Card } from "./Card";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";
import { Badge, type BadgeStatus } from "./Badge";
import { CodeBlock } from "./CodeBlock";

type Integration = components["schemas"]["JFrogIntegration"];
type Input = components["schemas"]["JFrogCreateRequest"];
type ProbeStatus = components["schemas"]["JFrogConnectionResult"]["status"];
type Labels = Dictionary["jfrogIntegration"];
type CopyLabels = Dictionary["codeBlock"];
const inputClass = "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink focus-visible:outline-2 focus-visible:outline-accent";
const statusBadge: Record<ProbeStatus, BadgeStatus> = { ok: "success", unauthorized: "error", forbidden: "warning", unreachable: "warning", blocked: "error", unexpected: "warning" };
type Probe = { status: ProbeStatus; unverified: boolean };

// 오류 본문/예외를 상태에 넣지 않는다 — 일회성 토큰을 반사하는 응답도 화면에 남기지 않는다.
function errorMessage(status: number, labels: Labels, locale: string): string {
  if (status === 401) window.location.assign(`/${locale}/login`);
  if (status === 409) return labels.errors.conflict;
  if (status === 422) return labels.errors.invalid;
  if (status === 404) return labels.errors.notFound;
  return labels.errors.server;
}

export function JFrogManager({ locale, labels, copyLabels, orgs, initial }: {
  initial?: IntegrationPreview[] | null;
  locale: string; labels: Labels; copyLabels: CopyLabels; orgs: OrgMembership[];
}) {
  const [orgID, setOrgID] = useState(orgs[0]?.id ?? "");
  const org = orgs.find((o) => o.id === orgID);
  if (!org) return <p className="mt-8 text-sm text-ink-2">{labels.noOrg}</p>;
  return <div className="mt-8 space-y-6">
    <label className="block max-w-md text-sm text-ink-2" htmlFor="jfrog-org">{labels.organization}</label>
    <Select locale={locale} label={labels.organization} id="jfrog-org" className={`${inputClass} max-w-md`} value={orgID} onValueChange={setOrgID} options={orgs.map(o => ({ value: o.id, label: o.name }))} />
    {/* 조직 변경 시 요청 결과·폼·토큰 입력을 함께 폐기한다. */}
    <Workspace initial={orgs[0]?.id === orgID ? initial : undefined} key={orgID} org={org} locale={locale} labels={labels} copyLabels={copyLabels} />
  </div>;
}

const emptyDraft = { name: "", baseURL: "", repositoryKey: "", identifier: "", storeType: "virtual", kind: "environmentVariable" };

function Workspace({ org, locale, labels: t, copyLabels, initial }: {
  initial?: IntegrationPreview[] | null;
  org: OrgMembership; locale: string; labels: Labels; copyLabels: CopyLabels;
}) {
  const [items, setItems] = useState<Integration[]>(initial?.map(row => row.item) ?? []);
  const [loading, setLoading] = useState(initial === undefined);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState(initial === null ? t.errors.server : "");
  const [created, setCreated] = useState(false);
  const [draft, setDraft] = useState(emptyDraft);
  useOrganizationDraft(pending || JSON.stringify(draft) !== JSON.stringify(emptyDraft));
  const owner = org.role === "owner";

  useEffect(() => {
    if (initial !== undefined) return;
    let active = true;
    createManagementClient(locale).GET("/api/orgs/{id}/integrations/jfrog", { params: { path: { id: org.id } } })
      .then(({ data, response }) => {
        if (!active) return;
        if (response.ok && data) setItems(data);
        else setError(errorMessage(response.status, t, locale));
      }).catch(() => { if (active) setError(t.errors.server); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [org.id, locale, t, initial]);

  async function create(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const fields = new FormData(form);
    const name = String(fields.get("name") ?? "").trim();
    const baseURL = String(fields.get("baseURL") ?? "").trim();
    const repositoryKey = String(fields.get("repositoryKey") ?? "").trim();
    const identifier = String(fields.get("identifier") ?? "").trim();
    setCreated(false);
    if (!name || !baseURL || !repositoryKey || !identifier) { setError(t.errors.required); return; }
    if (!baseURL.startsWith("https://")) { setError(t.errors.https); return; }
    setError(""); setPending(true);
    const body: Input = { name, baseURL, repositoryKey,
      storeType: fields.get("storeType") as Input["storeType"],
      authReference: { kind: fields.get("kind") as Input["authReference"]["kind"], identifier } };
    try {
      const { data, response } = await createManagementClient(locale).POST("/api/orgs/{id}/integrations/jfrog", { params: { path: { id: org.id } }, body });
      if (!response.ok || !data) { setError(errorMessage(response.status, t, locale)); return; }
      setItems((previous) => [...previous, data]); form.reset(); setCreated(true);
    } catch { setError(t.errors.server); }
    finally { setPending(false); }
  }

  return <>
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
    {created && <p role="status" className="text-sm text-success">{t.created}</p>}
    <section aria-labelledby="jfrog-list" className="space-y-4">
      <h2 id="jfrog-list" className="text-sm font-semibold text-ink-2">{t.list}</h2>
      {loading ? <p role="status" className="text-sm text-ink-2">{t.loading}</p> : items.length === 0 && !error ? <p className="text-sm text-ink-3">{t.empty}</p> : null}
      {items.map((item) => <IntegrationCard initial={initial?.find(row => row.item.id === item.id)} key={item.id} item={item} owner={owner} locale={locale} labels={t} copyLabels={copyLabels}
        onDelete={() => setItems((previous) => previous.filter((x) => x.id !== item.id))} />)}
    </section>
    <Card>
      <h2 className="mb-4 text-md font-bold text-ink">{t.create}</h2>
      {!owner && <p className="mb-4 text-sm text-ink-2">{t.ownerOnly}</p>}
      <form onSubmit={create} onReset={() => setDraft(emptyDraft)} noValidate>
        <fieldset disabled={!owner || pending || loading} className="grid gap-4 sm:grid-cols-2">
          {(["name", "baseURL", "repositoryKey", "identifier"] as const).map((field) => <div key={field}>
            <label htmlFor={`jfrog-${field}`} className="mb-1.5 block text-xs font-semibold text-ink-2">{t.fields[field]}</label>
            <input id={`jfrog-${field}`} name={field} required value={draft[field]} onChange={event => setDraft(previous => ({ ...previous, [field]: event.target.value }))} className={inputClass} aria-describedby={field === "identifier" ? "jfrog-reference-hint" : undefined} />
          </div>)}
          <div><label htmlFor="jfrog-storeType" className="mb-1.5 block text-xs font-semibold text-ink-2">{t.fields.storeType}</label>
            <Select locale={locale} label={t.fields.storeType} id="jfrog-storeType" name="storeType" value={draft.storeType} onValueChange={storeType => setDraft(previous => ({ ...previous, storeType }))} disabled={!owner || pending || loading} className={inputClass} options={(["virtual", "remote", "local"] as const).map(type => ({ value: type, label: t.storeTypes[type] }))} /></div>
          <div><label htmlFor="jfrog-kind" className="mb-1.5 block text-xs font-semibold text-ink-2">{t.fields.kind}</label>
            <Select locale={locale} label={t.fields.kind} id="jfrog-kind" name="kind" value={draft.kind} onValueChange={kind => setDraft(previous => ({ ...previous, kind }))} disabled={!owner || pending || loading} className={inputClass} options={(["environmentVariable", "keychainReference"] as const).map(kind => ({ value: kind, label: t.authKinds[kind] }))} /></div>
          <p id="jfrog-reference-hint" className="text-xs text-ink-3 sm:col-span-2">{t.referenceHint}</p>
          <Button type="submit" disabled={!owner || pending || loading}>{t.create}</Button>
        </fieldset>
      </form>
    </Card>
  </>;
}

function IntegrationCard({ item, owner, locale, labels: t, copyLabels, onDelete, initial }: {
  initial?: IntegrationPreview;
  item: Integration; owner: boolean; locale: string; labels: Labels; copyLabels: CopyLabels; onDelete: () => void;
}) {
  const [config, setConfig] = useState<IntegrationPreview["config"]>(initial?.config ?? null);
  const [sync, setSync] = useState<IntegrationPreview["sync"]>(initial?.sync ?? null);
  const [probe, setProbe] = useState<Probe | null>(null);
  const [error, setError] = useState(initial && (!initial.config || !initial.sync) ? t.errors.server : "");
  const [pending, setPending] = useState(false);
  const [tokenDirty, setTokenDirty] = useState(false);
  useOrganizationDraft(pending || tokenDirty);
  const tokenInput = useRef<HTMLInputElement>(null);
  const path = { id: item.organizationID, integrationId: item.id };
  useEffect(() => {
    if (initial) return () => { if (tokenInput.current) tokenInput.current.value = ""; };
    let active = true;
    const client = createManagementClient(locale);
    const params = { path: { id: item.organizationID, integrationId: item.id } };
    Promise.all([
      client.GET("/api/orgs/{id}/integrations/jfrog/{integrationId}/config", { params }),
      client.GET("/api/orgs/{id}/integrations/jfrog/{integrationId}/sync", { params }),
    ]).then(([preview, state]) => {
      if (!active) return;
      if (preview.response.ok && preview.data) setConfig(preview.data);
      if (state.response.ok && state.data) setSync(state.data.state);
      if (!preview.response.ok || !state.response.ok) setError(errorMessage(!preview.response.ok ? preview.response.status : state.response.status, t, locale));
    }).catch(() => { if (active) setError(t.errors.server); });
    return () => { active = false; if (tokenInput.current) tokenInput.current.value = ""; };
  }, [item.id, item.organizationID, locale, t, initial]);

  async function testConnection(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault(); setPending(true); setError(""); setProbe(null);
    try {
      // 토큰은 비제어 입력에서 요청에만 전달하고 전송 직후에도 비운다.
      const withToken = Boolean(tokenInput.current?.value);
      const request = createManagementClient(locale).POST("/api/orgs/{id}/integrations/jfrog/{integrationId}/test-connection", {
        params: { path }, body: withToken ? { token: tokenInput.current!.value } : {},
      });
      if (tokenInput.current) tokenInput.current.value = "";
      setTokenDirty(false);
      const { data, response } = await request;
      // 2xx 는 «토큰이 거부되지 않음»일 뿐이다. 토큰을 보냈는데 서버가 유효성을 확인해 주지 않았으면 성공으로 보이지 않게 한다.
      if (response.ok && data) setProbe({ status: data.status, unverified: withToken && data.status === "ok" && data.authenticated !== true });
      else setError(errorMessage(response.status, t, locale));
    } catch { setError(t.errors.server); }
    finally { if (tokenInput.current) tokenInput.current.value = ""; setTokenDirty(false); setPending(false); }
  }

  async function remove() {
    setPending(true); setError("");
    try {
      const { response } = await createManagementClient(locale).DELETE("/api/orgs/{id}/integrations/jfrog/{integrationId}", { params: { path } });
      if (response.ok) onDelete(); else setError(errorMessage(response.status, t, locale));
    } catch { setError(t.errors.server); }
    finally { setPending(false); }
  }

  return <Card className="space-y-4">
    <div className="flex flex-wrap items-center justify-between gap-3"><h3 className="text-md font-bold text-ink">{item.name}</h3>
      <Button variant="secondary" disabled={!owner || pending} onClick={remove} aria-label={`${t.remove}: ${item.name}`}>{t.remove}</Button></div>
    <p className="break-all font-mono text-xs text-ink-2">{item.baseURL}</p>
    <p className="text-xs text-ink-2">{t.fields.repositoryKey}: {item.repositoryKey} · {t.storeTypes[item.storeType]}</p>
    <p className="break-all text-xs text-ink-2">{t.authKinds[item.authReference.kind]}: {item.authReference.identifier}</p>
    <form onSubmit={testConnection} className="flex flex-wrap items-end gap-3">
      <div className="min-w-0 flex-1"><label htmlFor={`token-${item.id}`} className="mb-1.5 block text-xs font-semibold text-ink-2">{t.token}</label>
        <input ref={tokenInput} id={`token-${item.id}`} type="password" autoComplete="off" onChange={event => setTokenDirty(event.target.value !== "")} disabled={!owner || pending} className={inputClass} aria-describedby={`token-hint-${item.id}`} />
        <p id={`token-hint-${item.id}`} className="mt-1 text-xs text-ink-3">{t.tokenHint}</p></div>
      <Button type="submit" disabled={!owner || pending}>{t.test}</Button>
    </form>
    <div aria-live="polite">{probe && (probe.unverified
      ? <Badge status="warning">{t.results.okUnverified}</Badge>
      : <Badge status={statusBadge[probe.status]}>{t.results[probe.status]}</Badge>)}</div>
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
    <section aria-label={t.sync} className="space-y-2 border-t border-line pt-4">
      <h4 className="text-sm font-semibold text-ink">{t.sync}</h4>
      <Badge status="neutral">{sync ? t.syncStates[sync] : t.loading}</Badge>
      <p className="text-xs text-ink-3">{t.syncHint}</p><Button variant="secondary" disabled>{t.syncAction}</Button>
    </section>
    <section aria-label={t.config} className="space-y-2 border-t border-line pt-4">
      <h4 className="text-sm font-semibold text-ink">{t.config}</h4>
      {config && <><CodeBlock code={config.registries} language="registries.json" copyLabel={copyLabels.copy} copiedLabel={copyLabels.copied} failedLabel={copyLabels.failed} regionLabel={copyLabels.region} />
        {/* API 의 credentialHint 는 한국어 고정 문구라, 화면 언어의 문구에 참조 이름만 넣어 보여 준다. */}
        <p className="break-all text-xs text-ink-2">{t.credentialHints[item.authReference.kind].replace("{name}", () => item.authReference.identifier)}</p></>}
    </section>
  </Card>;
}
