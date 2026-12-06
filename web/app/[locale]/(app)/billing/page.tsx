import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { actualTransferBillingDate, getBillingInvoices, getBillingPayments, usagePercent, type BillingInvoicePage, type BillingPayment, type BillingSnapshot } from "@/lib/api/billing";
import { ApiError } from "@/lib/api/client";
import { BillingActions } from "@/components/BillingActions";
import { Card } from "@/components/Card";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).billing;
  return { title: `${t.title} — Swift Registry`, description: t.sub };
}

export default async function BillingPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery; invoicePage?: OrganizationQuery }> }) {
  const { locale } = await params;
  const t = getDictionary(locale).billing;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const query = await searchParams;
  const org = ownerOrganizationForPage(await getMyOrgs(locale), query.org, locale, "billing");
  const invoicePage = typeof query.invoicePage === "string" && /^(?:[1-9][0-9]{0,3}|10000)$/.test(query.invoicePage) ? Number(query.invoicePage) : 1;
  let billing: BillingSnapshot | null = null;
  let disabled = false;
  let payments: BillingPayment[] = [];
  let paymentsError = false;
  let invoices: BillingInvoicePage | null = null;
  let invoicesError = false;
  let accessRevoked = false;
  if (org) {
    const response = await authenticatedGet(`/api/orgs/${org.id}/billing`);
    if (!response || response.status === 401) redirect(`/${locale}/login`);
    if (response.status === 503) disabled = true;
    else if (response.status === 403 || response.status === 404) accessRevoked = true;
    else if (!response.ok) throw new Error(`Billing unavailable (${response.status})`);
    else billing = await response.json() as BillingSnapshot;
    if (billing) {
      let authenticationExpired = false;
      try { payments = await getBillingPayments(org.id, authenticatedGet); }
      catch (error) {
        if (error instanceof ApiError && error.status === 401) authenticationExpired = true;
        else if (error instanceof ApiError && error.status === 503) { disabled = true; billing = null; }
        else if (error instanceof ApiError && [403, 404].includes(error.status)) { accessRevoked = true; billing = null; }
        else paymentsError = true;
      }
      if (authenticationExpired) redirect(`/${locale}/login`);
      if (billing) {
        try { invoices = await getBillingInvoices(org.id, authenticatedGet, invoicePage); }
        catch (error) {
          if (error instanceof ApiError && error.status === 401) authenticationExpired = true;
          else if (error instanceof ApiError && error.status === 503) { disabled = true; billing = null; }
          else if (error instanceof ApiError && [403, 404].includes(error.status)) { accessRevoked = true; billing = null; }
          else invoicesError = true;
        }
        if (authenticationExpired) redirect(`/${locale}/login`);
      }
    }
  }
  const measuredTransferDate = actualTransferBillingDate(billing?.actualTransferBillingSince, locale);
  const utc = (at: number) => new Date(at).toISOString().slice(0, 16).replace("T", " ");
  const gb = (bytes: number) => (bytes / 1e9).toLocaleString(locale, { maximumFractionDigits: 9 });
  return <>
    <h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1>
    <p className="mt-2 text-sm text-ink-2">{t.sub}</p>
    {!org && <p className="mt-6">{t.ownerOnly}</p>}
    {accessRevoked && <p role="alert" className="mt-6">{t.verifyBillingAccess}</p>}
    {disabled && <p role="status" className="mt-6">{t.disabled}</p>}
    {org && billing && <>
      <Card className="mt-6 flex flex-wrap items-center justify-between gap-4">
        <div><p className="text-xs text-ink-2">{org.name} · {t.plan}</p><p className="mt-1 text-lg font-bold text-ink">{billing.tier.toUpperCase()} · {t.statuses[billing.status]}</p>
          {billing.currentPeriodEnd && billing.tier === "pro" && <p className="mt-2 text-sm text-ink-2">{billing.status === "canceled" ? t.serviceEnd : t.nextPayment}: {new Date(billing.currentPeriodEnd).toLocaleDateString(locale, { timeZone: "UTC" })} (UTC)</p>}
        </div>
        {(billing.tier === "free" || (billing.tier === "pro" && billing.status === "canceled")) && <Link className="inline-flex min-h-11 items-center rounded-lg border border-line px-4 py-2 font-semibold text-accent-ink" href={`/${locale}/billing/checkout?org=${org.id}`}>{billing.tier === "pro" ? t.confirmResumeAction : t.upgradePro}</Link>}
        <a className="text-sm text-accent-ink underline" href="mailto:contact@object.so">{t.enterprise}</a>
      </Card>
      <h2 className="mt-8 font-semibold">{t.usage}</h2>
      <div className="mt-3 grid gap-4 sm:grid-cols-2">
        {([[t.storage, billing.storageBytes, billing.storageLimitBytes], [t.transfer, billing.transferBytes, billing.transferLimitBytes]] as const).map(([label, bytes, limit]) => {
          const percent = usagePercent(bytes, limit);
          return <Card key={label}><h3 className="text-sm text-ink-2">{label}</h3><p className="mt-2 text-xl font-bold">{gb(bytes)} / {limit == null ? t.contractLimit : `${limit / 1e9} GB`}</p>
            {percent != null && <><p className="mt-2 text-sm">{percent}%</p><meter className="mt-2 w-full" min={0} max={100} value={Math.min(percent, 100)} aria-label={label} /></>}
          </Card>;
        })}
      </div>
      <p className="mt-5">{t.overage}: ₩{billing.overageWon.toLocaleString(locale)}</p>
      <p className="mt-2 text-sm text-ink-2">{measuredTransferDate ? t.measuredLinkBasis.replace("{date}", measuredTransferDate) : t.linkBasis}</p>
      <h2 id="payment-history" className="mt-8 font-semibold">{t.history}</h2>
      {paymentsError ? <p role="alert" className="mt-3">{t.historyError}</p> : payments.length === 0 ?
        <p role="status" className="mt-3">{t.historyEmpty}</p> :
        <div className="mt-3 overflow-x-auto">
          <table aria-labelledby="payment-history" className="w-full text-left text-sm">
            <thead><tr><th scope="col" className="py-3 pr-4">{t.historyPeriod}</th><th scope="col" className="pr-4">{t.historyAmount}</th><th scope="col">{t.historyStatus}</th></tr></thead>
            <tbody>{payments.map((payment, index) => <tr key={`${payment.periodStart}-${index}`} className="border-t border-line">
              <td className="py-3 pr-4">{new Date(payment.periodStart).toLocaleDateString(locale, { timeZone: "UTC" })} – {new Date(payment.periodEnd).toLocaleDateString(locale, { timeZone: "UTC" })} (UTC)</td>
              <td className="whitespace-nowrap pr-4">₩{payment.amountWon.toLocaleString(locale)}</td><td className="whitespace-nowrap">{t.paymentStatuses[payment.status]}</td>
            </tr>)}</tbody>
          </table>
        </div>}
      <section aria-labelledby="usage-invoices" className="mt-8">
        <h2 id="usage-invoices" className="font-semibold">{t.invoices}</h2>
        <p className="mt-2 text-sm text-ink-2">{t.invoiceNotice}</p>
        <p className="mt-2 text-sm text-ink-2">{t.invoiceSharedAllowance}</p>
        {invoicesError ? <p role="alert" className="mt-3">{t.invoiceError}</p> : invoices && <>
          {invoices.items.length === 0 ? <p role="status" className="mt-3">{invoicePage === 1 ? t.invoiceEmpty : t.invoicePageEmpty}</p> : <ul className="mt-4 divide-y divide-line overflow-hidden rounded-xl border border-line bg-surface">
            {invoices.items.map(invoice => {
              const first = Date.parse(invoice.firstUsageAt ?? ""), last = Date.parse(invoice.lastUsageAt ?? "");
              const settlement = t.invoiceSettlementModes[invoice.settlementMode];
              return <li key={invoice.id} className="min-w-0 p-6">
              <div className="flex min-w-0 flex-wrap items-center justify-between gap-x-4 gap-y-2">
                <h3 className="font-semibold tabular-nums">{invoice.period} · {t.invoiceRevision} {invoice.revision}</h3>
                <span className="rounded-full border border-line px-3 py-1 text-xs font-semibold">{t.invoiceStatuses[invoice.status]}</span>
              </div>
              {Number.isFinite(first) && Number.isFinite(last) && first <= last && <div className="mt-4 min-w-0 text-sm">
                <p className="text-xs text-ink-2">{t.invoiceUsageRecords}</p>
                <p className="mt-1 break-words font-mono text-xs tabular-nums"><time dateTime={invoice.firstUsageAt!}>{utc(first)}</time> – <time dateTime={invoice.lastUsageAt!}>{utc(last)}</time></p>
              </div>}
              {typeof invoice.usageTransferBytes === "number" && Number.isFinite(invoice.usageTransferBytes) && invoice.usageTransferBytes >= 0 && <p className="mt-3 break-words text-xs leading-relaxed text-ink-2">
                {t.invoiceSegmentTransfer}: <span className="font-mono tabular-nums">{gb(invoice.usageTransferBytes)} GB</span> · {t.invoiceMonthAtIssue}: <span className="font-mono tabular-nums">{gb(invoice.transferBytes)} GB</span>
              </p>}
              {(invoice.balanceWon > 0 || invoice.reconciling) && <p className="mt-4 text-sm font-semibold text-ink">{typeof settlement === "string" ? settlement : t.invoiceModeUnavailable}</p>}
              <dl className="mt-4 grid min-w-0 grid-cols-2 gap-x-6 gap-y-4 sm:grid-cols-4">
                {([[t.invoiceIssued, invoice.amountWon], [t.invoiceCollected, invoice.collectedWon], [t.invoiceCredited, invoice.creditedWon], [t.invoiceBalance, invoice.balanceWon]] as const).map(([label, amount]) =>
                  <div key={label} className="min-w-0"><dt className="text-xs text-ink-2">{label}</dt><dd className="mt-1 break-words font-mono text-sm tabular-nums">₩{amount.toLocaleString(locale)}</dd></div>)}
              </dl>
              {invoice.status === "open" && !invoice.reconciling && invoice.amountWon > 0 && invoice.collectedWon === 0 && invoice.creditedWon === 0 && invoice.balanceWon === invoice.amountWon && <Link className="mt-4 inline-flex min-h-11 items-center rounded-lg border border-line px-4 text-sm font-semibold text-accent-ink" href={`/${locale}/billing/checkout?org=${org.id}&invoice=${invoice.id}`}>{t.confirmInvoiceAction}</Link>}
              {invoice.reconciling && <p role="status" className="mt-4 text-sm text-ink-2">{t.confirmationUnknown}</p>}
            </li>;
            })}
          </ul>}
          {(invoicePage > 1 || invoices.hasMore) && <nav aria-label={t.invoices} className="mt-4 flex flex-wrap gap-4">
            {invoicePage > 1 && <Link className="inline-flex min-h-11 items-center rounded-lg border border-line px-4 text-sm" href={`/${locale}/billing?org=${org.id}&invoicePage=${invoicePage - 1}#usage-invoices`}>{t.invoicePrevious}</Link>}
            {invoices.hasMore && invoicePage < 10000 && <Link className="inline-flex min-h-11 items-center rounded-lg border border-line px-4 text-sm" href={`/${locale}/billing?org=${org.id}&invoicePage=${invoicePage + 1}#usage-invoices`}>{t.invoiceNext}</Link>}
          </nav>}
        </>}
      </section>
      {billing.tier === "pro" && billing.status !== "canceled" && <BillingActions key={org.id} orgId={org.id} locale={locale} />}
    </>}
  </>;
}
