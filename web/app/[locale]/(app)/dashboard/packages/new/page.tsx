import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs, getScopesForOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { PackageBootstrapForm } from "@/components/PackageBootstrapForm";

export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale);
  const selected = organizationForPage(await getMyOrgs(locale), org, locale, "dashboard/packages/new");
  if (!selected) return <Link href={`/${locale}/dashboard/new`}>{t.dash.create.newTitle} →</Link>;
  if (selected.role !== "owner" && selected.role !== "admin") notFound();
  const scopes = await getScopesForOrgs([selected], locale);
  return <div className="max-w-xl space-y-6"><h1 className="text-2xl font-extrabold text-ink">{t.dash.packageManagement.prepare.title}</h1>
    <p className="text-sm text-ink-2">{selected.name}</p>
    <PackageBootstrapForm key={selected.id} locale={locale} orgId={selected.id} initialScope={scopes[0]?.name ?? selected.slug} owner={selected.role === "owner"} />
  </div>;
}
