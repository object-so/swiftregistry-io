"use client";
import { Select } from "./Select";
import { useState } from "react";
import { accountRequest, type Invitation } from "@/lib/api/account";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";

export interface TeamInvitationLabels {
  invite: string; email: string; role: string; pending: string; cancel: string;
  noInvitations: string; notDelivered: string; error: string; sent: string;
  roles: { member: string; admin: string };
}
export function TeamInvitations({ locale, orgID, initial, labels: t }: { locale: string; orgID: string; initial: Invitation[]; labels: TeamInvitationLabels }) {
  const [invitations, setInvitations] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState(false);
  const [email, setEmail] = useState("");
  const [role, setRole] = useState("member");
  useOrganizationDraft(busy || email !== "" || role !== "member");
  async function invite(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget, data = new FormData(form);
    setBusy(true); setMessage(""); setError(false);
    try {
      const result = await accountRequest<{ invitation: Invitation; delivered: boolean }>(locale, `/api/orgs/${orgID}/invitations`, "POST", { email: data.get("email"), role: data.get("role"), locale });
      setInvitations(previous => [...previous.filter(item => item.email !== result.invitation.email), result.invitation]);
      setMessage(result.delivered ? t.sent : t.notDelivered); form.reset(); setEmail(""); setRole("member");
    } catch { setError(true); setMessage(t.error); } finally { setBusy(false); }
  }
  async function cancel(id: string) {
    setBusy(true); setMessage(""); setError(false);
    try { await accountRequest(locale, `/api/orgs/${orgID}/invitations/${id}`, "DELETE"); setInvitations(previous => previous.filter(item => item.id !== id)); }
    catch { setError(true); setMessage(t.error); } finally { setBusy(false); }
  }
  return <div className="mt-5 space-y-5">
    <form onSubmit={invite} className="flex flex-wrap items-end gap-3 rounded-2xl border border-line bg-surface p-5">
      <label className="min-w-0 basis-full text-xs text-ink-2 sm:basis-0 sm:flex-1">{t.email}<input name="email" type="email" required maxLength={254} value={email} onChange={event => setEmail(event.target.value)} className="mt-2 block w-full rounded-lg border border-line bg-canvas px-3 py-2 text-sm text-ink" /></label>
      <label className="text-xs text-ink-2">{t.role}<Select locale={locale} label={t.role} name="role" value={role} onValueChange={setRole} className="mt-2 block rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink" options={[{ value: "member", label: t.roles.member }, { value: "admin", label: t.roles.admin }]} /></label>
      <Button type="submit" disabled={busy}>{t.invite}</Button>
    </form>
    {message && <p role={error ? "alert" : "status"} className="text-sm text-ink-2">{message}</p>}
    <section className="overflow-hidden rounded-2xl border border-line bg-surface" aria-label={t.pending}>
      <h2 className="border-b border-line px-5 py-4 text-sm font-semibold text-ink-2">{t.pending}</h2>
      {invitations.length === 0 && <p className="p-5 text-sm text-ink-3">{t.noInvitations}</p>}
      <ul className="divide-y divide-line">{invitations.map(item => <li key={item.id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4 text-sm"><span className="min-w-0 break-all font-mono text-ink-2">{item.email}</span><span className="text-xs text-ink-3">{item.role === "admin" ? t.roles.admin : t.roles.member}</span><button type="button" disabled={busy} onClick={() => cancel(item.id)} className="text-accent-ink disabled:opacity-50">{t.cancel}</button></li>)}</ul>
    </section>
  </div>;
}
