"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import type { Grants } from "@/lib/api/initial-dashboard";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import { Button } from "./Button";
import { Card } from "./Card";
import { Select } from "./Select";
import { useOrganizationDraft } from "./OrganizationDraft";

type Grant = components["schemas"]["PackageGrant"];
type Subject = components["schemas"]["PackageGrantSubject"];
type Permission = components["schemas"]["PackageGrantPermission"];
type Labels = Dictionary["dash"]["packageManagement"]["access"];
const key = (value: Pick<Subject, "subjectType" | "subjectID">) => `${value.subjectType}/${value.subjectID}`;

export function PackageGrantManager({ locale, orgID, scope, name, labels: t, onAccessLost, initial }: {
  initial?: Grants | null;
  locale: string; orgID: string; scope: string; name: string; labels: Labels; onAccessLost: () => void;
}) {
  const id = useId(), section = useRef<HTMLElement>(null), heading = useRef<HTMLHeadingElement>(null);
  const confirmation = useRef<HTMLDivElement>(null), returnFocus = useRef<HTMLElement | null>(null);
  const cancelFocus = useRef(false), errorPanel = useRef<HTMLParagraphElement>(null);
  const alive = useRef(true), pending = useRef(false), focusAfterLoad = useRef(false);
  const [data, setData] = useState<Grants | null>(initial ?? null);
  const [revision, setRevision] = useState(0), [selected, setSelected] = useState("");
  const [permission, setPermission] = useState<Permission>("read");
  const [edits, setEdits] = useState<Record<string, Permission>>({});
  const [confirming, setConfirming] = useState<Grant | null>(null);
  const [busy, setBusy] = useState(false), [error, setError] = useState(initial === null ? t.loadError : ""), [message, setMessage] = useState("");
  const path = `/api/orgs/${encodeURIComponent(orgID)}/packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}/grants`;
  const subjectsPath = `/api/orgs/${encodeURIComponent(orgID)}/package-grant-subjects`;
  useOrganizationDraft(busy || selected !== "" || Object.keys(edits).length > 0 || confirming !== null);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useEffect(() => {
    if (initial !== undefined && revision === 0) return;
    let active = true;
    Promise.all([accountRequest<Subject[]>(locale, subjectsPath), accountRequest<Grant[]>(locale, path)])
      .then(([subjects, grants]) => { if (active) setData({ subjects, grants }); })
      .catch(failure => {
        if (!active) return;
        setData(null); setSelected(""); setEdits({}); setConfirming(null);
        if (failure instanceof ApiError && [401, 403, 404].includes(failure.status)) onAccessLost();
        else setError(t.loadError);
      });
    return () => { active = false; };
  }, [locale, path, subjectsPath, initial, revision, t.loadError, onAccessLost]);
  useLayoutEffect(() => {
    if (confirming) confirmation.current?.querySelector("button")?.focus();
    else if (cancelFocus.current) {
      if (returnFocus.current?.isConnected) returnFocus.current.focus(); else heading.current?.focus();
      cancelFocus.current = false;
    }
  }, [confirming]);
  useLayoutEffect(() => {
    if (error && (document.activeElement === document.body || section.current?.contains(document.activeElement))) errorPanel.current?.focus();
  }, [error]);
  useLayoutEffect(() => {
    if (data && focusAfterLoad.current) {
      if (document.activeElement === document.body || section.current?.contains(document.activeElement)) heading.current?.focus();
      focusAfterLoad.current = false;
    }
  }, [data]);

  function reload() {
    setData(null); setError(""); setMessage(""); setSelected(""); setEdits({}); setConfirming(null);
    setRevision(value => value + 1);
  }
  async function mutate(subject: Grant | Subject, method: "PUT" | "DELETE", level?: Permission) {
    if (pending.current || !data) return;
    pending.current = true; setBusy(true); setError(""); setMessage("");
    try {
      await accountRequest(locale, `${path}/${encodeURIComponent(subject.subjectType)}/${encodeURIComponent(subject.subjectID)}`, method,
        method === "PUT" ? { permission: level } : undefined);
      if (!alive.current) return;
      focusAfterLoad.current = true;
      reload(); setMessage(method === "PUT" ? t.saved : t.revoked);
    } catch (failure) {
      if (!alive.current) return;
      if (failure instanceof ApiError && [401, 403, 404].includes(failure.status)) {
        setData(null); setSelected(""); setEdits({}); setConfirming(null); onAccessLost();
      } else if (failure instanceof ApiError && failure.status === 422) {
        setConfirming(null); setError(t.invalid);
      } else {
        // A failed transport can follow a committed write; read current grants before another mutation.
        setData(null); setSelected(""); setEdits({}); setConfirming(null);
        setError(t.error);
      }
    } finally { pending.current = false; if (alive.current) setBusy(false); }
  }
  function cancel() {
    cancelFocus.current = true;
    setConfirming(null);
  }
  const kind = (subject: Subject | Grant) => subject.subjectType === "service-account" ? t.serviceAccount : t[subject.subjectType];
  const subjectName = (grant: Grant) => data?.subjects.find(subject => key(subject) === key(grant))?.name ?? t.unknown;
  const chosen = data?.subjects.find(subject => key(subject) === selected);
  const existing = data?.grants.find(grant => key(grant) === selected);
  const permissions = (["read", "publish", "admin"] as const).map(value => ({ value, label: t[value] }));

  return <section ref={section} aria-labelledby={id + "-title"} aria-busy={busy || (!data && !error)} className="mt-10 min-w-0 space-y-4 border-t border-line pt-8">
    <div><h2 ref={heading} id={id + "-title"} tabIndex={-1} className="scroll-mt-20 text-xl font-extrabold tracking-tight text-ink">{t.title}</h2><p className="mt-2 text-sm leading-relaxed text-ink-2">{t.sub}</p></div>
    <p role="status" className="text-sm text-ink-2">{busy ? t.saving : !data && !error ? t.loading : message}</p>
    {error && <Card><p ref={errorPanel} tabIndex={-1} role="alert" className="scroll-mt-20 text-sm text-ink-2">{error}</p><Button variant="secondary" className="mt-4 min-h-11" disabled={busy} onClick={reload}>{t.retry}</Button></Card>}
    {data && <>
      <Card className="space-y-3"><h3 className="font-bold text-ink">{t.policyTitle}</h3><p className="text-sm leading-relaxed text-ink-2">{t.policy}</p><p className="text-sm leading-relaxed text-ink-2">{t.union}</p></Card>
      <Card><h3 className="mb-4 font-bold text-ink">{t.formTitle}</h3>
        {data.subjects.every(subject => subject.disabled) ? <p className="text-sm text-ink-2">{t.noSubjects}</p> :
          <form onSubmit={event => { event.preventDefault(); if (chosen && !chosen.disabled) void mutate(chosen, "PUT", permission); }}>
            <fieldset disabled={busy || !!confirming} className="min-w-0 space-y-4">
              <div className="flex flex-wrap gap-3">
                <div className="min-w-0 flex-[2_1_240px]"><label htmlFor={id + "-subject"} className="mb-2 block text-sm text-ink-2">{t.subject}</label>
                  <Select id={id + "-subject"} locale={locale} label={t.subject} value={selected} onValueChange={value => { setSelected(value); setPermission(data.grants.find(grant => key(grant) === value)?.permission ?? "read"); }}
                    options={data.subjects.map(subject => ({ value: key(subject), label: `${subject.name} · ${kind(subject)}${data.subjects.some(other => other !== subject && other.name === subject.name) ? " · " + subject.subjectID : ""}`, disabled: subject.disabled }))} className="min-h-11 w-full" />
                </div>
                <div className="min-w-0 flex-[1_1_160px]"><label htmlFor={id + "-permission"} className="mb-2 block text-sm text-ink-2">{t.permission}</label>
                  <Select id={id + "-permission"} locale={locale} label={t.permission} value={permission} onValueChange={value => setPermission(value as Permission)} options={permissions} className="min-h-11 w-full" />
                </div>
              </div>
              <Button type="submit" className="min-h-11" disabled={!chosen || chosen.disabled || existing?.permission === permission}>{t.save}</Button>
            </fieldset>
          </form>}
      </Card>
      <div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0 flex-1"><h3 className="font-bold text-ink">{t.listTitle}</h3><p className="mt-1 text-sm leading-relaxed text-ink-2">{t.listHelp}</p></div><Button variant="secondary" className="min-h-11" disabled={busy || !!confirming || selected !== "" || Object.keys(edits).length > 0} onClick={reload}>{t.retry}</Button></div>
      {data.grants.length === 0 && <Card><p className="text-sm text-ink-2">{t.empty}</p></Card>}
      {data.grants.map(grant => {
        const subject = data.subjects.find(subject => key(subject) === key(grant));
        const edited = edits[grant.id] ?? grant.permission;
        return <Card key={grant.id} className="space-y-3">
          <div className="flex flex-wrap items-end gap-4">
            <div className="min-w-0 flex-[1_1_240px]"><p className="break-words font-semibold text-ink [overflow-wrap:anywhere]">{subjectName(grant)}</p><p className="mt-1 text-sm text-ink-2">{kind(grant)}{subject?.disabled ? " · " + t.disabled : ""}</p><p className="mt-1 break-all text-xs text-ink-2">{grant.subjectID}</p></div>
            <fieldset disabled={busy || !!confirming} className="flex min-w-0 flex-[1_1_300px] flex-wrap items-end gap-2">
              <div className="min-w-0 flex-[1_1_140px]"><Select locale={locale} label={`${t.permission} · ${subjectName(grant)} · ${grant.subjectID}`} value={edited}
                onValueChange={value => setEdits(previous => { const next = { ...previous }; if (value === grant.permission) delete next[grant.id]; else next[grant.id] = value as Permission; return next; })} options={permissions} disabled={!subject || subject.disabled} className="min-h-11 w-full" /></div>
              {edited !== grant.permission && <Button className="min-h-11" onClick={() => void mutate(grant, "PUT", edited)}>{t.save}</Button>}
              <Button variant="secondary" className="min-h-11" onClick={event => { returnFocus.current = event.currentTarget; setConfirming(grant); }}>{t.revoke}</Button>
            </fieldset>
          </div>
          {confirming?.id === grant.id && <div ref={confirmation} role="alertdialog" aria-label={t.confirm} className="space-y-3 border-t border-line pt-3" onKeyDown={event => { if (event.key === "Escape" && !busy) { event.preventDefault(); event.stopPropagation(); cancel(); } }}>
            <p className="break-words text-sm leading-relaxed text-ink">{t.confirmHelp.replace("{package}", `${scope}.${name}`).replace("{subject}", subjectName(grant))}</p>
            <div className="flex flex-wrap gap-2"><Button variant="secondary" className="min-h-11" disabled={busy} onClick={cancel}>{t.cancel}</Button><Button variant="secondary" className="min-h-11" disabled={busy} onClick={() => void mutate(grant, "DELETE")}>{t.confirm}</Button></div>
          </div>}
        </Card>;
      })}
    </>}
  </section>;
}
