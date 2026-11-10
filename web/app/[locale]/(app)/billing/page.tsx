import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { getBillingPayments, usagePercent, type BillingPayment, type BillingSnapshot } from "@/lib/api/billing";
import { ApiError } from "@/lib/api/client";
import { BillingActions } from "@/components/BillingActions";
import { Card } from "@/components/Card";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).billing;
  return { title: `${t.title} — Swift Registry`, description: t.sub };
}

export default async function BillingPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }> }) {
  const { locale } = await params;
  const t = getDictionary(locale).billing;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const org = ownerOrganizationForPage(await getMyOrgs(locale), (await searchParams).org, locale, "billing");
  let billing: BillingSnapshot | null = null;
  let disabled = false;
  let payments: BillingPayment[] = [];
  let paymentsError = false;
  if (org) {
    const response = await authenticatedGet(`/api/orgs/${org.id}/billing`);
    if (!response || response.status === 401) redirect(`/${locale}/login`);
    if (response.status === 503) disabled = true;
    else if (!response.ok) throw new Error(`Billing unavailable (${response.status})`);
    else billing = await response.json() as BillingSnapshot;
    if (billing) {
      let authenticationExpired = false;
      try { payments = await getBillingPayments(org.id, authenticatedGet); }
      catch (error) {
        if (error instanceof ApiError && error.status === 401) authenticationExpired = true;
        else if (error instanceof ApiError && error.status === 503) { disabled = true; billing = null; }
        else paymentsError = true;
      }
      if (authenticationExpired) redirect(`/${locale}/login`);
    }
  }
  return <>
    <h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1>
    <p className="mt-2 text-sm text-ink-2">{t.sub}</p>
    {!org && <p className="mt-6">{t.ownerOnly}</p>}
    {disabled && <p role="status" className="mt-6">{t.disabled}</p>}
    {org && billing && <>
      <Card className="mt-6 flex flex-wrap items-center justify-between gap-4">
        <div><p className="text-xs text-ink-2">{org.name} · {t.plan}</p><p className="mt-1 text-lg font-bold text-ink">{billing.tier.toUpperCase()} · {t.statuses[billing.status]}</p>
          {billing.currentPeriodEnd && billing.tier === "pro" && <p className="mt-2 text-sm text-ink-2">{t.nextPayment}: {new Date(billing.currentPeriodEnd).toLocaleDateString(locale, { timeZone: "UTC" })} (UTC)</p>}
        </div>
        {billing.tier === "free" && <Link className="rounded-lg border border-line px-4 py-2 font-semibold text-accent-ink" href={`/${locale}/billing/checkout?org=${org.id}`}>{t.upgradePro}</Link>}
        <a className="text-sm text-accent-ink underline" href="mailto:contact@object.so">{t.enterprise}</a>
      </Card>
      <h2 className="mt-8 font-semibold">{t.usage}</h2>
      <div className="mt-3 grid gap-4 sm:grid-cols-2">
        {([[t.storage, billing.storageBytes, billing.storageLimitBytes], [t.transfer, billing.transferBytes, billing.transferLimitBytes]] as const).map(([label, bytes, limit]) => {
          const percent = usagePercent(bytes, limit);
          return <Card key={label}><h3 className="text-sm text-ink-2">{label}</h3><p className="mt-2 text-xl font-bold">{(bytes / 1e9).toLocaleString(locale)} / {limit == null ? t.contractLimit : `${limit / 1e9} GB`}</p>
            {percent != null && <><p className="mt-2 text-sm">{percent}%</p><meter className="mt-2 w-full" min={0} max={100} value={Math.min(percent, 100)} aria-label={label} /></>}
          </Card>;
        })}
      </div>
      <p className="mt-5">{t.overage}: ₩{billing.overageWon.toLocaleString(locale)}</p>
      <p className="mt-2 text-sm text-ink-2">{t.linkBasis}</p>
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
      {billing.tier === "pro" && billing.status !== "canceled" && <BillingActions key={org.id} orgId={org.id} locale={locale} />}
    </>}
  </>;
}
