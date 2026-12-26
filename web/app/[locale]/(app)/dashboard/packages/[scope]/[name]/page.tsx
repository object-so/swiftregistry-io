import { initialPackage, initialGrants } from "@/lib/api/initial-dashboard";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { PackagesManager } from "@/components/PackagesManager";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string; scope: string; name: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale, scope, name } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).dash.packageManagement;
  const selected = organizationForPage(await getMyOrgs(locale), org, locale, `dashboard/packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}`);
  const initial = selected ? await initialPackage(locale, selected, scope, name) : null;
  const grants = selected && initial ? await initialGrants(locale, selected, initial.scope, initial.name) : undefined;
  const orgs = selected ? [selected] : [];
  return <><h1 className="text-2xl font-extrabold text-ink">{t.manage}</h1>
    <PackagesManager grants={grants} locale={locale} t={t} orgs={orgs} initialOrg={selected?.id} initial={initial} key={selected?.id ?? "no-org"} target={{ scope, name }} /></>;
}
