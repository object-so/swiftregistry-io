import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { PackagesManager } from "@/components/PackagesManager";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string; scope: string; name: string }>;
  searchParams: Promise<{ org?: string }>;
}) {
  const { locale, scope, name } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).dash.packageManagement;
  const orgs = [...await getMyOrgs()].sort((a, b) => a.slug.localeCompare(b.slug));
  return <><h1 className="text-2xl font-extrabold text-ink">{t.manage}</h1>
    <PackagesManager locale={locale} t={t} orgs={orgs} initialOrg={org} target={{ scope, name }} /></>;
}
