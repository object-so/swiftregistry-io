import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { CertificateDetail } from "@/components/CertificateDetail";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale, id } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).signingUI;
  const selected = organizationForPage(await getMyOrgs(locale), org, locale, `dashboard/signing/certificates/${encodeURIComponent(id)}`);
  const orgs = selected ? [selected] : [];
  return <CertificateDetail locale={locale} t={t} orgs={orgs} id={id} orgID={selected?.id} key={`${selected?.id ?? "no-org"}/${id}`} />;
}
