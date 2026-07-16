import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { getTokensForOrg } from "@/lib/api/tokens";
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

  // 토큰 발급/관리는 owner 전용(#277) — 여러 조직을 소유해도 이 페이지는 owner 조직 중 하나만
  // 다룬다(다중 조직 선택 UI는 이 슬라이스 범위 밖, YAGNI). 어느 조직이 골라졌는지 화면에 명시하고,
  // slug 기준 정렬로 매 렌더 같은 조직이 선택되게 한다(getMyOrgs는 순서를 보장하지 않음 — Codex #285 지적).
  const orgs = await getMyOrgs();
  const ownerOrg =
    orgs
      .filter((o) => o.role === "owner")
      .sort((a, b) => a.slug.localeCompare(b.slug))[0] ?? null;
  const tokens = ownerOrg ? await getTokensForOrg(ownerOrg.id) : [];

  return (
    <DashboardShell locale={locale} dict={t} active="tokens">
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
              locale={locale}
              orgId={ownerOrg.id}
              initial={tokens.map((tok) => ({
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
                errServer: t.tokens.errServer,
                copy: t.codeBlock.copy,
                copied: t.codeBlock.copied,
                failed: t.codeBlock.failed,
                region: t.codeBlock.region,
              }}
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
    </DashboardShell>
  );
}
