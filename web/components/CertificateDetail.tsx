"use client";
import type { Initial } from "@/lib/api/initial-signing";
import { Select } from "./Select";
import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import type { OrgMembership } from "@/lib/api/orgs";
import { dashboardRequest, type CertificateDetail as Detail } from "@/lib/api/dashboard-signing";
import { Button } from "./Button";
import { Card } from "./Card";
import { useOrganizationDraft } from "./OrganizationDraft";
export function CertificateDetail({ id, orgs, orgID, locale, t, initial }: { initial?: Initial<Detail>; id: string; orgs: OrgMembership[]; orgID?: string; locale: string; t: Dictionary["signingUI"] }) {
  const [selected, setSelected] = useState(orgs.find(org => org.id === orgID)?.id ?? orgs[0]?.id ?? "");
  const [certificate, setCertificate] = useState<Detail | null>(initial && "value" in initial ? initial.value : null),
    [error, setError] = useState(initial && "status" in initial ? t.errors.server : "");
  const [tab, setTab] = useState("overview"), [confirm, setConfirm] = useState(false), [pending, setPending] = useState(false);
  const [reason, setReason] = useState("");
  useOrganizationDraft(confirm || pending);
  const dialog = useRef<HTMLDialogElement>(null);
  const path = `/api/orgs/${encodeURIComponent(selected)}/signing/certificates/${encodeURIComponent(id)}`;
  useEffect(() => {
    if (initial && selected === orgID) {
      setCertificate("value" in initial ? initial.value : null);
      setError("status" in initial ? t.errors.server : "");
      return;
    }
    let active = true;
    setCertificate(null); setError(""); setConfirm(false);
    if (selected) dashboardRequest<Detail>(locale, path).then(data => { if (active) setCertificate(data); }).catch(() => { if (active) setError(t.errors.server); });
    return () => { active = false; };
  }, [selected, orgID, initial, locale, path, t.errors.server]);
  useEffect(() => { if (confirm) dialog.current?.showModal(); }, [confirm]);
  async function revoke() {
    if (pending || !reason.trim()) return;
    setPending(true); setError("");
    try {
      await dashboardRequest(locale, `${path}/revoke`, { reason });
      setCertificate(await dashboardRequest<Detail>(locale, path)); setConfirm(false);
    } catch { setError(t.errors.server); }
    finally { setPending(false); }
  }
  return <div className="space-y-6">
    <h1 className="break-all text-2xl font-extrabold text-ink">{certificate?.subject || t.certificateDetailTitle}</h1>
    <Link className="block text-sm text-ink-3" href={`/${locale}/dashboard/signing/certificates?org=${encodeURIComponent(selected)}`}>← {t.certificates}</Link>
    <label className="block text-sm">{t.organization}<Select locale={locale} label={t.organization} disabled={pending} value={selected} onValueChange={setSelected} className="mt-2 w-full rounded-lg border border-line bg-surface p-2" options={orgs.map(org => ({ value: org.id, label: org.name }))} /></label>
    {error && !confirm && <p role="alert" className="text-error">{error}</p>}
    {!certificate && !error && <p role="status">{t.loading}</p>}
    {certificate && <>
      <div className="flex flex-wrap items-center gap-3"><span className={`rounded-full px-3 py-1 text-xs ${certificate.status === "revoked" ? "text-error" : "text-success"}`}>{certificate.approvalStatus === "pending" ? t.requestStates.pending : t.statuses[certificate.status as keyof typeof t.statuses] ?? certificate.status}</span></div>
      <div className="flex gap-5 border-b border-line" role="tablist">{(["overview", "chain", "signedReleases"] as const).map(value => <button key={value} role="tab" tabIndex={tab === value ? 0 : -1} onKeyDown={event => {
        const tabs = ["overview", "chain", "signedReleases"];
        const index = tabs.indexOf(value);
        const next = event.key === "ArrowRight" ? (index + 1) % tabs.length : event.key === "ArrowLeft" ? (index + tabs.length - 1) % tabs.length : event.key === "Home" ? 0 : event.key === "End" ? tabs.length - 1 : null;
        if (next !== null) { event.preventDefault(); setTab(tabs[next]); document.getElementById(`tab-${tabs[next]}`)?.focus(); }
      }} aria-selected={tab === value} aria-controls={`certificate-${value}`} id={`tab-${value}`} className={`py-3 text-sm ${tab === value ? "border-b-2 border-accent text-accent-ink" : "text-ink-3"}`} onClick={() => setTab(value)}>{t[value]}</button>)}</div>
      <section role="tabpanel" id={`certificate-${tab}`} aria-labelledby={`tab-${tab}`}>
        {tab === "overview" && <Card><dl>{[[t.subject, certificate.subject], [t.fingerprint, certificate.fingerprint], [t.issuer, certificate.issuer], [t.serial, certificate.serial], [t.validity, `${certificate.notBefore} → ${certificate.notAfter}`], ["EKU", certificate.eku.join(", ")]].map(([label, value]) => <div key={label} className="flex flex-col justify-between gap-2 border-b border-line py-3 text-sm sm:flex-row"><dt className="text-ink-3">{label}</dt><dd className="break-all font-mono text-ink-2 sm:max-w-[70%] sm:text-right">{value}</dd></div>)}</dl></Card>}
        {tab === "chain" && <Card><ol className="space-y-4">{certificate.chain.map((subject, index) => <li key={index} className="break-all text-sm text-ink-2">{index + 1}. {subject}</li>)}</ol></Card>}
        {tab === "signedReleases" && <Card>{certificate.signedReleases.length === 0 ? <p>{t.empty}</p> : <ul className="space-y-3">{certificate.signedReleases.map(release => <li key={`${release.scope}.${release.name}@${release.version}`}><Link className="break-all font-mono text-sm text-accent-ink" href={`/${locale}/dashboard/signing/releases/${encodeURIComponent(selected)}/${encodeURIComponent(release.scope)}/${encodeURIComponent(release.name)}?org=${encodeURIComponent(selected)}&version=${encodeURIComponent(release.version)}`}>{release.scope}.{release.name} {release.version}</Link></li>)}</ul>}</Card>}
      </section>
      <Button variant="secondary" className="border-error text-error" disabled={pending || orgs.find(org => org.id === selected)?.role !== "owner" || certificate.status === "revoked"} onClick={() => setConfirm(true)}>{t.revokeCertificate}</Button>
      {confirm && <dialog ref={dialog} aria-label={t.revokeConfirm} onCancel={event => { event.preventDefault(); if (!pending) setConfirm(false); }} className="m-auto w-[calc(100%-2rem)] max-w-md rounded-xl border border-line bg-surface p-6 text-ink backdrop:bg-black/60"><h2 className="font-bold">{t.revokeConfirm}</h2><p className="my-4 text-sm text-ink-2">{t.revokeHelp}</p>{error && <p role="alert" className="text-error">{error}</p>}<form onSubmit={event => { event.preventDefault(); void revoke(); }}><label className="block">{t.revokeReason}<input autoFocus required maxLength={128} className="my-3 w-full rounded-lg border border-line bg-surface p-2" value={reason} onChange={event => setReason(event.target.value)} /></label><div className="flex gap-2"><Button type="submit" disabled={pending || !reason.trim()}>{t.revokeCertificate}</Button><Button variant="secondary" disabled={pending} onClick={() => setConfirm(false)}>{t.cancel}</Button></div></form></dialog>}
    </>}
  </div>;
}
