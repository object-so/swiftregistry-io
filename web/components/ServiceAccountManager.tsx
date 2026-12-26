"use client";

import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import { Button } from "./Button";
import { Card } from "./Card";
import { Select } from "./Select";
import { CodeBlock } from "./CodeBlock";
import { useOrganizationDraft } from "./OrganizationDraft";

export type ServiceAccountLabels = Dictionary["serviceAccounts"];
type Account = components["schemas"]["ManagedServiceAccount"];
type Credential = components["schemas"]["ServiceCredential"];
type Issued = components["schemas"]["IssuedServiceCredential"];
type Permission = components["schemas"]["PackageGrantPermission"];
type Package = Pick<components["schemas"]["OrgPackage"], "id" | "scope" | "name">;
type Confirmation = { account: Account; trigger: HTMLElement } & (
  { kind: "suspend" | "reactivate" } | { kind: "rotate" | "revoke"; credential: Credential });
type Feedback = { where: "accounts" | "credentials" | "create" | "rename" | "issue" | "confirm"; text: string };
const levels: Permission[] = ["read", "publish", "admin"];
const field = "mt-2 block min-h-11 w-full rounded-lg border border-line bg-canvas px-3 py-2 text-sm text-ink";
const validName = (value: string) => [...value].length > 0 && [...value].length <= 100 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(value);
const expiry = (days: string) => days === "30" ? undefined : new Date(Date.now() + Number(days) * 86400000).toISOString();

