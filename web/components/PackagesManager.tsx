"use client";
import type { Grants } from "@/lib/api/initial-dashboard";
import { Select } from "./Select";
import { useCallback, useEffect, useRef, useState } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import type { OrgMembership } from "@/lib/api/orgs";
import { ApiError } from "@/lib/api/client";
import { dashboardRequest, type ManagedPackage, type PackageDetail } from "@/lib/api/dashboard-signing";
import { Button } from "./Button";
import { Card } from "./Card";
import { useOrganizationDraft } from "./OrganizationDraft";
import { PackageGrantManager } from "./PackageGrantManager";

type Labels = Dictionary["dash"]["packageManagement"];
const field = "w-full rounded-lg border border-line bg-surface px-3 py-2 text-ink";
export function VisibilityDialog({ identity, t, pending, onCancel, onConfirm, error }: {
  identity: string; t: Labels; pending: boolean; onCancel: () => void; onConfirm: (name: string) => void; error?: string;
}) {
  const [name, setName] = useState("");
  useOrganizationDraft(pending || name !== "");
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => { dialog.current?.showModal(); }, []);
  return <dialog ref={dialog} aria-label={t.changeVisibility} onCancel={event => { event.preventDefault(); if (!pending) onCancel(); }} className="m-auto w-[calc(100%-2rem)] max-w-md rounded-xl border border-line bg-surface p-6 text-ink backdrop:bg-black/60">
    <h2 className="font-bold">{t.changeVisibility}</h2><p className="my-4 break-all text-sm text-ink-2">{t.confirmHelp} <strong>{identity}</strong></p>
    {error && <p role="alert" className="mb-4 text-error">{error}</p>}
    <form onSubmit={event => { event.preventDefault(); if (name === identity && !pending) onConfirm(name); }}>
      <label className="block">{t.confirmName}<input autoFocus autoComplete="off" className={`${field} mt-2`} value={name} onChange={event => setName(event.target.value)} /></label>
      <div className="mt-5 flex gap-2"><Button type="submit" disabled={pending || name !== identity}>{t.confirm}</Button><Button variant="secondary" disabled={pending} onClick={onCancel}>{t.cancel}</Button></div>
    </form>
  </dialog>;
}
type Initial = ManagedPackage[] | PackageDetail | null;
export function PackagesManager({ orgs, locale, t, target, initialOrg, initial, grants }: {
  grants?: Grants | null;
  orgs: OrgMembership[]; locale: string; t: Labels; target?: { scope: string; name: string }; initialOrg?: string; initial?: Initial;
}) {
  const [orgID, setOrgID] = useState(orgs.find(org => org.id === initialOrg)?.id ?? orgs[0]?.id ?? "");
  const org = orgs.find(org => org.id === orgID);
  return <div className="mt-6 space-y-6">
    <label className="block text-sm text-ink-2">{t.organization}<Select locale={locale} label={t.organization} className={`${field} mt-2`} value={orgID} onValueChange={setOrgID} options={orgs.map(org => ({ value: org.id, label: org.name }))} /></label>
    {org && !target && (org.role === "owner" || org.role === "admin") && <Link className="inline-flex min-h-11 items-center font-semibold text-accent-ink underline" href={`/${locale}/dashboard/packages/new?org=${encodeURIComponent(org.id)}`}>{t.prepare.title} →</Link>}
    {org ? <Workspace key={`${locale}/${orgID}/${org.role}/${target?.scope}/${target?.name}`} grants={orgID === initialOrg ? grants : undefined} org={org} locale={locale} t={t} target={target} initial={orgID === initialOrg ? initial : undefined} /> : <p>{t.empty}</p>}
  </div>;
}
function Workspace({ org, locale, t, target, initial, grants }: { grants?: Grants | null; initial?: Initial; org: OrgMembership; locale: string; t: Labels; target?: { scope: string; name: string } }) {
  const [packages, setPackages] = useState<ManagedPackage[] | null>(Array.isArray(initial) ? initial : null);
  const [detail, setDetail] = useState<PackageDetail | null>(initial && !Array.isArray(initial) ? initial : null);
  const [error, setError] = useState(initial === null ? t.error : "");
  const [query, setQuery] = useState("");
  const [dialog, setDialog] = useState(false), [pending, setPending] = useState(false);
  const alive = useRef(true), changing = useRef(false);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useOrganizationDraft(pending);
  const path = `/api/orgs/${encodeURIComponent(org.id)}/packages`;
  const loseAccess = useCallback(() => { setDetail(null); setPackages(null); setQuery(""); setDialog(false); setError(t.access.unavailable); }, [t.access.unavailable]);
  const targetPath = target ? `${path}/${encodeURIComponent(target.scope)}/${encodeURIComponent(target.name)}` : "";
  useEffect(() => {
    if (initial !== undefined) {
      setPackages(Array.isArray(initial) ? initial : null);
      setDetail(initial && !Array.isArray(initial) ? initial : null);
      setError(initial === null ? t.error : "");
      return;
    }
    let active = true;
    (target ? dashboardRequest<PackageDetail>(locale, targetPath) : dashboardRequest<ManagedPackage[]>(locale, path))
      .then(value => { if (active) { if (target) setDetail(value as PackageDetail); else setPackages(value as ManagedPackage[]); } })
      .catch(() => { if (active) { setDetail(null); setPackages(null); setDialog(false); setError(t.error); } });
    return () => { active = false; };
  }, [locale, path, targetPath, target, t.error, initial]);
  async function change(confirmName: string) {
    if (!detail || org.role !== "owner" || changing.current) return;
    changing.current = true;
    setPending(true); setError("");
    try {
      const result = await dashboardRequest<PackageDetail>(locale, `${targetPath}/visibility`, { visibility: detail.visibility === "private" ? "public" : "private", confirmName }, "PATCH");
      if (alive.current) { setDetail(result); setDialog(false); }
    } catch (error) {
      if (!alive.current) return;
      if (error instanceof ApiError && [401, 404].includes(error.status)) {
        setDetail(null); setPackages(null); setQuery(""); setDialog(false);
      }
      setError(error instanceof ApiError && error.status === 403 ? t.planLimit : t.error);
    }
    finally { changing.current = false; if (alive.current) setPending(false); }
  }
  return <>
    {error && !dialog && <p role="alert" className="text-error">{error}</p>}
    {!error && !packages && !detail && <p role="status">{t.loading}</p>}
    {packages && <><label className="block"><span className="sr-only">{t.search}</span><input className={field} placeholder={t.search} value={query} onChange={event => setQuery(event.target.value)} /></label>
      <div className="overflow-x-auto rounded-xl border border-line bg-surface"><table className="w-full text-left text-sm"><thead className="text-ink-3"><tr>{[t.package, t.latest, t.versions, t.signing].map(label => <th key={label} className="p-4">{label}</th>)}</tr></thead><tbody>{packages.filter(pkg => `${pkg.scope}.${pkg.name}`.includes(query)).map(pkg => <tr key={`${pkg.scope}.${pkg.name}`} className="border-t border-line">
        <td className="p-4"><Link className="break-all font-mono font-semibold text-ink" href={`/${locale}/dashboard/packages/${encodeURIComponent(pkg.scope)}/${encodeURIComponent(pkg.name)}?org=${encodeURIComponent(org.id)}`}>{pkg.scope}.{pkg.name}</Link><p className="mt-1 text-xs text-ink-3">{t[pkg.visibility]}</p></td>
        <td className="p-4 font-mono">{pkg.latestVersion ?? "—"}</td><td className="p-4">{pkg.versionCount}</td><td className={`p-4 ${pkg.signed ? "text-success" : "text-warning"}`}>{pkg.signed ? t.signed : t.unsigned}</td>
      </tr>)}</tbody></table>{packages.length === 0 && <p className="p-4">{t.empty}</p>}</div></>}
    {detail && <>
      <Link className="text-sm text-ink-3" href={`/${locale}/dashboard/packages?org=${encodeURIComponent(org.id)}`}>← {t.title}</Link>
      <div className="flex flex-wrap items-center gap-3"><h2 className="break-all font-mono text-2xl font-bold text-ink">{detail.scope}.{detail.name}</h2><span className="rounded-full bg-surface-2 px-3 py-1 text-xs">{t[detail.visibility]}</span></div>
      <Card><h3 className="mb-4 font-bold">{t.versions} · {detail.versions.length}</h3>{detail.versions.map(version => <div key={version.version} className="flex flex-wrap justify-between gap-2 border-t border-line py-3"><Link className="font-mono text-accent-ink" href={`/${locale}/dashboard/signing/releases/${encodeURIComponent(org.id)}/${encodeURIComponent(detail.scope)}/${encodeURIComponent(detail.name)}?org=${encodeURIComponent(org.id)}&version=${encodeURIComponent(version.version)}`}>{version.version}</Link><span className="text-sm text-ink-2">{version.isYanked ? t.yanked : version.signed ? t.signed : t.unsigned}</span></div>)}</Card>
      <Card className="space-y-4"><h3 className="font-bold">{t.visibility}</h3><p className="text-sm text-ink-2">{t[detail.visibility]} → {t[detail.visibility === "private" ? "public" : "private"]}</p><Button variant="secondary" disabled={org.role !== "owner"} onClick={() => { setError(""); setDialog(true); }}>{t.changeVisibility}</Button></Card>
      {(org.role === "owner" || org.role === "admin") && <PackageGrantManager initial={grants} locale={locale} orgID={org.id} scope={detail.scope} name={detail.name} labels={t.access} onAccessLost={loseAccess} />}
      {dialog && <VisibilityDialog error={error} identity={`${detail.scope}.${detail.name}`} t={t} pending={pending} onCancel={() => setDialog(false)} onConfirm={change} />}
    </>}
  </>;
}
