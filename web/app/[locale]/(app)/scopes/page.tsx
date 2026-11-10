import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs, getPackagesForOrgs, getScopesForOrgs } from "@/lib/api/orgs";
import { getSessionUser } from "@/lib/auth/session";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.scopes.title} — Swift Registry`, description: t.scopes.sub };
}

export default async function ScopesPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).scopes;
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다 — 세션 만료 후
  // 사이드바로 이 페이지에 진입해도 안전하도록 페이지 자신도 재확인한다(#230 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  const selected = organizationForPage(await getMyOrgs(locale), (await searchParams).org, locale, "scopes");
  const orgs = selected ? [selected] : [];
  const [scopes, packages] = await Promise.all([
    getScopesForOrgs(orgs, locale),
    getPackagesForOrgs(orgs, locale),
  ]);
  // scope 자체엔 visibility/example이 없다(서버 도메인상 patch가 아니라 패키지 단위 속성) —
  // 패키지 수만 실데이터로 유도한다(#232 스코핑에서 확인).
  const pkgCountByScope = new Map<string, number>();
  for (const pkg of packages) {
    pkgCountByScope.set(pkg.scope, (pkgCountByScope.get(pkg.scope) ?? 0) + 1);
  }

  return (
    <>
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-2xl font-extrabold tracking-tight text-ink">
            {t.title}
          </h1>
          <p className="mt-2 text-sm text-ink-2">{t.sub}</p>
        </div>
        <Link
          href={`/${locale}/dashboard/new`}
          className="rounded-lg bg-accent px-4 py-2 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
        >
          + {t.createLink}
        </Link>
      </div>

      {scopes.length === 0 ? (
        <p className="mt-6 text-sm text-ink-3">{t.empty}</p>
      ) : (
        <div className="mt-6 overflow-hidden rounded-lg border border-line bg-surface">
          <div className="grid grid-cols-[1.6fr_1fr_0.8fr] gap-3 border-b border-line px-5 py-3 text-2xs font-bold uppercase tracking-wide text-ink-3">
            <span>{t.colName}</span>
            <span>{t.colOrg}</span>
            <span>{t.colPkgs}</span>
          </div>
          <ul className="divide-y divide-line">
            {scopes.map((s) => (
              <li
                key={`${s.organizationID}.${s.name}`}
                className="grid grid-cols-[1.6fr_1fr_0.8fr] items-center gap-3 px-5 py-3"
              >
                <span className="flex items-center gap-2.5 min-w-0">
                  <span className="grid size-7 shrink-0 place-items-center rounded-lg bg-accent-soft font-mono text-xs font-bold text-accent">
                    {s.name.charAt(0).toUpperCase()}
                  </span>
                  <span className="truncate font-mono text-sm font-semibold text-ink">
                    {s.name}
                  </span>
                </span>
                <span className="text-sm text-ink-2">{s.organizationName}</span>
                <span className="font-mono text-sm text-ink-2">
                  {pkgCountByScope.get(s.name) ?? 0}
                </span>
              </li>
            ))}
          </ul>
        </div>
      )}
    </>
  );
}
