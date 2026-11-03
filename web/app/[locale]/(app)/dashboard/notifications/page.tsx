import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { ObservationDashboard } from "@/components/ObservationDashboard";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string }>; searchParams: Promise<{ org?: string }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).dash.observation;
  const orgs = [...await getMyOrgs()].sort((a, b) => a.slug.localeCompare(b.slug));
  return <><h1 className="text-2xl font-extrabold text-ink">{t.titles.notifications}</h1>
    <ObservationDashboard screen="notifications" locale={locale} orgs={orgs} initialOrg={org} t={t} /></>;
}
