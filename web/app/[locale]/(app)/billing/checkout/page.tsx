import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { getDictionary } from "@/lib/i18n";
import { BillingCheckout } from "@/components/BillingCheckout";

export default async function CheckoutPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: string }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const { org: id } = await searchParams;
  const org = (await getMyOrgs(locale)).find(o => o.id === id && o.role === "owner");
  if (!org) redirect(`/${locale}/billing`);
  return <><h1 className="text-2xl font-bold">{getDictionary(locale).billing.upgradePro}</h1><BillingCheckout locale={locale} orgId={org.id} /></>;
}
