"use client";

import { useLayoutEffect, useRef, useState } from "react";
import type { components } from "@/lib/api/management";
import { getDictionary, type Dictionary } from "@/lib/i18n";
import { validOperatorReason } from "./operatorReason";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorAction, type OperatorMe } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { Button } from "./Button";
import { Select } from "./Select";

type Role = components["schemas"]["OperatorRole"];
type Receipt = { id: string; email: string; role: Role; cancelled: boolean; unavailable?: boolean };

export function OperatorInvitations({ locale, operatorID, labels, allowedActions, roleTargets, onInvalidIdentity, onBusyChange }: {
  allowedActions?: OperatorMe["allowedActions"];
  roleTargets?: OperatorMe["roleTargets"];
  locale: string; operatorID: string; labels: Dictionary["operatorAuth"]; onInvalidIdentity: () => void; onBusyChange: (busy: boolean) => void;
}) {
  const [email, setEmail] = useState("");
  const [role, setRole] = useState<Role>("support");
  const [target, setTarget] = useState("");
  const [reasonInput, setReason] = useState<string>();
  const reason = reasonInput ?? "";
  const [targetRole, setTargetRole] = useState<Role>("support");
  const [roleUpdated, setRoleUpdated] = useState(false);
  const [changingRole, setChangingRole] = useState(false);
  const [pending, setPending] = useState(false);
  const [committing, setCommitting] = useState(false);
  const [notice, setNotice] = useState<"notFound" | "conflict" | "failed" | "canceled" | null>(null);
  const [receipts, setReceipts] = useState<Receipt[]>([]);
  const active = useRef<AbortController | null>(null);
  const submitted = useRef(false);
  const copy = labels.invitations;
  const roleCopy = labels.roleManagement;
  const canGrant = allowedActions?.includes("grantRole");
  const canRevoke = allowedActions?.includes("revokeRole");
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const canSubmitRole = uuid.test(target.trim()) && validOperatorReason(reason);

  function changeRole(kind: "grantRole" | "revokeRole") {
    if (!canSubmitRole || !allowedActions?.includes(kind)) return;
    void execute({ kind, operatorID: target.trim(), role: targetRole, reason: reason.trim() });
  }

  // Stop a pending proof in the commit that removes the controls.
  useLayoutEffect(() => () => { active.current?.abort(); active.current = null; onBusyChange(false); }, [locale, operatorID, onBusyChange]);

  function cancel() {
    if (submitted.current) return;
    active.current?.abort(); active.current = null;
    setPending(false); onBusyChange(false); setNotice("canceled");
  }

  async function execute(action: Extract<OperatorAction, { kind: "invite" | "cancelInvitation" | "grantRole" | "revokeRole" }>) {
    if (active.current) return;
    const controller = new AbortController(); active.current = controller;
    const context = { signal: controller.signal, expectedOperatorID: operatorID };
    submitted.current = false; setCommitting(false); setPending(true); onBusyChange(true); setNotice(null); setRoleUpdated(false);
    setChangingRole(action.kind === "grantRole" || action.kind === "revokeRole");
    try {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/action/options", "POST", action, context);
      controller.signal.throwIfAborted();
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, controller.signal);
      controller.signal.throwIfAborted();
      submitted.current = true; setCommitting(true);
      const result = await operatorRequest<{ invitationID?: string; operatorID?: string }>(locale, "/api/operator/auth/action", "POST", { action, locale, credential }, context);
      controller.signal.throwIfAborted();
      if (action.kind === "grantRole" || action.kind === "revokeRole") {
        if (result.operatorID?.toLowerCase() !== action.operatorID.toLowerCase()) throw new Error("Operator receipt mismatch");
        setRoleUpdated(true); setReason(undefined);
        return;
      }
      const invitationID = result.invitationID;
      if (!invitationID || !uuid.test(invitationID)) throw new Error("Invalid invitation receipt");
      if (action.kind === "invite") {
        setReceipts(current => [...current, { id: invitationID, email: action.email, role: action.role, cancelled: false }]); setEmail("");
      } else {
        if (result.invitationID !== action.invitationID) throw new Error("Invitation receipt mismatch");
        setReceipts(current => current.map(receipt => receipt.id === action.invitationID ? { ...receipt, cancelled: true } : receipt));
      }
    } catch (error) {
      if (!controller.signal.aborted) {
        if (error instanceof ApiError && [401, 403].includes(error.status)) onInvalidIdentity();
        else if (submitted.current && error instanceof ApiError && error.status === 404) setNotice("notFound");
        else if (submitted.current && error instanceof ApiError && error.status === 409) {
          if (action.kind === "cancelInvitation") {
            setReceipts(current => current.map(receipt => receipt.id === action.invitationID ? { ...receipt, unavailable: true } : receipt));
          }
          setNotice("conflict");
        }
        else setNotice(!submitted.current && error instanceof DOMException && error.name === "NotAllowedError" ? "canceled" : "failed");
      }
    } finally {
      if (active.current === controller) { active.current = null; if (!controller.signal.aborted) { setPending(false); onBusyChange(false); } }
    }
  }

  return <section aria-labelledby="operator-invitations-title" aria-busy={pending} className="flex flex-col gap-5 border-t border-line pt-6">
    <div className="flex flex-col gap-2"><h2 id="operator-invitations-title" className="text-lg font-bold text-ink">{copy.title}</h2><p className="text-[13px] leading-relaxed text-ink-2">{copy.body}</p></div>
    {notice && !changingRole && <p role="alert" className="rounded-[10px] border border-line p-4 text-[13px] leading-relaxed text-ink-2">{copy[notice]}</p>}
    <form onSubmit={event => { event.preventDefault(); void execute({ kind: "invite", email: email.trim().toLowerCase(), role }); }}>
      <fieldset disabled={pending} className="flex min-w-0 flex-col gap-4">
        <label htmlFor="operator-invite-email" className="flex flex-col gap-2 text-[13px] font-semibold text-ink">{copy.email}
          <input id="operator-invite-email" type="email" autoComplete="off" required maxLength={254} value={email} onChange={event => setEmail(event.target.value)}
            className="min-h-12 rounded-[10px] border border-line bg-bg px-4 text-ink focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent" />
        </label>
        <Select label={copy.role} locale={locale} value={role} disabled={pending} onValueChange={value => setRole(value as Role)}
          options={(Object.keys(labels.roles) as Role[]).map(value => ({ value, label: labels.roles[value] }))} />
        <Button type="submit" className="min-h-12 self-start rounded-[10px]" disabled={pending || !email.trim()}>{pending ? copy.pending : copy.submit}</Button>
      </fieldset>
    </form>
    {(canGrant || canRevoke) && <fieldset disabled={pending} className="flex min-w-0 flex-col gap-4 pt-5">
      <legend className="w-full border-t border-line pt-5 text-lg font-bold text-ink">{roleCopy.title}</legend>
      {roleTargets && roleTargets.length > 0 && <Select label={roleCopy.target} locale={locale}
        value={roleTargets.some(value => value.id === target) ? target : ""}
        disabled={pending} onValueChange={setTarget}
        options={roleTargets.map(({ id, email }) => ({ value: id, label: email }))} />}
      <label className="flex flex-col gap-2 text-sm text-ink">{roleCopy.operatorID}
        <input value={target} onChange={event => setTarget(event.target.value)} maxLength={36}
          className="min-h-12 rounded-[10px] border border-line bg-bg px-4 text-ink" />
      </label>
      <Select label={roleCopy.role} locale={locale} value={targetRole} disabled={pending} onValueChange={value => setTargetRole(value as Role)}
        options={(Object.keys(labels.roles) as Role[]).map(value => ({ value, label: labels.roles[value] }))} />
      <label className="flex flex-col gap-2 text-sm text-ink">{roleCopy.reason}
        <input value={reason} onChange={event => setReason(event.target.value)} maxLength={500}
          className="min-h-12 rounded-[10px] border border-line bg-bg px-4 text-ink" />
      </label>
      {reasonInput !== undefined && !validOperatorReason(reason) && <p role="alert">{getDictionary(locale).operatorAuth.reasonInvalid}</p>}
      <div className="flex flex-wrap gap-2">
        {canGrant && <Button disabled={pending || !canSubmitRole} onClick={() => changeRole("grantRole")}>{roleCopy.grant}</Button>}
        {canRevoke && <Button variant="secondary" disabled={pending || !canSubmitRole} onClick={() => changeRole("revokeRole")}>{roleCopy.revoke}</Button>}
      </div>
      {roleUpdated && <p role="status" className="text-sm text-ink-2">{roleCopy.updated}</p>}
      {notice && changingRole && <p role="alert" className="text-sm text-ink-2">{roleCopy[notice]}</p>}
    </fieldset>}
    {pending && !committing && <Button variant="secondary" className="min-h-12 self-start" onClick={cancel}>{labels.cancel}</Button>}
    {receipts.length > 0 && <div className="flex flex-col gap-3">
      <p className="text-[12px] leading-relaxed text-ink-3">{copy.receipts}</p>
      <ul className="flex flex-col gap-3">{receipts.map(receipt => <li key={receipt.id} className="flex min-w-0 flex-col gap-3 rounded-[10px] border border-line p-4">
        <div className="min-w-0"><p className="break-all text-sm font-semibold text-ink">{receipt.email}</p><p className="text-[13px] text-ink-2">{labels.roles[receipt.role]}</p><p className="break-all text-[11px] text-ink-3">{receipt.id}</p></div>
        <p role="status" className="text-[13px] text-ink-2">{receipt.cancelled ? copy.cancelled : copy.sent}</p>
        {!receipt.cancelled && !receipt.unavailable && <Button variant="secondary" disabled={pending} className="min-h-11 self-start"
          onClick={() => void execute({ kind: "cancelInvitation", invitationID: receipt.id })}>{copy.revoke}</Button>}
      </li>)}</ul>
    </div>}
  </section>;
}
