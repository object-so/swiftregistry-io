"use client";

import { useEffect, useRef, useState } from "react";
import type { components } from "@/lib/api/management";
import type { Dictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorAction } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { Button } from "./Button";
import { Select } from "./Select";

type Role = components["schemas"]["OperatorRole"];
type Receipt = { id: string; email: string; role: Role; cancelled: boolean };

export function OperatorInvitations({ locale, operatorID, labels, onInvalidIdentity, onBusyChange }: {
  locale: string; operatorID: string; labels: Dictionary["operatorAuth"]; onInvalidIdentity: () => void; onBusyChange: (busy: boolean) => void;
}) {
  const [email, setEmail] = useState("");
  const [role, setRole] = useState<Role>("support");
  const [pending, setPending] = useState(false);
  const [committing, setCommitting] = useState(false);
  const [notice, setNotice] = useState<"failed" | "canceled" | null>(null);
  const [receipts, setReceipts] = useState<Receipt[]>([]);
  const active = useRef<AbortController | null>(null);
  const submitted = useRef(false);
  const copy = labels.invitations;

  useEffect(() => () => { active.current?.abort(); active.current = null; onBusyChange(false); }, [locale, operatorID, onBusyChange]);

  function cancel() {
    if (submitted.current) return;
    active.current?.abort(); active.current = null;
    setPending(false); onBusyChange(false); setNotice("canceled");
  }

  async function execute(action: OperatorAction) {
    if (active.current) return;
    const controller = new AbortController(); active.current = controller;
    const context = { signal: controller.signal, expectedOperatorID: operatorID };
    submitted.current = false; setCommitting(false); setPending(true); onBusyChange(true); setNotice(null);
    try {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/action/options", "POST", action, context);
      controller.signal.throwIfAborted();
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, controller.signal);
      controller.signal.throwIfAborted();
      submitted.current = true; setCommitting(true);
      const result = await operatorRequest<{ invitationID: string }>(locale, "/api/operator/auth/action", "POST", { action, locale, credential }, context);
      controller.signal.throwIfAborted();
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(result.invitationID)) throw new Error("Invalid invitation receipt");
      if (action.kind === "invite") {
        setReceipts(current => [...current, { id: result.invitationID, email: action.email, role: action.role, cancelled: false }]); setEmail("");
      } else {
        if (result.invitationID !== action.invitationID) throw new Error("Invitation receipt mismatch");
        setReceipts(current => current.map(receipt => receipt.id === action.invitationID ? { ...receipt, cancelled: true } : receipt));
      }
    } catch (error) {
      if (!controller.signal.aborted) {
        if (error instanceof ApiError && [401, 403].includes(error.status)) onInvalidIdentity();
        else setNotice(!submitted.current && error instanceof DOMException && error.name === "NotAllowedError" ? "canceled" : "failed");
      }
    } finally {
      if (active.current === controller) { active.current = null; if (!controller.signal.aborted) { setPending(false); onBusyChange(false); } }
    }
  }

  return <section aria-labelledby="operator-invitations-title" aria-busy={pending} className="flex flex-col gap-5 border-t border-line pt-6">
    <div className="flex flex-col gap-2"><h2 id="operator-invitations-title" className="text-lg font-bold text-ink">{copy.title}</h2><p className="text-[13px] leading-relaxed text-ink-2">{copy.body}</p></div>
    {notice && <p role="alert" className="rounded-[10px] border border-line p-4 text-[13px] leading-relaxed text-ink-2">{notice === "canceled" ? copy.canceled : copy.failed}</p>}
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
    {pending && !committing && <Button variant="secondary" className="min-h-12 self-start" onClick={cancel}>{labels.cancel}</Button>}
    {receipts.length > 0 && <div className="flex flex-col gap-3">
      <p className="text-[12px] leading-relaxed text-ink-3">{copy.receipts}</p>
      <ul className="flex flex-col gap-3">{receipts.map(receipt => <li key={receipt.id} className="flex min-w-0 flex-col gap-3 rounded-[10px] border border-line p-4">
        <div className="min-w-0"><p className="break-all text-sm font-semibold text-ink">{receipt.email}</p><p className="text-[13px] text-ink-2">{labels.roles[receipt.role]}</p><p className="break-all text-[11px] text-ink-3">{receipt.id}</p></div>
        <p role="status" className="text-[13px] text-ink-2">{receipt.cancelled ? copy.cancelled : copy.sent}</p>
        {!receipt.cancelled && <Button variant="secondary" disabled={pending} className="min-h-11 self-start"
          onClick={() => void execute({ kind: "cancelInvitation", invitationID: receipt.id })}>{copy.revoke}</Button>}
      </li>)}</ul>
    </div>}
  </section>;
}
