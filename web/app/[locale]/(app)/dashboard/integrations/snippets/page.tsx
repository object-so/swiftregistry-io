import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { IntegrationSnippetManager } from "@/components/IntegrationSnippetManager";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).integrationSnippets;
  return { title: `${t.title} — Swift Registry`, description: t.sub };
}

export default async function SnippetsPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) {
    redirect(`/${locale}/login`);
  }
  const t = getDictionary(locale);
  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.integrationSnippets.title}</h1>
      <p className="mt-2 text-sm text-ink-2">{t.integrationSnippets.sub}</p>
      <IntegrationSnippetManager locale={locale} labels={t.integrationSnippets} copyLabels={t.codeBlock} />
    </>
  );
}
