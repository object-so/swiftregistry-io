import { signingLists } from "@/lib/api/initial-signing";
import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";
import { SigningManager } from "@/components/SigningManager";
export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).signingUI;
  return { title: `${t.certificates} — Swift Registry`, description: t.sub };
}
export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).signingUI;
  const selected = organizationForPage(await getMyOrgs(locale), org, locale, "dashboard/signing/certificates");
  const initial = selected ? await signingLists(locale, selected, "certificates") : undefined;
  const orgs = selected ? [selected] : [];
  return (
    <>
      <h1 className="text-2xl font-extrabold text-ink">{t.certificates}</h1>
      <p className="mt-2 text-sm text-ink-2">{t.sub}</p>
      <SigningManager initial={initial} locale={locale} labels={t} orgs={orgs} initialOrg={selected?.id} key={selected?.id ?? "no-org"} view="certificates" />
    </>
  );
}
