import { tokenChoices } from "@/lib/api/initial-dashboard";
import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { getTokensForOrg } from "@/lib/api/tokens";
import { getSessionUser } from "@/lib/auth/session";
import { TokenManager } from "@/components/TokenManager";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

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
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  // 클라이언트 이동에서도 페이지가 현재 세션을 확인한다.
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  const orgs = await getMyOrgs(locale);
  const ownerOrg = ownerOrganizationForPage(orgs, (await searchParams).org, locale, "tokens");
  const [tokens, choices] = await Promise.all([
    ownerOrg ? getTokensForOrg(ownerOrg.id, locale) : [],
    ownerOrg ? tokenChoices(locale, ownerOrg) : undefined,
  ]);

  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {t.tokens.title}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{t.tokens.sub}</p>

      <div className="mt-6">
        {ownerOrg ? (
          <>
            <p className="mb-4 text-xs text-ink-3">
              {t.tokens.orgLabel}: <span className="font-semibold text-ink-2">{ownerOrg.name}</span>
            </p>
            <TokenManager
              key={`${locale}:${ownerOrg.id}`}
              locale={locale}
              orgId={ownerOrg.id}
              initialPackages={choices?.packages}
              initialAccounts={choices?.accounts}
              initial={tokens.map((tok) => ({
                id: tok.id,
                name: tok.name,
                scopes: tok.scopes,
                lastUsedAt: tok.lastUsedAt,
                revoked: tok.revoked,
                packages: tok.packages,
                expiresAt: tok.expiresAt,
                revokedAt: tok.revokedAt,
              }))}
              labels={{ ...t.tokens, ...t.codeBlock }}
              serviceAccountLabels={t.serviceAccounts}
            />
          </>
        ) : (
          <p className="text-sm text-ink-3">
            {t.tokens.noOrg}{" "}
            <Link
              href={`/${locale}/dashboard/new`}
              className="font-semibold text-accent-ink hover:underline"
            >
              {t.tokens.noOrgLink} →
            </Link>
          </p>
        )}
      </div>
    </>
  );
}
