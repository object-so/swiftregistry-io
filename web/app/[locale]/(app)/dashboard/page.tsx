import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { mockMetrics } from "@/lib/api/mock";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs, getPackagesForOrgs } from "@/lib/api/orgs";
import { MetricCard } from "@/components/MetricCard";
import { Card } from "@/components/Card";
import { Badge } from "@/components/Badge";
import { RecoveryLink } from "@/components/AccountRecovery";
import { selectedOrganization, type OrganizationQuery } from "@/lib/auth/organization";
import { publicHref } from "@/lib/urls";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.dash.nav.home} — Swift Registry`, description: t.dash.subtitle };
}

export default async function DashboardPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  // layout의 인증 가드가 이미 리다이렉트했으므로 여기 도달했다면 me는 존재한다. cache()로 감싼
  // getSessionUser라 layout과 같은 요청 사이클에서 fetch가 중복되지 않는다.
  const me = await getSessionUser();
  if (!me) redirect(`/${locale}/login`);
  const orgs = await getMyOrgs(locale);
  const selected = selectedOrganization(orgs, (await searchParams).org);
  if (!selected && orgs.length === 1) redirect(`/${locale}/dashboard?org=${encodeURIComponent(orgs[0].id)}`);
  // GET /api/orgs/:id/packages(#222 후속) — 조직이 실제로 점유한 scope에 속한 패키지만
  // 반환하므로, org slug를 scope로 오추정하던 이전 mock 필터링과 달리 정확하다.
  const myPackages = selected ? await getPackagesForOrgs([selected], locale) : [];

  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {selected ? t.dash.greeting.replace("{name}", me.user.name) : orgs.length ? t.dash.chooseOrganization : t.dash.noMemberships}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{selected?.name ?? t.dash.subtitle}</p>
      <Link href={`/${locale}/onboarding`} className="mt-3 inline-block text-sm font-semibold text-accent-ink underline">
        {t.onboarding.onbWelcomeTitle} →
      </Link>

      <div className="mt-3"><RecoveryLink locale={locale} kind="emailVerification">{t.recovery.verifyTitle}</RecoveryLink></div>

      {selected && <div className="mt-6 grid gap-4 sm:grid-cols-3">
        {mockMetrics.map((m) => (
          <MetricCard
            key={m.key}
            label={t.dash.metrics[m.key]}
            value={m.value}
            delta={m.delta}
          />
        ))}
      </div>}

      <section className={`mt-10 grid gap-6 ${selected ? "lg:grid-cols-2" : "max-w-2xl"}`}>
        <div>
          <div className="flex items-center justify-between">
            <h2 className="text-sm font-semibold text-ink-2">{t.dash.orgs}</h2>
            {/* 조직 생성 → org 폼(라벨·목적지 일치). */}
            <Link
              href={`/${locale}/dashboard/new`}
              className="text-xs font-semibold text-accent-ink hover:underline"
            >
              {t.dash.create.newTitle}
            </Link>
          </div>
          {orgs.length === 0 ? (
            <p className="mt-3 text-sm text-ink-3">{t.dash.empty}</p>
          ) : (
            <ul className="mt-3 flex flex-col gap-2">
              {orgs.map((o) => (
                <li key={o.id}>
                  <a href={`/${locale}/dashboard?org=${encodeURIComponent(o.id)}`} aria-current={selected?.id === o.id ? "page" : undefined}
                    className="block rounded-xl focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent">
                    <Card className="flex items-center justify-between gap-3 py-3">
                      <span className="min-w-0 truncate text-sm font-semibold text-ink">{o.name}</span>
                      <span className="shrink-0 text-xs text-ink-3">
                        {t.dash.role[o.role]}
                      </span>
                    </Card>
                  </a>
                </li>
              ))}
            </ul>
          )}
        </div>

        {selected && <div>
          <div className="flex items-center justify-between">
            <h2 className="text-sm font-semibold text-ink-2">
              {t.dash.packages}
            </h2>
            {/* 패키지는 발행으로 생기므로 CTA는 발행 가이드(quickstart)로 — 라벨·목적지 일치. */}
            <Link
              href={publicHref(`/${locale}/docs/quickstart`)}
              className="text-xs font-semibold text-accent-ink hover:underline"
            >
              {t.dash.newPackage}
            </Link>
          </div>
          {myPackages.length === 0 ? (
            <p className="mt-3 text-sm text-ink-3">{t.dash.empty}</p>
          ) : (
            <ul className="mt-3 flex flex-col gap-2">
              {myPackages.map((p) => (
                <li key={`${p.scope}.${p.name}`}>
                  <Card className="flex items-center justify-between gap-3 py-3">
                    <span className="min-w-0 [overflow-wrap:anywhere] text-sm font-semibold text-ink">
                      <span className="text-ink-3">{p.scope}.</span>
                      {p.name}
                    </span>
                    <Badge
                      className="shrink-0"
                      status={p.visibility === "private" ? "warning" : "info"}
                    >
                      {p.visibility === "private" ? t.dash.private : t.dash.public}
                    </Badge>
                  </Card>
                </li>
              ))}
            </ul>
          )}
        </div>}
      </section>
    </>
  );
}
