import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { BillingAuthorization } from "@/components/BillingCheckout";

export const metadata: Metadata = { referrer: "no-referrer", robots: { index: false, follow: false } };
export default async function SuccessPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: string }> }) {
  const { locale } = await params;
  const me = await getSessionUser();
  if (!me) redirect(`/${locale}/login`);
  const { org: id } = await searchParams;
  const org = me.memberships.find(o => o.organizationID === id && o.role === "owner");
  if (!org) redirect(`/${locale}/billing`);
  return <BillingAuthorization locale={locale} orgId={org.organizationID} />;
}
