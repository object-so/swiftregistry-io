import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { ObservationDashboard } from "@/components/ObservationDashboard";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).dash.observation;
  const selected = ownerOrganizationForPage(await getMyOrgs(locale), org, locale, "dashboard/webhooks");
  const orgs = selected ? [selected] : [];
  return <><h1 className="text-2xl font-extrabold text-ink">{t.titles.webhooks}</h1>
    <ObservationDashboard screen="webhooks" locale={locale} orgs={orgs} initialOrg={selected?.id} key={selected?.id ?? "no-org"} t={t} /></>;
}
