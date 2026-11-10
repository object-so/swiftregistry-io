"use client";
import { useState } from "react";
import { ConfirmationDialog } from "./ConfirmationDialog";
import { useOrganizationDraft } from "./OrganizationDraft";
import { useRouter } from "next/navigation";
import { ApiError } from "@/lib/api/client";
import { accountRequest, type AccountStatus } from "@/lib/api/account";
import { registerPasskey } from "@/lib/auth/passkeys";
import { Button } from "./Button";

const inputClass = "mt-2 w-full rounded-lg border border-line bg-canvas px-3 py-2.5 text-sm text-ink";
const panelClass = "rounded-2xl border border-line bg-surface p-5";
type Labels = Record<string, string>;

export function AccountSettings({ locale, user, initial, labels: t }: { locale: string; user: { name: string; email: string }; initial: AccountStatus; labels: Labels }) {
  const router = useRouter();
  const [status, setStatus] = useState(initial);
  const [busy, setBusy] = useState(false), [message, setMessage] = useState(""), [failed, setFailed] = useState(false);
  const [uri, setURI] = useState(""), [codes, setCodes] = useState<string[]>([]);
  const [totpPassword, setTOTPPassword] = useState("");
  const [deleting, setDeleting] = useState(false);
  const [signedOut, setSignedOut] = useState(false);
  const [dirtyForms, setDirtyForms] = useState(new Set<HTMLFormElement>());
  useOrganizationDraft(busy || dirtyForms.size > 0 || totpPassword !== "" || uri !== "" || codes.length > 0 || deleting);
  async function run(action: () => Promise<void>) {
    setBusy(true); setMessage(""); setFailed(false);
    try { await action(); }
    catch (error) { setFailed(true); setMessage(error instanceof ApiError && error.status === 409 ? t.conflict : t.error); }
    finally { setBusy(false); }
  }
  function submit(event: React.FormEvent<HTMLFormElement>, action: (data: FormData) => Promise<void>) {
    event.preventDefault(); const form = event.currentTarget, data = new FormData(form);
    void run(async () => {
      await action(data);
      if (JSON.stringify([...new FormData(form)]) === JSON.stringify([...data])) {
        if (form.querySelector("input[type=password]")) form.reset();
        setDirtyForms(previous => { const next = new Set(previous); next.delete(form); return next; });
      }
    });
  }
  async function refreshStatus() { setStatus(await accountRequest<AccountStatus>(locale, "/api/account")); }
  return <div className="mt-6 max-w-3xl space-y-4" onChange={event => {
    const form = (event.target as HTMLElement).closest("form");
    if (!form || form.closest("dialog")) return;
    const changed = [...form.elements].some(element => element instanceof HTMLInputElement && !element.readOnly && element.value !== element.defaultValue);
    setDirtyForms(previous => { const next = new Set(previous); if (changed) next.add(form); else next.delete(form); return next; });
  }}>
    {message && <p role={failed ? "alert" : "status"} className="text-sm text-ink-2">{message}</p>}
    {signedOut && <p role="status" className={panelClass}>{t.relogin} <a href={`/${locale}/login`} className="text-accent-ink underline">{t.login}</a></p>}
    {!signedOut && <>
      <form className={panelClass} onSubmit={event => submit(event, async data => { await accountRequest(locale, "/api/account", "PATCH", { name: data.get("name") }); setMessage(t.saved); router.refresh(); })}>
        <h2 className="font-semibold text-ink">{t.profile}</h2>
        <p className="mt-1 break-all font-mono text-xs text-ink-3">{user.email}</p>
        <label className="mt-4 block text-xs text-ink-2">{t.name}<input name="name" autoComplete="name" defaultValue={user.name} maxLength={100} required className={inputClass} /></label>
        <Button type="submit" disabled={busy} className="mt-4">{t.save}</Button>
      </form>
      <form className={panelClass} onSubmit={event => submit(event, async data => { await accountRequest(locale, "/api/account/password", "POST", { current: data.get("current"), new: data.get("new") }); setMessage(t.passwordSaved); })}>
        <h2 className="font-semibold text-ink">{t.password}</h2>
        <div className="mt-4 grid gap-4 sm:grid-cols-2"><label className="text-xs text-ink-2">{t.currentPassword}<input name="current" type="password" autoComplete="current-password" required className={inputClass} /></label><label className="text-xs text-ink-2">{t.newPassword}<input name="new" type="password" autoComplete="new-password" minLength={12} required className={inputClass} /></label></div>
        <Button type="submit" disabled={busy} className="mt-4">{t.changePassword}</Button>
      </form>
      <section className={panelClass} aria-label={t.totp}>
        <h2 className="font-semibold text-ink">{t.totp}</h2><p className="mt-2 text-sm text-ink-3">{status.totpEnabled ? t.enabled : t.disabled}</p>
        {!status.totpEnabled && <label className="mt-4 block text-xs text-ink-2">{t.currentPassword}<input aria-label={`${t.totp}: ${t.currentPassword}`} type="password" autoComplete="current-password" value={totpPassword} onChange={event => setTOTPPassword(event.target.value)} required className={inputClass} /></label>}
        {!status.totpEnabled && !uri && <Button disabled={busy} className="mt-4" onClick={() => run(async () => { const result = await accountRequest<{ otpauthURI: string }>(locale, "/api/account/totp/setup", "POST", { currentPassword: totpPassword }); setURI(result.otpauthURI); })}>{t.setup}</Button>}
        {uri && <div className="mt-4"><p className="text-sm text-ink-2">{t.setupHelp}</p><a href={uri} className="mt-3 block break-all font-mono text-xs text-accent-ink">{uri}</a>
          <form onSubmit={event => submit(event, async data => { const result = await accountRequest<{ recoveryCodes: string[] }>(locale, "/api/account/totp/confirm", "POST", { code: data.get("code"), currentPassword: totpPassword }); setTOTPPassword(""); setCodes(result.recoveryCodes); setURI(""); setStatus(previous => ({ ...previous, totpEnabled: true })); setSignedOut(true); })} className="mt-4">
            <label className="text-xs text-ink-2">{t.code}<input name="code" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" required className={inputClass} /></label><Button type="submit" disabled={busy} className="mt-4">{t.confirm}</Button>
          </form>
        </div>}
        {status.totpEnabled && <form onSubmit={event => submit(event, async data => { await accountRequest(locale, "/api/account/totp", "DELETE", { password: data.get("password"), code: data.get("code") }); await refreshStatus(); setMessage(t.saved); })} className="mt-4 space-y-3">
          <label className="block text-xs text-ink-2">{t.currentPassword}<input name="password" type="password" autoComplete="current-password" required className={inputClass} /></label>
          <label className="block text-xs text-ink-2">{t.code}<input name="code" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" required className={inputClass} /></label>
          <Button type="submit" disabled={busy}>{t.disable}</Button>
        </form>}
      </section>
      <section className={panelClass} aria-label={t.passkeys}>
        <h2 className="font-semibold text-ink">{t.passkeys}</h2>
        <ul className="mt-3 divide-y divide-line">{status.passkeys.map(key => <li className="flex items-center justify-between gap-3 py-3 text-sm" key={key.id}><span className="min-w-0 break-words text-ink-2">{key.name}</span><button disabled={busy} onClick={() => run(async () => { await accountRequest(locale, `/api/account/passkeys/${key.id}`, "DELETE"); await refreshStatus(); })} className="text-accent-ink">{t.remove}</button></li>)}</ul>
        {status.passkeys.length === 0 && <p className="text-sm text-ink-3">{t.noPasskeys}</p>}
        <form className="mt-4" onSubmit={event => submit(event, async data => { await registerPasskey(locale, String(data.get("name")), String(data.get("currentPassword"))); await refreshStatus(); setMessage(t.saved); })}>
          <label className="block text-xs text-ink-2">{t.currentPassword}<input name="currentPassword" type="password" autoComplete="current-password" required className={inputClass} /></label>
          <label className="text-xs text-ink-2">{t.passkeyName}<input name="name" required maxLength={100} className={inputClass} /></label><Button type="submit" disabled={busy} className="mt-4">{t.addPasskey}</Button>
        </form>
      </section>
      <section className="rounded-2xl border border-error/25 bg-surface p-5">
        <h2 className="font-semibold text-error">{t.deleteAccount}</h2><p className="mt-2 text-xs text-ink-3">{t.deleteHelp}</p>
        {!deleting && <button className="mt-4 rounded-lg border border-error px-4 py-2 text-sm text-error" onClick={() => setDeleting(true)}>{t.deleteAccount}</button>}
        {deleting && <ConfirmationDialog label={t.deleteConfirm} onCancel={() => setDeleting(false)}><form className="mt-4" onSubmit={event => submit(event, async data => { await accountRequest(locale, "/api/account", "DELETE", { password: data.get("password") }); router.replace(`/${locale}/login`); router.refresh(); })}>
          <p className="text-sm text-ink">{t.deleteConfirm}</p><label className="mt-3 block text-xs text-ink-2">{t.currentPassword}<input autoFocus name="password" type="password" autoComplete="current-password" required className={inputClass} /></label>
          <div className="mt-4 flex flex-wrap gap-3"><Button type="submit" disabled={busy}>{t.confirmDelete}</Button><button type="button" disabled={busy} onClick={() => setDeleting(false)} className="text-sm text-ink-2">{t.cancel}</button></div>
        </form></ConfirmationDialog>}
      </section>
    </>}
    {codes.length > 0 && <section className={panelClass} aria-label={t.recoveryCodes}><h2 className="font-semibold text-ink">{t.recoveryCodes}</h2><p className="mt-2 text-sm text-ink-2">{t.recoveryHelp}</p><ul className="mt-4 space-y-2 font-mono text-xs text-ink">{codes.map(code => <li className="break-all" key={code}>{code}</li>)}</ul><button className="mt-4 text-sm text-accent-ink" onClick={() => setCodes([])}>{t.hideCodes}</button></section>}
  </div>;
}

