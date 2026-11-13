import { redirect } from "next/navigation";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { getDictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { getBillingInvoice, type BillingInvoice } from "@/lib/api/billing";
import { BillingCheckout } from "@/components/BillingCheckout";

export default async function CheckoutPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: string | string[]; invoice?: string | string[] }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const { org: id, invoice: invoiceId } = await searchParams;
  const org = (await getMyOrgs(locale)).find(o => typeof id === "string" && o.id.toLowerCase() === id.toLowerCase() && o.role === "owner");
  if (!org) redirect(`/${locale}/billing`);
  let invoice: BillingInvoice | undefined;
  if (invoiceId !== undefined) {
    if (typeof invoiceId !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(invoiceId)) redirect(`/${locale}/billing?org=${org.id}`);
    let failure: unknown;
    try { invoice = await getBillingInvoice(org.id, invoiceId, authenticatedGet); } catch (error) { failure = error; }
    if (failure instanceof ApiError && failure.status === 401) redirect(`/${locale}/login`);
    if (failure || !invoice || invoice.organizationID.toLowerCase() !== org.id.toLowerCase() || invoice.id.toLowerCase() !== invoiceId.toLowerCase() || invoice.status !== "open" || invoice.reconciling || invoice.collectedWon !== 0 || invoice.creditedWon !== 0 || !Number.isSafeInteger(invoice.amountWon) || invoice.amountWon <= 0 || invoice.balanceWon !== invoice.amountWon) redirect(`/${locale}/billing?org=${org.id}#usage-invoices`);
  }
  return <><h1 className="text-2xl font-bold">{invoice ? getDictionary(locale).billing.confirmInvoiceTitle : getDictionary(locale).billing.upgradePro}</h1><BillingCheckout key={`${org.id}:${invoice?.id ?? "subscription"}`} locale={locale} orgId={org.id} invoice={invoice} /></>;
}
