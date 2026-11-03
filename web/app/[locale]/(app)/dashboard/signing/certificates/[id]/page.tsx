import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { CertificateDetail } from "@/components/CertificateDetail";
export default async function Page({ params, searchParams }: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: Promise<{ org?: string }>;
}) {
  const { locale, id } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).signingUI;
  const orgs = [...await getMyOrgs()].sort((a, b) => a.slug.localeCompare(b.slug));
  return <><h1 className="text-2xl font-extrabold text-ink">{t.detail}</h1>
    <CertificateDetail locale={locale} t={t} orgs={orgs} id={id} orgID={org}  /></>;
}
