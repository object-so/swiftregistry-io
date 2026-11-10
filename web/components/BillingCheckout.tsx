"use client";

import Link from "next/link";
import { proPrice } from "@/lib/pricing";
import { useEffect, useRef, useState } from "react";
import { billingPost, isTestClientKey } from "@/lib/api/billing";
import { publicHref } from "@/lib/urls";
import { getDictionary } from "@/lib/i18n";
import { useOrganizationDraft } from "./OrganizationDraft";

type TossSDK = (key: string) => { payment(options: { customerKey: string }): { requestBillingAuth(options: { method: "CARD"; successUrl: string; failUrl: string }): Promise<void> } };
declare global { interface Window { TossPayments?: TossSDK } }

let sdkPromise: Promise<void> | undefined;
function loadSDK(): Promise<void> {
  if (window.TossPayments) return Promise.resolve();
  if (!sdkPromise) sdkPromise = new Promise<void>((resolve, reject) => {
    const script = document.createElement("script");
    script.src = "https://js.tosspayments.com/v2/standard";
    script.async = true;
    script.onload = () => resolve();
    script.onerror = () => { script.remove(); sdkPromise = undefined; reject(new Error("SDK unavailable")); };
    document.head.appendChild(script);
  });
  return sdkPromise;
}

export function BillingCheckout({ locale, orgId }: { locale: string; orgId: string }) {
  const t = getDictionary(locale).billing;
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);
  const [agreed, setAgreed] = useState(false);
  const [nextDate, setNextDate] = useState("");
  // The provider must be able to redirect after the user starts checkout.
  useOrganizationDraft(agreed || pending, false);
  const key = process.env.NEXT_PUBLIC_TOSS_CLIENT_KEY;
  useEffect(() => {
    const now = new Date();
    const day = now.getUTCDate();
    now.setUTCDate(1);
    now.setUTCMonth(now.getUTCMonth() + 1);
    const end = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 0)).getUTCDate();
    now.setUTCDate(Math.min(day, end));
    setNextDate(now.toLocaleDateString(locale, { timeZone: "UTC" }));
  }, [locale]);
  async function checkout() {
    if (!agreed || pending || !isTestClientKey(key)) return;
    setPending(true); setFailed(false);
    try {
      const { customerKey } = await billingPost<{ customerKey: string }>(orgId, "customer-key", locale);
      await loadSDK();
      if (!window.TossPayments) throw new Error("SDK unavailable");
      const base = `${window.location.origin}/${locale}/billing/checkout`;
      await window.TossPayments(key).payment({ customerKey }).requestBillingAuth({ method: "CARD", successUrl: `${base}/success?org=${encodeURIComponent(orgId)}`, failUrl: `${base}/fail` });
    } catch { setFailed(true); setPending(false); }
  }
  return <div className="mt-6 max-w-xl space-y-5 rounded-xl border border-line bg-surface p-6">
    <p className="text-xl font-bold">{proPrice(t.monthlyPrice)}</p>
    <p>{t.nextPayment}: {nextDate || "—"} (UTC)</p>
    <p>{t.overageNotice}</p>
    <Link className="block text-accent-ink underline" href={publicHref(`/${locale}/legal/refund`)}>{t.refundPolicy}</Link>
    <p className="text-sm text-ink-2">{t.merchant}</p>
    <label className="flex items-start gap-3"><input type="checkbox" checked={agreed} onChange={e => setAgreed(e.target.checked)} className="mt-1" />{t.agree}</label>
    <button className="rounded-lg bg-accent px-5 py-3 font-semibold text-white disabled:opacity-50" disabled={!agreed || pending || !isTestClientKey(key)} onClick={checkout}>{t.startCheckout}</button>
    {!isTestClientKey(key) && <p role="status">{t.disabled}</p>}
    {failed && <p role="alert">{t.failed}</p>}
  </div>;
}

export function BillingAuthorization({ locale, orgId }: { locale: string; orgId: string }) {
  const t = getDictionary(locale).billing;
  const started = useRef(false);
  const [state, setState] = useState<"pending" | "success" | "failed">("pending");
  useOrganizationDraft(state === "pending", false);
  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const query = new URLSearchParams(window.location.search);
    const authKey = query.get("authKey"), customerKey = query.get("customerKey");
    // Remove provider credentials before making requests or rendering navigation links.
    window.history.replaceState(null, "", `${window.location.pathname}?org=${encodeURIComponent(orgId)}`);
    if (!authKey || !customerKey) { setState("failed"); return; }
    billingPost(orgId, "authorize", locale, { authKey, customerKey }).then(() => setState("success"), () => setState("failed"));
  }, [locale, orgId]);
  return <div className="space-y-5"><p role="status">{state === "pending" ? t.processing : state === "success" ? t.authorized : t.failed}</p><Link className="text-accent-ink underline" href={`/${locale}/billing?org=${encodeURIComponent(orgId)}`}>{t.title}</Link></div>;
}
