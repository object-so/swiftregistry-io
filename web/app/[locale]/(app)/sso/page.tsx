import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { SSOSettings, type SSOConfiguration } from "@/components/SSOSettings";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export default async function SSOPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ org?: OrganizationQuery }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).sso;
  const org = ownerOrganizationForPage(await getMyOrgs(locale), (await searchParams).org, locale, "sso");
  const response = org ? await authenticatedGet(`/api/orgs/${org.id}/sso`) : null;
  if (response && !response.ok && response.status !== 403) throw new Error("SSO configuration unavailable");
  const initial: SSOConfiguration = response?.ok ? await response.json() : { protocol: "oidc", enabled: false, enforced: false, issuer: "", client_id: "", discovery_url: "", allowed_domains: [], has_client_secret: false };
  return <><h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1><p className="mt-2 text-sm text-ink-2">{t.sub}</p>{org ? <SSOSettings key={org.id} locale={locale} orgID={org.id} initial={initial} limited={response?.status === 403} labels={t} /> : <p className="mt-6 text-sm text-ink-2">{t.ownerOnly}</p>}</>;
}
