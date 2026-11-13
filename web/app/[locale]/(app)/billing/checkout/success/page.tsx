import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { BillingAuthorization } from "@/components/BillingCheckout";

export const metadata: Metadata = { referrer: "no-referrer", robots: { index: false, follow: false } };
export default async function SuccessPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: string | string[]; invoice?: string | string[] }> }) {
  const { locale } = await params;
  const me = await getSessionUser();
  if (!me) redirect(`/${locale}/login`);
  const { org: id, invoice: invoiceId } = await searchParams;
  if (invoiceId !== undefined && (typeof invoiceId !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(invoiceId))) redirect(`/${locale}/billing`);
  const org = me.memberships.find(o => typeof id === "string" && o.organizationID.toLowerCase() === id.toLowerCase() && o.role === "owner");
  if (!org) redirect(`/${locale}/billing`);
  return <BillingAuthorization key={`${org.organizationID}:${invoiceId ?? "subscription"}`} locale={locale} orgId={org.organizationID} invoiceId={invoiceId as string | undefined} />;
}