export function ServiceAccountManager({ locale, orgID, packages, packageState, onReloadPackages, labels: t, copyLabels, onAccessLost, initial }: {
  initial?: Account[] | null;
  locale: string; orgID: string; packages: Package[]; packageState: "loading" | "ready" | "error";
  onReloadPackages: () => Promise<void>; labels: ServiceAccountLabels;
  copyLabels: { copy: string; copied: string; failed: string; region: string };
  onAccessLost: (failure: ApiError) => void;
}) {
  const id = useId(), root = useRef<HTMLElement>(null), heading = useRef<HTMLHeadingElement>(null);
  const nameInput = useRef<HTMLInputElement>(null), renameInput = useRef<HTMLInputElement>(null);
  const copyButton = useRef<HTMLButtonElement>(null), errorPanel = useRef<HTMLParagraphElement>(null);
  const confirmationPanel = useRef<HTMLDivElement>(null), returnFocus = useRef<HTMLElement | null>(null);
  const alive = useRef(true), epoch = useRef(0), pending = useRef(false), mayFocus = useRef(true);
  const focus = useRef<"heading" | "name" | "rename" | "copy" | "error" | "return" | "confirm" | null>(null);
  const [accounts, setAccounts] = useState<Account[] | null>(initial ?? null), [revision, setRevision] = useState(0);
  const [openID, setOpenID] = useState<string | null>(null), [credentials, setCredentials] = useState<Credential[] | null>(null);
  const [credentialRevision, setCredentialRevision] = useState(0), [name, setName] = useState("");
  const [rename, setRename] = useState<{ id: string; name: string } | null>(null), [issueFor, setIssueFor] = useState<string | null>(null);
  const [selected, setSelected] = useState<Record<string, Permission>>({}), [days, setDays] = useState("30"), [overlap, setOverlap] = useState("0");
  const [confirmation, setConfirmation] = useState<Confirmation | null>(null), [busy, setBusy] = useState(false);
  const [feedback, setFeedback] = useState<Feedback | null>(initial === null ? { where: "accounts", text: t.error } : null), [needsRefresh, setNeedsRefresh] = useState(false), [message, setMessage] = useState("");
  const [secret, setSecret] = useState<{ account: string; credentialID: string; value: string } | null>(null);
  const base = `/api/orgs/${encodeURIComponent(orgID)}/service-accounts`;
  useOrganizationDraft(busy || name !== "" || rename !== null || issueFor !== null || confirmation !== null || secret !== null);

  const loseAccess = useCallback((failure: unknown) => {
    if (!(failure instanceof ApiError) || ![401, 403, 404].includes(failure.status)) return false;
    setAccounts(null); setCredentials(null); setName(""); setRename(null); setIssueFor(null);
    setSelected({}); setConfirmation(null); setSecret(null); onAccessLost(failure);
    return true;
  }, [onAccessLost]);
  useEffect(() => {
    alive.current = true;
    const outside = (event: Event) => {
      if (event.target instanceof Node && !root.current?.contains(event.target) && (event.type === "pointerdown" || event.target !== document.body)) mayFocus.current = false;
    };
    document.addEventListener("focusin", outside); document.addEventListener("pointerdown", outside);
    return () => { alive.current = false; epoch.current++; document.removeEventListener("focusin", outside); document.removeEventListener("pointerdown", outside); };
  }, []);
  useEffect(() => {
    if (initial !== undefined && revision === 0) return;
    let active = true;
    accountRequest<Account[]>(locale, base).then(value => {
      if (!Array.isArray(value) || value.some(row => typeof row.id !== "string" || typeof row.name !== "string" || typeof row.disabled !== "boolean")) throw new ApiError(502, undefined);
      if (active) setAccounts(value);
    }).catch(failure => { if (active && !loseAccess(failure)) setFeedback({ where: "accounts", text: t.error }); });
    return () => { active = false; };
  }, [locale, base, initial, revision, t.error, loseAccess]);
  useEffect(() => {
    if (!openID) return;
    let active = true;
    accountRequest<Credential[]>(locale, `${base}/${encodeURIComponent(openID)}/credentials`).then(value => {
      if (!Array.isArray(value) || value.some(row => row.serviceAccountID !== openID || typeof row.id !== "string" || typeof row.hasSuccessor !== "boolean" || !Array.isArray(row.packages) || !Array.isArray(row.scopes))) throw new ApiError(502, undefined);
      if (active) setCredentials(value);
    }).catch(failure => { if (active && !loseAccess(failure)) setFeedback({ where: "credentials", text: t.error }); });
    return () => { active = false; };
  }, [locale, base, openID, credentialRevision, t.error, loseAccess]);
  useLayoutEffect(() => {
    if (!focus.current) return;
    if (!mayFocus.current) { focus.current = null; return; }
    const target = focus.current === "copy" ? copyButton.current : focus.current === "name" ? nameInput.current :
      focus.current === "rename" ? renameInput.current : focus.current === "error" ? errorPanel.current :
      focus.current === "return" ? returnFocus.current : focus.current === "confirm" ? confirmationPanel.current?.querySelector("button") : heading.current;
    if (target?.isConnected && !target.matches(":disabled")) { target.focus(); focus.current = null; }
  }, [accounts, credentials, secret, feedback, rename, issueFor, confirmation, busy]);

  function refresh() {
    if (pending.current || secret) return;
    setAccounts(null); setOpenID(null); setCredentials(null); setName(""); setRename(null); setIssueFor(null);
    setSelected({}); setConfirmation(null); setFeedback(null); setNeedsRefresh(false); setMessage("");
    setRevision(value => value + 1); mayFocus.current = true; focus.current = "heading";
  }
  async function run<T>(request: () => Promise<T>, apply: (value: T) => void, where: Feedback["where"], success = t.saved) {
    if (pending.current || needsRefresh) return;
    const generation = epoch.current;
    pending.current = true; mayFocus.current = document.activeElement === document.body || !!root.current?.contains(document.activeElement);
    setBusy(true); setFeedback(null); setMessage("");
    try {
      const value = await request();
      if (!alive.current || generation !== epoch.current) return;
      focus.current = "heading"; apply(value); setMessage(success);
    } catch (failure) {
      if (!alive.current || generation !== epoch.current || loseAccess(failure)) return;
      const rejected = failure instanceof ApiError && failure.status === 422;
      setFeedback({ where, text: rejected ? t.invalid : failure instanceof ApiError && failure.status === 409 ? t.conflict : t.uncertain });
      if (!rejected) setNeedsRefresh(true);
      focus.current = "error";
    } finally { if (alive.current && generation === epoch.current) { pending.current = false; setBusy(false); } }
  }
  function created(value: Account) {
    setAccounts(previous => [...previous ?? [], value]); setName(""); setOpenID(value.id); setCredentials(null);
  }
  function showCredentials(account: Account, trigger: HTMLElement) {
    if (busy || issueFor || rename || confirmation || secret) return;
    returnFocus.current = trigger; setFeedback(null); setCredentials(null); setOpenID(previous => previous === account.id ? null : account.id);
  }
  function closeForm() {
    setIssueFor(null); setSelected({}); setRename(null); setFeedback(null);
    mayFocus.current = true; focus.current = "return";
  }
  function confirm(action: Confirmation) {
    if (busy) return;
    mayFocus.current = true; focus.current = "confirm"; returnFocus.current = action.trigger;
    setDays("30"); setOverlap("0"); setFeedback(null); setConfirmation(action);
  }
  function cancelConfirmation() { setConfirmation(null); mayFocus.current = true; focus.current = "return"; }
  function receiveCredential(value: Issued, account: Account, rotated: boolean) {
    if (typeof value.token !== "string" || !/^swr_sa_[A-Za-z0-9_-]{43}$/.test(value.token) || value.credential.serviceAccountID !== account.id) throw new ApiError(502, undefined);
    setSecret({ account: account.name, credentialID: value.credential.id, value: value.token });
    setIssueFor(null); setSelected({}); setConfirmation(null); focus.current = "copy";
    if (rotated) { setCredentials(null); setCredentialRevision(previous => previous + 1); }
    else setCredentials(previous => [value.credential, ...previous ?? []]);
  }
  function confirmAction() {
    if (!confirmation) return;
    const action = confirmation, path = `${base}/${encodeURIComponent(action.account.id)}`;
    if ("credential" in action) {
      const credentialPath = `${path}/credentials/${encodeURIComponent(action.credential.id)}`;
      if (action.kind === "rotate") {
        void run(() => accountRequest<Issued>(locale, credentialPath + "/rotate", "POST", { overlapSeconds: Number(overlap), expiresAt: expiry(days) }),
          value => receiveCredential(value, action.account, true), "confirm", t.issued);
      } else {
        setSecret(current => current?.credentialID === action.credential.id ? null : current);
        void run(() => accountRequest(locale, credentialPath, "DELETE"), () => {
          setConfirmation(null); setCredentials(null); setCredentialRevision(previous => previous + 1);
        }, "confirm");
      }
    } else {
      void run(() => accountRequest<Account>(locale, path, "PATCH", { disabled: action.kind === "suspend" }), value => {
        setAccounts(previous => previous?.map(account => account.id === value.id ? value : account) ?? null); setConfirmation(null);
      }, "confirm");
    }
  }
  const entries = Object.entries(selected);
  const rank = Math.max(0, ...entries.map(([, permission]) => levels.indexOf(permission)));
  const scopes = entries.length ? ["package:read", "package:publish", "package:admin"].slice(0, rank + 1) : [];
  const canIssue = entries.length > 0 && entries.length <= 128 && packageState === "ready" && entries.every(([packageID]) => packages.some(pkg => pkg.id === packageID));
  const blocked = busy || needsRefresh || !!secret || !!confirmation;
  const dates = (value: string | null | undefined) => value && Number.isFinite(Date.parse(value)) ? new Intl.DateTimeFormat(locale, { dateStyle: "medium", timeStyle: "short" }).format(new Date(value)) : t.unknown;
  const lifeOptions = [7, 30, 60, 90].map(value => ({ value: String(value), label: t.days.replace("{n}", String(value)) + (value === 30 ? " · " + t.default : "") }));
  const lifetime = <div><label htmlFor={id + "-days"} className="mb-2 block text-sm text-ink-2">{t.lifetime}</label><Select id={id + "-days"} locale={locale} label={t.lifetime} value={days} onValueChange={setDays} options={lifeOptions} className="w-full" /><p className="mt-2 text-xs leading-relaxed text-ink-2">{t.lifetimeHelp}</p></div>;

  return <section ref={root} aria-labelledby={id + "-title"} className="mt-10 min-w-0 space-y-4 border-t border-line pt-8 [&_button]:min-h-11 [&_button]:scroll-mt-20">
    <div><h2 ref={heading} id={id + "-title"} tabIndex={-1} className="scroll-mt-20 text-xl font-extrabold text-ink">{t.title}</h2><p className="mt-2 text-sm leading-relaxed text-ink-2">{t.sub}</p><p className="mt-2 text-sm leading-relaxed text-ink-2">{t.ownership}</p></div>
    <p role="status" className="text-sm text-ink-2">{busy ? t.saving : !accounts && !feedback ? t.loading : message}</p>
    {feedback && <Card><p ref={errorPanel} id={id + "-error"} tabIndex={-1} role="alert" className="scroll-mt-20 text-sm leading-relaxed text-ink-2">{feedback.text}</p>
      {(needsRefresh || feedback.where === "accounts") && <Button variant="secondary" className="mt-3" disabled={busy || !!secret} onClick={refresh}>{t.reload}</Button>}
      {feedback.where === "credentials" && !needsRefresh && <Button variant="secondary" className="mt-3" disabled={busy} onClick={() => { setFeedback(null); setCredentialRevision(value => value + 1); }}>{t.reload}</Button>}
    </Card>}
    {secret && <Card role="region" aria-label={t.oneTime} className="space-y-4" onKeyDown={event => { if (event.key === "Escape") { setSecret(null); mayFocus.current = true; focus.current = "heading"; } }}>
      <h3 className="font-bold text-ink">{t.oneTime}</h3><p className="break-words text-sm text-ink-2">{secret.account} · <span translate="no" className="break-all">{secret.credentialID}</span></p>
      <p className="text-sm leading-relaxed text-ink-2">{t.oneTimeHelp}</p>
      <CodeBlock code={secret.value} copyButtonRef={copyButton} copyLabel={copyLabels.copy} copiedLabel={copyLabels.copied} failedLabel={copyLabels.failed} regionLabel={copyLabels.region} />
      <Button variant="secondary" onClick={() => { setSecret(null); mayFocus.current = true; focus.current = "heading"; }}>{t.close}</Button>
    </Card>}
    {accounts && <>
      <Card><form onSubmit={event => { event.preventDefault(); const trimmed = name.trim(); if (!validName(trimmed)) { setFeedback({ where: "create", text: t.nameHelp }); mayFocus.current = true; focus.current = "name"; return; } void run(() => accountRequest<Account>(locale, base, "POST", { name: trimmed }), created, "create"); }}>
        <fieldset disabled={blocked || rename !== null || issueFor !== null} className="min-w-0 space-y-3">
          <label htmlFor={id + "-name"} className="text-sm font-semibold text-ink">{t.name}</label>
          <input ref={nameInput} id={id + "-name"} name="serviceAccountName" autoComplete="off" value={name} onChange={event => setName(event.target.value)} maxLength={200} required aria-describedby={id + "-name-help"} aria-invalid={feedback?.where === "create" || undefined} className={field} />
          <p id={id + "-name-help"} className="text-xs text-ink-2">{t.nameHelp}</p><Button type="submit" disabled={!validName(name.trim())}>{t.create}</Button>
        </fieldset>
      </form></Card>
      {secret && <p className="text-sm text-ink-2">{t.closeFirst}</p>}
      {accounts.length === 0 && <Card><p className="text-sm text-ink-2">{t.empty}</p></Card>}
      {accounts.map(account => <Card key={account.id} role="group" aria-label={t.accountID + ": " + account.id} className="space-y-4">
        <div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0 flex-[1_1_240px]"><h3 className="break-words font-bold text-ink [overflow-wrap:anywhere]">{account.name}</h3><p className="mt-1 text-sm text-ink-2">{account.disabled ? t.suspended : t.active}</p></div>
          <div className="flex flex-wrap gap-2">
            <Button variant="secondary" disabled={blocked || !!rename || !!issueFor} onClick={event => { returnFocus.current = event.currentTarget; setRename({ id: account.id, name: account.name }); setFeedback(null); mayFocus.current = true; focus.current = "rename"; }}>{t.rename}</Button>
            <Button variant="secondary" disabled={blocked || !!rename || !!issueFor} onClick={event => confirm({ kind: account.disabled ? "reactivate" : "suspend", account, trigger: event.currentTarget })}>{account.disabled ? t.reactivate : t.suspend}</Button>
          </div>
        </div>
        <p className="break-all text-xs text-ink-2">{t.accountID}: <span translate="no">{account.id}</span>{account.createdBy && <><br />{t.createdBy}: <span translate="no">{account.createdBy}</span></>}</p>
        {rename?.id === account.id && <form onSubmit={event => { event.preventDefault(); const trimmed = rename.name.trim(); if (!validName(trimmed)) { setFeedback({ where: "rename", text: t.nameHelp }); focus.current = "rename"; return; } void run(() => accountRequest<Account>(locale, `${base}/${encodeURIComponent(account.id)}`, "PATCH", { name: trimmed }), value => { setAccounts(previous => previous?.map(item => item.id === value.id ? value : item) ?? null); setRename(null); }, "rename"); }}>
          <fieldset disabled={busy || needsRefresh} className="min-w-0 space-y-3"><label htmlFor={id + "-rename"} className="text-sm text-ink-2">{t.name}</label><input ref={renameInput} id={id + "-rename"} name="serviceAccountRename" autoComplete="off" maxLength={200} value={rename.name} onChange={event => setRename({ id: account.id, name: event.target.value })} className={field} aria-invalid={feedback?.where === "rename" || undefined} /><p className="text-xs text-ink-2">{t.nameHelp}</p><div className="flex flex-wrap gap-2"><Button type="submit" disabled={!validName(rename.name.trim())}>{t.save}</Button><Button variant="secondary" onClick={closeForm}>{t.cancel}</Button></div></fieldset>
        </form>}
        <Button variant="secondary" disabled={blocked || !!rename || !!issueFor} aria-expanded={openID === account.id} aria-controls={id + "-credentials-" + account.id} onClick={event => showCredentials(account, event.currentTarget)}>{openID === account.id ? t.hide : t.view}</Button>
        {openID === account.id && <div id={id + "-credentials-" + account.id} className="space-y-4 border-t border-line pt-4">
          {!credentials && feedback?.where !== "credentials" && <p role="status" className="text-sm text-ink-2">{t.loading}</p>}
          {credentials && <>
            {!account.disabled && <Button variant="secondary" disabled={blocked || !!rename || !!issueFor} onClick={event => { returnFocus.current = event.currentTarget; setIssueFor(account.id); setSelected({}); setDays("30"); setFeedback(null); }}>{t.issue}</Button>}
            {issueFor === account.id && <form aria-label={t.issue} onSubmit={event => { event.preventDefault(); if (!canIssue || blocked) return; void run(() => accountRequest<Issued>(locale, `${base}/${encodeURIComponent(account.id)}/credentials`, "POST", { scopes, packages: entries.map(([packageID, permission]) => ({ packageID, permission })), expiresAt: expiry(days) }), value => receiveCredential(value, account, false), "issue", t.issued); }}>
              <fieldset disabled={blocked} className="min-w-0 space-y-4"><p className="text-sm leading-relaxed text-ink-2">{t.issueHelp}</p>
                {lifetime}
                <fieldset className="min-w-0 space-y-3"><legend className="mb-3 font-semibold text-ink">{t.packages}</legend>
                  {packageState === "loading" ? <p role="status" className="text-sm text-ink-2">{t.packagesLoading}</p> : packageState === "error" ? <div><p role="alert" className="text-sm text-ink-2">{t.packagesFailed}</p><Button variant="secondary" onClick={() => void onReloadPackages()}>{t.reloadPackages}</Button></div> : packages.length === 0 ? <p className="text-sm text-ink-2">{t.noPackages}</p> : packages.map(pkg => <div key={pkg.id} className="min-w-0 space-y-2 rounded-lg border border-line p-3">
                    <div className="flex min-w-0 flex-wrap items-center gap-3"><label className="flex min-h-11 min-w-0 flex-[1_1_200px] items-center gap-3"><input type="checkbox" checked={!!selected[pkg.id]} onChange={event => setSelected(previous => { const next = { ...previous }; if (event.target.checked) next[pkg.id] = "read"; else delete next[pkg.id]; return next; })} className="size-4 shrink-0 accent-accent" /><span translate="no" className="break-all text-sm text-ink">{pkg.scope}.{pkg.name}</span></label>
                      {selected[pkg.id] && <Select locale={locale} label={`${t.packages}: ${pkg.scope}.${pkg.name}`} value={selected[pkg.id]} onValueChange={value => setSelected(previous => ({ ...previous, [pkg.id]: value as Permission }))} options={levels.map(value => ({ value, label: t[value] }))} className="w-full min-w-0 sm:max-w-48" />}
                    </div>
                    <Link href={`/${locale}/dashboard/packages/${encodeURIComponent(pkg.scope)}/${encodeURIComponent(pkg.name)}?org=${encodeURIComponent(orgID)}`} target="_blank" rel="noopener noreferrer" className="inline-flex min-h-11 items-center text-sm font-semibold text-accent-ink">{t.manageGrants} ↗</Link>
                  </div>)}
                </fieldset>
                <p className="text-xs leading-relaxed text-ink-2">{entries.length}/128 · {t.selectionHelp}</p>
                {scopes.length > 0 && <p className="break-words text-sm text-ink-2">{t.scopes}: <code translate="no">{scopes.join(", ")}</code></p>}
                <div className="flex flex-wrap gap-2"><Button type="submit" disabled={!canIssue}>{t.issue}</Button><Button variant="secondary" onClick={closeForm}>{t.cancel}</Button></div>
              </fieldset>
            </form>}
            {credentials.length === 0 && <p className="text-sm text-ink-2">{t.noCredentials}</p>}
            {credentials.map(credential => {
              const expired = !credential.expiresAt || !Number.isFinite(Date.parse(credential.expiresAt)) || Date.parse(credential.expiresAt) <= Date.now();
              const status = credential.revokedAt ? t.revoked : expired ? t.expired : account.disabled ? t.suspended : credential.hasSuccessor ? t.rotated : t.active;
              return <div key={credential.id} role="group" aria-label={t.credentialID + ": " + credential.id} className="min-w-0 space-y-3 rounded-lg border border-line p-4">
                <p className="break-all text-sm font-semibold text-ink">{t.credentialID}: <span translate="no">{credential.id}</span></p><p className="text-sm text-ink-2">{status}</p>
                <p className="text-xs leading-relaxed text-ink-2">{t.expires}: {dates(credential.expiresAt)}<br />{t.lastUsed}: {credential.lastUsedAt ? dates(credential.lastUsedAt) : t.never}</p>
                <p className="break-words text-xs text-ink-2"><code translate="no">{credential.scopes.join(", ")}</code></p>
                <ul className="space-y-1 text-sm text-ink-2">{credential.packages.map(cap => { const pkg = packages.find(item => item.id === cap.packageID); return <li key={cap.packageID} className="break-all"><span translate="no">{pkg ? `${pkg.scope}.${pkg.name}` : cap.packageID}</span> · {t[cap.permission]}</li>; })}</ul>
                <div className="flex flex-wrap gap-2"><Button variant="secondary" disabled={blocked || !!rename || !!issueFor || account.disabled || !!credential.revokedAt || expired || credential.hasSuccessor || credential.packages.length === 0} onClick={event => confirm({ kind: "rotate", account, credential, trigger: event.currentTarget })}>{t.rotate}</Button>
                  <Button variant="secondary" disabled={busy || needsRefresh || !!confirmation || !!credential.revokedAt || !!rename || !!issueFor} onClick={event => confirm({ kind: "revoke", account, credential, trigger: event.currentTarget })}>{t.revoke}</Button></div>
              </div>;
            })}
          </>}
        </div>}
        {confirmation?.account.id === account.id && <div ref={confirmationPanel} role="alertdialog" aria-label={confirmation.kind === "rotate" ? t.rotate : confirmation.kind === "revoke" ? t.revoke : confirmation.kind === "suspend" ? t.suspend : t.reactivate} className="space-y-4 border-t border-line pt-4" onKeyDown={event => { if (event.key === "Escape" && !busy) { event.preventDefault(); event.stopPropagation(); cancelConfirmation(); } }}>
          <p className="break-words text-sm leading-relaxed text-ink">{confirmation.kind === "rotate" ? t.rotateHelp : confirmation.kind === "revoke" && "credential" in confirmation ? t.revokeHelp.replace("{id}", confirmation.credential.id) : (confirmation.kind === "suspend" ? t.suspendHelp : t.reactivateHelp).replace("{name}", account.name)}</p>
          {confirmation.kind === "rotate" && <fieldset disabled={busy || needsRefresh} className="min-w-0 space-y-4">{lifetime}<div><label htmlFor={id + "-overlap"} className="mb-2 block text-sm text-ink-2">{t.overlap}</label><Select id={id + "-overlap"} locale={locale} label={t.overlap} value={overlap} onValueChange={setOverlap} options={[{ value: "0", label: t.overlapNone }, { value: "3600", label: t.overlapHour }, { value: "86400", label: t.overlapDay }]} className="w-full" /></div></fieldset>}
          <div className="flex flex-wrap gap-2"><Button variant="secondary" disabled={busy} onClick={cancelConfirmation}>{t.cancel}</Button><Button disabled={busy || needsRefresh} onClick={confirmAction}>{confirmation.kind === "rotate" ? t.rotate : confirmation.kind === "revoke" ? t.revoke : confirmation.kind === "suspend" ? t.suspend : t.reactivate}</Button></div>
        </div>}
      </Card>)}
    </>}
  </section>;
}
