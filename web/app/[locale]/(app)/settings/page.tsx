import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { OrganizationSettings } from "@/components/AccountSettings";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export default async function SettingsPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }> }) {
  const { locale } = await params;
  if (!await getSessionUser()) redirect(`/${locale}/login`);
  const org = ownerOrganizationForPage(await getMyOrgs(locale), (await searchParams).org, locale, "settings");
  const t = getDictionary(locale).settings;
  return <><h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1><p className="mt-2 text-sm text-ink-2">{t.sub}</p>{org ? <OrganizationSettings key={org.id} locale={locale} org={org} labels={t} /> : <p className="mt-6 text-sm text-ink-3">{t.ownerOnly}</p>}</>;
}
