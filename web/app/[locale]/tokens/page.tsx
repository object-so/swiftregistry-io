import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { mockTokens } from "@/lib/api/mock";
import { DashboardShell } from "@/components/DashboardShell";
import { TokenManager } from "@/components/TokenManager";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.tokens.title} — Swift Registry`, description: t.tokens.sub };
}

export default async function TokensPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <DashboardShell locale={locale} dict={t} active="tokens">
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {t.tokens.title}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{t.tokens.sub}</p>

      <div className="mt-6">
        <TokenManager
          locale={locale}
          initial={mockTokens.map((tok) => ({
            id: tok.id,
            name: tok.name,
            scopes: tok.scopes,
            lastUsedAt: tok.lastUsedAt,
            revoked: tok.revoked,
          }))}
          labels={{
            create: t.tokens.create,
            nameLabel: t.tokens.nameLabel,
            namePlaceholder: t.tokens.namePlaceholder,
            createdOnce: t.tokens.createdOnce,
            revoke: t.tokens.revoke,
            revoked: t.tokens.revoked,
            lastUsed: t.tokens.lastUsed,
            never: t.tokens.never,
            empty: t.tokens.empty,
            scopes: t.tokens.scopes,
            copy: t.codeBlock.copy,
            copied: t.codeBlock.copied,
            failed: t.codeBlock.failed,
            region: t.codeBlock.region,
          }}
        />
      </div>
    </DashboardShell>
  );
}