export function OrganizationSettings({ locale, org, labels: t }: { locale: string; org: { id: string; name: string; slug: string }; labels: Labels }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false), [error, setError] = useState(""), [saved, setSaved] = useState(false), [deleting, setDeleting] = useState(false);
  const [name, setName] = useState(org.name), [savedName, setSavedName] = useState(org.name);
  useOrganizationDraft(busy || deleting || name !== savedName);
  async function submit(event: React.FormEvent<HTMLFormElement>, remove: boolean) {
    event.preventDefault(); const data = new FormData(event.currentTarget);
    setBusy(true); setError(""); setSaved(false);
    try { await accountRequest(locale, `/api/orgs/${org.id}`, remove ? "DELETE" : "PATCH", remove ? { confirmSlug: data.get("confirmSlug") } : { name: data.get("name") });
      if (remove) router.replace(`/${locale}/dashboard`); else { setSaved(true); setSavedName(String(data.get("name"))); }
      router.refresh();
    } catch (err) { setError(err instanceof ApiError && err.status === 409 ? t.conflict : t.error); } finally { setBusy(false); }
  }
  return <div className="mt-6 max-w-3xl space-y-4">
    {error && <p role="alert" className="text-sm text-error">{error}</p>}{saved && <p role="status" className="text-sm text-ink-2">{t.saved}</p>}
    <form className={panelClass} onSubmit={event => submit(event, false)}><h2 className="font-semibold text-ink">{t.profile}</h2><div className="mt-4 grid gap-4 sm:grid-cols-2"><label className="text-xs text-ink-2">{t.name}<input name="name" value={name} onChange={event => setName(event.target.value)} required maxLength={100} className={inputClass} /></label><label className="text-xs text-ink-2">{t.slug}<input value={org.slug} readOnly className={inputClass + " font-mono text-ink-3"} /></label></div><Button type="submit" disabled={busy} className="mt-4">{t.save}</Button></form>
    <section className="rounded-2xl border border-error/25 bg-surface p-5"><h2 className="font-semibold text-error">{t.danger}</h2><p className="mt-2 text-sm text-ink-2">{t.deleteHelp}</p>
      {!deleting && <button className="mt-4 rounded-lg border border-error px-4 py-2 text-sm text-error" onClick={() => setDeleting(true)}>{t.deleteOrg}</button>}
      {deleting && <ConfirmationDialog label={t.deleteConfirm} onCancel={() => setDeleting(false)}><form onSubmit={event => submit(event, true)} className="mt-4"><label className="text-xs text-ink-2">{t.deleteConfirm}<input autoFocus name="confirmSlug" required pattern={org.slug} className={inputClass} /></label><div className="mt-4 flex gap-3"><Button type="submit" disabled={busy}>{t.confirmDelete}</Button><button type="button" disabled={busy} onClick={() => setDeleting(false)} className="text-sm text-ink-2">{t.cancel}</button></div></form></ConfirmationDialog>}
    </section>
  </div>;
}
