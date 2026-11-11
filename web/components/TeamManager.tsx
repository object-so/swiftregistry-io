"use client";

import { useEffect, useId, useRef, useState } from "react";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import type { components } from "@/lib/api/management";
import { Button } from "./Button";
import { Select } from "./Select";
import { useOrganizationDraft } from "./OrganizationDraft";

type Team = components["schemas"]["Team"];
type TeamMember = components["schemas"]["TeamMember"];
type Member = components["schemas"]["MemberListing"];
export interface TeamManagementLabels {
  title: string; sub: string; name: string; nameHelp: string; create: string; rename: string;
  save: string; cancel: string; delete: string; deleteConfirm: string; deleteImpact: string;
  removeConfirm: string; removeImpact: string; viewMembers: string; hideMembers: string;
  addMember: string; member: string; remove: string; empty: string; noMembers: string;
  noCandidates: string; loading: string; saving: string; saved: string; error: string;
  retry: string; unavailable: string; reload: string; invalidName: string; nameTaken: string; rejoinHelp: string;
}

function validName(name: string) {
  return name.trim() === name && [...name].length > 0 && [...name].length <= 100 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(name);
}

export function TeamManager({ locale, orgID, initial, members, labels: t, headingID }: {
  locale: string; orgID: string; initial: Team[]; members: Member[]; labels: TeamManagementLabels; headingID?: string;
}) {
  const id = useId(), heading = useRef<HTMLHeadingElement>(null), nameInput = useRef<HTMLInputElement>(null);
  const editInput = useRef<HTMLInputElement>(null), confirmationPanel = useRef<HTMLDivElement>(null);
  const section = useRef<HTMLElement>(null);
  const nextFocus = useRef<HTMLElement | null>(null);
  const returnFocus = useRef<HTMLButtonElement | null>(null), alive = useRef(true), pending = useRef(false);
  const [teams, setTeams] = useState(initial), [name, setName] = useState("");
  const [edit, setEdit] = useState<{ id: string; name: string } | null>(null);
  const [expanded, setExpanded] = useState<string | null>(null), [rows, setRows] = useState<TeamMember[] | null>(null);
  const [selected, setSelected] = useState("");
  const [confirmation, setConfirmation] = useState<{ team: Team; member?: TeamMember } | null>(null);
  const [busy, setBusy] = useState(false), [unavailable, setUnavailable] = useState(false);
  const [reading, setReading] = useState(false);
  const [error, setError] = useState(""), [validation, setValidation] = useState<"create" | "rename" | null>(null), [message, setMessage] = useState("");
  const [retry, setRetry] = useState<(() => void) | null>(null);
  const base = `/api/orgs/${orgID}/teams`;
  const titleID = headingID ?? id + "-heading";
  useOrganizationDraft(busy || name !== "" || edit !== null || confirmation !== null || selected !== "");
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useEffect(() => { if (confirmation) confirmationPanel.current?.querySelector("button")?.focus(); }, [confirmation]);
  useEffect(() => {
    if (!busy && nextFocus.current) {
      const active = document.activeElement;
      if (!active || active === document.body || section.current?.contains(active)) {
        (nextFocus.current.isConnected && !nextFocus.current.matches(":disabled") ? nextFocus.current : heading.current)?.focus();
      }
      nextFocus.current = null;
    }
  }, [busy, confirmation, edit?.id]);
  useEffect(() => { if (edit) editInput.current?.focus(); }, [edit?.id]);
  useEffect(() => { if (validation && !busy) (validation === "rename" ? editInput : nameInput).current?.focus(); }, [validation, busy]);

  function closeConfirmation() {
    setConfirmation(null);
    nextFocus.current = returnFocus.current?.isConnected ? returnFocus.current : heading.current;
  }
  function clearFeedback() { setError(""); setMessage(""); setRetry(null); setValidation(null); }
  async function run<T,>(request: () => Promise<T>, success: (value: T) => void, loading = false, field: "create" | "rename" | null = null) {
    if (pending.current) return;
    const active = document.activeElement;
    if (active instanceof HTMLElement && section.current?.contains(active)) nextFocus.current = active;
    pending.current = true; setBusy(true); setReading(loading); setError(""); setMessage(""); setValidation(null); setRetry(null);
    try {
      const result = await request();
      if (alive.current) { success(result); setMessage(loading ? "" : t.saved); }
    } catch (failure) {
      if (!alive.current) return;
      if (failure instanceof ApiError && [401, 403, 404].includes(failure.status)) {
        setUnavailable(true); setTeams([]); setRows(null); setExpanded(null); setName(""); setEdit(null); setConfirmation(null); setSelected("");
      } else if (failure instanceof ApiError && [409, 422].includes(failure.status)) {
        setError(failure.status === 409 ? t.nameTaken : t.invalidName); setValidation(field);
      } else { setError(t.error); setRetry(() => () => { void run(request, success, loading, field); }); }
    } finally { pending.current = false; if (alive.current) { setBusy(false); setReading(false); } }
  }
  function create(event: React.FormEvent) {
    event.preventDefault();
    if (!validName(name)) { setError(t.invalidName); setValidation("create"); nameInput.current?.focus(); return; }
    void run(() => accountRequest<Team>(locale, base, "POST", { name }), team => {
      setTeams(previous => [...previous, team]); setName(""); nextFocus.current = nameInput.current;
    }, false, "create");
  }
  function rename(event: React.FormEvent) {
    event.preventDefault();
    if (!edit) return;
    if (!validName(edit.name)) { setError(t.invalidName); setValidation("rename"); editInput.current?.focus(); return; }
    void run(() => accountRequest<Team>(locale, `${base}/${edit.id}`, "PATCH", { name: edit.name }), team => {
      setTeams(previous => previous.map(item => item.id === team.id ? team : item)); setEdit(null); nextFocus.current = heading.current;
    }, false, "rename");
  }
  function view(teamID: string) {
    setSelected(""); setRows(null);
    if (expanded === teamID) { setExpanded(null); return; }
    setExpanded(teamID);
    void run(() => accountRequest<TeamMember[]>(locale, `${base}/${teamID}/members`), setRows, true);
  }
  function confirm() {
    if (!confirmation) return;
    const { team, member } = confirmation;
    const path = member ? `${base}/${team.id}/members/${member.membershipID}` : `${base}/${team.id}`;
    void run(() => accountRequest(locale, path, "DELETE"), () => {
      if (member) setRows(previous => previous?.filter(item => item.membershipID !== member.membershipID) ?? null);
      else { setTeams(previous => previous.filter(item => item.id !== team.id)); setEdit(previous => previous?.id === team.id ? null : previous); if (expanded === team.id) { setExpanded(null); setRows(null); setSelected(""); } }
      closeConfirmation();
    });
  }
  const candidates = members.filter(member => !rows?.some(row => row.userID === member.userID));
  const field = "mt-2 block min-h-11 w-full rounded-lg border border-line bg-canvas px-3 py-2 text-sm text-ink";

  return <section ref={section} className="mt-8 space-y-4" aria-labelledby={titleID}>
    <div><h2 ref={heading} id={titleID} tabIndex={-1} className="scroll-mt-20 text-lg font-semibold text-ink">{t.title}</h2><p className="mt-2 text-sm text-ink-2">{t.sub}</p></div>
    <p role="status" className="text-sm text-ink-2">{busy ? reading ? t.loading : t.saving : message}</p>
    {unavailable ? <div role="alert" className="rounded-[14px] border border-line bg-surface p-6"><p>{t.unavailable}</p><Button variant="secondary" className="mt-4 min-h-11" onClick={() => window.location.reload()}>{t.reload}</Button></div> : <>
      {error && <div role="alert" id={id + "-error"} className="text-sm text-ink-2">{error}{retry && <Button variant="ghost" className="ml-2 min-h-11" disabled={busy} onClick={retry}>{t.retry}</Button>}</div>}
      <fieldset disabled={busy} className="min-w-0 space-y-4" aria-busy={busy}>
        <form onSubmit={create} className="rounded-[14px] border border-line bg-surface p-6">
          <label htmlFor={id + "-name"} className="text-sm text-ink-2">{t.name}</label>
          <div className="mt-2 flex flex-wrap items-start gap-3"><input ref={nameInput} id={id + "-name"} value={name} onChange={event => { setName(event.target.value); clearFeedback(); }} required maxLength={200} aria-describedby={id + "-help" + (validation === "create" ? " " + id + "-error" : "")} aria-invalid={validation === "create" || undefined} className={field + " !mt-0 min-w-0 flex-1 basis-48"} /><Button type="submit" className="min-h-11">{t.create}</Button></div>
          <p id={id + "-help"} className="mt-3 text-xs text-ink-2">{t.nameHelp}</p>
        </form>
        {teams.length === 0 && <p className="rounded-[14px] border border-line bg-surface p-6 text-sm text-ink-2">{t.empty}</p>}
        {teams.map(team => <article key={team.id} className="rounded-[14px] border border-line bg-surface p-6">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <button type="button" className="min-h-11 min-w-0 basis-full text-left text-sm font-semibold text-ink [overflow-wrap:anywhere] sm:basis-0 sm:flex-1" aria-expanded={expanded === team.id} onClick={() => view(team.id)}>{team.name}<span className="mt-1 block text-xs font-normal text-ink-2">{expanded === team.id ? t.hideMembers : t.viewMembers}</span></button>
            <div className="flex flex-wrap gap-2"><Button variant="secondary" className="min-h-11" onClick={() => { setEdit({ id: team.id, name: team.name }); clearFeedback(); }}>{t.rename}</Button><Button variant="ghost" className="min-h-11" onClick={event => { clearFeedback(); returnFocus.current = event.currentTarget; setConfirmation({ team }); }}>{t.delete}</Button></div>
          </div>
          {edit?.id === team.id && <form onSubmit={rename} className="mt-4 space-y-3"><label className="block text-sm text-ink-2">{t.name}<input ref={editInput} value={edit.name} onChange={event => { setEdit({ ...edit, name: event.target.value }); clearFeedback(); }} required maxLength={200} aria-describedby={validation === "rename" ? id + "-error" : undefined} aria-invalid={validation === "rename" || undefined} className={field} /></label><div className="flex gap-2"><Button type="submit" className="min-h-11">{t.save}</Button><Button variant="secondary" className="min-h-11" onClick={() => { setEdit(null); clearFeedback(); nextFocus.current = heading.current; }}>{t.cancel}</Button></div></form>}
          {expanded === team.id && <div className="mt-4 space-y-4 border-t border-line pt-4">
            {rows === null ? <p className="text-sm text-ink-2">{busy ? t.loading : t.error}</p> : <>
              {rows.length === 0 && <p className="text-sm text-ink-2">{t.noMembers}</p>}
              <ul className="divide-y divide-line">{rows.map(member => <li key={member.membershipID} className="flex flex-wrap items-center justify-between gap-3 py-3 text-sm"><span className="min-w-0 flex-1 [overflow-wrap:anywhere]"><span className="block font-semibold text-ink">{member.name}</span><span className="text-xs text-ink-2">{member.email}</span></span><Button variant="ghost" className="min-h-11" onClick={event => { clearFeedback(); returnFocus.current = event.currentTarget; setConfirmation({ team, member }); }}>{t.remove}</Button></li>)}</ul>
              {candidates.length === 0 ? <p className="text-sm text-ink-2">{t.noCandidates}</p> : <form className="flex flex-wrap items-end gap-3" onSubmit={event => {
                event.preventDefault(); if (!selected) return;
                const user = members.find(item => item.userID === selected); if (!user) return;
                void run(async () => { await accountRequest(locale, `${base}/${team.id}/members`, "POST", { userID: user.userID }); return accountRequest<TeamMember[]>(locale, `${base}/${team.id}/members`); }, result => { setRows(result); setSelected(""); nextFocus.current = document.getElementById(id + "-member") ?? heading.current; });
              }}><div className="min-w-0 flex-1 basis-48"><label htmlFor={id + "-member"} className="block text-sm text-ink-2">{t.member}</label><Select id={id + "-member"} locale={locale} label={t.member} value={selected} onValueChange={value => { setSelected(value); clearFeedback(); }} placeholder={t.member} className="mt-2 min-h-11 w-full" options={candidates.map(member => ({ value: member.userID, label: `${member.name} · ${member.email}` }))} /></div><Button type="submit" className="min-h-11" disabled={!selected}>{t.addMember}</Button></form>}
            </>}
          </div>}
        </article>)}
        {confirmation && <div ref={confirmationPanel} className="rounded-[14px] border border-line bg-surface p-6" role="group" aria-label={confirmation.member ? t.remove : t.delete} onKeyDown={event => { if (event.key === "Escape") { event.stopPropagation(); closeConfirmation(); } }}>
          <p className="text-sm font-semibold text-ink">{(confirmation.member ? t.removeConfirm : t.deleteConfirm).replace("{name}", confirmation.member?.name ?? confirmation.team.name)}</p><p className="mt-2 text-sm text-ink-2">{confirmation.member ? t.removeImpact : t.deleteImpact}</p><div className="mt-4 flex flex-wrap gap-2"><Button className="min-h-11" onClick={confirm}>{confirmation.member ? t.remove : t.delete}</Button><Button variant="secondary" className="min-h-11" onClick={closeConfirmation}>{t.cancel}</Button></div>
        </div>}
      </fieldset>
      <p className="text-xs text-ink-2">{t.rejoinHelp}</p>
    </>}
  </section>;
}
