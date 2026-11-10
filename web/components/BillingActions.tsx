"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { billingPost } from "@/lib/api/billing";
import { getDictionary } from "@/lib/i18n";
import { useOrganizationDraft } from "./OrganizationDraft";

export function BillingActions({ orgId, locale }: { orgId: string; locale: string }) {
  const t = getDictionary(locale).billing;
  const router = useRouter();
  const [confirm, setConfirm] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState(false);
  useOrganizationDraft(confirm || pending);
  async function cancel() {
    if (pending) return;
    setPending(true);
    setError(false);
    try {
      await billingPost(orgId, "cancel", locale);
      setConfirm(false);
      router.refresh();
    } catch { setError(true); }
    finally { setPending(false); }
  }
  return <div className="mt-6 space-y-3 text-sm">
    {confirm ? <div role="group" aria-label={t.cancelConfirm} className="space-y-3 rounded-lg border border-line p-4">
      <p>{t.cancelConfirm}</p>
      <button className="mr-4 font-semibold text-accent-ink" disabled={pending} onClick={cancel}>{t.confirmCancel}</button>
      <button disabled={pending} onClick={() => setConfirm(false)}>{t.keepPlan}</button>
    </div> : <button className="text-ink-2 underline" onClick={() => setConfirm(true)}>{t.cancel}</button>}
    {error && <p role="alert">{t.failed}</p>}
  </div>;
}
