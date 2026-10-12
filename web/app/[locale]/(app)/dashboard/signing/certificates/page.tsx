import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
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
  searchParams: Promise<{ org?: string }>;
}) {
  const { locale } = await params;
  const { org } = await searchParams;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).signingUI;
  const orgs = [...(await getMyOrgs())].sort((a, b) => a.slug.localeCompare(b.slug));
  return (
    <>
      <h1 className="text-2xl font-extrabold text-ink">{t.certificates}</h1>
      <p className="mt-2 text-sm text-ink-2">{t.sub}</p>
      <SigningManager locale={locale} labels={t} orgs={orgs} initialOrg={org} view="certificates" />
    </>
  );
}
