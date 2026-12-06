"use client";

import Link from "next/link";
import { proPrice, PRO_MONTHLY_KRW } from "@/lib/pricing";
import { useEffect, useId, useRef, useState } from "react";
import { billingPost, getBillingConfirmation, prepareBillingInvoice, isTestClientKey, type BillingConfirmation, type BillingInvoice, type BillingSnapshot } from "@/lib/api/billing";
import { ApiError } from "@/lib/api/client";
import { publicHref } from "@/lib/urls";
import { getDictionary } from "@/lib/i18n";
import { useOrganizationDraft } from "./OrganizationDraft";
import { Button } from "./Button";
import { Card } from "./Card";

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

export function BillingCheckout({ locale, orgId, invoice, transferBasis = "legacy" }: {
  locale: string; orgId: string; invoice?: BillingInvoice; transferBasis?: "legacy" | "measured" | "unknown";
}) {
  const t = getDictionary(locale).billing;
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);
  const [agreed, setAgreed] = useState(false);
  // The provider must be able to redirect after the user starts checkout.
  useOrganizationDraft(agreed || pending, false);
  const key = process.env.NEXT_PUBLIC_TOSS_CLIENT_KEY;
  async function checkout() {
    if (!agreed || pending || !isTestClientKey(key)) return;
    setPending(true); setFailed(false);
    try {
      const { customerKey } = await billingPost<{ customerKey: string }>(orgId, "customer-key", locale);
      await loadSDK();
      if (!window.TossPayments) throw new Error("SDK unavailable");
      const base = `${window.location.origin}/${locale}/billing/checkout`;
      await window.TossPayments(key).payment({ customerKey }).requestBillingAuth({ method: "CARD", successUrl: `${base}/success?org=${encodeURIComponent(orgId)}${invoice ? `&invoice=${encodeURIComponent(invoice.id)}` : ""}`, failUrl: `${base}/fail` });
    } catch { setFailed(true); setPending(false); }
  }
  return <div className="mt-6 max-w-xl space-y-5 rounded-xl border border-line bg-surface p-6">
    <p className="text-xl font-bold">{invoice ? `₩${invoice.balanceWon.toLocaleString(locale)}` : proPrice(t.monthlyPrice)}</p>
    <p className="text-sm leading-relaxed text-ink-2">{invoice ? t.invoiceRegistrationNotice : t.registrationNotice}</p>
    <p>{invoice ? `${invoice.period} · ${t.invoiceRevision} ${invoice.revision}`
      : transferBasis === "measured" ? t.measuredOverageNotice
        : transferBasis === "unknown" ? t.overageNoticeUnknown : t.overageNotice}</p>
    <Link className="block text-accent-ink underline" href={publicHref(`/${locale}/legal/refund`)}>{t.refundPolicy}</Link>
    <p className="text-sm text-ink-2">{t.merchant}</p>
    <label className="flex items-start gap-3"><input type="checkbox" checked={agreed} onChange={e => setAgreed(e.target.checked)} className="mt-1" />{invoice ? t.invoiceAgree : t.agree}</label>
    <Button className="min-h-11" disabled={!agreed || pending || !isTestClientKey(key)} onClick={checkout}>{t.startCheckout}</Button>
    {!isTestClientKey(key) && <p role="status">{t.disabled}</p>}
    {failed && <p role="alert">{t.failed}</p>}
  </div>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function validConfirmation(value: unknown, orgId: string, invoiceId?: string): value is BillingConfirmation {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const row = value as Partial<BillingConfirmation>;
  if (typeof row.confirmationID !== "string" || !uuid.test(row.confirmationID) || typeof row.organizationID !== "string" || row.organizationID.toLowerCase() !== orgId.toLowerCase() ||
      typeof row.organizationName !== "string" || !row.organizationName.trim() || row.tier !== "pro" ||
      !((invoiceId && row.purpose === "usage" && row.invoiceID?.toLowerCase() === invoiceId.toLowerCase() && Number.isSafeInteger(row.invoiceRevision) && row.invoiceRevision! > 0 && Number.isSafeInteger(row.amountWon) && row.amountWon! > 0) || (!invoiceId && ((row.purpose === "start" && row.amountWon === PRO_MONTHLY_KRW) || (row.purpose === "resume" && row.amountWon === 0)))) ||
      typeof row.paymentMethod !== "string" || !/^CARD •••• [0-9*]{4}$/.test(row.paymentMethod) ||
      typeof row.currentPeriodStart !== "string" || typeof row.currentPeriodEnd !== "string" || typeof row.expiresAt !== "string") return false;
  return Number.isFinite(Date.parse(row.currentPeriodStart)) && Number.isFinite(Date.parse(row.currentPeriodEnd)) &&
    Date.parse(row.currentPeriodEnd) > Date.parse(row.currentPeriodStart) && Number.isFinite(Date.parse(row.expiresAt));
}
function billingSnapshot(value: unknown): value is BillingSnapshot {
  if (!value || typeof value !== "object") return false;
  const row = value as Partial<BillingSnapshot>;
  return ["free", "pro", "enterprise"].includes(row.tier ?? "") && ["active", "past_due", "canceled"].includes(row.status ?? "") &&
    [row.storageBytes, row.transferBytes, row.overageWon].every(n => typeof n === "number" && Number.isFinite(n) && n >= 0);
}
type BillingView = { orgId: string; invoiceId?: string; phase: "pending" | "ready" | "confirming" | "success" | "resumed" | "settled" | "complete" | "failed" | "unknown" | "canceled"; quote?: BillingConfirmation; error?: string };
type BillingOperation = { orgId: string; invoiceId?: string; kind: "prepare" | "confirm" | "status"; promise: Promise<unknown>; id?: string; quote?: BillingConfirmation };

