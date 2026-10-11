import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { JFrogManager } from "@/components/JFrogManager";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const { jfrogIntegration: t } = getDictionary(locale);
  return { title: `${t.title} — Swift Registry`, description: t.sub };
}

export default async function JFrogPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const t = getDictionary(locale);
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const orgs = [...await getMyOrgs()].sort((a, b) => a.slug.localeCompare(b.slug));
  return <>
    <h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.jfrogIntegration.title}</h1>
    <p className="mt-2 text-sm text-ink-2">{t.jfrogIntegration.sub}</p>
    <JFrogManager locale={locale} labels={t.jfrogIntegration} copyLabels={t.codeBlock} orgs={orgs} />
  </>;
}
