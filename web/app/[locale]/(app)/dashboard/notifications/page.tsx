import { initialObservation } from "@/lib/api/initial-dashboard";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { ObservationDashboard } from "@/components/ObservationDashboard";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).dash.observation;
  const selected = organizationForPage(await getMyOrgs(locale), org, locale, "dashboard/notifications");
  const initial = selected ? await initialObservation(locale, selected, "notifications") : null;
  const orgs = selected ? [selected] : [];
  return <><h1 className="text-2xl font-extrabold text-ink">{t.titles.notifications}</h1>
    <ObservationDashboard screen="notifications" locale={locale} orgs={orgs} initialOrg={selected?.id} initial={initial} key={selected?.id ?? "no-org"} t={t} /></>;
}