function settledInvoice(value: unknown, orgId: string, invoiceId: string): value is BillingInvoice {
  if (!value || typeof value !== "object") return false;
  const row = value as Partial<BillingInvoice>;
  return typeof row.id === "string" && row.id.toLowerCase() === invoiceId.toLowerCase() &&
    typeof row.organizationID === "string" && row.organizationID.toLowerCase() === orgId.toLowerCase() &&
    row.reconciling === false && ["paid", "credited", "partial_credited", "no_charge"].includes(row.status ?? "") &&
    [row.amountWon, row.collectedWon, row.creditedWon, row.balanceWon].every(n => typeof n === "number" && Number.isSafeInteger(n) && n >= 0) &&
    row.balanceWon === 0 && row.amountWon === row.collectedWon! + row.creditedWon!;
}
export function BillingAuthorization({ locale, orgId, invoiceId }: { locale: string; orgId: string; invoiceId?: string }) {
  const t = getDictionary(locale).billing, id = useId();
  const root = useRef<HTMLElement>(null), heading = useRef<HTMLHeadingElement>(null);
  const operation = useRef<BillingOperation | null>(null), epoch = useRef(0), submitting = useRef(false);
  const [view, setView] = useState<BillingView>({ orgId, invoiceId, phase: "pending" });
  const current: BillingView = view.orgId === orgId && view.invoiceId === invoiceId ? view : { orgId, invoiceId, phase: "pending" };
  const quote = current.quote;
  const firstUsage = Date.parse(quote?.firstUsageAt ?? ""), lastUsage = Date.parse(quote?.lastUsageAt ?? "");
  const hasUsageRange = Number.isFinite(firstUsage) && Number.isFinite(lastUsage) && firstUsage <= lastUsage;
  useOrganizationDraft(["pending", "ready", "confirming"].includes(current.phase), false);

  function location(confirmationID?: string) {
    window.history.replaceState(null, "", `${window.location.pathname}?org=${encodeURIComponent(orgId)}${invoiceId ? `&invoice=${encodeURIComponent(invoiceId)}` : ""}${confirmationID ? `&confirmation=${encodeURIComponent(confirmationID)}` : ""}`);
  }
  function watch(request: BillingOperation, generation: number) {
    void request.promise.then(value => {
      if (generation !== epoch.current) return;
      submitting.current = false;
      if (request.kind !== "confirm" && validConfirmation(value, orgId, invoiceId)) {
        location(value.confirmationID); setView({ orgId, invoiceId, phase: "ready", quote: value }); return;
      }
      operation.current = null;
      if (value && typeof value === "object" && "state" in value && value.state === "processing" &&
          "confirmationID" in value && value.confirmationID === request.id) {
        setView({ orgId, invoiceId, phase: "unknown", quote: request.quote }); return;
      }
      if (invoiceId && request.kind !== "prepare" && settledInvoice(value, orgId, invoiceId)) {
        setView({ orgId, invoiceId, phase: "settled" }); return;
      }
      if (!invoiceId && request.kind !== "prepare" && billingSnapshot(value)) {
        const phase = request.kind === "confirm" && value.tier === "pro" && value.status === "active"
          ? request.quote?.purpose === "resume" ? "resumed" : "success" : "complete";
        setView({ orgId, invoiceId, phase }); return;
      }
      throw new ApiError(502, undefined);
    }).catch(failure => {
      if (generation !== epoch.current) return;
      submitting.current = false; operation.current = null;
      const rejected = failure instanceof ApiError && [400, 401, 403, 404, 409].includes(failure.status);
      if (request.kind === "confirm" && !rejected) { setView({ orgId, invoiceId, phase: "unknown", quote: request.quote }); return; }
      const error = failure instanceof ApiError && [401, 403, 404].includes(failure.status) ? t.verifyBillingAccess :
        failure instanceof ApiError && failure.status === 409 ? t.confirmationChanged : t.failed;
      setView({ orgId, invoiceId, phase: "failed", error });
    });
  }
  useEffect(() => {
    const generation = ++epoch.current, query = new URLSearchParams(window.location.search);
    const authKey = query.get("authKey"), customerKey = query.get("customerKey"), confirmationID = query.get("confirmation");
    const sameOrg = query.getAll("org").length === 1 && query.get("org")?.toLowerCase() === orgId.toLowerCase();
    const sameInvoice = invoiceId ? uuid.test(invoiceId) && query.getAll("invoice").length === 1 && query.get("invoice")?.toLowerCase() === invoiceId.toLowerCase() : !query.has("invoice");
    if (operation.current?.orgId !== orgId || operation.current?.invoiceId !== invoiceId) operation.current = null;
    // Provider credentials never survive in the address bar; only an authenticated lookup ID may remain.
    location(sameOrg && sameInvoice && confirmationID && uuid.test(confirmationID) ? confirmationID : undefined);
    if (!operation.current) {
      if (sameOrg && sameInvoice && authKey && customerKey && query.getAll("authKey").length === 1 && query.getAll("customerKey").length === 1) operation.current = {
        orgId, invoiceId, kind: "prepare", promise: invoiceId ? prepareBillingInvoice(orgId, invoiceId, locale, { authKey, customerKey }) : billingPost(orgId, "prepare", locale, { authKey, customerKey }),
      };
      else if (sameOrg && sameInvoice && confirmationID && uuid.test(confirmationID) && query.getAll("confirmation").length === 1) operation.current = {
        orgId, invoiceId, kind: "status", id: confirmationID, promise: getBillingConfirmation(orgId, confirmationID, locale),
      };
      else { submitting.current = false; setView({ orgId, invoiceId, phase: "failed", error: t.failed }); return () => { epoch.current++; }; }
    }
    const request = operation.current;
    submitting.current = request.kind === "confirm";
    setView({ orgId, invoiceId, phase: request.kind === "confirm" ? "confirming" : "pending", quote: request.quote });
    watch(request, generation);
    return () => { epoch.current++; };
  }, [locale, orgId, invoiceId]);
  useEffect(() => {
    if (current.phase === "ready" && (document.activeElement === document.body || root.current?.contains(document.activeElement))) heading.current?.focus();
  }, [current.phase, quote?.confirmationID]);

  function confirm() {
    if (submitting.current || current.phase !== "ready" || !quote || !validConfirmation(quote, orgId, invoiceId)) return;
    submitting.current = true;
    const request: BillingOperation = { orgId, invoiceId, kind: "confirm", id: quote.confirmationID, quote,
      promise: billingPost(orgId, "confirm", locale, { confirmationID: quote.confirmationID }) };
    operation.current = request; setView({ orgId, invoiceId, phase: "confirming", quote }); watch(request, epoch.current);
  }
  function cancel() {
    if (submitting.current || current.phase !== "ready") return;
    operation.current = null; location(); setView({ orgId, invoiceId, phase: "canceled" });
  }
  const utc = (date: string) => new Date(date).toISOString().slice(0, 16).replace("T", " ") + " UTC";
  const text = current.phase === "failed" ? current.error ?? t.failed : current.phase === "unknown" ? t.confirmationUnknown :
    current.phase === "settled" ? t.invoiceSettled : current.phase === "success" ? t.authorized : current.phase === "resumed" ? t.resumed : current.phase === "complete" ? t.confirmationComplete :
      current.phase === "canceled" ? t.confirmationCanceled : current.phase === "confirming" ? quote?.purpose === "resume" ? t.resuming : t.processing : invoiceId ? t.preparingInvoice : t.preparing;
  return <section ref={root} className="min-w-0 space-y-6">
    <h1 className="text-2xl font-extrabold text-ink">{t.title}</h1>
    {quote && ["ready", "confirming", "unknown"].includes(current.phase) && <Card className="min-w-0 p-5 sm:p-6">
      <h2 ref={heading} tabIndex={-1} id={id + "-review"} className="text-base font-bold text-ink">{quote.purpose === "usage" ? t.confirmInvoiceTitle : quote.purpose === "resume" ? t.confirmResumeTitle : t.confirmStartTitle}</h2>
      <dl aria-labelledby={id + "-review"} className="mt-5 grid min-w-0 gap-x-6 gap-y-5 sm:grid-cols-2 [&_dd]:mt-1 [&_dd]:break-words [&_dd]:text-sm [&_dd]:font-semibold [&_dd]:text-ink [&_dt]:text-xs [&_dt]:text-ink-2">
        <div className="min-w-0"><dt>{t.confirmOrganization}</dt><dd className="[overflow-wrap:anywhere]">{quote.organizationName}</dd></div>
        <div><dt>{t.confirmInvoiceTarget}</dt><dd>{quote.purpose === "usage" ? <>{t.invoices} · <span>{new Date(quote.currentPeriodStart).toISOString().slice(0, 7)} · {t.invoiceRevision} {quote.invoiceRevision}</span></> : "Pro"}</dd></div>
        <div><dt>{t.confirmAmount}</dt><dd className="font-mono tabular-nums">{quote.purpose === "usage" ? `₩${quote.amountWon.toLocaleString(locale)}` : quote.purpose === "resume" ? "₩0" : t.confirmBaseAmount.replace("{amount}", `₩${quote.amountWon.toLocaleString(locale)}`)}</dd></div>
        {quote.purpose === "resume" && <div className="min-w-0 sm:col-span-2"><dt>{t.resumeUsageSettlementTitle}</dt><dd>{t.resumeUsageSettlement}</dd></div>}
        <div className="min-w-0"><dt>{quote.purpose === "usage" ? hasUsageRange ? t.invoiceUsageRecords : t.invoiceBillingPeriod : t.confirmPeriod}</dt><dd>{quote.purpose === "usage" && hasUsageRange ? <>{utc(quote.firstUsageAt!)} – {utc(quote.lastUsageAt!)}</> : <>{utc(quote.currentPeriodStart)} – {utc(quote.currentPeriodEnd)}</>}</dd>
          {quote.purpose === "usage" && typeof quote.usageTransferBytes === "number" && Number.isFinite(quote.usageTransferBytes) && quote.usageTransferBytes >= 0 && <p className="mt-2 text-xs text-ink-2">{t.invoiceSegmentTransfer}: {(quote.usageTransferBytes / 1e9).toLocaleString(locale, { maximumFractionDigits: 9 })} GB</p>}
        </div>
        <div><dt>{t.confirmMethod}</dt><dd>{t.confirmCard.replace("{lastFour}", quote.paymentMethod.slice(-4))}</dd></div>
      </dl>
      <p className="mt-5 text-sm leading-relaxed text-ink-2">{quote.purpose === "usage" ? t.confirmInvoiceNotice : quote.purpose === "resume" ? t.confirmResumeNotice : t.confirmNotice}</p>
      {current.phase === "ready" && <div className="mt-5 flex flex-wrap gap-3">
        <Button className="min-h-11" onClick={confirm}>{quote.purpose === "usage" ? t.confirmInvoiceAction : quote.purpose === "resume" ? t.confirmResumeAction : t.confirmStartAction}</Button>
        <Button className="min-h-11" variant="secondary" onClick={cancel}>{t.confirmDismiss}</Button>
      </div>}
    </Card>}
    {current.phase !== "ready" && <p role={current.phase === "failed" ? "alert" : "status"} className="text-sm leading-relaxed text-ink-2">{text}</p>}
    <Link className="sr-control inline-flex min-h-11 items-center text-sm font-semibold text-accent-ink underline" href={`/${locale}/billing?org=${encodeURIComponent(orgId)}`}>{t.checkPaymentHistory}</Link>
  </section>;
}
